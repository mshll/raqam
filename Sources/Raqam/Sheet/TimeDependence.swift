import Foundation

extension Datestamp.DatestampType {
    public static let relativeTimeTypes: Set<Datestamp.DatestampType> = [
        .now, .today, .tomorrow, .yesterday, .nextWeek, .nextMonth, .nextYear, .lastWeek, .lastMonth, .lastYear, .thisWeek, .thisMonth, .thisYear,
    ]
}

/// Whether a line's result moves with the clock: a clock-reading word function, or a datestamp of the line that keeps a relative type. A
/// date demoted to a word keeps its metadata but does not count (`x = now` with declarations off is plain words).
enum TimeDependence {
    static func contains(_ tokens: [Token]) -> Bool {
        tokens.flatMap(\.flattened).contains { token in
            if let function = token.functionIdentifier, functions.contains(function) { return true }
            if token.type == .datestamp, case .date(let datestamp)? = token.value { return datestampTypes.contains(datestamp.type) }
            return false
        }
    }

    private static let functions: Set<FunctionIdentifier> = [
        .calendarUnitExpressionAgo, .calendarUnitPercentage, .generateTimestamp, .timeAfterCalendarUnit, .weekdayAfterTimespan,
        .calendarUnitInDatespan, .wholeCalendarUnitInDatespan, .calendarUnitLeftInDate, .calendarUnitLeftInDatespan,
        .calendarUnitSinceDate, .calendarUnitSinceDatespan, .calendarUnitToDate, .calendarUnitToDatespan,
        .dateInTimezone, .timeInTimezone, .dayOfMonth, .dayOfYear, .weekOfMonth, .weekOfYear,
        .lunarDay, .moonPhase, .sunrise, .sunset, .sunlightHours,
    ]

    private static let datestampTypes = Datestamp.DatestampType.relativeTimeTypes.union([
        .weekDay, .relativeWeekday, .weekdayWithClockTime, .dayAndMonth, .specialDay, .nakedMonth, .nowInTimezone, .utcTime,
    ])
}
