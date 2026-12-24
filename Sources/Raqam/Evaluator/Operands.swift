import Foundation

struct Operand {
    @DeferredResult var result: EvaluationResult
    var token: Token?
    var followsWord = false
    /// Sides of a plain power (Evaluator.markingPlainPowers) and mixed fractions juxtapose like a function call.
    var isPlainPowerBase = false
    var isPlainPowerExponent = false
    var isMixedFraction = false
    /// A dot is glued after it (preserve view `7.`), so it is no plain power base.
    var isBeforeDot = false
    /// A bare unit before an `&` the demotion made a word: a signed number after it is its own (`kg km & -2` = -2).
    var isBeforeAndWord = false
    /// `-a` split into a prefix minus and `a` before `^`: `-a ^ b ^ c` = -((a ^ b) ^ c ...), the first power binds first.
    var isNegatedPowerBase = false
    /// After an unpaired open bracket (`216 / -(14`).
    var followsOpenBracket = false
    /// A bracket made a percentage by a bare `%` (`(2)%`).
    var isBracketPercentage = false
    /// A bare `%` follows it, whether or not it made a percentage (`(3) %`, `5.5 USD %`).
    var hasPercentSign = false
    /// Read inside a clause that already has an operator (`5 + may 100`, not `may 100`).
    var followsOperation = false
    /// A number-first amount after a `/` that follows a number, bracket or variable: the division binds tighter (`10 / 2 km` = 5 km).
    var bindsDivision = false
    /// A bare unit a unit beside it converted (`kg g`): against a number or a bare unit it is still that bare unit (`kg g / 2`
    /// is none, `kg g / lb` = Error: incompatible units), against an amount the converted one (`kg g + 2 g` = 1,002 g).
    var convertedBareUnit: EvaluationResult?

    var type: TokenType? { token?.type }
    var isPlain: Bool { token?.type == .number }

    var isConstant: Bool { token?.isConstant ?? false }

    /// A bracket with no operand or operator inside (`(note)`, `()`, `(-)` once demotion turned `-` into a word).
    /// A variable whose value is an error acts like an empty bracket (`a = 1/0`: `a + 1` = 1, `a * 3` is a SilentError).
    var isErrorVariable = false

    /// A bare unit converted inside has a value, a number format leaving the unit too (`(kg in g) * 2` = 0.002 kg,
    /// `(kg as sci) + 1` = Error: incompatible units), and so has one rounded to a fraction (`(kg to nearest 8th) + 1` = 1).
    var isEmptySubexpression: Bool {
        isErrorVariable || token?.isEmptySubexpression == true && ![.unitExpression, .currency].contains(OperandKind(result)) && result.unitValue == nil
            && !isUnitFraction
    }

    private var isUnitFraction: Bool {
        if case .fraction(let fraction) = result { fraction.unitValue != nil } else { false }
    }
}

extension Operand {
    init(deferred: PendingResult, token: Token, followsWord: Bool, followsOpenBracket: Bool, bindsDivision: Bool) {
        self.init(result: .none, token: token, followsWord: followsWord, followsOpenBracket: followsOpenBracket, bindsDivision: bindsDivision)
        _result = DeferredResult(deferred)
    }
}

@propertyWrapper
struct DeferredResult {
    private enum Storage {
        case value(EvaluationResult)
        case pending(PendingResult)
    }

    private var storage: Storage

    init(wrappedValue: EvaluationResult) { storage = .value(wrappedValue) }

    init(_ pending: PendingResult) { storage = .pending(pending) }

    var wrappedValue: EvaluationResult {
        get {
            switch storage {
            case .value(let value): value
            case .pending(let pending): pending.value
            }
        }
        set { storage = .value(newValue) }
    }

    var projectedValue: DeferredResult {
        get { self }
        set { self = newValue }
    }
}

final class PendingResult {
    private var compute: (() -> EvaluationResult)?
    private var computed: EvaluationResult = .none

    init(_ compute: @escaping () -> EvaluationResult) { self.compute = compute }

    var value: EvaluationResult {
        if let compute {
            computed = compute()
            self.compute = nil
        }
        return computed
    }
}

struct TokenEvaluator: Sendable {
    let type: TokenType
    let evaluate: @Sendable (Token, Evaluator) -> EvaluationResult?

    static let core: [TokenEvaluator] = [
        TokenEvaluator(type: .number) { token, _ in numberValue(token) },
        // In the preserve view a number word a word kept from converting is still its number (`five abc - 3` = 2).
        TokenEvaluator(type: .numberWord) { token, evaluator in
            evaluator.customization.featureFlags.preserveAllParsedTokenTypes ? numberValue(token) : nil
        },
        TokenEvaluator(type: .percentage) { token, evaluator in
            guard let number = token.children.first, let value = evaluator.value(of: number)?.decimalValue else { return nil }
            return .percentage(Percentage(decimalValue: value / 100))
        },
        TokenEvaluator(type: .numberCluster) { token, _ in token.subType == .numberHeadCluster ? token.children.first.flatMap(numberValue) : nil },
        TokenEvaluator(type: .ordinalNumber) { token, _ in token.value },
        TokenEvaluator(type: .fraction) { token, _ in token.value },
        TokenEvaluator(type: .boolean) { token, _ in .boolean(token.subType == .true) },
        TokenEvaluator(type: .cadence) { token, _ in token.value },
        TokenEvaluator(type: .multiplier) { token, _ in
            token.children.first.flatMap(numberValue)?.decimalValue.map { .multiplier(Multiplier(decimalValue: $0)) }
        },
        TokenEvaluator(type: .subexpression) { token, evaluator in
            evaluator.brackets.value(.init(range: token.range, keepsRatios: evaluator.keepsRatios, seeksDate: evaluator.seeksDate)) {
                evaluator.expression(token.children, nested: true)
            }
        },
        TokenEvaluator(type: .functionExpression) { token, evaluator in evaluator.functionCall(token) },
        TokenEvaluator(type: .conditionalExpression) { token, evaluator in evaluator.conditional(token) },
        // A reference to a fraction or scientific value a converter made reads its number (`x = 1.5 in fraction`: `x in kg` = 1.5 kg,
        // `x + 1` = 2.5; `y = -1.5 as scientific`: `2 * y` = -3).
        TokenEvaluator(type: .variable) { token, evaluator in
            token.variable.map(evaluator.value(of:)).map { value in
                if case .fraction(let fraction) = value, fraction.style == .derived { return .decimal(fraction.decimalValue) }
                if case .scientificNotation(let number) = value { return .decimal(number) }
                return value.placeValue == nil ? value : .none
            }
        },
    ]

    static let registry: [TokenType: [TokenEvaluator]] = Dictionary(grouping: core + currency + units + datetime + wordFunctions + sheet + places) { $0.type }

    static func numberValue(_ token: Token) -> EvaluationResult? {
        switch token.value {
        case .error(.Infinity): .decimal(.nan)
        case .some(let value): value
        case nil: Decimal(string: token.stringValue, locale: NumberSyntax.posix).map(EvaluationResult.decimal)
        }
    }
}

extension Token {
    /// `pi2` lexes `pi` as a plain decimal number, so constants are also recognised by value.
    var isConstant: Bool {
        guard type == .number else { return false }
        if subType == .constantWordPi || subType == .constantWordTau || subType == .constantWordPhi { return true }
        guard let first = stringValue.utf8.first, !(UInt8(ascii: "0")...UInt8(ascii: "9")).contains(first), stringValue.first?.isLetter == true,
              let decimal = value?.decimalValue else { return false }
        return decimal == Constants.pi || decimal == Constants.tau || decimal == Constants.phi
    }
}

extension Evaluator {
    /// A condition that is no boolean makes the line nothing (`if 1 + 1 then 5` is none); a missing branch gives the
    /// condition (`if 3 < 2 then 5` = false, `if 3 > 2 else 6` = true). Each part reads like a bracket (`then 1 2` is none).
    func conditional(_ token: Token) -> EvaluationResult {
        let parts = Conditionals.parts(token)
        guard case .boolean(let truth) = expression(parts.condition, nested: true) else { return .none }
        let branch = truth ? parts.then : parts.otherwise
        return branch.map { expression($0, nested: true) } ?? .boolean(truth)
    }

    func value(of token: Token) -> EvaluationResult? {
        TokenEvaluator.registry[token.type]?.firstMap { $0.evaluate(token, self) }
    }

    // WARNING: a deferred value is computed at its first read, possibly never, so only a token whose evaluation reads and
    // writes no state outside its own subtree (no variables, rates, clock, random draws or host calls) may be deferred.
    func deferredValue(of token: Token) -> PendingResult? {
        switch token.type {
        case .wordFunction:
            guard let identifier = token.wordFunction?.identifier, Self.deferredWordFunctions.contains(identifier),
                  token.children.allSatisfy({ [.number, .whitespace, .wordComment].contains($0.type) }) else { return nil }
            return PendingResult { [self] in wordFunction(token) }
        case .functionExpression:
            guard let name = token.children.first(where: { $0.type == .functionName }),
                  let function = MathFunction.named(name.stringValue[...]) ?? MathFunction.postfix(name.stringValue), function != .fromunix,
                  token.children.allSatisfy({ $0.type == .functionName || $0.type == .subexpression && Self.isArithmetic($0.children) }) else { return nil }
            return PendingResult { [self] in functionCall(token) }
        default:
            return nil
        }
    }

    private static let deferredWordFunctions: Set<FunctionIdentifier> = [
        .squareRoot, .cubedRoot, .nthRoot, .nthLog, .nthLogReversed, .combination, .permutation, .reversedCombination, .reversedPermutation,
        .gcd, .lcm, .toThePowerOf,
    ]

    private static func isArithmetic(_ tokens: [Token]) -> Bool {
        tokens.allSatisfy { [.number, .whitespace, .bracket, .operator].contains($0.type) }
    }

    func value(of variable: Variable) -> EvaluationResult {
        if let definition = variable.definition { return definition }
        guard let text = variable.value, !text.isEmpty else { return .none }
        let engine = Engine(customization: customization)
        return engine.run(text, variables: VariableList(), commenting: customization.featureFlags.commentingOptions, mode: mode).result
    }
}

extension Sequence {
    /// The first non-nil result. Unlike `lazy.compactMap(_:).first`, which calls `transform` twice for the hit, it calls it once.
    func firstMap<T>(_ transform: (Element) -> T?) -> T? {
        for element in self {
            if let value = transform(element) { return value }
        }
        return nil
    }
}
