import Foundation

/// Ordinal and count words as counts (`first` = 1, `twice` = 2). Alone a count word is nothing; it is the line's whole answer when an
/// operator follows it (`first +` = 1, `5 + 3 first +` = 1, `twice * abc` = 2), when a converter follows it and no operator is before it
/// (`first in hex` = 1 unconverted, `twice to nearest thousand` = 0), or when a leading `+` is before it (`+ first` = 1, `abc + twice` =
/// 2), and no value comes after it (`first + 1`, `twice - 5 -` are not counts). A count word on the right of an operator voids the line (`5
/// - twice -`, `first + third`, `- twice +` are none), as does a count bracket an operator uses (`2 * (first +)`).
extension Evaluator {
    enum CountAnswer {
        case count(EvaluationResult)
        case void
    }

    func countAnswer(_ tokens: [Token]) -> CountAnswer? {
        let significant = tokens.filter { !$0.isWhitespace }
        guard significant.contains(where: { Self.count($0) != nil || $0.type == .subexpression }) else { return nil }
        let line = Line(significant, self)
        var answer: (result: EvaluationResult, index: Int)?
        for (index, token) in significant.enumerated() {
            guard let count = Self.count(token), !line.isRoundedCount(index) else { continue }
            // With no operation or leading sign before it, a sign after it, words aside, passes on an error in the term after
            // the sign (`twice + 1/0` = Error: divide by zero, `twice abc + 1/0 + 1`, `twice - one divided by zero` too), while
            // `twice + 2 + 1/0`, `5 + twice + 1/0` and `- twice + 1/0` are none.
            let isSign = { (token: Token) in token.is(.operator, .additionOperator) || token.is(.operator, .subtractionOperator) }
            let before = line.operationBefore(index)
            if before == nil,
               let sign = significant.indices[(index + 1)...].first(where: { !Self.transparent.contains(significant[$0].type) }), isSign(significant[sign]) {
                let term = Array(significant[(sign + 1)...].prefix { !isSign($0) })
                if !term.isEmpty, case .error(let error) = expression(term, nested: true), error != .SilentError, error != .Other { return .count(.error(error)) }
            }
            // A count word after a leading minus voids the line (`- first - 1 +`, `- first first +` are none).
            if before == .sign { return .void }
            let next = index + 1 < significant.count ? significant[index + 1] : nil
            let isOperatorAfter = next.map(isOperation) == true
            // Words before a converter are passed over (`twice abc in hex` = 2, fr `5 once troy in ounces troy` = 1).
            let converter = significant[(index + 1)...].first { $0.type != .wordComment }
            let isConverterAfter = converter?.type == .converter && line.firstOperation >= index
            // Leading signs that make a plus count as one (`- - first` = 1, `abc - - first` = 1; `+ - first` is none).
            let isPlusBefore = index > 0 && isSign(significant[index - 1]) && line.firstValue >= index - 1 && before == nil
            // After a leading `+` and before anything but an operator, the count answers whatever follows (`+ first 5` = 1,
            // `+ first - 1` = 1 with a signed number, `+ twice first +` = 2).
            if isPlusBefore, next?.type != .operator, !isConverterAfter { return .count(.decimal(count)) }
            guard isOperatorAfter || isConverterAfter else { continue }
            // A value or a token that is neither a word nor an operator after it (`twice + quarter` in the preserve view) is no count.
            guard line.lastBlocker < index + 2 else { continue }
            if isConverterAfter, line.lastOperation >= index + 2 { return .void }
            var result = EvaluationResult.decimal(count)
            if isConverterAfter, let converter {
                // A rounding applies (`twice to nearest thousand` = 0, `twice to nearest 0` = Error: ∞); a radix or fraction does not.
                switch ConverterHandler.convert(result, converter, in: customization) {
                case let converted where converted.decimalValue != nil && OperandKind(converted) == .decimal: result = converted
                case .error(let error): result = .error(error)
                default: break
                }
            }
            answer = (result, index)
        }
        guard let answer else {
            // A bracket whose count is its value is nothing to an operator (`2 * (first +)`, `(first +) + 2`).
            let isCountBracket = { (token: Token) in token.type == .subexpression && countAnswer(token.children).map { if case .count = $0 { true } else { false } } == true }
            if line.firstOperation < significant.count, significant.indices.contains(where: { isCountBracket(significant[$0]) && !line.isRoundedCount($0) }) { return .void }
            return nil
        }
        // The answer and count words after it must not follow an operation (`5 + first first +` = 1; `first + third` is none);
        // after a leading `x` or `*` the line is the usual leading-operator error (`x first +`).
        for index in significant.indices where Self.count(significant[index]) != nil && !line.isRoundedCount(index) {
            switch line.operationBefore(index) {
            case .leadingOperator: return nil
            case .operation where index >= answer.index, .sign: return .void
            case .operation, nil: continue
            }
        }
        return .count(answer.result)
    }

    fileprivate enum OperationBefore {
        /// An operator with a value before it.
        case operation
        /// A leading sign other than `+` alone.
        case sign
        /// A leading operator that is not a sign.
        case leadingOperator
    }

    /// Positions read once per line, so each count word is judged in time linear in the words before it at most
    /// (`- - first` and `first -` repeated 80,000 times). Values are read lazily and once each, so a bracket is evaluated
    /// here only when a count word's judgement reaches it (nested brackets beside count words are not evaluated twice per level).
    private final class Line {
        let significant: [Token]
        let isOperation: [Bool]
        let firstOperation: Int
        let lastOperation: Int
        let lastRounding: Int
        /// Minus signs among the operators before each position.
        let minusesBefore: [Int]
        private let evaluator: Evaluator
        private let hasCount: Bool
        private var values: [Bool?]

        /// The first value or count word.
        lazy var firstValue: Int = significant.indices.first(where: isValued) ?? significant.count
        /// The last token that is a value, or neither a word, operator, converter, bracket nor count word.
        lazy var lastBlocker: Int = significant.indices.last { index in
            let token = significant[index]
            return !Evaluator.transparent.contains(token.type) && ![.operator, .converter, .subexpression].contains(token.type)
                && Evaluator.count(token) == nil || isValue(index)
        } ?? -1

        init(_ significant: [Token], _ evaluator: Evaluator) {
            self.significant = significant
            self.evaluator = evaluator
            // Values are read only beside a count word.
            hasCount = significant.contains { Evaluator.count($0) != nil }
            values = Array(repeating: nil, count: significant.count)
            isOperation = significant.map(evaluator.isOperation)
            firstOperation = isOperation.firstIndex(of: true) ?? significant.count
            lastOperation = isOperation.lastIndex(of: true) ?? -1
            lastRounding = Evaluator.lastRounding(significant)
            var minuses = [0]
            for (index, token) in significant.enumerated() {
                minuses.append(minuses[index] + (isOperation[index] && token.is(.operator, .subtractionOperator) ? 1 : 0))
            }
            minusesBefore = minuses
        }

        private func isValue(_ index: Int) -> Bool {
            guard hasCount else { return false }
            if let value = values[index] { return value }
            let value = evaluator.isValue(significant[index])
            values[index] = value
            return value
        }

        /// A value or count word.
        func isValued(_ index: Int) -> Bool {
            Evaluator.count(significant[index]) != nil || isValue(index)
        }

        /// The nearest token before `index` that is not a word, when it is an operation.
        func operationBefore(_ index: Int) -> OperationBefore? {
            var position = index - 1
            while position >= 0, !isOperation[position], !isValued(position) { position -= 1 }
            guard position >= 0, isOperation[position] else { return nil }
            if firstValue < position { return .operation }
            let first = significant[firstOperation]
            if !first.is(.operator, .additionOperator), !first.is(.operator, .subtractionOperator) { return .leadingOperator }
            return minusesBefore[position + 1].isMultiple(of: 2) ? nil : .sign
        }

        func isRoundedCount(_ index: Int) -> Bool {
            Evaluator.isRoundedCount(significant, index, lastRounding: lastRounding)
        }
    }

    private func hasValue(_ tokens: ArraySlice<Token>) -> Bool {
        tokens.contains { isValue($0) || Self.count($0) != nil }
    }

    fileprivate func isOperation(_ token: Token) -> Bool {
        token.type == .operator && token.stringValue.lowercased() != "per"
    }

    fileprivate func isValue(_ token: Token) -> Bool {
        token.type != .operator && !token.isEmptySubexpression && value(of: token) != nil
    }

    /// A count word with a `to nearest` rounding after it is no count but an error the rounding reads as 0
    /// (`twice to nearest 1` = 0, `twice to nearest -1` = -1, `- twice to nearest 0` = Error: ∞, `5 + twice to nearest 10` = 0).
    static func isRoundedCount(_ significant: [Token], _ index: Int, lastRounding: Int) -> Bool {
        lastRounding > index && (endsInCount(significant[index]) || count(significant[index]) != nil)
    }

    /// The position of the last `to nearest` rounding, or -1.
    static func lastRounding(_ tokens: [Token]) -> Int {
        tokens.lastIndex { $0.type == .converter && roundings.contains($0.converterIdentifier) } ?? -1
    }

    /// A count word, or a bracket whose content ends in one, right before a `to nearest` rounding.
    /// Whether a count word is right before a rounding anywhere in `significant` (`(twice to nearest 10)` is no empty bracket).
    static func isCountBeforeRounding(_ significant: [Token]) -> Bool {
        significant.indices.contains { count(significant[$0]) != nil && isCountBeforeRounding(significant, $0) }
    }

    static func isCountBeforeRounding(_ significant: [Token], _ index: Int) -> Bool {
        // Words between them aside (`first abc to nearest -10` = -10).
        guard endsInCount(significant[index]),
              let next = significant.indices[(index + 1)...].first(where: { significant[$0].type != .wordComment }) else { return false }
        return significant[next].type == .converter && roundings.contains(significant[next].converterIdentifier)
    }

    fileprivate static func endsInCount(_ token: Token) -> Bool {
        guard token.type == .subexpression else { return count(token) != nil }
        let content = token.children.filter { !$0.isWhitespace && !$0.is(.bracket, .openBracket) && !$0.is(.bracket, .closeBracket) }
        return content.last.map(endsInCount) == true
    }

    fileprivate static let roundings: Set<ConverterIdentifier?> = [.roundedToNearestX, .roundedUpToNearestX, .roundedDownToNearestX]

    fileprivate static func count(_ token: Token) -> Decimal? {
        guard token.type == .ordinalWord || token.type == .countWord else { return nil }
        return counts[token.subType]
    }

    private static let counts: [TokenSubType: Decimal] = [
        .ordinalWordFirst: 1, .ordinalWordSecond: 2, .ordinalWordThird: 3, .ordinalWordFourth: 4, .ordinalWordFifth: 5, .ordinalWordSixth: 6,
        .ordinalWordSeventh: 7, .ordinalWordEighth: 8, .ordinalWordNinth: 9, .ordinalWordTenth: 10, .countWordOnce: 1, .countWordTwice: 2,
    ]
}
