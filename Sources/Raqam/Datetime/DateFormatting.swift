import Foundation
import Synchronization

/// Result text of the date values.
struct DateFormatting {
    let customization: EngineCustomization
    /// The result formatter's number text (dp, scalars, locale separators); a plain en_US rendering without one.
    var number: @Sendable (Decimal) -> String = { DateFormatting.plainNumber($0) }

    var locale: Locale { customization.locale }
    var now: Date { customization.clock() }
    /// A weekday or seconds clock without its own zone shows in the machine zone.
    var machineZone: TimeZone { customization.machineCalendar.timeZone }

    func text(_ result: EvaluationResult) -> String? {
        switch result {
        case .date(let stamp): stampText(stamp)
        case .iso8601(let iso): Self.isoText(iso.datestamp.date, zone: iso.datestamp.timezone ?? iso.datestamp.calendarEnvironment.calendar.timeZone)
        case .datespan(let span): spanText(span)
        case .timespan(let timespan): timespanText(timespan)
        case .laptime(let laptime): Self.laptimeText(laptime)
        case .pace(let pace): Self.paceText(pace)
        case .frametime(let frametime): Self.frametimeText(frametime)
        case .timestamp(let timestamp): Self.timestampText(timestamp.decimalValue, separator: locale.decimalSeparator ?? ".")
        default: nil
        }
    }

    // MARK: Datestamps

    func stampText(_ stamp: Datestamp) -> String {
        rawStampText(stamp).replacingOccurrences(of: "\u{202F}", with: " ")
    }

    /// A date past Foundation's formatting range (after December 20, 5828963) has no text, as its description has none.
    private func rawStampText(_ stamp: Datestamp) -> String {
        guard !stamp.date.description.isEmpty else { return "" }
        let zone = stamp.timezone ?? customization.timeZone
        // A month, a year or a weekday without its own zone shows in the machine zone.
        let machine = stamp.timezone ?? machineZone
        if let template = stamp.dateFormatTemplate { return formatted(stamp.date, format: template, zone: zone) }
        let date = stamp.date
        switch stamp.type {
        case .dayMonthYear, .dayAndMonth, .specialDay, .specialDayWithYear, .relativeWeekday, .today, .tomorrow, .yesterday,
             .nextWeek, .lastWeek, .thisWeek, .nakedDayOfMonth, .quarter, .unspecified:
            return templated(date, isCurrentYear(stamp, zone) ? "MMMMd" : "yMMMMd", zone: zone, fixed: true)
        case .monthAndYear:
            return templated(date, "MMMM yyyy", zone: machine)
        // A month outside the current year shows its year (`Jan - 1 day` = December 2025).
        case .thisMonth, .nextMonth, .lastMonth:
            return templated(date, isCurrentYear(stamp, machine) ? "MMMM" : "MMMM yyyy", zone: machine)
        case .nakedMonth:
            return templated(date, isCurrentYear(stamp, zone) ? "MMMM" : "MMMM yyyy", zone: zone)
        case .thisYear, .nextYear, .lastYear:
            return templated(date, "yyyy", zone: machine)
        case .nakedYear:
            return templated(date, "yyyy", zone: zone)
        case .dayMonthYearAndWeekday:
            return templated(date, isCurrentYear(stamp, machine) ? "MMMMEEEEd" : "EEEE d MMMM yyyy", zone: machine)
        case .dayAndMonthAndWeekday:
            return templated(date, "MMMMEEEEd", zone: zone)
        case .weekDay:
            return templated(date, "EEEE", zone: machine)
        case .weekdayWithClockTime:
            return isInWeekWindow(date) ? templated(date, "EEEEhmma", zone: stamp.timezone ?? machineZone) : relative(date, zone: zone)
        case .clockTime, .now, .nowInTimezone, .dayMonthYearWithClockTimeDownToMinutes, .iso8601:
            return relative(date, zone: zone, ownDay: stamp.type == .clockTime && !stamp.isZoneConversion)
        case .dayMonthYearWithClockTimeDownToSeconds:
            return templated(date, "yyyyMMMMdhmmssa", zone: stamp.timezone ?? machineZone)
        case .dayMonthYearWithClockTimeDownToSubSeconds:
            return templated(date, "d MMMM yyyy HH:mm:ss.SSS", zone: stamp.timezone ?? machineZone)
        case .utcTime:
            return isToday(date, zone) ? formatted(date, format: "HH:mm", zone: zone) : relative(date, zone: zone)
        case .unixTimestamp:
            let style = Date.FormatStyle(date: .long, time: .complete, locale: locale, calendar: calendar(zone), timeZone: zone)
            return Date(timeIntervalSinceReferenceDate: date.timeIntervalSinceReferenceDate.rounded(.down)).formatted(style)
        }
    }

    /// Dates print in the locale's calendar (Gregorian for en_US) whatever the customization calendar; only a Unix timestamp's text takes
    /// that calendar.
    private struct FormatterKey: Hashable {
        let locale: Locale
        let zone: TimeZone
        let format: String?
        let dateStyle: DateFormatter.Style
        let timeStyle: DateFormatter.Style
    }

    /// User-typed formats (`today to dd/MM/yyyy`) and zones key the caches, so each keeps at most this many entries.
    static let cacheLimit = 1024

    private static let formatters = Mutex(GenerationalCache<FormatterKey, DateFormatter>(capacity: cacheLimit))

    static var cachedFormatterCount: Int { formatters.withLock { $0.count } }

    /// An autoupdating locale, calendar or zone equals itself after the user changes region or clock settings, so a cached
    /// formatter would keep the old pattern; those get a fresh formatter on each call.
    private func isCacheable(_ zone: TimeZone) -> Bool {
        locale != .autoupdatingCurrent && zone != .autoupdatingCurrent
    }

    /// A date with a clock time shows in the fixed offset its zone has at the date, and the offset loses its seconds: Bangkok's local mean
    /// time (+6:42:04) shows `January 1 1900 3pm` as 2:59 PM. So does a date (Buddhist Bangkok `midpoint between March 4 2024 and March 5
    /// 2024`, local midnight in 1481, is March 4); month, year, weekday and seconds forms print in the zone (`March 2024` stays March at
    /// its local midnight).
    private static func fixedOffset(_ zone: TimeZone, at date: Date) -> TimeZone {
        TimeZone(secondsFromGMT: zone.secondsFromGMT(for: date)) ?? zone
    }

    private func string(_ date: Date, zone: TimeZone, format: String? = nil, dateStyle: DateFormatter.Style = .none, timeStyle: DateFormatter.Style = .none,
                        fixed: Bool = false) -> String {
        let zone = fixed ? Self.fixedOffset(zone, at: date) : zone
        let key = FormatterKey(locale: locale, zone: zone, format: format, dateStyle: dateStyle, timeStyle: timeStyle)
        guard isCacheable(zone) else { return Self.formatter(key).string(from: date) }
        return Self.formatters.withLock { formatters in
            if let formatter = formatters[key] { return formatter.string(from: date) }
            return formatters.insert(Self.formatter(key), for: key).string(from: date)
        }
    }

    private static func formatter(_ key: FormatterKey) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = key.locale
        formatter.timeZone = key.zone
        if let format = key.format {
            formatter.dateFormat = format
        } else {
            formatter.dateStyle = key.dateStyle
            formatter.timeStyle = key.timeStyle
        }
        return formatter
    }

    private func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = customization.calendar
        calendar.timeZone = zone
        return calendar
    }

    private struct TemplateKey: Hashable {
        let template: String
        let locale: Locale
    }

    private static let templates = Mutex(GenerationalCache<TemplateKey, String?>(capacity: cacheLimit))

    private func dateFormat(fromTemplate template: String) -> String? {
        let make = { DateFormatter.dateFormat(fromTemplate: template, options: 0, locale: locale) }
        guard locale != .autoupdatingCurrent else { return make() }
        let key = TemplateKey(template: template, locale: locale)
        if let format = Self.templates.withLock({ $0[key] }) { return format }
        let format = make()
        _ = Self.templates.withLock { $0.insert(format, for: key) }
        return format
    }

    private func templated(_ date: Date, _ template: String, zone: TimeZone, fixed: Bool = false) -> String {
        string(date, zone: zone, format: dateFormat(fromTemplate: template) ?? template, fixed: fixed)
    }

    private func formatted(_ date: Date, format: String, zone: TimeZone) -> String {
        string(date, zone: zone, format: format)
    }

    /// Long date and short time with the locale's named days around today, named in the stamp's zone. The time alone shows when
    /// the stamp's wall date is today in the engine's zone, or when it is today in its own zone and, unless it is a clock made
    /// in that zone (`sunset in Tokyo` = 5:51 PM), in the machine zone too (`3pm LAX to SYD` = Today at 9:00 AM on a +03 machine).
    private func relative(_ date: Date, zone: TimeZone, ownDay: Bool = false) -> String {
        let calendar = calendar(zone)
        let local = self.calendar(customization.timeZone)
        let offset = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let wall = calendar.dateComponents([.year, .month, .day], from: date)
        let today = local.dateComponents([.year, .month, .day], from: now)
        let sameDay = offset == 0 && (ownDay || self.calendar(machineZone).isDate(date, inSameDayAs: now))
        if wall == today || sameDay {
            return string(date, zone: zone, timeStyle: .short, fixed: true)
        }
        let text = string(date, zone: zone, dateStyle: .long, timeStyle: .short, fixed: true)
        guard let label = dayName(offset) else { return text }
        guard let range = text.range(of: string(date, zone: zone, dateStyle: .long, fixed: true)) else { return text }
        return text.replacingCharacters(in: range, with: label)
    }

    private struct DayNameKey: Hashable {
        let locale: Locale
        let offset: Int
    }

    private static let dayNames = Mutex(GenerationalCache<DayNameKey, String?>(capacity: cacheLimit))

    /// The locale's name for the day `offset` days from today ("Tomorrow", "Übermorgen"), when it has one.
    private func dayName(_ offset: Int) -> String? {
        guard abs(offset) <= 2 else { return nil }
        guard locale != .autoupdatingCurrent else { return uncachedDayName(offset) }
        let key = DayNameKey(locale: locale, offset: offset)
        if let name = Self.dayNames.withLock({ $0[key] }) { return name }
        let name = uncachedDayName(offset)
        _ = Self.dayNames.withLock { $0.insert(name, for: key) }
        return name
    }

    private func uncachedDayName(_ offset: Int) -> String? {
        let components = DateComponents(day: offset)
        let names = [RelativeDateTimeFormatter.DateTimeStyle.named, .numeric].map { style in
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = locale
            formatter.dateTimeStyle = style
            formatter.formattingContext = .beginningOfSentence
            return formatter.localizedString(from: components)
        }
        return names[0] == names[1] ? nil : names[0]
    }

    private func isToday(_ date: Date, _ zone: TimeZone) -> Bool {
        calendar(zone).isDate(date, inSameDayAs: now)
    }

    /// A date is in the current year when it is still in the year it was written with (`March 4 2024 + 2 years` shows its year) and the
    /// machine calendar puts it in today's year.
    private func isCurrentYear(_ stamp: Datestamp, _ zone: TimeZone) -> Bool {
        if let written = stamp.representedComponents?.year, written != calendar(zone).component(.year, from: stamp.date) { return false }
        var machine = customization.machineCalendar
        machine.timeZone = zone
        return machine.isDate(stamp.date, equalTo: now, toGranularity: .year)
    }

    /// Same Sunday-start calendar week as today.
    func isInWeekWindow(_ date: Date) -> Bool {
        Self.isInWeekWindow(date, now: now, calendar: customization.machineCalendar)
    }

    /// The week of now on the machine, from the machine locale's first weekday.
    static func isInWeekWindow(_ date: Date, now: Date, calendar: Calendar) -> Bool {
        calendar.isDate(date, equalTo: now, toGranularity: .weekOfYear)
    }

    /// An ISO date in its stamp's zone, `Z` at offset zero (`2026-03-18T18:30:00+03:00` with a Kuwait calendar), by
    /// `ISO8601FormatStyle`: an offset keeps its seconds (Bangkok 1900 `+06:42:04`) and a year before 1 is signed (`-1734`).
    static func isoText(_ date: Date, zone: TimeZone) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: zone))
    }

    // MARK: Datespans

    private struct IntervalKey: Hashable {
        let locale: Locale
        let localeIdentifier: String
        let zone: TimeZone
        let template: String?
    }

    private static let intervalFormatters = Mutex(GenerationalCache<IntervalKey, DateIntervalFormatter>(capacity: cacheLimit))

    /// The span between two dates with a date template, or with the short time style when `template` is nil.
    private func interval(_ start: Date, _ end: Date, zone: TimeZone, template: String?) -> String {
        guard isCacheable(zone) else { return Self.intervalFormatter(locale, zone, template).string(from: start, to: end) }
        let key = IntervalKey(locale: locale, localeIdentifier: locale.identifier, zone: zone, template: template)
        return Self.intervalFormatters.withLock { formatters in
            if let formatter = formatters[key] { return formatter.string(from: start, to: end) }
            return formatters.insert(Self.intervalFormatter(locale, zone, template), for: key).string(from: start, to: end)
        }
    }

    private static func intervalFormatter(_ locale: Locale, _ zone: TimeZone, _ template: String?) -> DateIntervalFormatter {
        let interval = DateIntervalFormatter()
        interval.locale = locale
        interval.timeZone = zone
        interval.dateTemplate = template
        if template == nil {
            interval.dateStyle = .none
            interval.timeStyle = .short
        }
        return interval
    }

    func spanText(_ span: Datespan) -> String {
        let zone = customization.timeZone
        switch span.preferredFormattingType {
        case .rangeWithDays, .rangeWithTimespan:
            let calendar = calendar(zone)
            // Both ends print in the offset the start has: New York `Q1 + 1 day` = Jan 1 – Apr 1 (91 days), the end at
            // 11:00 PM Eastern Standard Time.
            // A span that ends before it starts prints as its empty interval at now, in the offset now has (`Q1 - 1 year 2 months` =
            // 3:30 PM (); New York in March, Q1 in winter: 11:30 AM ()).
            if span.isReversed {
                let shown = Datespans.interval(span, now: now)
                return interval(shown.start, shown.end, zone: Self.fixedOffset(zone, at: shown.start), template: nil) + " ()"
            }
            let fixed = Self.fixedOffset(zone, at: span.startDate)
            let days = calendar.dateComponents([.day], from: span.startDate, to: span.endDate).day ?? 0
            // The count is the resource language's word, plural by the locale (`(1 days)` in ja_JP, `(٢ days)` in ar_EG). Under a day, as
            // times (preserved `5pm - 10` = 5:00 – 10:00 PM (5 hours); `10pm - 3` = 10:00 PM – 3:00 AM (0 days)).
            let count = { (days: Int) in "\(number(Decimal(days))) \(word("day", Decimal(days)))" }
            if days == 0, span.startDate != span.endDate {
                let template = dateFormat(fromTemplate: "jmm") ?? "h:mm a"
                // Same day on the machine's calendar, in the calendar's zone: on a +03 machine `5pm - 10` = 5:00 PM – 10:00 PM (0 days) and
                // `10pm - 3` = 3/18/2026, 10:00 PM – 3/19/2026, 3:00 AM (5 hours).
                guard customization.machineCalendar.isDate(span.startDate, inSameDayAs: span.endDate) else {
                    return formatted(span.startDate, format: template, zone: fixed) + "\u{2009}–\u{2009}"
                        + formatted(span.endDate, format: template, zone: fixed) + " (\(count(0)))"
                }
                let length = text(Intervals.timespan(span.startDate, span.endDate, calendar: calendar)) ?? count(0)
                return interval(span.startDate, span.endDate, zone: fixed, template: template) + " (\(length))"
            }
            // The formatter's calendar decides whether the year shows (Hebrew `Q4 + 1 week` = May 17 – Sep 19 (125 days)).
            var printed = locale.calendar
            printed.timeZone = zone
            let sameYear = printed.component(.year, from: span.startDate) == printed.component(.year, from: span.endDate)
            // An empty span shows its clock time (`12-12` under `March 2026` is `12:00 AM ()`).
            if span.startDate == span.endDate {
                return interval(span.startDate, span.endDate, zone: fixed, template: nil) + " ()"
            }
            let template = dateFormat(fromTemplate: sameYear ? "MMMd" : "yMMMd") ?? "yMMMd"
            let length = span.preferredFormattingType == .rangeWithDays
                ? count(days) : text(Intervals.timespan(span.startDate, span.endDate, calendar: calendar)) ?? ""
            return interval(span.startDate, span.endDate, zone: fixed, template: template) + " (\(length))"
        default:
            let last = calendar(zone).date(byAdding: .day, value: -1, to: span.endDate) ?? span.endDate
            return interval(span.startDate, last, zone: zone, template: dateFormat(fromTemplate: "yMMMd") ?? "yMMMd")
        }
    }

    // MARK: Durations

    func timespanText(_ timespan: Timespan) -> String {
        let components = timespan.dateComponents
        var parts: [(Decimal, String)] = []
        let year = components.year ?? 0, month = components.month ?? 0
        if year != 0 { parts.append((Decimal(year), "year")) }
        if month != 0 { parts.append((Decimal(month), "month")) }
        var weeks = Decimal(components.weekOfYear ?? 0), days = Decimal(components.day ?? 0), hours = Decimal(components.hour ?? 0)
        var minutes = Decimal(components.minute ?? 0)
        let second = Decimal(components.second ?? 0), fraction = Decimal(components.nanosecond ?? 0) / 1_000_000_000
        var total = (((weeks * 7 + days) * 24 + hours) * 60 + minutes) * 60 + second + fraction
        let whole = [Decimal(year), Decimal(month), weeks, days, hours, minutes, second]
        // `90% off -3 s` (`nanosecond: -300000000` alone) has no text; `-0.3 s as timespan`, with its zero seconds, is `--0.3 s`.
        if fraction < 0, components.second == nil, whole.allSatisfy({ $0 == 0 }) { return "" }
        let negative = (whole + [Decimal(components.weekday ?? 0)]).allSatisfy { $0 <= 0 } && fraction <= 0 && (whole.contains { $0 < 0 } || fraction < 0)
        var seconds = negative ? second - fraction : second + fraction
        // A millisecond rounded up to a whole second shows as it is (`59.9995 s to timespan` = 60 s).
        if timespan.allowsOtherComponentsWhenFormatted, total > 0, fraction.magnitude < 1 {
            weeks = (total / 604_800).floored
            total -= weeks * 604_800
            days = (total / 86400).floored
            total -= days * 86400
            hours = (total / 3600).floored
            total -= hours * 3600
            minutes = (total / 60).floored
            seconds = total - minutes * 60
        // A part at Int.min has no magnitude, so it keeps its own text.
        } else if !negative, [weeks, days, hours, minutes, second].contains(where: { $0 < 0 }),
                  ![Calendar.Component.weekOfYear, .day, .hour, .minute, .second].contains(where: { components.value(for: $0) == Int.min }) {
            (weeks, days, hours, minutes, seconds) = Self.mixedSigns(components, fraction: fraction)
        }
        if weeks != 0 { parts.append((weeks, "week")) }
        if days != 0 { parts.append((days, "day")) }
        // `15 months 9 workdays`: workdays show after the days, `weekday: 0` being no part.
        if let workdays = components.weekday, workdays != 0 { parts.append((Decimal(workdays), "workday")) }
        if hours != 0 { parts.append((hours, "hr")) }
        if minutes != 0 { parts.append((minutes, "min")) }
        // The seconds show in full (`nanosecond: 250` is `2.5e-7 s`, `01:00:01:05 in timespan` = 1 hour 1.208333333 s).
        if seconds != 0 { parts.append((seconds, "s")) }
        let labels: [(Calendar.Component, String)] = [(.year, "year"), (.month, "month"), (.weekOfYear, "week"), (.day, "day"), (.weekday, "workday"), (.hour, "hr"), (.minute, "min"), (.second, "s"), (.nanosecond, "s")]
        // A zero timespan names its one unit (`hour: 0` is `0 hours`); with several zero units it has no text (`0 days in weeks and days`).
        // A span over a real interval reads the interval instead (`3pm in weeks and days` = 15 hours).
        guard !parts.isEmpty else {
            let present = labels.filter { components.value(for: $0.0) != nil }
            if present.count == 1 { return "0 " + word(present[0].1, 0) }
            guard present.count > 1, let interval = timespan.representedInterval, interval.duration > 0 else { return "" }
            return timespanText(Timespan(dateComponents: Timespans.spread(Decimal(interval.duration), from: .weekOfYear, now: now)))
        }
        let text = parts.map { value, key in
            let value = negative ? -value : value
            return number(value) + " " + word(key, value)
        }.joined(separator: " ")
        return negative ? "-" + text : text
    }

    /// The text of a span of mixed signs that does not respread (`hour: -2 minute: 3` = 2 hours 3 min, `day: -12 hour: 30` = 4 days 6
    /// hours, `day: 1 hour: -8 minute: -40 second: -3 weekOfYear: -24` = -24 weeks 9 hours 41 min 3 s): from seconds up, a part over its
    /// size carries into the next, one under zero keeps its signed remainder and takes one from the next part when that is set, zero too
    /// (`weekOfYear: -7 day: 0 hour: -12 nanosecond: 30000000` = -8 weeks 1 day 12 hours 0.03 s); days, hours, minutes and seconds then
    /// show without their sign, the seconds' fraction with its own.
    private static func mixedSigns(_ components: DateComponents, fraction: Decimal) -> (Decimal, Decimal, Decimal, Decimal, Decimal) {
        let parts: [Calendar.Component] = [.second, .minute, .hour, .day, .weekOfYear]
        var values = parts.map { Decimal(components.value(for: $0) ?? 0) }
        var isSet = parts.map { components.value(for: $0) != nil }
        isSet[0] = isSet[0] || components.nanosecond != nil
        for (index, size) in [Decimal(60), 60, 24, 7].enumerated() {
            let value = values[index]
            if value >= size {
                let carried = (value / size).floored
                values[index] = value - carried * size
                values[index + 1] += carried
                isSet[index + 1] = true
            } else if value < 0 {
                values[index] = -(-value - (-value / size).floored * size)
                if isSet[index + 1] { values[index + 1] -= 1 }
            }
        }
        return (values[4], values[3].magnitude, values[2].magnitude, values[1].magnitude, values[0].magnitude + fraction)
    }

    /// A timespan unit word: the resource language's plural form chosen by the engine locale's plural rules (`1 weeks` in ja_JP, `2 недели`),
    /// else the language's unit plural, else the key (`min`, `s`).
    private func word(_ key: String, _ value: Decimal) -> String {
        let plurals = UnitPlurals.current
        if let forms = plurals.spans[key] {
            return forms[UnitPlurals.category(value, locale)] ?? forms["other"] ?? key
        }
        let forms = plurals.units[key]
        return (value.magnitude == 1 ? forms?["one"] : forms?["other"]) ?? key
    }

    private static let plainNumbers = Mutex<NumberFormatter>({
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 3
        return formatter
    }())

    static func plainNumber(_ value: Decimal) -> String {
        plainNumbers.withLock { $0.string(from: value.rounded(3, .plain) as NSDecimalNumber) } ?? "\(value)"
    }

    static func laptimeText(_ laptime: Laptime) -> String {
        let seconds = laptime.seconds ?? 0
        let whole = seconds.floored
        let fraction = seconds - whole
        var text = String(format: "%02ld:%02ld:%02ld", laptime.hour ?? 0, laptime.minute, NSDecimalNumber(decimal: whole).intValue)
        if fraction != 0 { text += String("\(fraction)".dropFirst()) }
        return text
    }

    static func paceText(_ pace: Pace) -> String {
        let seconds = NSDecimalNumber(decimal: (pace.laptime.seconds ?? 0).rounded(0, .plain)).intValue
        let symbol = pace.distanceUnit.identifier == .miles ? "mi" : pace.distanceUnit.symbol
        guard let hour = pace.laptime.hour, hour > 0 else { return String(format: "%02ld:%02ld/", pace.laptime.minute, seconds) + symbol }
        return String(format: "%02ld:%02ld:%02ld/", hour, pace.laptime.minute, seconds) + symbol
    }

    static func frametimeText(_ frametime: Frametime) -> String {
        String(format: "%02ld:%02ld:%02ld:%02ld", frametime.hour, frametime.minute, frametime.second, frametime.frame)
    }

    /// 15 significant digits, half up, trailing zeros dropped. Fifteen significant digits (`0.000143298410979843`, `1826103307.123`) with
    /// the locale's decimal separator.
    static func timestampText(_ value: Decimal, separator: String = ".") -> String {
        var integerDigits = abs(value) < 1 ? 0 : String(NSDecimalNumber(decimal: abs(value).floored).stringValue).count
        var scaled = abs(value)
        while scaled != 0, scaled < 0.1 {
            scaled *= 10
            integerDigits -= 1
        }
        var input = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &input, max(0, 15 - integerDigits), .plain)
        return NSDecimalNumber(decimal: rounded).stringValue.replacingOccurrences(of: ".", with: separator)
    }
}

extension Decimal {
    var floored: Decimal {
        var input = self
        var result = Decimal()
        NSDecimalRound(&result, &input, 0, .down)
        return result
    }
}
