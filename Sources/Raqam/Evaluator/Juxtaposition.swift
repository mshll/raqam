import Foundation

struct Juxtaposition: Sendable {
    let join: @Sendable (Operand, Operand) -> (operation: TokenSubType, level: Int)?

    private static let multiplication = (operation: TokenSubType.multiplicationOperator, level: 2)
    /// A number next to a variable binds tighter than `^` and `/` (`x = 2`: `10 / 5 x` = 1, `3 x ^ 2` = 36); a
    /// bracket, call, percentage or other variable does not (`(2) x ^ 2` = 8, `x y ^ 2` = 18).
    private static let functionFactors: TokenTypes = [.number, .unitExpression, .percentage, .fraction]
    private static let functionMultiplicands: TokenTypes = [.number, .percentage, .fraction, .multiplier, .unitExpression]
    /// `pi true` = true, `pi 2x` = 2x, `pi 50%` = 50%; on the right a constant still joins a multiplier (`2x pi`).
    private static let constantLeftBlockers: TokenTypes = [.boolean, .fraction, .multiplier, .percentage]

    /// What a bracketed date multiplies or divides into nothing: a number, fraction, radix, date or duration (`(12:30) (5)`,
    /// `(12:30) (3pm)`, `(12:30) * 5 hours` are none); any other value is the result (`(12:30) ($5)` = $5.00, `(12:30) * 5%` = 5%,
    /// `(12:30) (today)` = 12:30 PM).
    static func isDateFactor(_ result: EvaluationResult) -> Bool {
        [.decimal, .fraction, .scientificNotation, .hex, .binary, .octal, .date, .timespan].contains(OperandKind(result))
            || result.unitExpressionValue.flatMap { Timespans.component($0.unit.identifier) } != nil
    }

    private static func isClockInterval(_ operand: Operand) -> Bool {
        operand.type == .datespan && OperandKind(operand.result) == .timespan && operand.token?.children.first?.subType == .clockstamp
    }

    static let core = Juxtaposition { left, right in
        // A preserve-view number word or an ordinal is a value only to an operator (`(3) five` is none, `2nd pi` = π).
        if Self.either(left, right, { $0 == .numberWord || $0 == .ordinalNumber }) { return nil }
        // A number cluster joins nothing after it (preserve view: `5abc pi` = π, `5abc (3)` = 3).
        if left.type == .numberCluster { return nil }
        // A number beside a clock less a number scales its interval (`5 3pm - 1` = 50 hours, `3pm - 1 5` = 50 hours); a day less a
        // number does not (`5 March 3 - 1` = 2).
        if Self.isClockInterval(left) && right.type == .number || Self.isClockInterval(right) && left.type == .number {
            return multiplication
        }
        // `(2)% 5%` = 5%, `(2)% 2x` = 2x: a bracket made a percentage takes no typed value or bracket after it.
        if left.isBracketPercentage, let type = right.type, [.percentage, .multiplier, .subexpression].contains(type) { return nil }
        // A bracketed date multiplies a number, bracket or constant after it, which makes nothing (`(12:30) 5` and
        // `(12:30) (12:30)` are none, `(12:30) 5 + 1` = 1; `(5) (12:30)` = 5, `(12:30) $5` = $5).
        if left.type == .subexpression, OperandKind(left.result) == .date, right.type == .number || right.isConstant
            || right.type == .subexpression && Self.isDateFactor(right.result) {
            return multiplication
        }
        // `today (2)` = 2, `x = 50; today x` = 50: a date beside a bracket or variable is a clause of its own.
        if Self.either(left, right, { $0 == .subexpression || $0 == .variable }), Self.isDated(left) || Self.isDated(right) { return nil }
        // A word function takes no bracket or constant after it, nor a bracket before it (`half of 4 pi` = π, `half of 4 (3)` = 3,
        // `(3) half of 4` = 2), while `pi half of 4` = 2π and `5 half of 4` = 10.
        // A compound amount or written timespan joins nothing beside it (`5'3 (5)` = 5, `(5) 5'3` = 5 feet 3 inches,
        // `1h30m (5)` = 5).
        // A unit range neither (`5-10 kg (2)` = 2, `5-10 kg pi` = π).
        if Self.either(left, right, { $0 == .compoundUnitExpression || $0 == .timespan || $0 == .unitRange }) { return nil }
        if left.type == .wordFunction, right.type == .subexpression || right.isConstant { return nil }
        if left.type == .subexpression, right.type == .wordFunction { return nil }
        // An empty bracket leaves a bare unit after it alone (`(abc) kg + 1` = Error: incompatible units).
        if left.isEmptySubexpression, right.type == .unit { return nil }
        if left.type == .subexpression || right.type == .subexpression, left.type != .boolean, right.type != .boolean { return multiplication }
        if left.type == .variable || right.type == .variable {
            let other = left.type == .variable ? right : left
            return other.type == .number && !other.isMixedFraction ? (.multiplicationOperator, 0) : multiplication
        }
        if left.isConstant, let type = right.type, !constantLeftBlockers.contains(type) { return multiplication }
        if right.isConstant, let type = left.type, type != .boolean, type != .fraction, ![.hex, .binary, .octal].contains(OperandKind(left.result)) { return multiplication }
        let callOnRight = right.type == .functionExpression || right.isPlainPowerBase || right.isMixedFraction
        if callOnRight, let type = left.type, functionFactors.contains(type) { return multiplication }
        if left.type == .functionExpression || left.isPlainPowerExponent || left.isMixedFraction, callOnRight || right.type.map(functionMultiplicands.contains) == true {
            return multiplication
        }
        if left.type == .number, right.type == .wordFunction { return multiplication }
        // A fraction multiplies an amount after it (`1/2 $3` = $1.50, `1 1/2 $3` = $4.50) but not a number (`1/2 3` = 0.5).
        if left.type == .fraction || left.isMixedFraction, right.type == .unitExpression { return multiplication }
        return nil
    }

    private static func either(_ left: Operand, _ right: Operand, _ test: (TokenType?) -> Bool) -> Bool {
        test(left.type) || test(right.type)
    }

    private static func isDated(_ operand: Operand) -> Bool {
        let kind = OperandKind(operand.result)
        return kind == .date || kind == .datespan
    }

    private static let all = [core] + currency + units + datetime + wordFunctions

    static func join(_ left: Operand, _ right: Operand) -> (operation: TokenSubType, level: Int)? {
        all.firstMap { $0.join(left, right) }
    }
}

extension Evaluator {
    /// Nested expressions select like the background path (`(2 3)` is none, `sqrt(4)` is 2 in strict mode).
    func answer(_ clauses: [Clause], nested: Bool) -> EvaluationResult {
        let background = nested || mode == .background
        if let last = clauses.last(where: \.isOperation) { return last.result }
        let bracketedDate = { (clause: Clause) in clause.isDateOrTime && clause.operand?.type == .subexpression && clauses.contains { !$0.isDateOrTime } }
        // A bracketed duration before a date is no value of its own, though it still lets dates count (`(1 hour) foo 3pm` = 3:00 PM,
        // `5 foo (1 hour) foo 3pm` = 3:00 PM, `$5 foo (1 hour) foo 3pm` = $5.00; `(1 hour) foo 5` = 5).
        let isBracketedDuration = { (index: Int) in
            clauses[index].operand?.type == .subexpression && Self.isDuration(clauses[index].result) && clauses[(index + 1)...].contains(where: \.isDateOrTime)
        }
        let functionIndex = clauses.indices.last { (!clauses[$0].isDateOrTime || clauses[$0].isFunction && !bracketedDate(clauses[$0])) && !isBracketedDuration($0) }
        if let index = functionIndex, clauses[index].isFunction, !clauses[index].isBeforeJunk {
            let identifier = clauses[index].operand?.token?.functionIdentifier
            if let identifier, WordFunctionHandler.datetimeIdentifiers.contains(identifier), let date = clauses[(index + 1)...].last(where: \.isDateOrTime) {
                return date.result
            }
            // After a historical conversion an ISO date reads as its parts (`$50 in EUR 2025-03-03 2025-03-04` = 2,018).
            if identifier == .historicalCurrencyConversion, let text = clauses.last?.operand?.token?.stringValue, clauses.count > index + 1,
               case let parts = text.split(separator: "-").compactMap({ Decimal(string: String($0)) }), parts.count == 3,
               text.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil {
                return .decimal(parts[0] - parts[1] - parts[2])
            }
            return clauses[index].result
        }
        // By index: a long line has thousands of clauses, and each copy of the array holds its operands' tokens again.
        let unitsAndValues = clauses.indices.filter { clauses[$0].isCandidate }
        let amounts = unitsAndValues.filter { clauses[$0].result.unitValue == nil || clauses[$0].isAfterCast }
        let valued = amounts.isEmpty ? unitsAndValues : amounts
        let values = valued.lazy.map { clauses[$0] }
        if seeksDate, !nested, let last = values.last { return last.result }
        // A bare unit after a date is no value beside it (`now kg` = now; `kg now` is none), nor is an ordinal (`2nd today` = today).
        // A boolean, lap time, frame time or ISO date leaves the dates in (`true today` = today, `<iso> to March 2` = March 2; in the
        // background both are none).
        let firstDate = clauses.firstIndex(where: \.isDateOrTime) ?? clauses.endIndex
        let datesCount = !clauses.indices.contains {
            !clauses[$0].isDateOrTime && !($0 > firstDate && clauses[$0].operand?.type == .unit) && clauses[$0].operand?.type != .ordinalNumber
                && !Self.leavesDates(OperandKind(clauses[$0].result)) && !clauses[$0].isISODate
        }
            || values.contains { Self.isDuration($0.result) } || clauses.indices.contains(where: isBracketedDuration)
            // A date beside a date span leaves no background answer (preserved: `3000 March Q1`, `today March Q1`, `5pm foo bar Q1`).
            || values.contains { OperandKind($0.result) == .datespan } && values.contains { OperandKind($0.result) == .date }
            // In brackets a percentage, rate or frame time beside a date leaves no answer (`(12:30 to 5%/year)`, `(3pm 5%)`,
            // `(00:01:00:12 to 1:30)` are none).
            || nested && values.contains { [.percentage, .percentageRate, .unitRate, .decimalRate, .frametime].contains(OperandKind($0.result)) }
        var remaining = valued.filter { !clauses[$0].isDateOrTime || datesCount }
        // A variable as the last value beats the values before it; a variable before a later value drops out, in brackets
        // too (`w = 9`: `$5 abc w` = 9, `(5 abc w) + 1` = 10, `(w abc 5) + 1` = 6, `(w abc 3 abc 5)` is none).
        if remaining.count > 1, let last = remaining.last {
            let isVariable = { (index: Int) in clauses[index].operand?.type == .variable || clauses[index].isVariableProduct }
            if isVariable(last) { return clauses[last].result }
            remaining.removeAll(where: isVariable)
        }
        let candidates = remaining.lazy.map { clauses[$0] }
        // A bare unit after a cast leaves no answer (`((5) kg km) + 1` = 1; `y = 5 kg`: `y g lb` is none).
        if candidates.contains(where: \.isAfterCast) { return .none }
        // Beside a compound amount the last value answers, in the background too (`3 m 8 yd 3` = 3, `2 kg 3 m 8 yd` = 10.3152 m).
        if candidates.count > 1, candidates.contains(where: { $0.operand?.type == .compoundUnitExpression }), let last = candidates.last { return last.result }
        if background || candidates.count < 2 {
            guard candidates.count == 1 else { return .none }
            if background || customization.featureFlags.inAmbiguityPreferSomethingToNothing { return candidates[0].result }
            return candidates[0].isDateOrTime || candidates[0].operand?.type == .variable || candidates[0].isVariableProduct ? candidates[0].result : .none
        }
        guard customization.featureFlags.inAmbiguityPreferSomethingToNothing else { return .none }
        return candidates.reduce(candidates[0]) { Self.rank($1.result) >= Self.rank($0.result) ? $1 : $0 }.result
    }

    private static func leavesDates(_ kind: OperandKind) -> Bool {
        kind == .boolean || kind == .laptime || kind == .frametime
    }

    private static func isDuration(_ result: EvaluationResult) -> Bool {
        OperandKind(result) == .timespan || result.unitExpressionValue.flatMap { Timespans.component($0.unit.identifier) } != nil
    }

    private static func rank(_ result: EvaluationResult) -> Int {
        switch OperandKind(result) {
        case .currency: 2
        case .unitExpression, .timespan, .frametime: 1
        default: 0
        }
    }
}
