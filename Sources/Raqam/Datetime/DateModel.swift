import Foundation

/// A clock time as written: `5pm`, `17:30`, `5:30:15.5pm`, `noon`, `1730h`.
struct ClockTime: Hashable {
    var hour: Int
    var minute: Int
    var second: Int?
    var nanosecond: Int?
}

enum DateQualifier: Hashable {
    case next, this, previous

    init?(_ subType: TokenSubType) {
        switch subType {
        case .dateQualifierNext: self = .next
        case .dateQualifierThis: self = .this
        case .dateQualifierPrevious: self = .previous
        default: return nil
        }
    }
}

/// The date part of a datestamp before it is resolved against the calendar and the clock.
/// The period words a qualifier takes. Its own type: `Calendar.Component` has no size fixed at compile time; see `DateRun.zone`.
enum DatePeriod: Hashable {
    case week, month, year

    var component: Calendar.Component {
        switch self {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }
}

enum DateCore: Hashable {
    case calendar(year: Int?, month: Int, day: Int?, weekday: Int?)
    case weekday(Int)
    case qualifiedWeekday(Int, DateQualifier)
    case weekdayOfWeek(Int, DateQualifier)
    case relative(Datestamp.DatestampType)
    case daysFromToday(Int)
    case period(DatePeriod, DateQualifier)
    case edge(PeriodEdge)
    case special(SpecialDayType, year: Int?)
    case month(Int)
    case year(Int)
}

/// Calendar, clock and options every date in a line is resolved with.
final class DateEnvironment {
    let customization: EngineCustomization
    let now: Date

    init(customization: EngineCustomization, now: Date) {
        self.customization = customization
        self.now = now
    }

    private(set) lazy var calendarEnvironment: CalendarEnvironment = {
        let holidays = customization.holidays
        let lookup = HolidayLookup(holidays: Set(holidays.map { DateComponents(year: $0.year, month: $0.month, day: $0.day) }))
        return CalendarEnvironment(calendar: calendar, hoursPerWorkday: customization.hoursPerWorkday, holidays: holidays, holidayLookup: lookup, now: now,
                                   dateParsingOptions: options, machineCalendar: customization.machineCalendar)
    }()

    struct Day {
        let year: Int?
        let month: Int?
        let day: Int?
    }

    private(set) lazy var today: Day = {
        let parts = calendar.dateComponents([.year, .month, .day], from: now)
        return Day(year: parts.year, month: parts.month, day: parts.day)
    }()

    /// The untyped stamp of now, one value for every converter symbol of a line.
    private(set) lazy var clockValue = EvaluationResult.date(stamp(now, .unspecified))

    /// The bare months resolved so far: each is one date in today's year.
    var months: [Int: Datestamp?] = [:]

    var calendar: Calendar { customization.calendar }
    var machineCalendar: Calendar { customization.machineCalendar }
    var options: DateParsingOptions { customization.featureFlags.dateParsingOptions }

    func stamp(_ date: Date, _ type: Datestamp.DatestampType, zone: TimeZone? = nil) -> Datestamp {
        Datestamp(date: date, type: type, timezone: zone, calendarEnvironment: calendarEnvironment)
    }

    func calendar(in zone: TimeZone?) -> Calendar {
        var calendar = calendar
        if let zone { calendar.timeZone = zone }
        return calendar
    }

    var singleDateHour: Int { options.defaultTimeForSingleDate == .noon ? 12 : 0 }

    static let lastYear = 5000

    /// No date is made in a year above 5000: `days until 5001` = 5,001, `March 3, 5001`, `christmas 5001` and `Q1 5001` are numbers. Dates
    /// in today's year do not have the limit (`todayDate`).
    func date(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0, nanosecond: Int = 0, zone: TimeZone? = nil) -> Date? {
        guard year <= Self.lastYear else { return nil }
        return todayDate(year: year, month: month, day: day, hour: hour, minute: minute, second: second, nanosecond: nanosecond, zone: zone)
    }

    /// A date counted from today or in today's year, in any year: Hebrew `today`, `3pm`, `next month`, `christmas` and `Adar 29`
    /// fall in 5786.
    func todayDate(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0, nanosecond: Int = 0, zone: TimeZone? = nil) -> Date? {
        calendar(in: zone).date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second, nanosecond: nanosecond))
    }

    /// The month and day a glued yearless `first/second` or `first-second` reads as, in the locale's order: a day past its month's end
    /// rolls on in today's year (`2/30 + 2 days` = March 4). None without calendar calculations, which read no numeric date.
    func yearlessDate(_ first: Int, _ second: Int) -> (month: Int, day: Int)? {
        guard customization.featureFlags.calendarCalculations else { return nil }
        let orders = customization.locale.prefersMonthFirst ? [(first, second), (second, first)] : [(second, first)]
        for (month, day) in orders {
            if isValid(year: today.year!, month: month, day: day) { return (month, day) }
            if let rolled = rolledDay(month: month, day: day) { return rolled }
        }
        return nil
    }

    private func rolledDay(month: Int, day: Int) -> (month: Int, day: Int)? {
        guard calendar.maximumRange(of: .month)?.contains(month) == true, calendar.maximumRange(of: .day)?.contains(day) == true,
              let date = todayDate(year: today.year!, month: month, day: day, hour: 12) else { return nil }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard parts.year == today.year, let month = parts.month, let day = parts.day else { return nil }
        return (month, day)
    }

    // Out of line: the components and the calendar would size the stack frame of every caller at run time.
    @inline(never)
    func isValid(year: Int, month: Int, day: Int) -> Bool {
        let components = DateComponents(year: year, month: month, day: day)
        return components.isValidDate(in: calendar)
    }

    func dayStart(_ date: Date, zone: TimeZone? = nil) -> Date {
        calendar(in: zone).startOfDay(for: date)
    }

    func adding(_ component: Calendar.Component, _ value: Int, to date: Date, zone: TimeZone? = nil) -> Date {
        calendar(in: zone).date(byAdding: component, value: value, to: date) ?? date
    }
}
