import Foundation

extension WordFunctionHandler {
    /// An amount or rate divided or multiplied by a fraction is none (`$5 divided by 1/2`, `$5/hour divided by 3/4`; `$5 divided by
    /// (1/2)` = $10.00, `5 divided by 1/2` = 10).
    private static func byFraction(_ call: WordFunctionCall) -> Bool {
        call[1].resolved.isFraction && [.currency, .unitExpression, .unitRate].contains(OperandKind(call[0].resolved))
    }

    static var general: [WordFunctionHandler] {
        [
            WordFunctionHandler([.halfOf]) { call in Operation.binary(.divisionOperator, call[0], .decimal(2), in: call.customization) },
            WordFunctionHandler([.amountIncreasedByAmount]) { call in Operation.binary(.additionOperator, call[0], call[1], in: call.customization) },
            WordFunctionHandler([.amountDecreasedByAmount]) { call in Operation.binary(.subtractionOperator, call[0], call[1], in: call.customization) },
            WordFunctionHandler([.dividedBy]) { call in byFraction(call) ? .none : Operation.binary(.divisionOperator, call[0], call[1], in: call.customization) },
            WordFunctionHandler([.multipliedBy]) { call in byFraction(call) ? .none : Operation.binary(.multiplicationOperator, call[0], call[1], in: call.customization) },
            WordFunctionHandler([.toThePowerOf]) { call in Operation.binary(.powerOperator, call[0], call[1], in: call.customization) },
            WordFunctionHandler([.remainder]) { call in remainder(call[0], call[1]) },
            WordFunctionHandler([.isPrime]) { call in
                if case .boolean = call[0].resolved { return .boolean(false) }
                return call[0].decimalValue.map { .boolean(isPrime($0)) } ?? .none
            },
            WordFunctionHandler([.isLeapYear]) { call in
                guard let year = call[0].decimalValue?.checkedInt, year > 0 else { return .none }
                return .boolean(year % 4 == 0 && (year % 100 != 0 || year % 400 == 0))
            },
            WordFunctionHandler([.clamp]) { call in
                if isBare(call), call.arguments.contains(where: { bareBlockers.contains($0.matchedToken.type) })
                    || call.arguments.dropFirst().contains(where: { $0.matchedToken.type == .wordFunction }) { return .none }
                return clamp(call[0], call[1], call[2])
            },
            WordFunctionHandler([.roundXUp]) { call in rounded(call[0]) { $0.rounded(0, .up) } },
            WordFunctionHandler([.roundXDown]) { call in rounded(call[0]) { $0.rounded(0, .down) } },
            WordFunctionHandler([.roundXToDP]) { call in
                // `runde 7,6` names no places.
                guard let places = call.arguments.count > 1 ? call[1].decimalValue : 0 else { return .none }
                let digits = max(places.roundedInt ?? 0, 0)
                return rounded(call[0]) { $0.rounded(digits, .plain) }
            },
            WordFunctionHandler([.roundUpXToNearestY]) { call in nearest(call[0], call[1]) { ($0 / $1).rounded(0, .up) * $1 } },
            WordFunctionHandler([.roundDownXToNearestY]) { call in nearest(call[0], call[1]) { ($0 / $1).rounded(0, .down) * $1 } },
            WordFunctionHandler([.roundXToNearestY]) { call in
                nearest(call[0], call[1]) { x, y in
                    let rest = Arithmetic.floorModulo(x, y)
                    return rest >= y / 2 ? x - rest + y : x - rest
                }
            },
            WordFunctionHandler([.lesserOf]) { call in extreme(call.values, lesser: true, in: call.customization) },
            WordFunctionHandler([.greaterOf]) { call in extreme(call.values, lesser: false, in: call.customization) },
            WordFunctionHandler([.midpoint]) { call in
                let ends = UnitArithmetic.temperatures([call[0], call[1]])
                return arithmetic(.divisionOperator, arithmetic(.additionOperator, ends[0], ends[1], in: call.customization), .decimal(2), in: call.customization)
            },
            WordFunctionHandler([.gcd]) { call in plain(call.values.map(\.counted)) { MathFunctions.gcd($0[0], $0[1]) } },
            WordFunctionHandler([.lcm]) { call in plain(call.values.map(\.counted)) { MathFunctions.lcm($0[0], $0[1]) } },
            WordFunctionHandler([.proportionsFindNumerator]) { call in
                arithmetic(.multiplicationOperator, call[0], arithmetic(.divisionOperator, call[2], call[1], in: call.customization), in: call.customization)
            },
            WordFunctionHandler([.proportionsFindDenominator]) { call in
                arithmetic(.multiplicationOperator, call[1], arithmetic(.divisionOperator, call[2], call[0], in: call.customization), in: call.customization)
            },
            WordFunctionHandler([.makeRandomNumber]) { call in
                guard let low = call[0].decimalValue?.roundedInt, let high = call[1].decimalValue?.roundedInt, low <= high else { return .none }
                return .decimal(Decimal(Int.random(in: low...high)))
            },
            WordFunctionHandler([.isWhatMultiplierOf]) { call in multiplier(ratio(call[0], call[1], in: call.customization)) },
            WordFunctionHandler([.isWhatMultiplierOff]) { call in multiplier(arithmetic(.subtractionOperator, .decimal(1), ratio(call[0], call[1], in: call.customization), in: call.customization)) },
            WordFunctionHandler([.isWhatMultiplierOn]) { call in multiplier(arithmetic(.subtractionOperator, ratio(call[0], call[1], in: call.customization), .decimal(1), in: call.customization)) },
            WordFunctionHandler([.squareRoot]) { call in root(call[0], degree: 2) },
            WordFunctionHandler([.cubedRoot]) { call in root(call[0], degree: 3) },
            WordFunctionHandler([.nthRoot]) { call in
                let degree = call[0].decimalValue ?? call.arguments.first.flatMap { Cadences.ordinals[$0.matchedToken.subType] }.map { Decimal($0) }
                return degree.map { root(call[1], degree: $0) } ?? .none
            },
            WordFunctionHandler([.reversedNthRoot]) { call in call[1].decimalValue.map { root(call[0], degree: $0) } ?? .none },
            WordFunctionHandler([.nthLog]) { call in plain(call.values) { MathFunctions.logarithm($0[0], base: $0[1]) } },
            WordFunctionHandler([.nthLogReversed]) { call in plain(call.values) { MathFunctions.logarithm($0[1], base: $0[0]) } },
            WordFunctionHandler([.combination]) { call in choose(call, ordered: false) },
            WordFunctionHandler([.permutation]) { call in choose(call, ordered: true) },
            WordFunctionHandler([.reversedCombination]) { call in choose(call, ordered: false, reversed: true) },
            WordFunctionHandler([.reversedPermutation]) { call in choose(call, ordered: true, reversed: true) },
            WordFunctionHandler([.scrubNumberWithSpecifiedRange]) { call in literalRatio(call.arguments[0]) ?? call[0] },
            WordFunctionHandler([.screenDensity]) { call in screenDensity(call[0], call[1]) },
            WordFunctionHandler([.declareGenericUnit]) { _ in
                .unitExpression(UnitExpression(value: 1, unit: RaqamUnit(identifier: .undefined, symbol: "", converter: RaqamUnitConverterLinear(coefficient: 1))))
            },
        ]
    }

    /// Floor-mod in the dividend's kind, or the divisor's unit for a plain dividend (`7 divided by $50` = $7); a divisor
    /// in another unit or a percentage has no answer. A boolean is 1 or 0; a fraction divisor makes a plain dividend's
    /// answer a fraction and leaves a fraction or an amount without one (`7 divided by 1/2` = 0 fraction).
    private static func remainder(_ dividend: EvaluationResult, _ divisor: EvaluationResult) -> EvaluationResult {
        let dividend = dividend.counted, divisor = divisor.counted
        guard let a = dividend.decimalValue, let b = divisor.decimalValue else { return .none }
        if case .percentage = dividend { return .none }
        if case .percentage = divisor { return .none }
        let value = Arithmetic.floorModulo(a, b)
        if divisor.isFraction {
            guard !dividend.isFraction, dividend.unitExpressionValue == nil else { return .none }
            return .fraction(Fraction(decimalValue: value))
        }
        guard let unit = divisor.unitExpressionValue?.unit else { return dividend.replacingValue(value, keepsFraction: true) }
        guard let own = dividend.unitExpressionValue?.unit else { return .unitExpression(UnitExpression(value: value, unit: unit)) }
        return own == unit ? dividend.replacingValue(value, keepsFraction: true) : .none
    }

    /// `clamp 20 5 25`: an argument that is a variable, bracket or call has no value in the bare form (`clamp n 1 5`), and
    /// neither does a word function after the first argument (`clamp half of 8 20 100` = 20, `clamp 5 half of 8 100` is none).
    private static let bareBlockers: TokenTypes = [.variable, .subexpression, .functionExpression]

    private static func isBare(_ call: WordFunctionCall) -> Bool {
        call.token.children.filter { !$0.isWhitespace }.count == call.arguments.count + 1
    }

    /// Deterministic Miller-Rabin, right for every Int. Trial division overflows on primes above 3037000499².
    static func isPrime(_ value: Decimal) -> Bool {
        guard value.isInteger, value >= 2, let n = Int(value.description).map(UInt64.init) else { return false }
        for small: UInt64 in [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37] where n % small == 0 { return n == small }
        var odd = n - 1, twos = 0
        while odd % 2 == 0 {
            odd /= 2
            twos += 1
        }
        return [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37].allSatisfy { (base: UInt64) in
            var x = power(base, odd, n)
            if x == 1 || x == n - 1 { return true }
            for _ in 1..<twos {
                x = product(x, x, n)
                if x == n - 1 { return true }
            }
            return false
        }
    }

    private static func product(_ a: UInt64, _ b: UInt64, _ modulus: UInt64) -> UInt64 {
        modulus.dividingFullWidth(a.multipliedFullWidth(by: b)).remainder
    }

    private static func power(_ base: UInt64, _ exponent: UInt64, _ modulus: UInt64) -> UInt64 {
        var result: UInt64 = 1, base = base % modulus, exponent = exponent
        while exponent > 0 {
            if exponent & 1 == 1 { result = product(result, base, modulus) }
            base = product(base, base, modulus)
            exponent >>= 1
        }
        return result
    }

    /// Bounds convert to the value's unit, which the answer keeps (`clamp 5 km between 1 m and 10 m` = 0.01 km); a bound without a
    /// unit is in it already. With a bound in a unit that does not convert, the bare numbers compare.
    private static func clamp(_ value: EvaluationResult, _ low: EvaluationResult, _ high: EvaluationResult) -> EvaluationResult {
        guard let x = value.decimalValue, var l = low.decimalValue, var h = high.decimalValue else { return .none }
        if let unit = value.unitExpressionValue?.unit, let from = bound(low, in: unit), let to = bound(high, in: unit) { (l, h) = (from, to) }
        return value.replacingValue(min(max(x, l), h))
    }

    private static func bound(_ bound: EvaluationResult, in unit: RaqamUnit) -> Decimal? {
        guard let amount = bound.unitExpressionValue, amount.unit != unit else { return bound.decimalValue }
        return UnitConversion.areConvertible(amount.unit, unit) ? UnitConversion.value(amount.value, from: amount.unit, to: unit) : nil
    }

    /// A percentage rounds its percent figure (`round 12.5% up` = 13%, `round 150% to 0 dp` = 150%).
    private static func rounded(_ value: EvaluationResult, _ transform: (Decimal) -> Decimal) -> EvaluationResult {
        guard let x = value.decimalValue else { return .none }
        if case .percentage = value.resolved { return value.replacingValue(transform(x * 100) / 100) }
        return value.replacingValue(transform(x), keepsFraction: true)
    }

    /// The nearest multiple of y from the floor remainder. The multiples of a negative y are those of its size (`round 17 to nearest (-5)`
    /// = 15).
    private static func nearest(_ value: EvaluationResult, _ step: EvaluationResult, _ multiple: (Decimal, Decimal) -> Decimal) -> EvaluationResult {
        guard let x = value.decimalValue, let y = step.decimalValue else { return .none }
        guard y != 0 else { return .error(.Infinity) }
        return value.replacingValue(multiple(x, abs(y)))
    }

    /// Amounts compare after unit conversion and the winner keeps its unit. Mixed kinds follow pair rules:
    /// - a fraction with numbers makes the winner a fraction (`greater of 3 and 1/2` = 3 fraction); with a fraction, an
    ///   amount or a boolean it is none;
    /// - a percentage with anything but a percentage or a fraction is none (`lesser of 150% and 3`);
    /// - an amount with a plain number compares figures and answers a plain number (`greater of $50 and 3` = 50), with
    ///   another kind none;
    /// - a boolean is 1 or 0 beside numbers and answers a plain number (`lesser of true and 3` = 1), beside a boolean none;
    /// - a radix or plain number answers in the first value's kind (`lesser of 0x10 and 3` = 0x3, `greater of 2 and 0x10` = 16).
    static func extreme(_ values: [EvaluationResult], lesser: Bool, in customization: EngineCustomization) -> EvaluationResult {
        let texts = values.compactMap(text)
        if texts.count == values.count, let first = texts.first {
            return .rawString(texts.dropFirst().reduce(first) { lesser ? min($0, $1) : max($0, $1) })
        }
        let values = values.map(\.resolved)
        guard let first = values.first else { return .none }
        let count = { (test: (EvaluationResult) -> Bool) in values.filter(test).count }
        let fractions = count(\.isFraction), amounts = count { $0.unitExpressionValue != nil }
        let booleans = count { if case .boolean = $0 { true } else { false } }
        let percentages = count { if case .percentage = $0 { true } else { false } }
        let mixesAmounts = amounts > 0 && amounts < values.count
        if booleans > 0, booleans == values.count || fractions + amounts + percentages > 0 { return .none }
        if percentages > 0, percentages + fractions < values.count { return .none }
        if mixesAmounts, values.contains(where: { $0.unitExpressionValue == nil && !$0.isPlain }) { return .none }
        let rank = { (value: EvaluationResult) in mixesAmounts ? value.decimalValue : value.counted.comparableValue }
        var best = first
        for value in values.dropFirst() {
            guard let a = rank(best), let b = rank(value) else { return .none }
            if lesser ? b < a : b > a { best = value }
        }
        if fractions > 0 {
            guard fractions == 1, amounts == 0, let x = rank(best) else { return .none }
            return .fraction(Fraction(decimalValue: x))
        }
        if mixesAmounts || booleans > 0 { return rank(best).map(Arithmetic.result) ?? .none }
        guard OperandKind(best) != OperandKind(first), let x = best.decimalValue else { return best }
        switch first {
        case .hex: return Operation.binary(.additionOperator, .hex(0), .decimal(x), in: customization)
        case .binary: return Operation.binary(.additionOperator, .binary(0), .decimal(x), in: customization)
        case .octal: return Operation.binary(.additionOperator, .octal(0), .decimal(x), in: customization)
        case .decimal, .scientificNotation: return Arithmetic.result(x)
        default: return best
        }
    }

    /// A glued `n/d` keeps its ratio (`scrub 1/2 from 0 to 10` = 1/2); a mixed fraction does not (`3 ½`).
    private static func literalRatio(_ argument: WordFunctionArgument) -> EvaluationResult? {
        let token = argument.matchedToken
        guard token.type == .fraction, !token.children.contains(where: \.isWhitespace), let value = argument.functionArgument.decimalValue,
              let denominator = token.children.last.flatMap(TokenEvaluator.numberValue)?.decimalValue, denominator.isInteger,
              let preferred = Int(denominator.description), preferred > 0 else { return nil }
        return .fraction(Fraction(decimalValue: value, preferredDenominator: preferred, style: .literalRatio))
    }

    private static func plain(_ values: [EvaluationResult], _ body: ([Decimal]) -> Decimal) -> EvaluationResult {
        let numbers = values.compactMap(\.decimalValue)
        guard numbers.count == values.count else { return .none }
        return Arithmetic.result(body(numbers))
    }

    /// An amount or a per-unit rate is no multiplier (`$50 as multiplier of 4`, `10 as multiplier of $4`).
    static func multiplier(_ ratio: EvaluationResult) -> EvaluationResult {
        switch ratio.resolved {
        case .unitExpression, .decimalRate, .unitRate: .none
        default: ratio.decimalValue.map { .multiplier(Multiplier(decimalValue: $0)) } ?? .none
        }
    }

    /// `part / whole` through the operator, none for a zero whole.
    static func ratio(_ part: EvaluationResult, _ whole: EvaluationResult, in customization: EngineCustomization) -> EvaluationResult {
        whole.decimalValue == 0 ? .none : arithmetic(.divisionOperator, part, whole, in: customization)
    }

    /// An amount takes the root function's path: a square or cubic one keeps its side (`squared root of 16 m2` = 4 m), any other
    /// fails (`square root of 16 kg`, `4 root of 16 m2`).
    private static func root(_ value: EvaluationResult, degree: Decimal) -> EvaluationResult {
        if case .unitExpression(let expression) = value.resolved {
            let function = [Decimal(2): MathFunction.squareRoot, 3: .cubedRoot][degree]
            return function.flatMap { UnitFunctions.apply($0, .unitExpression(expression)) } ?? .error(.UnsupportedUnitMultiplication)
        }
        guard let x = value.decimalValue else { return .none }
        return Numeric.checked(x, degree, MathFunctions.root)
    }

    /// Pixels along the diagonal per inch of it (`ppi of 27 inch at 2560x1440` = 108.7855392633 PPI).
    private static func screenDensity(_ diagonal: EvaluationResult, _ resolution: EvaluationResult) -> EvaluationResult {
        let inchUnit = UnitIdentifier.inches.unit
        guard case .unitExpression(let length) = UnitWordFunctions.amount(diagonal), UnitConversion.areConvertible(length.unit, inchUnit),
              case .resolution(let size) = resolution.resolved else { return .none }
        let inches = UnitConversion.value(length.value, from: length.unit, to: inchUnit)
        guard inches != 0 else { return .none }
        let pixels = MathFunctions.squareRoot(size.width * size.width + size.height * size.height)
        return .unitExpression(UnitExpression(value: pixels / inches, unit: UnitIdentifier.ppi.unit))
    }

    /// Exactly two operands, a time span by its amount (de `30 über 3 years` = 4,060), compared before rounding (`2.5 choose 3` is none),
    /// then rounded half away from zero to Int, 0 when out of range; a negative K or a K above N is 0 (`7 choose (-1)` = 0, `1e19 choose 1`
    /// = 0, `7 choose (-0.25)` = 1). A combination loops min(K, N - K) times (`1000 choose 999` = 1,000, `10.4 choose 9.6` = 1). The
    /// product is exact while it fits 38 digits; once it overflows or reaches 0 it stays there, so the loop stops (`100000000 choose
    /// 50000000` is ∞ at once).
    private static func choose(_ call: WordFunctionCall, ordered: Bool, reversed: Bool = false) -> EvaluationResult {
        guard call.arguments.count == 2 else { return .none }
        let (total, picked) = reversed ? (call[1], call[0]) : (call[0], call[1])
        guard let n = UnitWordFunctions.amount(total).decimalValue, let k = UnitWordFunctions.amount(picked).decimalValue, k <= n else { return .none }
        let count = { (value: Decimal) in Int(value.rounded(0, .plain).description) ?? 0 }
        let size = count(n), picks = count(k)
        guard picks >= 0, picks <= size else { return .decimal(0) }
        let steps = ordered ? picks : min(picks, size - picks)
        var result = Decimal(1)
        var index = 1
        while index <= steps, !result.isNaN, !result.isZero {
            let factor = Decimal(size - index + 1)
            result = ordered ? result * factor : result * factor / Decimal(index)
            index += 1
        }
        return Arithmetic.result(result)
    }
}

extension EvaluationResult {
    /// A variable stands for its definition.
    var resolved: EvaluationResult {
        if case .variable(let variable) = self { return variable.definition?.resolved ?? .none }
        return self
    }

    /// The same kind of value with another magnitude: a unit, percentage or multiplier is kept.
    /// A fraction stays one for remainder and rounding (`arrondir 1/2 vers le bas` = 0 fraction) but not for clamp or
    /// nearest (`clamp 1/2 between 0 and 10` = 0.5).
    func replacingValue(_ value: Decimal, keepsFraction: Bool = false) -> EvaluationResult {
        switch resolved {
        case .unitExpression(let expression): .unitExpression(UnitExpression(value: value, unit: expression.unit))
        case .percentage: .percentage(Percentage(decimalValue: value))
        case .multiplier: .multiplier(Multiplier(decimalValue: value))
        case .fraction where keepsFraction: .fraction(Fraction(decimalValue: value))
        default: Arithmetic.result(value)
        }
    }

    /// A boolean as the number 1 or 0, for functions that count it.
    var counted: EvaluationResult {
        if case .boolean(let value) = resolved { return .decimal(value ? 1 : 0) }
        return resolved
    }

    var isPlain: Bool {
        switch resolved {
        case .decimal, .scientificNotation: true
        default: false
        }
    }

    /// A magnitude comparable across units of one kind (base units for unit expressions).
    var comparableValue: Decimal? {
        if case .unitExpression(let expression) = resolved { return expression.baseValue }
        return decimalValue
    }
}
