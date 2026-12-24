import Foundation

/// Cadence prototypes match only with `featureFlags.cadenceParsing`.
extension WordFunctionHandler {
    static var cadences: [WordFunctionHandler] {
        [
            WordFunctionHandler([.cadenceDayOfMonth]) { call in
                guard let day = call[0].decimalValue?.roundedInt, (1...31).contains(day) else { return .none }
                let text = "on the " + call.arguments[0].matchedToken.stringValue
                return .cadence(Cadence(sourceText: text, endCondition: nil, startAnchor: nil, kind: .dayOfMonth(day)))
            },
            // `every 2 weeks`, `every 3 days until March 1 2027`, `every 2 weeks starting …`, `every 2 weeks from … until …`. Dates
            // read in the text as their instants (`every 3 days until 2027-03-01 12:00:00 +0000`). Without a count the start date
            // alone is the answer (`every week starting March 1 2027` = March 1, 2027).
            WordFunctionHandler([.cadenceEvery, .cadenceEveryUntil, .cadenceEveryStarting, .cadenceEveryFromUntil]) { call in
                let dates = call.values.dropFirst().compactMap { value -> Datestamp? in if case .date(let stamp) = value { stamp } else { nil } }
                guard dates.count == call.arguments.count - 1 else { return .none }
                let span = call.arguments[0].matchedToken
                guard let (count, period) = Cadences.interval(call[0], span) else {
                    return call.identifier == .cadenceEveryStarting && Cadences.isCountless(span) ? .date(dates[0]) : .none
                }
                let start = call.identifier == .cadenceEveryStarting || call.identifier == .cadenceEveryFromUntil ? dates.first : nil
                let end = call.identifier == .cadenceEveryUntil || call.identifier == .cadenceEveryFromUntil ? dates.last : nil
                var text = "every \(count) " + Cadences.name(period, count: count)
                if let start { text += " starting \(start.date)" }
                if let end { text += " until \(end.date)" }
                return .cadence(Cadence(sourceText: text, endCondition: end.map { .until($0) }, startAnchor: start, kind: .interval(count: count, period: period)))
            },
            // `every other week`; not `every other quarter`.
            WordFunctionHandler([.cadenceEveryOther]) { call in
                let unit = call.arguments[0].matchedToken
                guard let period = Cadences.period(unit.value) else { return .none }
                return .cadence(Cadence(sourceText: "every other " + Cadences.name(period, count: 1), endCondition: nil, startAnchor: nil, kind: .interval(count: 2, period: period)))
            },
            // `twice a week` = twice per week, `3 times per week`.
            WordFunctionHandler([.cadenceCountPerPeriod]) { call in
                let word = call.arguments[0].matchedToken, unit = call.arguments[1].matchedToken
                guard let count = Cadences.count(word, call[0]), let period = Cadences.period(unit.value) else { return .none }
                return .cadence(Cadence(sourceText: word.stringValue + " per " + unit.stringValue, endCondition: nil, startAnchor: nil,
                                        kind: .timesPerPeriod(count: count, period: period)))
            },
            // `every 2nd tuesday`, `first monday of the month`, `third friday foo` (the bare form alone is no match); the first
            // to fifth only (`every 6th friday` is none).
            WordFunctionHandler([.cadenceNthWeekdayOfMonth]) { call in
                let ordinal = call.arguments[0].matchedToken, weekday = call.arguments[1].matchedToken
                guard let nth = call[0].decimalValue?.roundedInt ?? Cadences.ordinals[ordinal.subType], (1...5).contains(nth), let day = Cadences.weekday(weekday, call[1], call.customization) else { return .none }
                return .cadence(Cadence(sourceText: ordinal.stringValue + " " + weekday.stringValue, endCondition: nil, startAnchor: nil,
                                        kind: .nthWeekdayOfMonth(ordinal: nth, weekday: day)))
            },
            // `last friday of the month`.
            WordFunctionHandler([.cadenceLastWeekdayOfMonth]) { call in
                let stamp = call.arguments[0].matchedToken
                guard stamp.stringValue.lowercased().hasPrefix("last "), case .date(let date) = call[0], date.type == .relativeWeekday else { return .none }
                return .cadence(Cadence(sourceText: call.token.stringValue, endCondition: nil, startAnchor: nil,
                                        kind: .nthWeekdayOfMonth(ordinal: -1, weekday: date.calendar.component(.weekday, from: date.date))))
            },
        ]
    }
}

enum Cadences {
    /// `first` to `tenth`; `second` never reaches here (its alias list is empty).
    static let ordinals: [TokenSubType: Int] = [
        .ordinalWordFirst: 1, .ordinalWordSecond: 2, .ordinalWordThird: 3, .ordinalWordFourth: 4, .ordinalWordFifth: 5, .ordinalWordSixth: 6,
        .ordinalWordSeventh: 7, .ordinalWordEighth: 8, .ordinalWordNinth: 9, .ordinalWordTenth: 10,
    ]

    static func period(_ value: EvaluationResult?) -> Periodicity? {
        guard case .unit(let unit)? = value else { return nil }
        return period(unit.identifier)
    }

    static func period(_ identifier: UnitIdentifier) -> Periodicity? {
        switch identifier {
        case .hours: .hourly
        case .days: .daily
        case .weeks: .weekly
        case .months: .monthly
        case .years: .yearly
        default: nil
        }
    }

    /// A count of hours, days, weeks, months or years, cut to a whole number other than 0 (`2 weeks`, `-2 weeks`, `1.5 hours` = 1 hour);
    /// not `0 days` or `2 quarters`. `1.5 days` and `2.7 weeks` read as mixed timespans, so they have none.
    static func interval(_ value: EvaluationResult, _ token: Token) -> (Int, Periodicity)? {
        guard let expression = amount(value, token), let period = period(expression.unit.identifier) else { return nil }
        guard let count = expression.value.checkedInt, count != 0 else { return nil }
        return (count, period)
    }

    /// The unit as it is written back: singular for exactly 1 (`every 1 week`, `every -1 weeks`, `every 2 wk` = every 2 weeks).
    static func name(_ period: Periodicity, count: Int) -> String {
        let singular = switch period {
        case .hourly: "hour"
        case .daily: "day"
        case .weekly: "week"
        case .monthly: "month"
        case .quarterly: "quarter"
        case .yearly: "year"
        }
        return count == 1 ? singular : singular + "s"
    }

    /// `every week`: a unit with no number written.
    static func isCountless(_ token: Token) -> Bool {
        !token.stringValue.contains(where: \.isNumber)
    }

    private static func amount(_ value: EvaluationResult, _ token: Token) -> UnitExpression? {
        guard isCountless(token) == false else { return nil }
        switch value {
        case .unitExpression(let expression): return expression
        case .timespan(let timespan):
            // Minutes and seconds do not count (`every 1.25 hours` = every 1 hour; `every 0.5 hours` and `every 1.5 days` are none).
            let present = Timespans.order.filter { [.hour, .day, .weekOfYear, .month, .year].contains($0) && timespan.dateComponents.value(for: $0).map { $0 != 0 } ?? false }
            guard present.count == 1, let component = present.first, let count = timespan.dateComponents.value(for: component) else { return nil }
            let unit: UnitIdentifier? = switch component {
            case .hour: .hours
            case .day: .days
            case .weekOfYear: .weeks
            case .month: .months
            case .year: .years
            default: nil
            }
            return unit.map { UnitExpression.with(unit: $0, and: Decimal(count)) }
        default: return nil
        }
    }

    /// `once` 1, `twice` 2, `3 times` 3.
    static func count(_ token: Token, _ value: EvaluationResult) -> Int? {
        switch token.subType {
        case .countWordOnce: return 1
        case .countWordTwice: return 2
        default:
            guard let count = value.decimalValue?.roundedInt, count >= 1 else { return nil }
            return count
        }
    }

    /// Calendar weekday, Sunday 1.
    static func weekday(_ token: Token, _ value: EvaluationResult, _ customization: EngineCustomization) -> Int? {
        if case .date(let stamp) = value { return stamp.calendar.component(.weekday, from: stamp.date) }
        return DateWords.current(customization).weekday(token.stringValue).map { $0 }
    }
}

extension FunctionIdentifier {
    var isCadence: Bool { rawValue.hasPrefix("cadence") }
}
