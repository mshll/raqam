import Foundation

extension TokenEvaluator {
    /// Date tokens carry their value from the dates stage; a duration that a word function wrapped as a timespan becomes one, and a range
    /// of days (`March 4 to 10`) answers as the interval it spans unless parsed types are preserved or a sheet has `contextualDatespans`.
    static var datetime: [TokenEvaluator] {
        [TokenType.datestamp, .datespan, .timespan, .laptime, .frametime, .pace, .iso8601, .unixTimestamp].map { type in
            TokenEvaluator(type: type) { token, evaluator in
                switch type {
                case .timespan:
                    switch token.value ?? token.children.first.flatMap(evaluator.value(of:)) {
                    case .unitExpression(let expression)?: return Timespans.timespan(expression, now: evaluator.customization.clock()).map { .timespan($0) } ?? .unitExpression(expression)
                    case let value: return value
                    }
                case .datespan:
                    let flags = evaluator.customization.featureFlags
                    let keepsSpan = flags.preserveAllParsedTokenTypes || flags.additionalOptions.contextualDatespans
                    // A clock range or a stamp minus a number holds its timespan; kept, it is the span it measures (`9am-5pm`
                    // is `9:00 AM – 5:00 PM (8 hours)`, `2 to 5pm` = 2:00 – 5:00 PM (3 hours), `March 3 -3` = Mar 3, 2026 –
                    // Mar 3, 2027 (365 days)); `today to 23` and `March 4 to 10` stay ranges.
                    if keepsSpan, case .timespan(let timespan)? = token.value, let interval = timespan.representedInterval {
                        return .datespan(Datespan(startDate: interval.start, endDate: interval.end, type: .dateInterval, subtype: .notSpecified, preferredFormattingType: .rangeWithDays))
                    }
                    guard case .datespan(let span)? = token.value, span.type == .dateInterval, !keepsSpan else { return token.value }
                    let environment = DateEnvironment(customization: evaluator.customization, now: evaluator.customization.clock())
                    return Intervals.timespan(span.startDate, span.endDate, calendar: environment.machineCalendar)
                default:
                    return token.value
                }
            }
        }
    }
}

extension Evaluator {
    /// Before a written `+` and a NaN amount, a compound timespan reads as the sum of its written parts, in a bracket too (`7 workdays 10
    /// days + 1e1631 hours` = `7 workdays + 10 days + 1e1631 hours` = 0 days, `10 weeks 1e40 minutes + 1e1631 minutes` = 0 s, `(2 days 3
    /// hours * 2) + 1e1631 seconds` = 2 days 6 hours); nil without a compound.
    func compoundPartsSum(_ token: Token) -> EvaluationResult? {
        let (tokens, nested) = token.type == .subexpression ? (token.children, true) : ([token], false)
        var split = false
        let parts = tokens.flatMap { token -> [Token] in
            guard token.type == .timespan, let compound = token.children.first(where: { $0.type == .compoundUnitExpression }),
                  compound.children.count(where: { $0.type == .unitExpression }) > 1 else { return [token] }
            split = true
            return compound.children.map { $0.isWhitespace ? Token(type: .operator, subType: .additionOperator, stringValue: "+", range: $0.range) : $0 }
        }
        return split ? expression(parts, nested: nested) : nil
    }
}

extension Juxtaposition {
    /// `Sunday - 1 day`: the lexer merged the minus into the duration after a word, so the date adds the signed duration. A
    /// bracket takes only a signed amount: a signed timespan after it is a clause of its own (`(5pm) - 1 day` = Yesterday at
    /// 5:00 PM, `(5pm) - 1 day 2 hours` = the timespan, day -1 hour 2).
    static var datetime: [Juxtaposition] {
        [
            Juxtaposition { left, right in
                guard let sign = right.token?.stringValue.unicodeScalars.first, "+-−".unicodeScalars.contains(sign), case .date = left.result,
                      OperandKind(right.result) == .timespan || Laptimes.durationSeconds(right.result) != nil,
                      !(left.type == .subexpression && right.type == .timespan) else { return nil }
                return (.additionOperator, 3)
            },
            // `5 + may 100` = 105, `32 * mon 32` = 1,024: a number after a date in an operation replaces it, tighter than any
            // operator; `today 23` keeps two clauses.
            Juxtaposition { left, right in
                guard left.followsOperation, OperandKind(left.result) == .date, right.type == .number, OperandKind(right.result) == .decimal else { return nil }
                return (.reverseSubtractionOperator, 1)
            },
            // `3-5 March 4` = 8 days, `5 3-5 March` = 10 days, `3pm - 5pm 4` = 8 hours, `3-3 March 2024 4` = 0 months: a day or
            // clock range multiplies a number or percentage beside it; a sheet's contextual `3-5` holds no date and does not
            // (`100-31 3-5` = 69).
            Juxtaposition { left, right in
                let isRange = { (operand: Operand) in
                    operand.type == .datespan && (operand.result.datespanValue?.type == .dateInterval || [.timespan, .unitExpression].contains(OperandKind(operand.result)))
                        && operand.token?.children.contains { $0.type == .datestamp } == true
                }
                let isFactor = { (operand: Operand) in operand.type == .number || operand.type == .percentage }
                guard isRange(left) && isFactor(right) || isFactor(left) && isRange(right) else { return nil }
                return (.multiplicationOperator, 2)
            },
        ]
    }
}

extension Timespans {
    /// `3 days` as a timespan of 3 days; a fractional amount spreads over the smaller units.
    static func timespan(_ expression: UnitExpression, now: Date) -> Timespan? {
        guard let component = component(expression.unit.identifier) else { return nil }
        if expression.value.isInteger {
            var components = DateComponents()
            components.setValue(expression.value.checkedInt ?? 0, for: component)
            return Timespan(dateComponents: components)
        }
        let start = component == .year || component == .month ? Calendar.Component.weekOfYear : component
        return Timespan(dateComponents: spread(expression.value * seconds(of: component), from: start, now: now))
    }
}
