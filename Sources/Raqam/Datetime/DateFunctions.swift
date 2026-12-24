import Foundation

/// Datetime word functions.
extension WordFunctionHandler {
    /// A date after one of these functions answers the line instead (`day of the year March 4`, `3 days ago today`); the
    /// moon phase reads the date it is given (`moon phase today`).
    static let datetimeIdentifiers = Set(datetime.flatMap(\.identifiers))

    static var datetime: [WordFunctionHandler] {
        [
            // zh's literal prototype `1978 到 2021` takes any two amounts, which subtract: `10 到 20` = -10, `$5 到 $3` = $2.00.
            WordFunctionHandler([.intervalBetweenDates]) { call in
                if DateFunctions.holdsLoneRelative(call) { return .none }
                guard let (first, second) = DateFunctions.stamps(call) else {
                    return call.values.count == 2 ? Operation.binary(.subtractionOperator, call.values[0], call.values[1], in: call.customization) : .none
                }
                // A bracketed end is the instant it holds, never resolved or rolled (`(Mar 18 2026) to March 3` = 2 weeks 1 day,
                // `today to (3pm)` = 3 hours from today's noon).
                if DateFunctions.holdsBracket(call) {
                    guard first.date != second.date else { return .unitExpression(UnitExpression.with(unit: .days, and: 0)) }
                    return Intervals.timespan(min(first.date, second.date), max(first.date, second.date), calendar: first.machineCalendar)
                }
                return Intervals.between(first, second)
            },
            WordFunctionHandler([.inclusiveIntervalBetweenDates]) { call in
                guard let (first, second) = DateFunctions.stamps(call) else { return .none }
                return Intervals.inclusive(first, second)
            },
            WordFunctionHandler([.calendarUnitBetweenDates]) { call in DateFunctions.between(call, inclusive: false, whole: false) },
            WordFunctionHandler([.wholeCalendarUnitBetweenDates]) { call in DateFunctions.between(call, inclusive: false, whole: true) },
            WordFunctionHandler([.inclusiveCalendarUnitBetweenDates]) { call in DateFunctions.between(call, inclusive: true, whole: false) },
            WordFunctionHandler([.calendarUnitToDate, .calendarUnitToDatespan]) { call in DateFunctions.until(call) },
            WordFunctionHandler([.calendarUnitSinceDate, .calendarUnitSinceDatespan]) { call in DateFunctions.since(call) },
            WordFunctionHandler([.calendarUnitLeftInDate, .calendarUnitLeftInDatespan]) { call in DateFunctions.left(call) },
            WordFunctionHandler([.calendarUnitInDate, .calendarUnitInDatespan]) { call in DateFunctions.length(call, whole: false) },
            WordFunctionHandler([.wholeCalendarUnitInDatespan]) { call in DateFunctions.length(call, whole: true) },
            WordFunctionHandler([.calendarUnitInTimespan]) { call in DateFunctions.inTimespan(call) },
            WordFunctionHandler([.calendarUnitPercentage]) { call in DateFunctions.percentage(call) },
            // The place form reads its place first (`time in Paris 3 years from 2025-03-03`); a place after the date is
            // none (ko `2025-03-03부터 Paris의 3 years`).
            WordFunctionHandler([.calendarUnitExpressionAfterDate]) { call in
                call.arguments.dropFirst().contains { $0.matchedToken.place != nil } ? .none : DateFunctions.single(DateFunctions.shifted(call, .additionOperator))
            },
            WordFunctionHandler([.calendarUnitExpressionBeforeDate]) { call in DateFunctions.single(DateFunctions.shifted(call, .subtractionOperator)) },
            WordFunctionHandler([.calendarUnitExpressionAgo, .timespanBeforeNow]) { call in DateFunctions.single(DateFunctions.fromNow(call, .subtractionOperator)) },
            WordFunctionHandler([.startOfPeriod, .endOfPeriod]) { call in DateFunctions.single(DateFunctions.edge(call, isEnd: call.identifier == .endOfPeriod)) },
            WordFunctionHandler([.timespanFromNow]) { call in DateFunctions.single(DateFunctions.fromNow(call, .additionOperator)) },
            WordFunctionHandler([.timeAfterCalendarUnit]) { call in DateFunctions.timeAfter(call) },
            WordFunctionHandler([.weekdayAfterTimespan]) { call in DateFunctions.weekdayAfter(call) },
            WordFunctionHandler([.halfwayBetweenDates]) { call in
                guard let (first, second) = DateFunctions.stamps(call) else { return .none }
                return .date(first.with(date: first.date.addingTimeInterval(second.date.timeIntervalSince(first.date) / 2), type: first.type))
            },
            WordFunctionHandler([.dayOfWeekOnDate]) { call in
                guard let stamp = DateFunctions.stamp(call) else { return .none }
                return .date(stamp.with(date: stamp.date, type: .weekDay))
            },
            WordFunctionHandler([.dayOfMonth, .dayOfMonthOnDate]) { call in DateFunctions.ordinal(call, .day, in: .month) },
            WordFunctionHandler([.dayOfYear, .dayOfYearOnDate]) { call in DateFunctions.ordinal(call, .day, in: .year) },
            WordFunctionHandler([.weekOfYear, .weekOfYearOnDate]) { call in DateFunctions.ordinal(call, .weekOfYear, in: nil) },
            WordFunctionHandler([.weekOfMonth, .weekOfMonthOnDate]) { call in DateFunctions.ordinal(call, .weekOfMonth, in: nil) },
            WordFunctionHandler([.generateTimestamp]) { call in
                .timestamp(Timestamp(decimalValue: Decimal(call.customization.clock().timeIntervalSince1970)))
            },
            WordFunctionHandler([.timeInTimezone]) { call in
                call.arguments.contains { $0.matchedToken.type == .subexpression } ? .none : DateFunctions.now(call, .nowInTimezone)
            },
            WordFunctionHandler([.dateInTimezone]) { call in
                for value in call.values { if case .date(let stamp) = value { return .date(stamp.with(date: stamp.date, type: .dayAndMonth)) } }
                return DateFunctions.zones(call).isEmpty ? .none : DateFunctions.now(call, .dayAndMonth)
            },
            WordFunctionHandler([.differenceBetweenTimezones]) { call in
                let zones = DateFunctions.zones(call)
                guard zones.count == 2 else { return .none }
                return DateFunctions.hours(between: zones[0], zones[1], at: call.customization.clock())
            },
            WordFunctionHandler([.differenceBetweenHereAndTimezone]) { call in
                guard let zone = DateFunctions.zones(call).first else { return .none }
                return DateFunctions.hours(between: call.customization.calendar.timeZone, zone, at: call.customization.clock())
            },
            WordFunctionHandler([.correspondingTimeInTimezone]) { call in
                guard let zone = DateFunctions.zones(call).first, let stamp = DateFunctions.stamp(call) else { return .none }
                return .date(Datestamp(date: stamp.date, type: .clockTime, timezone: zone, calendarEnvironment: stamp.calendarEnvironment))
            },
            WordFunctionHandler([.lunarDay]) { call in .decimal(Decimal(Lunar.day(DateFunctions.instant(call)))) },
            WordFunctionHandler([.moonPhase]) { call in .rawString(Lunar.phase(DateFunctions.instant(call))) },
            WordFunctionHandler([.sunrise]) { call in Solar.event(call, rising: true) },
            WordFunctionHandler([.sunset]) { call in Solar.event(call, rising: false) },
            WordFunctionHandler([.sunlightHours]) { call in Solar.daylight(call) },
            WordFunctionHandler([.formFrametime]) { call in Frames.form(call) },
            WordFunctionHandler([.framesToFrametime]) { call in Frames.fromFrames(call) },
            // The frames word leads: ja `00:01:00:12 から 00:01:00:12 までの frames` is none.
            WordFunctionHandler([.framesBetweenFrametimes]) { call in
                let frametimes = call.values.compactMap { value -> Frametime? in
                    if case .frametime(let frametime) = value { return frametime }
                    return nil
                }
                guard frametimes.count == 2, call.arguments.first?.matchedToken.type != .frametime else { return .none }
                return .unitExpression(UnitExpression.with(unit: .frames, and: Laptimes.frames(frametimes[1]) - Laptimes.frames(frametimes[0])))
            },
            WordFunctionHandler([.intervalBetweenFrametimes]) { call in
                guard case .frametime(let first)? = call.values.first, case .frametime(let second)? = call.values.last else { return .none }
                return .frametime(Laptimes.frametime(frames: Laptimes.frames(second) - Laptimes.frames(first), fps: first.fps, now: call.customization.clock()))
            },
            WordFunctionHandler([.intervalBetweenLaptimes]) { call in
                guard case .laptime(let first)? = call.values.first, case .laptime(let second)? = call.values.last else { return .none }
                return .laptime(Laptimes.laptime(Laptimes.seconds(second) - Laptimes.seconds(first), now: call.customization.clock()))
            },
        ]
    }
}

enum DateFunctions {
    // MARK: Arguments

    static func environment(_ call: WordFunctionCall) -> DateEnvironment {
        DateEnvironment(customization: call.customization, now: call.customization.clock())
    }

    /// The first date argument; weather functions also read a trailing `on <date>` the match spans (`moon phase on March 13 2024`).
    static func stamp(_ call: WordFunctionCall) -> Datestamp? {
        for value in call.values { if case .date(let stamp) = value { return stamp } }
        for child in call.token.children where child.type == .datestamp {
            if case .date(let stamp)? = call.evaluator.value(of: child) { return stamp }
        }
        return nil
    }

    /// A relative day or now alone in a bracket is no date to a function (`(today) to March 3`, `days since (yesterday)` are none;
    /// `(today + 3 days) to March 9` = 1 week 5 days, `days since (now - 3 days)` = 3 days).
    static func holdsLoneRelative(_ call: WordFunctionCall) -> Bool {
        call.arguments.contains { argument in
            guard argument.matchedToken.type == .subexpression, WordFunctionMatcher.unwrapped(argument.matchedToken).type == .datestamp,
                  case .date(let stamp) = argument.functionArgument else { return false }
            return [.today, .now, .tomorrow, .yesterday].contains(stamp.type)
        }
    }

    /// A bracketed date is the instant it holds, at noon for a day (`days since (March 3)` = 15.1458333333 days, `days since March 3`
    /// = 15 days).
    static func holdsBracket(_ call: WordFunctionCall) -> Bool {
        call.arguments.contains { $0.matchedToken.type == .subexpression }
    }

    static func stamps(_ call: WordFunctionCall) -> (Datestamp, Datestamp)? {
        let stamps = call.values.compactMap { value -> Datestamp? in
            if case .date(let stamp) = value { return stamp }
            return nil
        }
        return stamps.count == 2 ? (stamps[0], stamps[1]) : nil
    }

    static func span(_ call: WordFunctionCall) -> Datespan? {
        for value in call.values { if case .datespan(let span) = value { return span } }
        return nil
    }

    static func duration(_ call: WordFunctionCall) -> EvaluationResult? {
        call.values.first { value in
            switch value {
            case .timespan: true
            case .unitExpression(let expression): expression.unit.identifier.unitType == .duration
            default: false
            }
        }
    }

    /// The calendar unit a `__duration` slot names: `days`, `weeks`, `work hours`; `time` reads as nil.
    static func unit(_ call: WordFunctionCall) -> UnitIdentifier? {
        for argument in call.arguments {
            switch argument.functionArgument {
            case .unit(let unit) where unit.identifier.unitType == .duration: return unit.identifier
            default: break
            }
            if case .unit(let unit)? = argument.matchedToken.value, unit.identifier.unitType == .duration { return unit.identifier }
        }
        return nil
    }

    static func isTimeWord(_ call: WordFunctionCall) -> Bool {
        call.token.children.contains { $0.is(.dateWord, .dateWordTime) }
    }

    static func zones(_ call: WordFunctionCall) -> [TimeZone] {
        call.arguments.compactMap { argument in
            if let zone = argument.matchedToken.timeZone { return zone }
            if case .place(let place) = argument.functionArgument { return place.timeZone }
            if let place = argument.matchedToken.place { return place.timeZone }
            if argument.matchedToken.type == .unit, [.timeInTimezone, .dateInTimezone].contains(call.identifier) { return call.customization.place(named: argument.matchedToken.stringValue)?.timeZone }
            return nil
        }
    }

    static func now(_ call: WordFunctionCall, _ type: Datestamp.DatestampType) -> EvaluationResult {
        let environment = environment(call)
        return .date(environment.stamp(environment.now, type, zone: zones(call).first ?? environment.calendar.timeZone))
    }

    /// The instant a lunar function reads: the date given, else now.
    static func instant(_ call: WordFunctionCall) -> Date {
        stamp(call)?.date ?? call.customization.clock()
    }

    // MARK: Amounts

    private static func isDayOrLonger(_ unit: UnitIdentifier) -> Bool {
        [.days, .nights, .weeks, .months, .years, .weekdays, .workhours].contains(unit)
    }

    /// The amount of `unit` from `begin` to `finish`, signed. Months and years count whole calendar units, then the
    /// remainder in average units; workdays count Monday-Friday non-holidays stepping a day at a time from begin, before
    /// finish, so a finish before begin counts none (`workdays between October 21 2026 and October 15 2026` = 0 workdays).
    static func amount(_ unit: UnitIdentifier, from begin: Date, to finish: Date, calendar: Calendar, environment: DateEnvironment) -> UnitExpression? {
        if finish < begin, ![.weekdays, .workhours].contains(unit) {
            return amount(unit, from: finish, to: begin, calendar: calendar, environment: environment).map { UnitExpression(value: -$0.value, unit: $0.unit) }
        }
        // A day or longer counts whole calendar days, then the rest in elapsed time; an hour or shorter counts elapsed time:
        // in Berlin `days until March 30 2026` = 12 days and `hours until March 30 2026` = 270.5 hours across the spring change.
        let wall = { (from: Date) in calendarSeconds(from: from, to: finish, calendar: calendar) }
        let seconds = isDayOrLonger(unit) ? wall(begin) : Decimal(finish.timeIntervalSince(begin))
        switch unit {
        case .years, .months:
            let component: Calendar.Component = unit == .years ? .year : .month
            var whole = calendar.dateComponents([component], from: begin, to: finish).value(for: component) ?? 0
            while let next = calendar.date(byAdding: component, value: whole + 1, to: begin), next <= finish { whole += 1 }
            let anchor = calendar.date(byAdding: component, value: whole, to: begin) ?? begin
            let remainder = wall(anchor) / Timespans.seconds(of: component)
            return UnitExpression.with(unit: unit, and: Decimal(whole) + remainder)
        case .weekdays, .workhours:
            let count = BusinessDays.count(from: begin, before: finish, environment: environment.calendarEnvironment, calendar: calendar)
            if unit == .workhours { return UnitExpression.with(unit: .hours, and: Decimal(count) * environment.customization.hoursPerWorkday) }
            return UnitExpression.with(unit: unit, and: Decimal(count))
        case .nights:
            return UnitExpression.with(unit: unit, and: seconds / 86400)
        default:
            guard unit.unitType == .duration else { return nil }
            return UnitExpression.with(unit: unit, and: seconds / unit.unit.converter.coefficient)
        }
    }

    /// Whole calendar days from `begin` as 86,400 s each, then the elapsed rest: a day an offset change shortens counts whole
    /// (São Paulo 2018 `days until tomorrow` = 1 day, its midnight in the gap), and Lord Howe `days until April 5 2026 2:15am`
    /// from 2:30 AM = 16 days and 24.25 hours = 17.0104166667 days.
    static func calendarSeconds(from begin: Date, to finish: Date, calendar: Calendar) -> Decimal {
        guard let days = calendar.dateComponents([.day], from: begin, to: finish).day, let anchor = calendar.date(byAdding: .day, value: days, to: begin) else {
            return Decimal(finish.timeIntervalSince(begin))
        }
        return Decimal(days) * 86400 + Decimal(finish.timeIntervalSince(anchor))
    }

    private static func floored(_ expression: UnitExpression) -> UnitExpression {
        let value = expression.value < 0 ? -(-expression.value).floored : expression.value.floored
        return UnitExpression(value: value, unit: expression.unit)
    }

    // MARK: Between, until, since

    static func between(_ call: WordFunctionCall, inclusive: Bool, whole: Bool) -> EvaluationResult {
        guard !holdsLoneRelative(call), let unit = unit(call), let (first, second) = stamps(call) else { return .none }
        let isBracketed = call.arguments.contains { $0.matchedToken.type == .subexpression }
        var (begin, finish) = isBracketed ? (Intervals.start(first), Intervals.start(second)) : Intervals.endpoints(first, second)
        if inclusive { finish = first.calendar.date(byAdding: .day, value: 1, to: finish) ?? finish }
        guard let expression = amount(unit, from: begin, to: finish, calendar: first.calendar, environment: environment(call)) else { return .none }
        let fromNow = first.type == .now || second.type == .now
        return .unitExpression(whole || fromNow && floored(expression).value != 0 ? floored(expression) : expression)
    }

    /// Past targets of these types roll forward a year: `days until last month` counts to next year's February. A dated clock
    /// time or a year still past after the roll gives none (`time until March 4 2024 at 9:30`).
    private static let rolledForward = datedClockTimes.union([.lastWeek, .lastMonth, .nakedYear])

    private static let datedClockTimes: Set<Datestamp.DatestampType> = [
        .dayMonthYearWithClockTimeDownToMinutes, .dayMonthYearWithClockTimeDownToSeconds, .dayMonthYearWithClockTimeDownToSubSeconds,
    ]

    /// Targets of these types ahead of now roll back: `days since Monday` (a week), `days since July 4` (a year).
    private static let rolledBack = datedClockTimes.union([
        .clockTime, .dayAndMonth, .nakedMonth, .nakedDayOfMonth, .weekDay, .weekdayWithClockTime, .specialDay, .now, .nextWeek, .nextMonth, .nakedYear,
    ])

    /// `<unit> until <date>`: whole days between day starts, or exact instants for smaller units and targets with a clock
    /// time. A passed target rolls forward when its type allows; a passed date-only target today that would roll, or a passed
    /// dated clock time, gives none.
    /// `3 days after March 3`, `3 days ago`: a computed date names one instant; intervals count it as stored.
    static func single(_ result: EvaluationResult) -> EvaluationResult {
        guard case .date(var stamp) = result else { return result }
        stamp.namesASingleOccurrence = true
        return .date(stamp)
    }

    static func until(_ call: WordFunctionCall) -> EvaluationResult {
        let environment = environment(call)
        if let span = span(call) {
            let calendar = environment.machineCalendar
            guard let unit = unit(call), span.startDate >= calendar.startOfDay(for: environment.now) else { return .none }
            let daily = isDayOrLonger(unit) && !holdsBracket(call)
            let begin = daily ? calendar.startOfDay(for: environment.now) : environment.now
            let finish = daily ? calendar.startOfDay(for: span.startDate) : span.startDate
            return amount(unit, from: begin, to: finish, calendar: calendar, environment: environment).map { .unitExpression($0) } ?? .none
        }
        let calendar = environment.machineCalendar
        guard let target = stamp(call), target.type != .yesterday else { return .none }
        let unit = unit(call)
        if holdsBracket(call) {
            // It never rolls: a past date that could is none (`days until (March 3)`; `days until (March 3 2026)` = -15.1458333333 days).
            let rolls = rolledForward.contains(target.type) || Intervals.rolled(target, after: environment.stamp(environment.now, .now)) != nil
            return holdsLoneRelative(call) || target.date < environment.now && rolls ? .none
                : elapsed(unit, from: environment.now, to: target.date, call, calendar: calendar, environment: environment)
        }
        let exact = target.hasClockTime
        let daily = !exact && (unit.map(isDayOrLonger) ?? false)
        let begin = daily ? calendar.startOfDay(for: environment.now) : environment.now
        var finish = daily ? calendar.startOfDay(for: target.date) : Intervals.start(target)
        // `days until time in Paris` = 0 days: the time in a zone is now itself and never rolls.
        if target.type != .nowInTimezone, exact || target.type == .now ? finish <= begin : finish < begin {
            let year = rolledForward.contains(target.type) ? target.with(date: calendar.date(byAdding: .year, value: 1, to: target.date)!, type: target.type) : nil
            let rolled = Intervals.rolled(target, after: environment.stamp(environment.now, .now)) ?? year
            // Today, this week, or today's date that would roll, gives none (`hours until today`, `hours until this week`,
            // `hours until March 18`); a date that cannot roll counts back to its start (UTC `hours until March 18 2026` = -15.5 hours).
            if !daily, !exact, rolled != nil || target.type == .today || target.type == .thisWeek, calendar.isDate(target.date, inSameDayAs: environment.now) { return .none }
            if let rolled {
                finish = daily ? calendar.startOfDay(for: rolled.date) : Intervals.start(rolled)
                if finish < begin { return .none }
            } else if exact, unit != nil {
                return .none
            }
        }
        return elapsed(unit, from: begin, to: finish, call, calendar: calendar, environment: environment)
    }

    /// `<unit> since <date>`: as `until` backwards; `last month` and `last year` count exactly from their ends.
    static func since(_ call: WordFunctionCall) -> EvaluationResult {
        let environment = environment(call)
        let unit = unit(call)
        guard unit != nil || isTimeWord(call) else { return .none }
        if let span = span(call) {
            guard let unit else { return .none }
            let calendar = environment.machineCalendar
            let daily = isDayOrLonger(unit) && !holdsBracket(call)
            let finish = daily ? calendar.startOfDay(for: environment.now) : environment.now
            let begin = daily ? calendar.startOfDay(for: span.startDate) : span.startDate
            return amount(unit, from: begin, to: finish, calendar: calendar, environment: environment).map { .unitExpression($0) } ?? .none
        }
        let calendar = environment.machineCalendar
        guard let target = stamp(call) else { return .none }
        let isBracketed = holdsBracket(call)
        if isBracketed, holdsLoneRelative(call) { return .none }
        let ended = [Datestamp.DatestampType.lastMonth, .lastYear].contains(target.type)
        let exact = target.hasClockTime || ended
        let daily = !exact && (unit.map(isDayOrLonger) ?? false)
        let finish = daily ? calendar.startOfDay(for: environment.now) : environment.now
        var begin = daily ? calendar.startOfDay(for: target.date) : Intervals.start(target)
        if ended, let period = calendar.dateInterval(of: target.type == .lastMonth ? .month : .year, for: target.date) {
            begin = target.type == .lastMonth ? period.end.addingTimeInterval(-1) : period.end
        } else if isBracketed {
            return elapsed(unit, from: target.date, to: environment.now, call, calendar: calendar, environment: environment)
        }
        if target.hasClockTime || target.type == .now ? begin >= finish : begin > finish, rolledBack.contains(target.type) {
            let step: (Calendar.Component, Int) = Intervals.isWeekday(target) ? (.day, -7) : target.type == .clockTime ? (.day, -1) : (.year, -1)
            begin = calendar.date(byAdding: step.0, value: step.1, to: begin)!
        }
        return elapsed(unit, from: begin, to: finish, call, calendar: calendar, environment: environment)
    }

    private static func elapsed(_ unit: UnitIdentifier?, from begin: Date, to finish: Date, _ call: WordFunctionCall, calendar: Calendar, environment: DateEnvironment) -> EvaluationResult {
        guard let unit else { return isTimeWord(call) ? clock(from: begin, to: finish, calendar: calendar) : .none }
        return amount(unit, from: begin, to: finish, calendar: calendar, environment: environment).map { .unitExpression($0) } ?? .none
    }

    /// `time until 5pm`: years down to seconds, zeros kept; a negative span carries no interval.
    private static func clock(from begin: Date, to finish: Date, calendar: Calendar) -> EvaluationResult {
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: begin, to: finish)
        return .timespan(Timespan(dateComponents: components, representedInterval: finish >= begin ? DateInterval(start: begin, end: finish) : nil))
    }

    // MARK: Periods

    /// `<unit> left in <year|month|datespan>`: whole units from now to the end of the period that contains now; a past year
    /// has 0 left (`days left in 2025`).
    static func left(_ call: WordFunctionCall) -> EvaluationResult {
        let environment = environment(call)
        guard let unit = unit(call), let period = period(call) else { return .none }
        if period.end <= environment.now, span(call) == nil, stamp(call)?.type == .nakedYear { return .unitExpression(UnitExpression.with(unit: unit, and: 0)) }
        guard period.start <= environment.now, environment.now < period.end else { return .none }
        // `months left in Q1` = 0.4387495979 months: months left in a quarter are not whole.
        let exact = unit == .months && span(call)?.type == .quarter
        return amount(unit, from: environment.now, to: period.end, calendar: environment.calendar, environment: environment).map { .unitExpression(exact ? $0 : floored($0)) } ?? .none
    }

    /// `end of this month` = March 31, `start of next year` = January 1, 2027.
    static func edge(_ call: WordFunctionCall, isEnd: Bool) -> EvaluationResult {
        guard let period = period(call, monthsOfYears: true) else { return .none }
        let environment = environment(call)
        return .date(environment.edge(of: DateInterval(start: period.start, end: max(period.start, period.end)), isEnd: isEnd))
    }

    /// `<unit> in <date|datespan>`: the period's length in that unit.
    static func length(_ call: WordFunctionCall, whole: Bool) -> EvaluationResult {
        let environment = environment(call)
        // A bracketed range of days holds its length and no dates (`days in (March 12-14)` is none).
        guard let unit = unit(call), !holdsBracket(call) || span(call) != nil || stamp(call) != nil, let period = period(call, lengths: true) else { return .none }
        // In calendar days for a date and, as `amount`, for a day or longer in a span: in Berlin `days in March 2026` = 31 days,
        // `hours in March 2026` = 744 hours, `hours in Q1` = 2,159 hours.
        let stamp = span(call) == nil ? stamp(call) : nil
        let seconds = stamp != nil || isDayOrLonger(unit)
            ? calendarSeconds(from: period.start, to: period.end, calendar: stamp?.calendar ?? environment.calendar) : Decimal(period.end.timeIntervalSince(period.start))
        let expression: UnitExpression
        // `months in Q1` = 3 months; other periods count months by their average length (`months in March` = 1.0185014066).
        if unit == .months, span(call)?.type == .quarter { return .unitExpression(UnitExpression.with(unit: unit, and: 3)) }
        switch unit {
        case .weekdays, .workhours:
            guard let counted = amount(unit, from: period.start, to: period.end, calendar: environment.calendar, environment: environment) else { return .none }
            expression = counted
        case .nights:
            expression = UnitExpression.with(unit: unit, and: seconds / 86400)
        default:
            expression = UnitExpression.with(unit: unit, and: seconds / unit.unit.converter.coefficient)
        }
        return .unitExpression(whole ? floored(expression) : expression)
    }

    /// A span's own dates, also when it ends before it starts (`days in x` = -334 days for `x = Q1 - 1 year 2 months`).
    private static func period(_ call: WordFunctionCall, lengths: Bool = false, monthsOfYears: Bool = false) -> (start: Date, end: Date)? {
        if let span = span(call) { return (span.startDate, span.endDate) }
        for value in call.values { if case .timespan(let timespan) = value, let interval = timespan.representedInterval { return (interval.start, interval.end) } }
        guard let stamp = stamp(call) else { return nil }
        let calendar = stamp.calendar
        // `days left in 2026` takes the year or month number on the machine and the period itself in the calendar.
        if stamp.type == .nakedYear || stamp.type == .nakedMonth, !lengths {
            let year = stamp.type == .nakedYear
            let number = stamp.machineCalendar.dateComponents([.year, .month], from: stamp.date)
            guard let start = calendar.date(from: DateComponents(year: number.year, month: year ? 1 : number.month, day: 1)) else { return nil }
            return calendar.dateInterval(of: year ? .year : .month, for: start).map { ($0.start, $0.end) }
        }
        let component: Calendar.Component
        switch stamp.type {
        case .nakedYear: component = .year
        case .nakedMonth: component = .month
        case .monthAndYear where lengths || monthsOfYears: component = .month
        case .thisWeek, .nextWeek, .lastWeek: component = .weekOfYear
        case .thisMonth, .nextMonth, .lastMonth: component = .month
        case .thisYear, .nextYear, .lastYear: component = .year
        case .today: component = .day
        case _ where lengths: component = .day
        default: return nil
        }
        return calendar.dateInterval(of: component, for: stamp.date).map { ($0.start, $0.end) }
    }

    static func inTimespan(_ call: WordFunctionCall) -> EvaluationResult {
        guard let unit = unit(call), let duration = duration(call), let seconds = Laptimes.durationSeconds(duration) else { return .none }
        return .unitExpression(UnitExpression.with(unit: unit, and: seconds / unit.unit.converter.coefficient))
    }

    /// `day %`, `week %`, `month %`, `year %`: the elapsed share of the current period.
    static func percentage(_ call: WordFunctionCall) -> EvaluationResult {
        let environment = environment(call)
        let component: Calendar.Component
        switch unit(call) {
        case .days?: component = .day
        case .weeks?: component = .weekOfYear
        case .months?: component = .month
        case .years?: component = .year
        default: return .none
        }
        guard let period = environment.calendar.dateInterval(of: component, for: environment.now) else { return .none }
        let remaining = Decimal(period.end.timeIntervalSince(environment.now))
        return .percentage(Percentage(value: 1 - remaining / Decimal(period.duration)))
    }

    // MARK: Shifts

    /// A date before the span is the only one (ja `3月14日の3週間後`; `2025-03-03 3 years from 2025-03-04` is none).
    static func shifted(_ call: WordFunctionCall, _ operation: TokenSubType) -> EvaluationResult {
        guard let stamp = stamp(call), let duration = duration(call),
              call.arguments.first(where: { $0.matchedToken.place == nil })?.functionArgument.resolved.datestampValue == nil || stamps(call) == nil else { return .none }
        var result = Operation.binary(operation, .date(stamp), duration, in: call.customization)
        if case .date(let moved) = result, let (_, clock) = stamps(call) {
            result = .date(moved.with(date: settingClock(clock, of: moved.date, in: environment(call).calendar), type: moved.type))
        }
        guard case .date(let moved) = result, let zone = zones(call).first else { return result }
        return .date(Datestamp(date: moved.date, type: moved.type, timezone: zone, calendarEnvironment: moved.calendarEnvironment))
    }

    /// `3 days ago`: now minus the duration, typed by its smallest unit (`agoType`; `0 hours ago` = 3:30 PM); `at <clock>` sets the time of day, down to seconds when the span has whole seconds (`30 seconds ago at 5pm`
    /// = `1500 ms ago at 5pm` = March 18, 2026 at 5:00:00 PM, `500 ms ago at 5pm` = 5:00 PM).
    static func fromNow(_ call: WordFunctionCall, _ operation: TokenSubType) -> EvaluationResult {
        let sign = operation == .subtractionOperator ? -1 : 1
        let environment = environment(call)
        guard let duration = duration(call), let components = Timespans.components(duration) ?? fractional(duration) else { return .none }
        let workdays = if case .unitExpression(let amount) = duration { amount.unit.identifier == .weekdays } else { false }
        let anchor = call.values.first?.datestampValue
        if let anchor, let dated = datedAgo(anchor, at: workdays ? DateComponents() : components, environment) { return dated }
        var shift = DateComponents()
        for component in Timespans.order { if let value = components.value(for: component), value != 0 { shift.setValue(sign * value, for: component) } }
        let zone = zones(call).first
        let calendar = environment.calendar(in: zone)
        guard var date = calendar.date(byAdding: shift, to: environment.now) else { return .none }
        var type = agoType(components)
        // `9 business days ago` counts back working days; none or fewer stay at now. Workdays in a compound move the date alone
        // (`9 workdays 30 seconds ago` = March 5 at 3:30:00 PM).
        if workdays, case .unitExpression(let amount) = duration, amount.value.isInteger {
            let count = max(0, amount.value.checkedInt ?? 0)
            date = BusinessDays.adding(sign * count, to: environment.now, environment: environment.calendarEnvironment, calendar: calendar)
            type = .unspecified
        } else if case .timespan = duration, let workdays = components.weekday, workdays > 0 {
            date = BusinessDays.adding(sign * workdays, to: environment.now, environment: environment.calendarEnvironment, calendar: calendar)
        }
        if anchor == nil, let clock = stamp(call) {
            date = settingClock(clock, of: date, in: calendar)
            type = components.second != nil ? .dayMonthYearWithClockTimeDownToSeconds : .clockTime
        }
        return .date(environment.stamp(date, type, zone: zone))
    }

    /// The type of `<span> ago` by the span's smallest unit, zero included, weeks and a part under a second not counted
    /// (`1 year 1 week ago` = day, month and year, `0.5 seconds ago` = `500 ms ago` = `1 week ago` = unspecified, `1 minute 500
    /// ms ago` = clock time).
    private static func agoType(_ components: DateComponents) -> Datestamp.DatestampType {
        switch [Calendar.Component.year, .month, .day, .hour, .minute, .second].last(where: { components.value(for: $0) != nil }) {
        case .second?: .dayMonthYearWithClockTimeDownToSeconds
        case .minute?, .hour?: .clockTime
        case .year?: .dayMonthYear
        case nil: .unspecified
        default: .dayAndMonth
        }
    }

    /// `<date> <span> ago`: now less what the date's type writes, read in the calendar (`today` its day of the month, `5pm`
    /// and `now` the hour and minute, `next week` the week of the year, a weekday its number in workdays), then that day's
    /// year, month and day, no era, at the span's hours, minutes and seconds (`today 30 seconds ago` = February 28, 2026 at
    /// 12:00:30 AM, `today 2 days 3 hours ago` = February 28 at 3:00 AM, `March 3 2026 2 hours ago` = December 15, AD 2 at
    /// 2:00 AM). The type is that of an `ago` over both sets of components.
    private static func datedAgo(_ anchor: Datestamp, at span: DateComponents, _ environment: DateEnvironment) -> EvaluationResult? {
        guard let written = writtenComponents(anchor.type) else { return nil }
        let calendar = environment.calendar
        // A special day before a span with years is that day in the year now less them, at its start; the rest of the span and a
        // written year do nothing (`christmas 2 years ago` = December 25, 2024, `easter 1 year 3 hours ago` = April 20, 2025).
        if let special = anchor.specialDayType, let years = span.year, let year = environment.today.year {
            guard let day = SpecialDays.stamp(special, year: year - years, environment: environment) else { return nil }
            return .date(day.with(date: calendar.startOfDay(for: day.date), type: .specialDay))
        }
        let parts = calendar.dateComponents(written, from: anchor.date)
        var negated = DateComponents()
        for component in written where component != .weekday { if let value = parts.value(for: component) { negated.setValue(-value, for: component) } }
        guard var moved = calendar.date(byAdding: negated, to: environment.now) else { return nil }
        if let weekday = parts.weekday {
            moved = BusinessDays.adding(-weekday, to: environment.now, environment: environment.calendarEnvironment, calendar: calendar)
        }
        var day = calendar.dateComponents([.year, .month, .day], from: moved)
        day.hour = span.hour ?? 0
        day.minute = span.minute ?? 0
        day.second = span.second ?? 0
        day.nanosecond = span.nanosecond
        guard let date = calendar.date(from: day) else { return nil }
        var typed = span
        for component in written where component != .weekday { typed.setValue(parts.value(for: component), for: component) }
        return .date(environment.stamp(date, agoType(typed), zone: nil))
    }

    private static func writtenComponents(_ type: Datestamp.DatestampType) -> Set<Calendar.Component>? {
        switch type {
        case .now, .clockTime: [.hour, .minute]
        case .today, .tomorrow, .yesterday: [.day]
        case .dayAndMonth: [.month, .day]
        case .monthAndYear: [.year, .month]
        case .dayMonthYear, .specialDay, .specialDayWithYear: [.year, .month, .day]
        case .dayMonthYearWithClockTimeDownToMinutes: [.year, .month, .day, .hour, .minute]
        case .dayMonthYearWithClockTimeDownToSeconds, .dayMonthYearWithClockTimeDownToSubSeconds: [.year, .month, .day, .hour, .minute, .second]
        case .nextWeek, .lastWeek, .thisWeek: [.weekOfYear]
        case .nextMonth, .lastMonth, .thisMonth: [.month]
        case .weekDay, .relativeWeekday: [.weekday]
        case .weekdayWithClockTime: [.weekday, .hour, .minute]
        default: nil
        }
    }

    /// `at <clock>` after a span from now takes the hour and minute of the clock's instant in `calendar`, at second 0
    /// (`30 seconds ago at 5:30:15pm` = 5:30:00 PM, `at 5:30pm EST` = 9:30 PM in UTC during daylight time). A time in a
    /// daylight-saving gap moves forward by the gap (New York `1 day ago at 2:30am` on March 9 2026 = March 8 at 3:30 AM). The
    /// day is read without its era (`2030 years ago at 5:30pm` = March 18, AD 5).
    private static func settingClock(_ clock: Datestamp, of date: Date, in calendar: Calendar) -> Date {
        var components = calendar.dateComponents([.year, .month, .day], from: date)
        let time = calendar.dateComponents([.hour, .minute], from: clock.date)
        components.hour = time.hour
        components.minute = time.minute
        return calendar.date(from: components) ?? date
    }

    /// A fractional amount in its non-zero parts (`0.5 seconds` = 500,000,000 ns, `0.5 minutes` = 30 s).
    private static func fractional(_ duration: EvaluationResult) -> DateComponents? {
        guard let seconds = Laptimes.durationSeconds(duration) else { return nil }
        let parts = Timespans.decomposed(seconds, from: .day)
        var components = DateComponents()
        for component in Timespans.order { if let value = parts.value(for: component), value != 0 { components.setValue(value, for: component) } }
        return components
    }

    /// `time in 3 hours [in <zone>]`: the clock time after the duration.
    static func timeAfter(_ call: WordFunctionCall) -> EvaluationResult {
        let environment = environment(call)
        guard let duration = duration(call) else { return .none }
        let zone = zones(call).first ?? environment.calendar.timeZone
        let now = environment.stamp(environment.now, .clockTime, zone: zone)
        guard case .date(let moved) = Operation.binary(.additionOperator, .date(now), duration, in: call.customization) else { return .none }
        return .date(moved.with(date: moved.date, type: .clockTime))
    }

    /// `Monday in 2 weeks`: that weekday in the Sunday-start week holding now plus the duration, at now's time of day.
    static func weekdayAfter(_ call: WordFunctionCall) -> EvaluationResult {
        let environment = environment(call)
        // `time in Tokyo in 3 hours`.
        if let clock = stamp(call), clock.type == .nowInTimezone, let duration = duration(call) { return Operation.binary(.additionOperator, .date(clock), duration, in: call.customization) }
        guard let weekday = stamp(call), [.weekDay, .now, .today, .tomorrow].contains(weekday.type), let duration = duration(call) else { return .none }
        let now = environment.stamp(environment.now, .now)
        guard case .date(let target) = Operation.binary(.additionOperator, .date(now), duration, in: call.customization) else { return .none }
        // Now and today are that much later themselves (`today in 2 weeks` = April 1); tomorrow is its weekday (`tomorrow in 5 days`
        // = March 26).
        if [.now, .today].contains(weekday.type) { return .date(environment.stamp(target.date, .dayMonthYear)) }
        var calendar = environment.calendar
        calendar.firstWeekday = 1
        guard let week = calendar.dateInterval(of: .weekOfYear, for: target.date) else { return .none }
        let offset = calendar.component(.weekday, from: weekday.date) - 1
        let time = target.date.timeIntervalSince(calendar.startOfDay(for: target.date))
        let date = calendar.date(byAdding: .day, value: offset, to: week.start)!.addingTimeInterval(time)
        return .date(environment.stamp(date, .dayMonthYear))
    }

    // MARK: Calendar numbers

    /// Day of month or year, ISO week of year or month (weeks start Monday, four days make a first week).
    static func ordinal(_ call: WordFunctionCall, _ component: Calendar.Component, in larger: Calendar.Component?) -> EvaluationResult {
        let environment = environment(call)
        let stamp = stamp(call)
        let date = stamp?.date ?? environment.now
        let zone = stamp?.timezone ?? environment.machineCalendar.timeZone
        guard let larger else {
            var iso = Calendar(identifier: .iso8601)
            iso.timeZone = zone
            return .decimal(Decimal(iso.component(component, from: date)))
        }
        let calendar = environment.calendar(in: zone)
        return calendar.ordinality(of: component, in: larger, for: date).map { .decimal(Decimal($0)) } ?? .none
    }

    // MARK: Time zones

    static func hours(between first: TimeZone, _ second: TimeZone, at date: Date) -> EvaluationResult {
        let seconds = second.secondsFromGMT(for: date) - first.secondsFromGMT(for: date)
        return .unitExpression(UnitExpression.with(unit: .hours, and: Decimal(seconds) / 3600))
    }
}

extension Intervals {
    /// The dates `A through B` counts between: A's and B's, unless `A to B` moves the end forward or the start back.
    private static func throughDates(_ first: Datestamp, _ second: Datestamp) -> (Date, Date) {
        let begin = start(first), finish = start(second)
        guard finish <= begin, let (from, to) = resolution(first, second, begin: begin, finish: finish) else { return (first.date, second.date) }
        return (from < begin ? from : first.date, to > finish ? to : second.date)
    }

    /// Date-only stamps start at the range default time; an end before the start is resolved like `A to B`, else kept.
    static func endpoints(_ first: Datestamp, _ second: Datestamp) -> (Date, Date) {
        let begin = start(first), finish = start(second)
        guard finish <= begin, let resolved = resolution(first, second, begin: begin, finish: finish) else { return (begin, finish) }
        return resolved
    }

    /// `A through B`: whole days from A's day to the day after B's. Ends that `A to B` moves apart move here too
    /// (`today through March 3` = 50 weeks 1 day, `3pm through 3pm` = 2 days, `3pm through March 3 3pm` = 50 weeks 1 day;
    /// `March 3 through March 2` = 0 days).
    static func inclusive(_ first: Datestamp, _ second: Datestamp) -> EvaluationResult {
        let calendar = first.machineCalendar
        let (from, to) = throughDates(first, second)
        let begin = calendar.startOfDay(for: from)
        let finish = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: to))!
        let days = calendar.dateComponents([.day], from: begin, to: finish).day ?? 0
        // A backwards range has no interval (es `2025-03-03 hasta 2000` = -9,192 días).
        return .timespan(Timespan(dateComponents: DateComponents(day: days), representedInterval: finish < begin ? nil : DateInterval(start: begin, end: finish)))
    }
}

/// Lunar day and moon phase.
enum Lunar {
    private static let period = 29.53058868
    private static let names = ["New Moon", "Waxing Crescent", "First Quarter", "Waxing Gibbous", "Full Moon", "Waning Gibbous", "Last Quarter", "Waning Crescent"]

    private static func age(_ date: Date) -> Double {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZones.gmt
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        var year = c.year!, month = c.month!
        let day = Double(c.day!) + (Double(c.hour!) + (Double(c.minute!) + Double(c.second!) / 60) / 60) / 24
        if month <= 2 {
            year -= 1
            month += 12
        }
        let a = (Double(year) / 100).rounded(.down)
        let b = 2 - a + (a / 4).rounded(.down)
        let jd = (365.25 * Double(year + 4716)).rounded(.down) + (30.6001 * Double(month + 1)).rounded(.down) + day + b - 1524
        let x = (jd - 2451551) / period
        return (x - x.rounded(.down)) * period
    }

    static func day(_ date: Date) -> Int {
        let day = Int((age(date) + 0.5).rounded(.down)) + 1
        return day == 31 ? 1 : day
    }

    /// The phase reads the age at the standard Julian day, half a day before the one the lunar day reads.
    static func phase(_ date: Date) -> String {
        let index = Int(((age(date) - 0.5) / period * 8 + 0.5).rounded(.down)) % 8
        return names[(index + 8) % 8]
    }
}

/// Sunrise and sunset by the NOAA solar calculator, evaluated at the place's local midnight.
enum Solar {
    private static func place(_ call: WordFunctionCall) -> (TimeZone, Double, Double)? {
        for argument in call.arguments {
            let value = argument.functionArgument
            let place: Place?
            if case .place(let found) = value { place = found } else { place = argument.matchedToken.place }
            guard let place, let coordinates = place.gpsCoordinates, let latitude = Double("\(coordinates.lat)"), let longitude = Double("\(coordinates.long)") else { continue }
            return (place.timeZone, latitude, longitude)
        }
        return nil
    }

    /// The two event instants on the place's local date of the input (now when none), or nil in polar day or night.
    private static func events(_ call: WordFunctionCall) -> (zone: TimeZone, rise: Date, set: Date, environment: DateEnvironment)? {
        guard let (zone, latitude, longitude) = place(call) else { return nil }
        let environment = DateFunctions.environment(call)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let instant = DateFunctions.stamp(call)?.date ?? environment.now
        let midnight = calendar.startOfDay(for: instant)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZones.gmt
        let local = calendar.dateComponents([.year, .month, .day], from: instant)
        guard let utcMidnight = utc.date(from: local) else { return nil }
        let offset = Double(zone.secondsFromGMT(for: midnight))
        let jd = utcMidnight.timeIntervalSince1970 / 86400 + 2440587.5 - offset / 86400
        let t = (jd - 2451545) / 36525
        let meanLongitude = (280.46646 + t * (36000.76983 + t * 0.0003032)).truncatingRemainder(dividingBy: 360)
        let meanAnomaly = 357.52911 + t * (35999.05029 - 0.0001537 * t)
        let eccentricity = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
        let m = meanAnomaly * .pi / 180
        let center = sin(m) * (1.914602 - t * (0.004817 + 0.000014 * t)) + sin(2 * m) * (0.019993 - 0.000101 * t) + sin(3 * m) * 0.000289
        let trueLongitude = meanLongitude + center
        let omega = (125.04 - 1934.136 * t) * .pi / 180
        let apparent = trueLongitude - 0.00569 - 0.00478 * sin(omega)
        let meanObliquity = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let obliquity = (meanObliquity + 0.00256 * cos(omega)) * .pi / 180
        let declination = asin(sin(obliquity) * sin(apparent * .pi / 180))
        let y = tan(obliquity / 2) * tan(obliquity / 2)
        let l0 = meanLongitude * .pi / 180
        let equation = 4 * (y * sin(2 * l0) - 2 * eccentricity * sin(m) + 4 * eccentricity * y * sin(m) * cos(2 * l0) - 0.5 * y * y * sin(4 * l0) - 1.25 * eccentricity * eccentricity * sin(2 * m)) * 180 / .pi
        let phi = latitude * .pi / 180
        let cosine = cos(90.833 * .pi / 180) / (cos(phi) * cos(declination)) - tan(phi) * tan(declination)
        guard abs(cosine) <= 1 else { return nil }
        let hourAngle = acos(cosine) * 180 / .pi
        let noon = 720 - 4 * longitude - equation
        let rise = utcMidnight.addingTimeInterval((noon - 4 * hourAngle) * 60)
        let set = utcMidnight.addingTimeInterval((noon + 4 * hourAngle) * 60)
        return (zone, rise, set, environment)
    }

    static func event(_ call: WordFunctionCall, rising: Bool) -> EvaluationResult {
        guard let events = events(call) else { return .none }
        let date = rising ? events.rise : events.set
        return .date(events.environment.stamp(Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)), .clockTime, zone: events.zone))
    }

    static func daylight(_ call: WordFunctionCall) -> EvaluationResult {
        guard let events = events(call) else { return .none }
        let milliseconds = Decimal((events.set.timeIntervalSince(events.rise) * 1000).rounded()) / 1000
        return .timespan(Timespan(dateComponents: Timespans.decomposed(milliseconds, from: .hour)))
    }
}

/// Frametimes from durations and frame counts.
enum Frames {
    private static func fps(_ call: WordFunctionCall) -> Decimal? {
        for value in call.values.reversed() {
            if case .unitExpression(let expression) = value, expression.unit.identifier == .framesPerSecond { return expression.value }
            if case .decimalRate(let rate) = value { return rate.value }
            if case .unitRate(let rate) = value { return rate.value }
        }
        return nil
    }

    static func form(_ call: WordFunctionCall) -> EvaluationResult {
        guard let fps = fps(call), let first = call.values.first else { return .none }
        switch first {
        case .frametime(let frametime):
            return .frametime(Frametime(fps: fps, hour: frametime.hour, minute: frametime.minute, second: frametime.second, frame: frametime.frame))
        case .laptime(let laptime):
            return .frametime(Laptimes.frametime(frames: Laptimes.seconds(laptime) * fps, fps: fps, now: call.customization.clock()))
        case .timespan(let timespan):
            let components = timespan.dateComponents
            let seconds = Timespans.seconds(DateComponents(day: components.day, hour: components.hour, minute: components.minute, second: components.second, nanosecond: components.nanosecond))
            return .frametime(Laptimes.frametime(frames: seconds * fps, fps: fps, now: call.customization.clock()))
        default:
            guard let seconds = Laptimes.durationSeconds(first) else { return .none }
            return .frametime(Laptimes.frametime(frames: seconds * fps, fps: fps, now: call.customization.clock()))
        }
    }

    /// A bare `frames` counts none (`frames at 30 fps` = 00:00:00:00).
    static func fromFrames(_ call: WordFunctionCall) -> EvaluationResult {
        guard let fps = fps(call), let count = call.values.first else { return .none }
        return .frametime(Laptimes.frametime(frames: count.unitExpressionValue?.value ?? 0, fps: fps, now: call.customization.clock()))
    }
}
