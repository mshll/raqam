import Foundation

extension Engine {
    /// `seeksDate` on a line whose last token is a duration: the answer reads as `to date` would: `5 + 1 hour` = 9:30 PM, `2 hours / 1
    /// hour` = 1970 + 2 s, `2 kW * 3 h` = none; `1 hour + 5` keeps 6 hours. A duration divisor seeks only after a lone duration: `5 km / 1
    /// s` = 5 km/s, `10 / 1 s` = 10 s, `3 days / 1 day / 1 day` = 3/day.
    func seeksDate(_ tokens: [Token]) -> Bool {
        guard customization.featureFlags.dateParsingOptions.seeksDate else { return false }
        let significant = tokens.filter { !$0.isWhitespace }
        guard let last = significant.last else { return false }
        if last.isClashingMinutes { return significant.dropLast().contains(where: \.holdsTimeUnit) }
        guard last.isTimeUnit else { return false }
        let count = significant.count
        guard count >= 2, significant[count - 2].isDivision else { return true }
        guard count >= 3, !(count >= 4 && significant[count - 4].isDivision) else { return false }
        return significant[count - 3].isTimeUnit || [.unitExpression, .rate].contains(significant[count - 3].type)
    }

    /// An amount over a duration that makes a rate keeps it (`5 km / 1 s` = 5 km/s, `$5/hour / 2 hours` = $2.50/hour); one that
    /// makes a derived unit or a plain amount seeks (`35 m/s / 7 days`, `5 kWh / 2 hours`, `$50000 per year per month` are none).
    func seekingDate(_ result: EvaluationResult, _ tokens: [Token]) -> EvaluationResult {
        switch result {
        case .unitRate, .decimalRate:
            let significant = tokens.filter { !$0.isWhitespace }
            return significant.count >= 2 && significant[significant.count - 2].isDivision ? result : seekingDate(result)
        case .date: return seekingDate(result)
        default:
            // A duration made a date carries the year of a dated stamp on the line, so it shows a year unless that one is this
            // year (`13/13/2024 + 1 day`, `March 2024 foo 3 days` = March 21, 2026; `13/13/2026 + 1 day` = March 20).
            guard case .date(var stamp) = seekingDate(result), stamp.representedComponents == nil, let year = Self.datedYear(tokens, customization.calendar) else {
                return seekingDate(result)
            }
            stamp.representedComponents = DateComponents(year: year)
            return .date(stamp)
        }
    }

    private static func datedYear(_ tokens: [Token], _ calendar: Calendar) -> Int? {
        let dated: Set<Datestamp.DatestampType> = [.nakedYear, .monthAndYear, .dayMonthYear, .dayMonthYearAndWeekday]
        for token in tokens {
            if token.type == .datestamp, case .date(let stamp)? = token.value, dated.contains(stamp.type) {
                return stamp.representedComponents?.year ?? calendar.component(.year, from: stamp.date)
            }
            if let year = datedYear(token.children, calendar) { return year }
        }
        return nil
    }

    func seekingDate(_ result: EvaluationResult) -> EvaluationResult {
        switch result {
        case .none, .error, .variable: return result
        default:
            let environment = DateEnvironment(customization: customization, now: now)
            guard case .date(var stamp)? = DateConversion.toDate(result, now: environment.stamp(environment.now, .unspecified), in: customization) else { return .none }
            // The answer carries the machine zone: a unix time made from a number shows in it (`2 Hz * 3 s` = 3:00:06 AM GMT+3 on a +03
            // machine), any other answer only names it (`3 hours` = 6:30 PM, tz: Asia/Kuwait).
            let machine = customization.machineCalendar.timeZone
            if stamp.type == .unixTimestamp, stamp.timezone == nil {
                stamp = Datestamp(date: stamp.date, type: .unixTimestamp, timezone: machine, calendarEnvironment: stamp.calendarEnvironment)
            } else if stamp.timezone == nil {
                stamp.debugZone = machine
            }
            return .date(stamp)
        }
    }
}

private extension Token {
    /// `m` reads as minutes on a line with another duration (`1 min + 5 m` = 3:36 PM; `5 m` stays metres).
    var isClashingMinutes: Bool {
        type == .unitExpression && (value?.unitExpressionValue?.unit as? ClashingUnit)?.alternative == .minutes
    }

    /// `6.5`, `12.30`: an hour from 1 to 24, a dot and minutes under 60 as written.
    var isClockNumber: Bool {
        guard type == .number, subType == .decimalNumber else { return false }
        let parts = stringValue.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0.count <= 2 && $0.allSatisfy(\.isASCIIDigit) }), let hour = Int(parts[0]), let minute = Int(parts[1]) else { return false }
        return (1...24).contains(hour) && minute < 60
    }

    /// A duration here or inside, but not a rate's `per` unit (`$20/hour * 5 m` keeps metres).
    var holdsTimeUnit: Bool {
        isTimeUnit || type != .rate && children.contains(where: \.holdsTimeUnit)
    }

    var isDivision: Bool {
        type == .operator && (subType == .divisionOperator || subType == .rateFormingDivisionOperator)
    }

    var isTimeUnit: Bool {
        switch type {
        case .timespan: true
        case .unit: if case .unit(let unit)? = value { unit.unitType == .duration } else { false }
        default: isDurationExpression
        }
    }
}

extension ParseContext {
    /// `oct` reads as October unless a bracket follows (`oct 8` = October 8, `oct(8)` = 0o10); a date-seeking parse reads it so
    /// before brackets too (`oct(8)` = 8, `oct` = October). After `in` or `to` it stays octal (`255 in oct`).
    func octAsMonth(_ tokens: [Token]) -> [Token] {
        guard tokens.contains(where: { $0.type == .functionName && $0.stringValue == "oct" }) else { return tokens }
        let seeking = customization.featureFlags.dateParsingOptions.seeksDate
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        var positions = [Int?](repeating: nil, count: tokens.count)
        for (position, index) in significant.enumerated() { positions[index] = position }
        return tokens.replacing { index, token in
            guard token.type == .functionName, token.stringValue == "oct", let position = positions[index] else { return nil }
            if position > 0, tokens[significant[position - 1]].type == .converterSymbol { return nil }
            let bracketAfter = position + 1 < significant.count && tokens[significant[position + 1]].is(.bracket, .openBracket)
            return seeking || !bracketAfter ? token.retyped(.wordComment, .notSpecified) : nil
        }
    }
}

extension ParseContext {
    /// A date-seeking parse reads `h.mm` after a duration and `at`, `on`, `by` or `@` as a clock it then drops: the number joins
    /// no `%`, `x` or word function (`90 minutes at 1.5x` = 1.5, `3 hours at 6.5%` = 3 hours; `3 hours at 6.75%` keeps 6.75%).
    /// The dates stage hides it in a marked word and the operators stage gives it back.
    func hidingClockNumbers(_ tokens: [Token]) -> [Token] {
        guard customization.featureFlags.dateParsingOptions.seeksDate else { return tokens }
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        var result = tokens
        for (position, index) in significant.enumerated() where position >= 2 && tokens[index].isClockNumber {
            let preposition = tokens[significant[position - 1]], before = tokens[significant[position - 2]]
            guard ["at", "on", "by", "@"].contains(preposition.stringValue.lowercased()), before.holdsTimeUnit else { continue }
            result[index] = source.token(.wordComment, .clockstamp, spanning: [tokens[index]])
        }
        return result
    }

    func restoringClockNumbers(_ tokens: [Token]) -> [Token] {
        guard customization.featureFlags.dateParsingOptions.seeksDate else { return tokens }
        return tokens.replacing { _, token in
            if token.is(.wordComment, .clockstamp), token.children.count == 1, token.children[0].type == .number { return token.children[0] }
            return token.children.isEmpty ? nil : token.retyped(token.type, children: restoringClockNumbers(token.children))
        }
    }
}

extension Vocabulary {
    /// Shorthands a date-seeking parse reads as date words: `5a`, `5 A`, `5 p`, `tod`, `tom`, `yes`, `midn`; `5 P` stays 5.
    static let dateSeekingFixtures: [String: Fixture] = [
        "a": Fixture(.dateWord, .dateWordAm),
        "p": Fixture(.dateWord, .dateWordPm),
        "P": Fixture(.wordComment),
        "tod": Fixture(.dateWord, .dateWordToday),
        "tom": Fixture(.dateWord, .dateWordTomorrow),
        "yes": Fixture(.dateWord, .dateWordYesterday),
        "midn": Fixture(.dateWord, .dateWordMidnight),
    ]
}

extension UnitList {
    /// Single letters a date-seeking parse reads as time units (`3 d`, `3d 4h`, `2 y 3 w`); `W` stays watts. `mo` is months
    /// even where the language makes it a unit of its own (fr `3 mo` = June 18, `3 Mo` stays 3 MB).
    static let dateSeekingAliases: [String: UnitIdentifier] = ["d": .days, "w": .weeks, "y": .years, "mo": .months]
}

extension DateConversion {
    /// Now moved by a duration, typed by its smallest calendar unit; weeks and parts of a second only alone, as unspecified
    /// (`1 year 1 week` = March 25, 2027, `2 weeks` = April 1); seconds or milliseconds from 946684800 (2000) on are a unix
    /// time; a span is its end (`Q1 2024 + 1 month to date` = May 1, 2024).
    static func afterNow(_ value: EvaluationResult, _ now: Datestamp, in customization: EngineCustomization) -> EvaluationResult? {
        // Seeking a date, the answer names the machine zone (`Q1 2024 + 1 month to date`, tz: Asia/Kuwait on a +03 machine).
        let moved = movedAfterNow(value, now, in: customization)
        guard now.calendarEnvironment.dateParsingOptions.seeksDate, case .date(var stamp)? = moved, stamp.type != .unixTimestamp else { return moved }
        stamp.debugZone = now.calendarEnvironment.machineCalendar.timeZone
        return .date(stamp)
    }

    private static func movedAfterNow(_ value: EvaluationResult, _ now: Datestamp, in customization: EngineCustomization) -> EvaluationResult? {
        switch value {
        case .datespan(let span):
            return .date(Datestamp(date: span.endDate, type: .dayAndMonth, timezone: now.timezone, calendarEnvironment: now.calendarEnvironment))
        case .unitExpression(let expression) where expression.unit.identifier == .weekdays:
            return DateArithmetic.date(.date(now), .additionOperator, value, in: customization)
        case .unitExpression(let expression) where [.seconds, .milliseconds].contains(expression.unit.identifier) && expression.value >= 946_684_800:
            let seconds = Timespans.seconds(expression)
            let date = Date(timeIntervalSinceReferenceDate: NSDecimalNumber(decimal: seconds - 978_307_200).doubleValue)
            // A unix time shows in the machine zone (`946684800 s` = 3:00:00 AM GMT+3 on a +03 machine).
            return .date(Datestamp(date: date, type: .unixTimestamp, timezone: now.calendarEnvironment.machineCalendar.timeZone, calendarEnvironment: now.calendarEnvironment))
        case .unitExpression(let expression) where expression.unit.identifier == .nanoseconds && expression.value.isInteger:
            return moved(now, DateComponents(nanosecond: expression.value.checkedInt ?? 0))
        case .unitExpression(let expression) where expression.unit.identifier.unitType == .duration:
            return moved(now, Timespans.components(value) ?? Timespans.decomposed(Timespans.seconds(expression), from: .day))
        case .timespan(let timespan):
            return moved(now, timespan.dateComponents)
        default:
            return nil
        }
    }

    private static func moved(_ now: Datestamp, _ components: DateComponents) -> EvaluationResult {
        var calendarComponents = components
        calendarComponents.weekday = nil
        var date = now.calendar.date(byAdding: calendarComponents, to: now.date) ?? now.date
        if let workdays = components.weekday, workdays != 0 {
            date = BusinessDays.adding(workdays, to: now.date, environment: now.calendarEnvironment, calendar: now.calendar)
        }
        let present = Timespans.order.filter { components.value(for: $0) != nil }
        let nonzero = present.filter { components.value(for: $0) != 0 }
        let type: Datestamp.DatestampType
        if nonzero.contains(.nanosecond), nonzero.count > 1 { return .date(now.with(date: date, type: .dayMonthYearWithClockTimeDownToSeconds)) }
        switch (nonzero.isEmpty && present.count == 1 ? present : nonzero).last(where: { $0 != .weekOfYear && $0 != .nanosecond }) {
        case .year?: type = .dayMonthYear
        case .month?, .day?: type = .dayAndMonth
        case .hour?, .minute?: type = .clockTime
        case .second?: type = .dayMonthYearWithClockTimeDownToSeconds
        default: type = .unspecified
        }
        return .date(now.with(date: date, type: type))
    }
}
