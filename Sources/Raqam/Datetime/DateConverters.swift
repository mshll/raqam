import Foundation

extension ConverterTarget {
    static var datetime: [ConverterTarget] {
        [ConverterTarget(identifier: .toTimezone) { $0.type == .timezone && $0.timeZone != nil || $0.type == .variable && $0.place != nil }]
    }
}

/// Converters on date values.
extension ConverterHandler {
    static var datetime: [ConverterHandler] {
        [
            ConverterHandler(identifier: .toTimezone) { value, token, customization in DateConversion.toTimezone(value, token) },
            ConverterHandler(identifier: .toDate) { value, token, customization in DateConversion.toDate(value, token, in: customization) },
            ConverterHandler(identifier: .toTimestamp) { value, _, customization in DateConversion.toTimestamp(value) },
            ConverterHandler(identifier: .toISO8601) { value, token, customization in DateConversion.toISO(value, token, in: customization) },
            ConverterHandler(identifier: .toDateFormatWithTemplate) { value, token, customization in DateConversion.toTemplate(value, token) },
            ConverterHandler(identifier: .toTimespan) { value, _, customization in DateConversion.toTimespan(value, now: customization.clock()) },
            ConverterHandler(identifier: .toLaptime) { value, _, customization in DateConversion.toLaptime(value, now: customization.clock()) },
            ConverterHandler(identifier: .toHMS) { value, _, customization in DateConversion.toHMS(value) },
            ConverterHandler(identifier: .toUnit) { value, token, customization in DateConversion.toUnit(value, token) },
            compound(.yearsAndMonths, .year, .month),
            compound(.monthsAndWeeks, .month, .weekOfYear),
            compound(.monthsAndDays, .month, .day),
            compound(.weeksAndDays, .weekOfYear, .day),
            compound(.daysAndHours, .day, .hour),
            compound(.hoursAndMinutes, .hour, .minute),
            compound(.minutesAndSeconds, .minute, .second),
        ]
    }

    private static func compound(_ identifier: ConverterIdentifier, _ first: Calendar.Component, _ second: Calendar.Component) -> ConverterHandler {
        ConverterHandler(identifier: identifier) { value, token, customization in DateConversion.compound(value, token, [first, second]) }
    }
}

enum DateConversion {
    /// The engine environment the dates stage left on the converter symbol: a `now` stamp carrying the calendar. A converter
    /// with no symbol (zh `作为日期`, `到年和月`) carries it itself (`environmentStamp`).
    static func environment(_ token: Token) -> Datestamp? {
        for child in token.children {
            if child.type == .converterSymbol, case .date(let stamp)? = child.value { return stamp }
        }
        if case .date(let stamp)? = token.value { return stamp }
        return nil
    }

    static func environmentStamp(_ customization: EngineCustomization) -> EvaluationResult {
        let environment = DateEnvironment(customization: customization, now: customization.clock())
        return .date(environment.stamp(environment.now, .unspecified))
    }

    /// After `in`, a local date or time keeps its wall time in the new zone (`March 4 2024 at 9:30 in PST` is 9:30 PST); after
    /// `to` or `as`, and for now and stamps written with a zone, the instant stays and a target written `UTC` gives a UTC time.
    /// Other values and unix timestamps pass through unchanged (`5 to PST` = 5).
    static func toTimezone(_ value: EvaluationResult, _ token: Token) -> EvaluationResult? {
        guard let target = token.children.last(where: { $0.type == .timezone || $0.type == .variable }), let zone = target.timeZone ?? target.place?.timeZone else { return nil }
        guard case .date(let stamp) = value, stamp.type != .unixTimestamp else { return value }
        let rewritesWallTime = token.children.contains { $0.subType == .converterSymbolIn } && stamp.timezone == nil
            && ![.now, .nowInTimezone, .utcTime, .iso8601].contains(stamp.type)
        let type: Datestamp.DatestampType = !rewritesWallTime && target.stringValue.uppercased() == "UTC" ? .utcTime : stamp.type
        var date = stamp.date
        if rewritesWallTime {
            var calendar = stamp.calendar
            let wall = calendar.dateComponents([.era, .year, .month, .day, .hour, .minute, .second, .nanosecond], from: stamp.date)
            calendar.timeZone = zone
            date = calendar.date(from: wall) ?? date
        }
        var converted = Datestamp(date: date, type: type, timezone: zone, calendarEnvironment: stamp.calendarEnvironment)
        converted.representedComponents = stamp.representedComponents
        converted.isZoneConversion = true
        return .date(converted)
    }

    /// A date stays itself; a duration is that long after now (`3 days to date` = March 21), a span its end; a number is a unix time.
    static func toDate(_ value: EvaluationResult, _ token: Token, in customization: EngineCustomization) -> EvaluationResult? {
        toDate(value, now: environment(token), in: customization)
    }

    static func toDate(_ value: EvaluationResult, now: Datestamp?, in customization: EngineCustomization) -> EvaluationResult? {
        switch value {
        case .date: return value
        case .iso8601(let iso): return .date(iso.datestamp)
        case .laptime, .percentage, .boolean: return value
        default: break
        }
        if let now, let moved = afterNow(value, now, in: customization) { return moved }
        guard let number = value.decimalValue, ![.unitExpression, .currency].contains(OperandKind(value)), let environment = now else { return nil }
        let milliseconds = abs(number) > 32_503_680_000
        let date = milliseconds ? Date(timeIntervalSince1970: NSDecimalNumber(decimal: number / 1000).doubleValue)
            : Date(timeIntervalSinceReferenceDate: NSDecimalNumber(decimal: number - 978_307_200).doubleValue)
        return .date(Datestamp(date: date, type: .unixTimestamp, timezone: nil, calendarEnvironment: environment.calendarEnvironment))
    }

    /// A number is its own timestamp, a duration its seconds and another unit or money 0; spans, laptimes and percentages
    /// stay as they are (`60 to timestamp` = 60, `1 hour to timestamp` = 3600, `5 km to timestamp` = 0).
    static func toTimestamp(_ value: EvaluationResult) -> EvaluationResult? {
        switch value {
        case .date(let stamp): return .timestamp(Timestamp(decimalValue: Decimal(stamp.date.timeIntervalSince1970)))
        case .iso8601(let iso): return .timestamp(Timestamp(decimalValue: Decimal(iso.datestamp.date.timeIntervalSince1970)))
        case .decimal(let number): return .timestamp(Timestamp(decimalValue: number))
        case .unitExpression(let expression):
            return .timestamp(Timestamp(decimalValue: expression.unit.identifier.unitType == .duration ? Laptimes.durationSeconds(value) ?? 0 : 0))
        case .timespan, .datespan, .laptime, .percentage: return value
        default: return value.decimalValue.map { .timestamp(Timestamp(decimalValue: $0)) } ?? value
        }
    }

    /// A number is a unix time; other values that are not dates stay as they are (`5 days to iso` = 5 days).
    static func toISO(_ value: EvaluationResult, _ token: Token, in customization: EngineCustomization) -> EvaluationResult? {
        switch value {
        case .date(let stamp):
            return .iso8601(iso8601(datestamp: stamp))
        case .iso8601:
            return value
        case .timestamp(let timestamp): return toISO(.decimal(timestamp.decimalValue), token, in: customization)
        case .decimal, .fraction, .scientificNotation, .hex, .binary, .octal:
            // No number before 1970 is one (`-5 to iso8601` is none).
            guard (value.decimalValue ?? 0) >= 0 else { return EvaluationResult.none }
            guard case .date(let stamp)? = toDate(value, token, in: customization) else { return nil }
            return .iso8601(iso8601(datestamp: stamp.with(date: stamp.date, type: .iso8601)))
        default:
            return value
        }
    }

    static func toTemplate(_ value: EvaluationResult, _ token: Token) -> EvaluationResult? {
        guard case .date(var stamp) = value, case .rawString(let template)? = token.value else { return nil }
        stamp.dateFormatTemplate = template
        return .date(stamp)
    }

    /// A duration as a laptime; a number, percentage or date stays itself (`5 to laptime` = 5, `now to laptime` = now).
    static func toLaptime(_ value: EvaluationResult, now: Date) -> EvaluationResult? {
        if let laptime = Laptimes.converted(value, now: now) { return .laptime(laptime) }
        switch value {
        case .decimal, .hex, .binary, .octal, .percentage, .date: return value
        default: return nil
        }
    }

    /// The period of a frequency, in seconds (`440 Hz to timespan` = 0.002 s).
    private static func period(_ amount: UnitExpression) -> UnitExpression? {
        amount.unit.unitType == .frequency ? UnitConversion.reciprocal(amount, to: UnitIdentifier.seconds.unit) : nil
    }

    /// An amount of no time is an empty timespan (`5 kg to timespan`).
    static func toTimespan(_ value: EvaluationResult, now: Date) -> EvaluationResult? {
        switch value {
        case .unitExpression(let amount) where amount.unit.unitType != .duration:
            return toTimespan(.unitExpression(period(amount) ?? UnitExpression.with(unit: .seconds, and: 0)), now: now)
        case .decimal: return value
        case .timespan(var timespan):
            timespan.prefersDefaultFormatting = true
            // A span between dates counts from its weeks (`March 3 to April 9 to timespan` = 5 weeks 2 days).
            if let interval = timespan.representedInterval {
                let components = Timespans.split(Decimal(interval.duration), [.weekOfYear, .day, .hour, .minute, .second], now: now)
                return .timespan(Timespan(dateComponents: components, representedInterval: interval, prefersDefaultFormatting: true))
            }
            return .timespan(timespan)
        case .laptime(let laptime): return timespan(laptime)
        case .date(let stamp) where stamp.hasClockTime:
            var calendar = stamp.calendar
            if let zone = stamp.timezone { calendar.timeZone = zone }
            let time = calendar.dateComponents([.hour, .minute, .second], from: stamp.date)
            return .timespan(Timespan(dateComponents: DateComponents(hour: time.hour, minute: time.minute, second: time.second), prefersDefaultFormatting: true))
        case .datespan(let span) where !span.isReversed:
            let components = Datespans.calendar.dateComponents([.month], from: span.startDate, to: span.endDate)
            return .timespan(Timespan(dateComponents: DateComponents(month: components.month), representedInterval: DateInterval(start: span.startDate, end: span.endDate)))
        default:
            guard let seconds = Laptimes.durationSeconds(value) ?? value.datespanValue.map({ Decimal(Datespans.interval($0, now: now).duration) }) else { return nil }
            let components = Timespans.split(seconds, [.weekOfYear, .day, .hour, .minute, .second], now: now)
            return .timespan(Timespan(dateComponents: components, prefersDefaultFormatting: true))
        }
    }

    /// A frametime converts to a time unit, frames, a timespan or a laptime (`00:00:01:05 in seconds` = 1.2083333333 s, `in frames` =
    /// 29 frames), clashes with any other unit and passes every other format (`00:00:01:05 as hex`, `in kg/hour`). A timespan or
    /// laptime keeps nine places of its seconds, three when minutes or seconds past 59 carry (`01:70:01:05 in laptime` = 02:10:01.208).
    static func frametime(_ frametime: Frametime, _ token: Token, now: Date) -> EvaluationResult {
        let frames = Laptimes.frames(frametime), seconds = frames / frametime.fps
        switch token.converterIdentifier {
        case .toTimespan, .toLaptime:
            let nanoseconds = (Decimal(frametime.frame) / frametime.fps * 1_000_000_000).rounded(0, .plain)
            let isCarried = frametime.minute > 59 || frametime.second > 59 || nanoseconds >= 1_000_000_000
            let laptime = isCarried ? Laptimes.laptime(seconds, now: now)
                : Laptime(hour: frametime.hour, minute: frametime.minute, seconds: Decimal(frametime.second) + nanoseconds / 1_000_000_000)
            return token.converterIdentifier == .toLaptime ? .laptime(laptime) : timespan(laptime)
        case .toBaseX, .roundedToNearestX, .roundedUpToNearestX, .roundedDownToNearestX: return .none
        case .toUnit:
            guard let unit = token.children.firstMap({ $0.type == .unit ? $0.value?.unitValue : nil }) else { return .frametime(frametime) }
            if unit.identifier == .frames { return .unitExpression(UnitExpression(value: frames, unit: unit)) }
            guard unit.identifier.unitType == .duration else { return .error(.UnitMismatch) }
            return .unitExpression(UnitExpression(value: seconds / unit.converter.coefficient, unit: unit))
        default: return .frametime(frametime)
        }
    }

    private static func timespan(_ laptime: Laptime) -> EvaluationResult {
        let seconds = laptime.seconds ?? 0, fraction = seconds - seconds.floored
        let components = DateComponents(hour: laptime.hour ?? 0, minute: laptime.minute, second: seconds.floored.checkedInt,
                                        nanosecond: fraction == 0 ? nil : (fraction * 1_000_000_000).floored.checkedInt)
        return .timespan(Timespan(dateComponents: components, prefersDefaultFormatting: true))
    }

    static func toHMS(_ value: EvaluationResult) -> EvaluationResult? {
        if case .date = value { return value }
        // A span between dates is its interval's length (`March 3 to March 9 2027 in hms` = 8,904h 0m 0s).
        var interval: Decimal?
        if case .timespan(let span) = value { interval = span.representedInterval.map { Decimal($0.duration) } }
        guard let seconds = interval ?? Laptimes.durationSeconds(value) else { return nil }
        return Sexagesimal.signed(seconds / 3600, .hours) { hours in
            let minutes = (hours - hours.floored) * 60
            return (hours.floored, minutes.floored, (minutes - minutes.floored) * 60)
        }
    }

    static func toUnit(_ value: EvaluationResult, _ token: Token) -> EvaluationResult? {
        guard let unit = token.children.firstMap({ $0.type == .unit ? $0.value?.unitValue : nil }), unit.identifier.unitType == .duration else { return nil }
        let seconds: Decimal
        switch value {
        case .datespan(let span): seconds = Decimal(Datespans.interval(span, now: environment(token)?.calendarEnvironment.now ?? span.startDate).duration)
        case .timespan(let span) where span.representedInterval != nil:
            // `today to christmas in days` = 282 days: a span between dates is its interval's length.
            seconds = Decimal(span.representedInterval!.duration)
        case .laptime, .timespan: seconds = Laptimes.durationSeconds(value)!
        case .iso8601: return value
        case .date(let stamp) where stamp.hasClockTime:
            // `5pm in minutes` = 1,020 min: the time of day on the stamp's own clock.
            var calendar = stamp.calendar
            if let zone = stamp.timezone { calendar.timeZone = zone }
            seconds = Decimal(calendar.timeOfDay(stamp.date))
        default: return nil
        }
        return .unitExpression(UnitExpression(value: seconds / unit.converter.coefficient, unit: unit))
    }

    /// A datespan splits over its own days (`Q1 in weeks and days` = 12 weeks 6 days) and stays as it is in months and days or weeks.
    /// A span between dates splits over its own interval (`today to christmas in months and days` = 9 months 7 days), others from now.
    static func compound(_ value: EvaluationResult, _ token: Token, _ units: [Calendar.Component]) -> EvaluationResult? {
        guard let environment = environment(token) else { return nil }
        var value = value, isPeriod = false
        if case .unitExpression(let amount) = value {
            // An `m` amount is minutes (`1.75 m to hours and minutes` = 1 min), a frequency its period (`0.01 Hz to minutes and seconds`).
            let amount = UnitClash.reread(amount, into: UnitIdentifier.seconds.unit), period = period(amount)
            value = .unitExpression(period ?? amount)
            isPeriod = period != nil
        }
        let interval: DateInterval?
        var timeOfDay: Decimal?
        switch value {
        case .timespan(let span): interval = span.representedInterval
        case .datespan where units.first == .month: return value
        case .datespan(let span): interval = Datespans.interval(span, now: environment.calendarEnvironment.now)
        case .date(let stamp) where stamp.hasClockTime:
            // `3pm in hours and minutes` = 15 hours: a time's whole seconds into its day, from now.
            interval = nil
            timeOfDay = Decimal(stamp.calendar.timeOfDay(stamp.date)).floored
        case .date:
            var components = DateComponents()
            for unit in units { components.setValue(0, for: unit) }
            return .timespan(Timespan(dateComponents: components, allowsOtherComponentsWhenFormatted: false))
        default: interval = nil
        }
        guard let seconds = timeOfDay ?? Laptimes.durationSeconds(value) ?? interval.map({ Decimal($0.duration) }) else { return nil }
        // Weeks and shorter units of an amount have one length, whatever the clock does between its ends.
        let calendar = interval == nil && !units.contains(.month) && !units.contains(.year) ? Timespans.utc : environment.calendar
        let start = interval?.start ?? environment.calendarEnvironment.now
        let end = interval?.end ?? start.addingTimeInterval(NSDecimalNumber(decimal: seconds).doubleValue)
        let computed = calendar.dateComponents(Set(units), from: start, to: end)
        var components = DateComponents()
        for unit in units { components.setValue(computed.value(for: unit), for: unit) }
        // A laptime keeps no interval, so what its units leave out does not show (`3:45:00 to weeks and days` is empty).
        // So does a frequency.
        let keepsNoInterval = OperandKind(value) == .laptime || isPeriod
        return .timespan(Timespan(dateComponents: components, representedInterval: end >= start && !keepsNoInterval ? DateInterval(start: start, end: end) : nil, allowsOtherComponentsWhenFormatted: false))
    }
}
