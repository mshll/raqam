import Foundation

extension DateEnvironment {
    func resolve(_ core: DateCore?, _ clock: ClockTime?, zone: TimeZone?) -> Datestamp? {
        guard let core else {
            guard let clock else { return nil }
            return clockTime(clock, zone: zone)
        }
        guard let clock else { return resolve(core) }
        if let (year, month) = Self.monthOnly(core) {
            // `5pm May` = May 18 at 5:00 PM: a clock with a month alone keeps today's day and stays a clock time.
            guard let date = date(year: year ?? today.year!, month: month, day: today.day!, hour: clock.hour, minute: clock.minute, second: clock.second ?? 0,
                                  nanosecond: clock.nanosecond ?? 0, zone: zone) else { return nil }
            return stamp(date, .clockTime, zone: zone)
        }
        switch core {
        case .weekday(let weekday): return weekdayClock(core, weekday, clock, zone: zone, previous: false)
        case .qualifiedWeekday(let weekday, let qualifier): return weekdayClock(core, weekday, clock, zone: zone, previous: qualifier == .previous)
        default: break
        }
        guard let day = day(of: core) else { return nil }
        let type: Datestamp.DatestampType = (clock.nanosecond ?? 0) != 0 ? .dayMonthYearWithClockTimeDownToSubSeconds
            : clock.second == nil ? .dayMonthYearWithClockTimeDownToMinutes : .dayMonthYearWithClockTimeDownToSeconds
        guard let date = todayDate(year: day.year!, month: day.month!, day: day.day!, hour: clock.hour, minute: clock.minute, second: clock.second ?? 0, nanosecond: clock.nanosecond ?? 0, zone: zone) else { return nil }
        return stamp(date, type, zone: zone)
    }

    /// A weekday at a clock is that weekday and clock in the clock's zone, whole weeks from the calendar's weekday: the first at or
    /// after the machine's tomorrow, or for `last` the latest before its today. A zone that moves the clock across midnight
    /// can so move the date a week (`next thursday at 0:30am Berlin` on a UTC Wednesday = March 26). An hour past 23 matches no
    /// weekday and the components alone make a clock time in year 1 (`next monday at 25:47:21` = January 4, 1 at 1:47 AM).
    private func weekdayClock(_ core: DateCore, _ weekday: Int, _ clock: ClockTime, zone: TimeZone?, previous: Bool) -> Datestamp? {
        guard clock.hour < 24 else {
            let components = DateComponents(hour: clock.hour, minute: clock.minute, second: clock.second ?? 0, nanosecond: clock.nanosecond ?? 0, weekday: weekday)
            return calendar(in: zone).date(from: components).map { stamp($0, .clockTime, zone: zone) }
        }
        guard let day = day(of: core), let first = calendar.date(from: day) else { return nil }
        let candidate = { [self] (weeks: Int) -> Date? in
            guard let shifted = calendar.date(byAdding: .day, value: 7 * weeks, to: first) else { return nil }
            let parts = calendar.dateComponents([.year, .month, .day], from: shifted)
            return todayDate(year: parts.year!, month: parts.month!, day: parts.day!, hour: clock.hour, minute: clock.minute, second: clock.second ?? 0,
                             nanosecond: clock.nanosecond ?? 0, zone: zone)
        }
        let today = machineCalendar.startOfDay(for: now)
        guard let tomorrow = machineCalendar.date(byAdding: .day, value: 1, to: today) else { return nil }
        let fits = { (date: Date) in previous ? date < today : date >= tomorrow }
        var weeks = 0
        for _ in 0..<2 {
            guard let date = candidate(weeks), !fits(date) else { break }
            weeks += previous ? -1 : 1
        }
        for _ in 0..<2 {
            guard let date = candidate(previous ? weeks + 1 : weeks - 1), fits(date) else { break }
            weeks += previous ? 1 : -1
        }
        return candidate(weeks).map { stamp($0, .weekdayWithClockTime, zone: zone) }
    }

    private static func monthOnly(_ core: DateCore) -> (Int?, Int)? {
        switch core {
        case .month(let month): (nil, month)
        case .calendar(let year, let month, nil, nil): (year, month)
        default: nil
        }
    }

    private func clockTime(_ clock: ClockTime, zone: TimeZone?) -> Datestamp? {
        let today = today
        guard var date = todayDate(year: today.year!, month: today.month!, day: today.day!, hour: clock.hour, minute: clock.minute, second: clock.second ?? 0, nanosecond: clock.nanosecond ?? 0, zone: zone) else { return nil }
        if options.preferFutureForAmbiguousDates, date < now {
            date = adding(.day, 1, to: date, zone: zone)
        }
        return stamp(date, .clockTime, zone: zone)
    }

    /// The calendar day a core names, for combining with a clock time.
    private func day(of core: DateCore) -> DateComponents? {
        switch core {
        case .relative(.now):
            return DateComponents(year: today.year, month: today.month, day: today.day)
        case .period(let component, let qualifier):
            let date = adding(component.component, qualifier.offset, to: now)
            return calendar.dateComponents([.year, .month, .day], from: date)
        default:
            guard let stamp = resolve(core) else { return nil }
            var components = calendar.dateComponents([.year, .month, .day], from: stamp.date)
            if case .calendar(nil, _, _, _) = core { components.year = components.year ?? today.year }
            return components
        }
    }

    func resolve(_ core: DateCore) -> Datestamp? {
        if case .month(let month) = core, let known = months[month] { return known }
        return resolveOnce(core)
    }

    // Out of line: its `Date` and `DateComponents` values size the frame at run time.
    @inline(never)
    private func resolveOnce(_ core: DateCore) -> Datestamp? {
        switch core {
        case .calendar(let year, let month, let day, let weekday):
            guard let day else {
                guard let year, let date = date(year: year, month: month, day: 1) else { return nil }
                return stamp(date, .monthAndYear)
            }
            guard let resolvedYear = year ?? today.year, isValid(year: resolvedYear, month: month, day: day) else { return nil }
            if weekday != nil, year == nil {
                return calendar.date(from: DateComponents(month: month, day: day, hour: singleDateHour)).map { stamp($0, .dayAndMonthAndWeekday) }
            }
            let made = year == nil ? todayDate(year: resolvedYear, month: month, day: day, hour: singleDateHour) : date(year: resolvedYear, month: month, day: day, hour: singleDateHour)
            guard var date = made else { return nil }
            if year == nil, options.preferFutureForAmbiguousDates, date <= now {
                date = adding(.year, 1, to: date)
            }
            let type: Datestamp.DatestampType = year == nil ? .dayAndMonth : weekday == nil ? .dayMonthYear : .dayMonthYearAndWeekday
            var result = stamp(date, type)
            if let year { result.representedComponents = DateComponents(year: year, month: month, day: day) }
            return result
        case .weekday(let weekday):
            return stamp(nextWeekday(weekday, after: true), .weekDay)
        case .qualifiedWeekday(let weekday, let qualifier):
            return stamp(nextWeekday(weekday, after: qualifier != .previous), .relativeWeekday)
        case .weekdayOfWeek(let weekday, let qualifier):
            let reference = adding(.day, 7 * qualifier.offset, to: noonToday)
            // The place of a weekday in the calendar's week: `下周日` ends it where the week starts on Monday.
            let place = { [first = StaticResources.vocabularyLanguage == "zh-Hans" ? 2 : calendar.firstWeekday] (weekday: Int) in (weekday - first + 7) % 7 }
            return stamp(adding(.day, place(weekday) - place(calendar.component(.weekday, from: reference)), to: reference), .relativeWeekday)
        case .daysFromToday(let days):
            return stamp(dayAtSingleHour(days), .relativeWeekday)
        case .relative(let type):
            switch type {
            case .now: return stamp(now, .now)
            case .today: return stamp(dayAtSingleHour(0), .today)
            case .tomorrow: return stamp(dayAtSingleHour(1), .tomorrow)
            case .yesterday: return stamp(dayAtSingleHour(-1), .yesterday)
            default: return nil
            }
        case .period(let component, let qualifier):
            return period(component, qualifier)
        case .edge(let edge):
            return resolve(edge)
        case .special(let type, let year):
            return SpecialDays.stamp(type, year: year, environment: self)
        case .month(let month):
            let made = todayDate(year: today.year!, month: month, day: 1, hour: singleDateHour).map { stamp($0, .nakedMonth) }
            months[month] = .some(made)
            return made
        case .year(let year):
            return date(year: year, month: 1, day: 1).map { stamp($0, .nakedYear) }
        }
    }

    private var noonToday: Date {
        todayDate(year: today.year!, month: today.month!, day: today.day!, hour: 12)!
    }

    private func dayAtSingleHour(_ offset: Int) -> Date {
        let today = today
        return adding(.day, offset, to: todayDate(year: today.year!, month: today.month!, day: today.day!, hour: singleDateHour)!)
    }

    private func nextWeekday(_ weekday: Int, after: Bool) -> Date {
        let current = calendar.component(.weekday, from: now)
        var difference = weekday - current
        if after {
            if difference <= 0 { difference += 7 }
        } else if difference >= 0 {
            difference -= 7
        }
        return adding(.day, difference, to: noonToday)
    }

    private func period(_ component: DatePeriod, _ qualifier: DateQualifier) -> Datestamp? {
        let today = today
        switch component {
        case .week:
            let start = todayDate(year: today.year!, month: today.month!, day: today.day!)!
            let type: Datestamp.DatestampType = switch qualifier {
            case .next: .nextWeek
            case .this: .thisWeek
            case .previous: .lastWeek
            }
            return stamp(adding(.day, 7 * qualifier.offset, to: start), type)
        case .month:
            let start = todayDate(year: today.year!, month: today.month!, day: 1)!
            let type: Datestamp.DatestampType = switch qualifier {
            case .next: .nextMonth
            case .this: .thisMonth
            case .previous: .lastMonth
            }
            return stamp(adding(.month, qualifier.offset, to: start), type)
        case .year:
            let start = todayDate(year: today.year!, month: 1, day: 1)!
            let type: Datestamp.DatestampType = switch qualifier {
            case .next: .nextYear
            case .this: .thisYear
            case .previous: .lastYear
            }
            return stamp(adding(.year, qualifier.offset, to: start), type)
        }
    }
}

extension DateQualifier {
    var offset: Int {
        switch self {
        case .next: 1
        case .this: 0
        case .previous: -1
        }
    }
}
