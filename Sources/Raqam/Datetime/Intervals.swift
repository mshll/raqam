import Foundation

/// Intervals between datestamps.
enum Intervals {
    /// `A - B` reads as `A to B`, except from a clock time to anything but a weekday or a date without a year, and from now to a
    /// clock time: then both instants count as stored, earlier first (`5pm - tomorrow` = 19 hours, to tomorrow noon).
    static func difference(_ first: Datestamp, _ second: Datestamp) -> EvaluationResult {
        if let years = yearsSince(first, second) ?? yearsSince(second, first) { return years }
        let asStored = first.type == .clockTime ? second.type == .clockTime || !ambiguous.contains(second.type) : first.type == .now && second.type == .clockTime
        guard asStored || isTimed(first) || isTimed(second) else { return between(first, second) }
        guard first.date != second.date else { return .unitExpression(UnitExpression.with(unit: unit(of: second), and: 0)) }
        // `2:59:15 pm - 3:59:30 pm` = 1 hour: a clock before a later clock in another minute counts whole minutes.
        if first.type == .clockTime, second.type == .clockTime, first.date < second.date {
            let begin = minute(first.date), finish = minute(second.date)
            if begin != finish { return timespan(begin, finish, calendar: first.machineCalendar) }
        }
        return timespan(min(first.date, second.date), max(first.date, second.date), calendar: first.machineCalendar)
    }

    /// `today - EST time` = 3 hours 30 min, `3 days ago - 3pm` = 2 days 23 hours 30 min: with the time in a zone, a moved clock
    /// (`5pm + 10 hours - 4pm` = 11 hours) or a date computed by a date function (`3 days ago`, `3 days after March 3`), both ends count as stored, `today` at noon.
    private static func isTimed(_ stamp: Datestamp) -> Bool {
        stamp.type == .nowInTimezone || stamp.namesASingleOccurrence || stamp.isMovedClock
    }

    private static func minute(_ date: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60)
    }

    /// `today - 2025` = `today until 2025` = 1 year, `now - 2026` has no components: today or now after a year counts whole years only.
    private static func yearsSince(_ year: Datestamp, _ other: Datestamp) -> EvaluationResult? {
        guard year.type == .nakedYear, other.type == .today || other.type == .now else { return nil }
        let calendar = other.machineCalendar
        let begin = calendar.startOfDay(for: year.date), finish = other.type == .now ? other.date : calendar.startOfDay(for: other.date)
        guard begin <= finish else { return nil }
        let count = calendar.dateComponents([.year], from: begin, to: finish).year ?? 0
        return .timespan(Timespan(dateComponents: count == 0 ? DateComponents() : DateComponents(year: count), representedInterval: DateInterval(start: begin, end: finish)))
    }

    /// `<date> - N`: the interval to day N of the date's month, or of the next month when N is earlier; nil when that day does not exist.
    /// The days are counted in the date's calendar and added to its start of day on the machine.
    static func toDayOfMonth(_ stamp: Datestamp, day: Int) -> EvaluationResult? {
        let calendar = stamp.calendar, machine = stamp.machineCalendar
        let begin = start(stamp)
        let today = calendar.startOfDay(for: stamp.date)
        let current = calendar.dateComponents([.year, .month, .day], from: today)
        guard day >= 1, day <= 31, current.month != 2 || day != 29 else { return nil }
        if day == current.day {
            let yearless = stamp.type == .dayAndMonth || stamp.type == .dayAndMonthAndWeekday
            guard yearless, !machine.isDate(begin, inSameDayAs: stamp.calendarEnvironment.now) else { return .unitExpression(UnitExpression.with(unit: .months, and: 0)) }
            return timespan(begin, machine.date(byAdding: .year, value: 1, to: begin)!, calendar: machine)
        }
        let month = calendar.date(byAdding: .month, value: day < current.day! ? 1 : 0, to: calendar.date(from: DateComponents(year: current.year, month: current.month, day: 1))!)!
        var components = calendar.dateComponents([.year, .month], from: month)
        components.day = day
        guard components.month != 2 || day != 29, components.isValidDate(in: calendar), let target = calendar.date(from: components),
              let count = calendar.dateComponents([.day], from: today, to: target).day else { return nil }
        return timespan(begin, machine.date(byAdding: .day, value: count, to: begin)!, calendar: machine, weekday: false)
    }

    /// `today to 23`: the interval to day N of the date's month when N is later in it; on the day
    /// itself, a clock is a day ahead, a weekday a week, a bare month or a date without a year other than today a year
    /// (`March 3 to 3` = 1 year), and other dates 0 months. Never February 29.
    static func untilDayOfMonth(_ stamp: Datestamp, day: Int) -> EvaluationResult? {
        let machine = stamp.machineCalendar
        let calendar = stamp.calendar
        let begin = start(stamp)
        let today = calendar.startOfDay(for: stamp.date)
        var components = calendar.dateComponents([.year, .month, .day], from: today)
        guard let current = components.day, day >= current, components.month != 2 || day != 29 else { return nil }
        if day == current {
            let yearless = (stamp.type == .dayAndMonth || stamp.type == .dayAndMonthAndWeekday) && !machine.isDate(begin, inSameDayAs: stamp.calendarEnvironment.now)
            let step: Calendar.Component? = switch stamp.type {
            case .clockTime: .day
            case .weekDay, .weekdayWithClockTime, .relativeWeekday: .weekOfYear
            case .nakedMonth: .year
            case _ where yearless: .year
            default: nil
            }
            guard let step, let target = machine.date(byAdding: step, value: 1, to: begin) else { return .unitExpression(UnitExpression.with(unit: .months, and: 0)) }
            return timespan(begin, target, calendar: machine, weekday: false)
        }
        components.day = day
        guard components.isValidDate(in: calendar), let target = calendar.date(from: components),
              let count = calendar.dateComponents([.day], from: today, to: target).day else { return nil }
        return timespan(begin, machine.date(byAdding: .day, value: count, to: begin)!, calendar: machine, weekday: false)
    }

    /// `5pm - 10`: the interval to N o'clock read beside the clock. From noon on, N under 12 is the next N pm after the clock,
    /// else N am the next day; 12 and over count hours from the day's start. Nil when that time is not after the clock.
    /// The clock is read in the calendar's zone, not its own (`5pm EST - 3` = 6 hours in UTC).
    static func toHour(_ stamp: Datestamp, hour: Int) -> EvaluationResult? {
        let calendar = stamp.calendarEnvironment.calendar
        let day = calendar.startOfDay(for: stamp.date)
        let at = { (offset: Int) in day.addingTimeInterval(TimeInterval(offset * 3600)) }
        let afternoon = hour < 12 && calendar.component(.hour, from: stamp.date) >= 12
        let target = afternoon ? (at(hour + 12) > stamp.date ? at(hour + 12) : at(hour + 24)) : at(hour)
        guard target > stamp.date else { return nil }
        return timespan(stamp.date, target, calendar: calendar)
    }

    /// `A to B` (`intervalBetweenDates`): an end at or before the start is resolved by the ambiguous-stamp rules, or swapped.
    /// Equal ends give zero in the end's own unit (`Wednesday to today` = 0 days, `next week to next week` = 0 weeks).
    static func between(_ first: Datestamp, _ second: Datestamp) -> EvaluationResult {
        if let years = yearsSince(first, second) ?? yearsSince(second, first) { return years }
        if first.type == .nowInTimezone, second.type == .nowInTimezone {
            // `time in Paris to JFK time` = -5 hours: the times in two zones differ by their offsets.
            return .unitExpression(UnitExpression.with(unit: .hours, and: offsetHours(from: first, to: second)))
        }
        if isTimed(first) || isTimed(second) {
            guard first.date != second.date else { return .unitExpression(UnitExpression.with(unit: unit(of: second), and: 0)) }
            return timespan(min(first.date, second.date), max(first.date, second.date), calendar: first.machineCalendar)
        }
        var begin = start(first)
        var finish = start(second)
        if finish <= max(begin, first.date) {
            if let resolved = resolution(first, second, begin: begin, finish: finish) {
                (begin, finish) = resolved
            } else if finish < begin {
                return timespan(finish, begin, calendar: first.machineCalendar)
            }
        }
        guard begin != finish else { return .unitExpression(UnitExpression.with(unit: unit(of: second), and: 0)) }
        return timespan(begin, finish, calendar: first.machineCalendar)
    }

    static func offsetHours(from first: Datestamp, to second: Datestamp) -> Decimal {
        Decimal(second.calendar.timeZone.secondsFromGMT(for: second.date) - first.calendar.timeZone.secondsFromGMT(for: first.date)) / 3600
    }

    private static func unit(of stamp: Datestamp) -> UnitIdentifier {
        switch stamp.type {
        case .today, .tomorrow, .yesterday, .weekDay, .weekdayWithClockTime, .relativeWeekday: .days
        case .now: .seconds
        case .clockTime, .nowInTimezone: .hours
        case .nextWeek, .lastWeek, .thisWeek: .weeks
        case .nextMonth, .lastMonth, .thisMonth: .months
        default: .years
        }
    }

    private static let ambiguous: Set<Datestamp.DatestampType> = [.clockTime, .nakedDayOfMonth, .nakedMonth, .dayAndMonth, .weekDay, .weekdayWithClockTime, .relativeWeekday]
    private static let weekdays: Set<Datestamp.DatestampType> = [.weekDay, .weekdayWithClockTime, .relativeWeekday]

    static func resolution(_ first: Datestamp, _ second: Datestamp, begin: Date, finish: Date) -> (Date, Date)? {
        switch mode(first, second) {
        case 1:
            guard let moved = forward(second, after: first) else { return nil }
            let candidate = start(moved)
            // A move onto the start is taken when it is not before the first stamp's stored instant: under noon ranges on a UTC machine
            // `March 30 2026 to Monday` = 0 days; at start of day, or noon on a +03 machine, 1 week. A bare month start is no move (`April
            // to Wednesday` = 1 week; `April 1`, `April 2026 to Wednesday` = 0 days) unless ranges default to noon.
            let nakedMonth = first.type == .nakedMonth && !isNoon(first)
            return candidate > begin || !first.hasClockTime && !nakedMonth && candidate >= first.date ? (begin, candidate) : nil
        case 0:
            guard finish < begin, !first.namesASingleOccurrence, first.type != .relativeWeekday, first.date > second.date else { return nil }
            let period: Calendar.Component = first.type == .weekDay || first.type == .weekdayWithClockTime ? .weekOfYear : .year
            let moved = first.with(date: first.machineCalendar.date(byAdding: period, value: -1, to: first.date)!, type: first.type)
            let candidate = start(moved)
            return candidate <= finish ? (candidate, finish) : nil
        default:
            return nil
        }
    }

    private static func mode(_ first: Datestamp, _ second: Datestamp) -> Int {
        guard ambiguous.contains(first.type) || ambiguous.contains(second.type) else { return 2 }
        if first.type == .dayAndMonth {
            if second.type == .dayMonthYear { return 2 }
            if second.type == .dayAndMonth, first.machineCalendar.isDate(first.date, equalTo: second.date, toGranularity: .month) {
                return isEqual(first, second) ? 1 : 2
            }
        }
        return ambiguous.contains(second.type) ? 1 : 0
    }

    private static func isEqual(_ first: Datestamp, _ second: Datestamp) -> Bool {
        first.date == second.date && first.type == second.type && first.timezone == second.timezone
    }

    /// A target without a year or day that lies before `anchor` moves to its next occurrence (`days until March 17`).
    static func isWeekday(_ stamp: Datestamp) -> Bool {
        weekdays.contains(stamp.type)
    }

    static func rolled(_ target: Datestamp, after anchor: Datestamp) -> Datestamp? {
        guard ambiguous.contains(target.type) || target.type == .now else { return nil }
        return forward(target, after: anchor)
    }

    private static func forward(_ stamp: Datestamp, after first: Datestamp) -> Datestamp? {
        let calendar = stamp.machineCalendar
        if weekdays.contains(stamp.type) {
            return stamp.with(date: calendar.date(byAdding: .day, value: 7, to: stamp.date)!, type: stamp.type)
        }
        switch stamp.type {
        case .clockTime:
            let time = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: stamp.date)
            var day = calendar.dateComponents([.year, .month, .day], from: first.date)
            day.hour = time.hour
            day.minute = time.minute
            day.second = time.second
            day.nanosecond = time.nanosecond
            guard var date = calendar.date(from: day) else { return nil }
            if date <= first.date { date = calendar.date(byAdding: .day, value: 1, to: date)! }
            return stamp.with(date: date, type: stamp.type)
        case .today, .tomorrow, .yesterday:
            return stamp
        default:
            return stamp.with(date: calendar.date(byAdding: .year, value: 1, to: stamp.date)!, type: stamp.type)
        }
    }

    // MARK: Endpoints

    /// Date-only stamps start at the range default time (start of day unless `defaultTimeForDateRange` is noon).
    static func start(_ stamp: Datestamp) -> Date {
        guard !stamp.hasClockTime else { return stamp.date }
        let day = stamp.machineCalendar.startOfDay(for: stamp.date)
        return isNoon(stamp) ? day.addingTimeInterval(43200) : day
    }

    private static func isNoon(_ stamp: Datestamp) -> Bool {
        stamp.calendarEnvironment.dateParsingOptions.defaultTimeForDateRange == .noon
    }

    // MARK: Components

    private static let units: [Calendar.Component] = [.year, .month, .weekOfYear, .day, .hour, .minute, .second]

    /// Greedy calendar decomposition with leading and trailing zero units dropped; `weekday: 0` joins spans with both a part
    /// of a day or more and a part under a day.
    static func timespan(_ begin: Date, _ finish: Date, calendar: Calendar, weekday: Bool = true) -> EvaluationResult {
        let computed = calendar.dateComponents(Set(units), from: begin, to: finish)
        let values = units.map { computed.value(for: $0) ?? 0 }
        var components = DateComponents()
        if let low = values.firstIndex(where: { $0 != 0 }), let high = values.lastIndex(where: { $0 != 0 }) {
            for index in low...high { components.setValue(values[index], for: units[index]) }
        }
        if weekday, values[..<4].contains(where: { $0 != 0 }), values[4...].contains(where: { $0 != 0 }) {
            components.weekday = 0
        }
        return .timespan(Timespan(dateComponents: components, representedInterval: finish >= begin ? DateInterval(start: begin, end: finish) : nil))
    }
}
