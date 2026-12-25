import Foundation

public struct Holiday: Hashable, Codable, Sendable {
    public let day: Int
    public let month: Int
    public let year: Int
    public var description: String?

    public init(day: Int, month: Int, year: Int) {
        self.day = day
        self.month = month
        self.year = year
    }
}

struct HolidayLookup: Hashable, Sendable {
    let holidays: Set<DateComponents>
}

/// Shared by every stamp of a parse, so a stamp holds one reference.
final class CalendarEnvironment: Hashable, Sendable {
    let calendar: Calendar
    let hoursPerWorkday: Decimal
    let holidays: [Holiday]
    let holidayLookup: HolidayLookup
    let now: Date
    let dateParsingOptions: DateParsingOptions
    let machineCalendar: Calendar

    init(calendar: Calendar, hoursPerWorkday: Decimal, holidays: [Holiday], holidayLookup: HolidayLookup, now: Date, dateParsingOptions: DateParsingOptions, machineCalendar: Calendar) {
        self.calendar = calendar
        self.hoursPerWorkday = hoursPerWorkday
        self.holidays = holidays
        self.holidayLookup = holidayLookup
        self.now = now
        self.dateParsingOptions = dateParsingOptions
        self.machineCalendar = machineCalendar
    }

    static func == (lhs: CalendarEnvironment, rhs: CalendarEnvironment) -> Bool {
        lhs === rhs || lhs.calendar == rhs.calendar && lhs.hoursPerWorkday == rhs.hoursPerWorkday && lhs.holidays == rhs.holidays
            && lhs.holidayLookup == rhs.holidayLookup && lhs.now == rhs.now && lhs.dateParsingOptions == rhs.dateParsingOptions
            && lhs.machineCalendar == rhs.machineCalendar
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(calendar)
        hasher.combine(hoursPerWorkday)
        hasher.combine(holidays)
        hasher.combine(holidayLookup)
        hasher.combine(now)
        hasher.combine(dateParsingOptions)
        hasher.combine(machineCalendar)
    }
}

enum SpecialDayType: String, Hashable, Sendable {
    case christmasEve
    case christmasDay
    case goodFriday
    case holySaturday
    case easterSunday
    case easterMonday
    case orthodoxGoodFriday
    case orthodoxEaster
    case orthodoxChristmas
    case boxingDay
    case newYearsEve
    case newYearsDay
    case blackFriday
    case thanksgiving
    case valentinesDay
    case halloween
    case chineseNewYear
    case chineseNewYearsEve
    case ramadanStart
    case ramadanEnd
    case hanukkahStart
    case hanukkahEnd
}

public struct Datestamp: Hashable, Sendable {
    public enum DatestampType: Hashable, Sendable {
        case clockTime
        case utcTime
        case nakedDayOfMonth
        case nakedMonth
        case nakedYear
        case dayAndMonth
        case monthAndYear
        case dayMonthYear
        case dayMonthYearWithClockTimeDownToMinutes
        case dayMonthYearWithClockTimeDownToSeconds
        case dayMonthYearWithClockTimeDownToSubSeconds
        case dayMonthYearAndWeekday
        case dayAndMonthAndWeekday
        case weekDay
        case weekdayWithClockTime
        case relativeWeekday
        case now
        case today
        case tomorrow
        case yesterday
        case nextWeek
        case nextMonth
        case nextYear
        case lastWeek
        case lastYear
        case lastMonth
        case thisWeek
        case thisYear
        case thisMonth
        case quarter
        case unixTimestamp
        case iso8601
        case specialDay
        case specialDayWithYear
        case nowInTimezone
        case unspecified
    }

    // Foundation's values are kept as a Double or behind a box: they have no size fixed at compile time, so a field of one
    // makes every function that holds a stamp size its stack frame at run time.
    private let seconds: TimeInterval
    public var type: DatestampType
    private let timezoneBox: Boxed<TimeZone>?
    let calendarEnvironment: CalendarEnvironment
    var isAmbiguous: Bool = false
    var namesASingleOccurrence: Bool = false
    var isZoneConversion: Bool = false
    /// A clock an amount moved (`5pm + 10 hours`): a difference takes the instant it holds.
    var isMovedClock: Bool = false
    /// The seconds `4:30` stands for, which is a length of time as much as a time of day. The date holds a later clock where the clock
    /// skips the time (`2:30` in New York on 8 March 2026 is 3:30 AM).
    var writtenTime: TimeInterval?
    var isHoursAndMinutes: Bool { writtenTime != nil }
    var specialDayType: SpecialDayType?
    var dateFormatTemplate: String?
    private var representedComponentsBox: Boxed<DateComponents>?
    /// The zone the debug text names when it is not the formatting zone: a date-seeking answer names the machine zone but formats in the
    /// calendar zone.
    var debugZone: TimeZone? {
        get { debugZoneBox?.value }
        set { debugZoneBox = newValue.map(Boxed.init) }
    }
    private var debugZoneBox: Boxed<TimeZone>?

    init(date: Date, type: DatestampType, timezone: TimeZone?, calendarEnvironment: CalendarEnvironment) {
        seconds = date.timeIntervalSinceReferenceDate
        self.type = type
        timezoneBox = timezone.map(Boxed.init)
        self.calendarEnvironment = calendarEnvironment
    }

    public var date: Date { Date(timeIntervalSinceReferenceDate: seconds) }
    public var timezone: TimeZone? { timezoneBox?.value }
    var hasTimezone: Bool { timezoneBox != nil }

    var representedComponents: DateComponents? {
        get { representedComponentsBox?.value }
        set { representedComponentsBox = newValue.map(Boxed.init) }
    }
}

extension Datestamp: CustomDebugStringConvertible, CustomReflectable {
    public var debugDescription: String {
        "Datestamp(\(type), date: \(date), tz: \((debugZone ?? timezone ?? calendarEnvironment.calendar.timeZone).identifier))"
    }

    public var customMirror: Mirror {
        Mirror(self, children: ["type": type, "date": date, "timezone": timezone as Any])
    }
}

public struct Datespan: Hashable, Sendable {
    enum DatespanType: Hashable, Sendable {
        case season
        case quarter
        case dateInterval
        case fiscalYear
        case yearSpan
        case openYearSpan
    }

    enum DatespanSubtype: Hashable, Sendable {
        case summer
        case autumn
        case winter
        case spring
        case firstQuarter
        case secondQuarter
        case thirdQuarter
        case fourthQuarter
        case notSpecified
    }

    public let startDate: Date
    public let endDate: Date
    let type: DatespanType
    let subtype: DatespanSubtype
    var preferredFormattingType: DateIntervalFormattingStyle
}

enum DateIntervalFormattingStyle: Hashable, Sendable {
    case timespan
    case nights
    case days
    case range
    case calendarPeriodRange
    case rangeWithTimespan
    case rangeWithNights
    case rangeWithDays
    case startTime
    case endTime
}

public struct iso8601: Hashable, Sendable {
    public let datestamp: Datestamp
}

public struct Timestamp: Hashable, Sendable {
    public let decimalValue: Decimal
}

public struct Timespan: Hashable, Sendable {
    public let dateComponents: DateComponents
    var representedInterval: DateInterval?
    var allowsOtherComponentsWhenFormatted: Bool = true
    var prefersDefaultFormatting: Bool = false
}

public struct Laptime: Hashable, Sendable {
    public let hour: Int?
    public let minute: Int
    public let seconds: Decimal?
    /// A laptime below zero prints as 00:00:00 but keeps its value (`-5:30:00 + 6:00:00` = 00:30:00).
    var negativeSeconds: Decimal?
}

extension Laptime: CustomDebugStringConvertible, CustomReflectable {
    public var debugDescription: String {
        "Raqam.Laptime(hour: \(String(describing: hour)), minute: \(minute), seconds: \(String(describing: seconds)))"
    }

    public var customMirror: Mirror {
        Mirror(self, children: ["hour": hour as Any, "minute": minute, "seconds": seconds as Any])
    }
}

public struct Frametime: Hashable, Sendable {
    let fps: Decimal
    let hour: Int
    let minute: Int
    let second: Int
    let frame: Int
}

public enum Periodicity: Hashable, Sendable {
    case hourly
    case daily
    case weekly
    case monthly
    case quarterly
    case yearly
}

public struct Cadence: Hashable, Sendable {
    public enum EndCondition: Hashable, Sendable {
        case until(Datestamp)
        case after(occurrenceCount: Int)
    }

    enum Kind: Hashable, Sendable {
        case interval(count: Int, period: Periodicity)
        case timesPerPeriod(count: Int, period: Periodicity)
        case nthWeekdayOfMonth(ordinal: Int, weekday: Int)
        case dayOfMonth(Int)
    }

    public let sourceText: String
    public let endCondition: EndCondition?
    public let startAnchor: Datestamp?
    let kind: Kind
}
