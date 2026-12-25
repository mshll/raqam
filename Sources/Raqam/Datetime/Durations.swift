import Foundation

/// Laptime and frametime arithmetic.
enum Laptimes {
    static func seconds(_ laptime: Laptime) -> Decimal {
        laptime.negativeSeconds ?? Decimal(laptime.hour ?? 0) * 3600 + Decimal(laptime.minute) * 60 + (laptime.seconds ?? 0)
    }

    /// A negative duration shows as 00:00:00 and keeps its value down to the first date, a NaN one being that (`6:00:00 to 5:30:00`,
    /// `-5:30:00`; `(-1:00:00 * 10^10) * -1` = 59066835:30:00 on 18 March 2026); seconds keep three places, split through dates from now
    /// (`1:00:00 / 7` = 00:08:34.286, `1/3 hours + 0:00:00` = 00:20:00), and a long one stops at the last date (`1:30:00 * 10^60` =
    /// 4423994432:30:00 on 18 March 2026).
    static func laptime(_ seconds: Decimal, now: Date) -> Laptime {
        let first = Decimal(Timespans.firstDate.timeIntervalSince(now))
        guard !seconds.isNaN, seconds >= 0 else { return Laptime(hour: 0, minute: 0, seconds: 0, negativeSeconds: seconds.isNaN ? first : max(seconds, first)) }
        let split = Timespans.split(seconds, [.hour, .minute, .second], now: now)
        return Laptime(hour: split.hour ?? 0, minute: split.minute ?? 0, seconds: Decimal(split.second ?? 0) + Decimal(split.nanosecond ?? 0) / 1_000_000_000)
    }

    /// A duration converted through a timespan: weeks and longer drop out (`200.5 hours` = 32:30:00), a whole amount is its own unit,
    /// uncapped (`4423994433 hours` = 4423994433:00:00), and one past Int is zero (`2^64 hours`).
    static func converted(_ result: EvaluationResult, now: Date) -> Laptime? {
        let components: DateComponents
        switch result {
        case .laptime(let laptime): return laptime
        case .timespan(let timespan): components = timespan.dateComponents
        case .unitExpression(let expression) where expression.unit.identifier.unitType == .duration:
            if let component = Timespans.component(expression.unit.identifier), expression.value.isInteger {
                var single = DateComponents()
                single.setValue(expression.value.checkedInt ?? 0, for: component)
                components = single
            } else {
                components = Timespans.spread(Timespans.seconds(expression), from: .weekOfYear, now: now)
            }
        default: return nil
        }
        let (days, hours) = (components.day ?? 0, components.hour ?? 0)
        let (whole, dayOverflow) = days.multipliedReportingOverflow(by: 24)
        let (hour, overflow) = whole.addingReportingOverflow(hours)
        guard !dayOverflow, !overflow else { return Laptime(hour: 0, minute: 0, seconds: 0) }
        let minute = components.minute ?? 0, second = components.second ?? 0
        let fraction = Decimal(components.nanosecond ?? 0) / 1_000_000_000
        guard hour >= 0, minute >= 0, second >= 0, fraction >= 0 else { return laptime(Decimal(hour) * 3600 + Decimal(minute) * 60 + Decimal(second) + fraction, now: now) }
        let named = components.day != nil || components.hour != nil
        guard minute >= 60 || second >= 60 else { return Laptime(hour: named ? hour : nil, minute: minute, seconds: Decimal(second) + fraction) }
        let rest = laptime(Decimal(minute) * 60 + Decimal(second) + fraction, now: now)
        let (total, carryOverflow) = hour.addingReportingOverflow(rest.hour ?? 0)
        return carryOverflow ? Laptime(hour: 0, minute: 0, seconds: 0) : Laptime(hour: total, minute: rest.minute, seconds: rest.seconds)
    }

    /// Seconds a duration value stands for, when it is one.
    static func durationSeconds(_ result: EvaluationResult) -> Decimal? {
        switch result {
        case .laptime(let laptime): seconds(laptime)
        case .timespan(let timespan): Timespans.seconds(timespan.dateComponents)
        case .unitExpression(let expression) where expression.unit.identifier.unitType == .duration:
            expression.value * expression.unit.converter.coefficient
        default: nil
        }
    }

    /// A laptime beside a kind it does not combine with is none, which the next operation skips (`5 km / 1:00:00 * 2` = 2);
    /// beside a number, `mod`, `^` and a number over it give the laptime (`5 / 1:00:00` = 01:00:00), and two divide to a number,
    /// as one and a duration do (`2:15:30 / 90 min` = 1.5055555556).
    static func apply(_ lhs: EvaluationResult, _ operation: TokenSubType, _ rhs: EvaluationResult, now: Date) -> EvaluationResult? {
        if case .frametime = rhs { return withFrametime(lhs, operation, rhs, now: now) }
        if let result = withDate(lhs, operation, rhs, now: now) { return result }
        switch operation {
        case .additionOperator, .subtractionOperator:
            if case .decimal = lhs, case .laptime = rhs { return rhs }
            if case .laptime = lhs, case .decimal = rhs { return lhs }
            guard let left = durationSeconds(lhs), let right = durationSeconds(rhs) else { return EvaluationResult.none }
            return .laptime(laptime(operation == .additionOperator ? left + right : left - right, now: now))
        case .multiplicationOperator:
            if case .laptime(let laptime) = lhs, case .decimal(let factor) = rhs { return .laptime(Self.laptime(seconds(laptime) * factor, now: now)) }
            if case .decimal(let factor) = lhs, case .laptime(let laptime) = rhs { return .laptime(Self.laptime(seconds(laptime) * factor, now: now)) }
            return withAmount(lhs, operation, rhs, now: now) ?? EvaluationResult.none
        case .divisionOperator:
            switch (lhs, rhs) {
            case (.laptime, .decimal(0)): return .error(.DivideByZero)
            case (.laptime(let laptime), .decimal(let divisor)): return .laptime(Self.laptime(seconds(laptime) / divisor, now: now))
            case (.laptime(let left), .laptime(let right)): return .decimal(CurrencyArithmetic.ratio(seconds(left), seconds(right)))
            case (.decimal, .laptime): return rhs
            case (.laptime, .timespan), (.timespan, .laptime), (.laptime, .unitExpression), (.unitExpression, .laptime):
                guard let left = durationSeconds(lhs), let right = durationSeconds(rhs) else { return withAmount(lhs, operation, rhs, now: now) ?? EvaluationResult.none }
                return .decimal(CurrencyArithmetic.ratio(left, right))
            default: return withAmount(lhs, operation, rhs, now: now) ?? EvaluationResult.none
            }
        case .modOperator, .powerOperator:
            if case .laptime = lhs, case .decimal = rhs { return lhs }
            if case .decimal = lhs, case .laptime = rhs { return rhs }
            return nil
        default:
            return nil
        }
    }

    /// A laptime against an amount that is no duration is its time in minutes, or seconds when it has any; dividing it is per hour from an
    /// hour up and for a distance, else per minute (`60 km/h * 1:30:00` = 90 km, `5 km / 0:25:00` = 12 km/hour, `20 MB / 0:05:00` = 4 MB/min). A time over
    /// a distance is a pace (`0:25:00 / 5 km` = 05:00/km).
    private static func withAmount(_ lhs: EvaluationResult, _ operation: TokenSubType, _ rhs: EvaluationResult, now: Date) -> EvaluationResult? {
        switch (lhs, rhs) {
        case (.unitExpression(let amount), .laptime(let laptime)) where operation == .divisionOperator:
            let isHourly = (laptime.hour ?? 0) > 0 || amount.unit.unitType == .length
            let time = UnitExpression(value: CurrencyArithmetic.ratio(seconds(laptime), isHourly ? 3600 : 60), unit: (isHourly ? UnitIdentifier.hours : .minutes).unit)
            return .unitRate(UnitRate(value: CurrencyArithmetic.ratio(amount.value, time.value), ofUnit: amount.unit, perUnit: time.unit))
        case (.laptime(let laptime), .unitExpression(let amount)) where operation == .divisionOperator && amount.unit.unitType == .length && amount.value > 0:
            return .pace(Pace(laptime: Self.laptime(CurrencyArithmetic.ratio(seconds(laptime), amount.value), now: now), distanceUnit: amount.unit))
        case (.unitExpression(let amount), .laptime(let laptime)), (.laptime(let laptime), .unitExpression(let amount)):
            guard operation == .multiplicationOperator, !amount.unit.isCurrency, amount.unit.unitType != .duration,
                  case .unitExpression(let product)? = UnitRelations.product(amount, Self.amount(laptime)) else { return nil }
            return .unitExpression(product)
        default: return nil
        }
    }

    static func amount(_ laptime: Laptime) -> UnitExpression {
        let seconds = seconds(laptime)
        return (seconds / 60).isInteger ? UnitExpression(value: seconds / 60, unit: UnitIdentifier.minutes.unit) : UnitExpression(value: seconds, unit: UnitIdentifier.seconds.unit)
    }

    /// A laptime moves a date as a duration and keeps its type (`5pm + 1:30:00` = 6:30 PM, `1:30:00 - 5pm` = 3:30 PM); before
    /// `+`, or before `-` and a time written `H:MM`, it takes the clock's time of day instead (`1:30:00 + 5pm` = 18:30:00, `2:15:30 - 1:30`
    /// = 00:45:30); `to` gives the right side.
    private static func withDate(_ lhs: EvaluationResult, _ operation: TokenSubType, _ rhs: EvaluationResult, now: Date) -> EvaluationResult? {
        switch (lhs, operation, rhs) {
        case (.date, .reverseSubtractionOperator, .laptime), (.laptime, .reverseSubtractionOperator, .date),
             (.decimal, .reverseSubtractionOperator, .laptime), (.laptime, .reverseSubtractionOperator, .decimal): return rhs
        case (.date(let stamp), .additionOperator, .laptime(let laptime)): return moved(stamp, by: seconds(laptime))
        case (.laptime(let laptime), .subtractionOperator, .date(let stamp)) where stamp.isHoursAndMinutes && seconds(laptime) >= timeOfDay(stamp):
            return .laptime(Self.laptime(seconds(laptime) - timeOfDay(stamp), now: now))
        case (.date(let stamp), .subtractionOperator, .laptime(let laptime)), (.laptime(let laptime), .subtractionOperator, .date(let stamp)):
            return moved(stamp, by: -seconds(laptime))
        case (.laptime(let laptime), .additionOperator, .date(let stamp)):
            guard stamp.hasClockTime else { return EvaluationResult.none }
            return .laptime(Self.laptime(seconds(laptime) + timeOfDay(stamp), now: now))
        default: return nil
        }
    }

    private static func moved(_ stamp: Datestamp, by seconds: Decimal) -> EvaluationResult {
        .date(stamp.with(date: stamp.date.addingTimeInterval(NSDecimalNumber(decimal: seconds).doubleValue), type: stamp.type))
    }

    static func frames(_ frametime: Frametime) -> Decimal {
        (Decimal(frametime.hour) * 3600 + Decimal(frametime.minute) * 60 + Decimal(frametime.second)) * frametime.fps + Decimal(frametime.frame)
    }

    /// Whole seconds of `frames / fps`, then the leftover fraction of a second in frames, rounded (`1000 frames at 23.976 fps` = 41 s 17
    /// f). A count past Int is none (`1e19 frames at 24 fps` = 00:00:00:00), and so is a negative one; a time past the last date stops
    /// there (`1e15 frames at 24 fps` = 4423994432:30:00:16 on 18 March 2026).
    static func frametime(frames: Decimal, fps: Decimal, now: Date) -> Frametime {
        let none = Frametime(fps: fps, hour: 0, minute: 0, second: 0, frame: 0)
        guard fps > 0, frames >= 0, frames.checkedInt != nil else { return none }
        let exact = frames / fps
        let whole = exact.floored
        let frame = NSDecimalNumber(decimal: ((exact - whole) * fps).rounded(0, .plain)).intValue
        guard let seconds = whole.checkedInt, Decimal(seconds) <= Decimal(Timespans.lastDate.timeIntervalSince(now)) else {
            let split = Timespans.split(whole, [.hour, .minute, .second], now: now)
            return Frametime(fps: fps, hour: split.hour ?? 0, minute: split.minute ?? 0, second: split.second ?? 0, frame: frame)
        }
        return Frametime(fps: fps, hour: seconds / 3600, minute: seconds / 60 % 60, second: seconds % 60, frame: frame)
    }

    /// A frametime takes a duration, a laptime, a clock's time of day or a count of frames (`00:00:01:05 + 5 hours` = 05:00:01:05,
    /// `+ 5pm` = 17:00:01:05, `+ 5 frames` = 00:00:01:10), never below zero, and not days or longer alone (`00:00:01:05 + 1 day` is
    /// none). Two times divide to a number, a number scales it (`* 2.5` = 00:00:03:01), and any other operator with a number leaves
    /// it (`00:00:01:05 + 3`, `5 / 00:00:01:05`). A percentage, boolean, multiplier or span voids the line.
    static func withFrametime(_ lhs: EvaluationResult, _ operation: TokenSubType, _ rhs: EvaluationResult, now: Date) -> EvaluationResult? {
        let isLeft = if case .frametime = lhs { true } else { false }
        guard case .frametime(let frametime) = isLeft ? lhs : rhs else { return nil }
        let other = isLeft ? rhs : lhs
        let result = { (frames: Decimal) in EvaluationResult.frametime(Self.frametime(frames: frames.rounded(0, .plain), fps: frametime.fps, now: now)) }
        if let number = other.decimalValue, [.decimal, .hex, .octal, .binary, .fraction].contains(OperandKind(other)) {
            switch operation {
            case .multiplicationOperator: return [.decimal, .fraction].contains(OperandKind(other)) ? result(frames(frametime) * number) : .error(.Other)
            case .divisionOperator where isLeft: return number == 0 ? .error(.DivideByZero) : result(frames(frametime) / number)
            case .reverseSubtractionOperator: return nil
            default: return isLeft ? lhs : rhs
            }
        }
        if [.percentage, .boolean, .multiplier, .datespan].contains(OperandKind(other)) { return .error(.Other) }
        if case .date = lhs { return EvaluationResult.none }
        guard let left = frames(lhs, fps: frametime.fps, now: now), let right = frames(rhs, fps: frametime.fps, now: now) else { return EvaluationResult.none }
        let isCount = OperandKind(other) == .unitExpression && other.unitExpressionValue?.unit.identifier.unitType != .duration
        switch operation {
        case .additionOperator: return result(left + right)
        case .subtractionOperator where isLeft || !isCount: return result(left - right)
        case .divisionOperator where !isCount: return right == 0 ? .error(.DivideByZero) : .decimal(CurrencyArithmetic.ratio(left, right))
        case .reverseSubtractionOperator: return nil
        default: return EvaluationResult.none
        }
    }

    /// The frames a value stands for beside a frametime.
    private static func frames(_ value: EvaluationResult, fps: Decimal, now: Date) -> Decimal? {
        switch value {
        case .frametime(let frametime): return frames(frametime)
        case .date(let stamp): return stamp.hasClockTime ? timeOfDay(stamp) * fps : nil
        case .unitExpression(let expression) where expression.unit.identifier == .frames: return expression.value
        case .unitExpression(let expression) where [.days, .weeks, .months, .years].contains(expression.unit.identifier): return nil
        default: return durationSeconds(value).map { $0 * fps }
        }
    }

    private static func timeOfDay(_ stamp: Datestamp) -> Decimal {
        var calendar = stamp.calendar
        if let zone = stamp.timezone { calendar.timeZone = zone }
        return Decimal(calendar.timeOfDay(stamp.date))
    }
}

extension Datespan {
    /// A span that ends before it starts (`Q1 - 1 year 2 months`): it keeps its dates but its interval is empty at now
    /// (`Datespans.interval`).
    var isReversed: Bool { endDate < startDate }
}

/// Datespan arithmetic.
enum Datespans {
    /// The interval a span's lengths, splits and print read: from its start to its end, a quarter its whole three months
    /// (`Q4 in days` = 92 days), or an empty one at `now` when the span ends before it starts (`(Q1 - 1 year) in days` = 0 days,
    /// `Q1 - 1 year` prints now).
    static func interval(_ span: Datespan, now: Date) -> DateInterval {
        guard !span.isReversed else { return DateInterval(start: now, duration: 0) }
        return DateInterval(start: span.startDate, end: end(span))
    }

    private static func end(_ span: Datespan) -> Date {
        guard span.type == .quarter else { return span.endDate }
        return calendar.date(byAdding: .month, value: 3, to: span.startDate) ?? span.endDate
    }

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZones.gmt
        return calendar
    }

    /// `Q1 - 5pm` = 12 weeks 5 days 7 hours: the span's length less the stamp's time of day, in seconds; `+` adds it, in hours
    /// for a whole hour (`Q1 + 5pm` = `hour: 2177`), spread from weeks for minutes, and not at all for seconds.
    private static func withTimeOfDay(_ span: Datespan, _ operation: TokenSubType, _ stamp: Datestamp, now: Date) -> EvaluationResult? {
        let clock = stamp.calendar
        let time = Int(clock.timeOfDay(stamp.date))
        let length = Int(span.endDate.timeIntervalSince(span.startDate))
        switch operation {
        case .subtractionOperator:
            return .timespan(Timespan(dateComponents: DateComponents(second: length - time)))
        case .additionOperator where time % 3600 == 0:
            return .timespan(Timespan(dateComponents: DateComponents(hour: (length + time) / 3600)))
        case .additionOperator where time % 60 == 0:
            return .timespan(Timespan(dateComponents: Timespans.spread(Decimal(length + time), from: .weekOfYear, now: now)))
        default:
            return EvaluationResult.none
        }
    }

    static func apply(_ lhs: EvaluationResult, _ operation: TokenSubType, _ rhs: EvaluationResult, in customization: EngineCustomization) -> EvaluationResult? {
        guard case .datespan(let span) = lhs else { return nil }
        if case .datespan(let other) = rhs { return spans(span, operation, other) }
        if operation == .reverseSubtractionOperator, case .date = rhs { return rhs }
        if case .date(let stamp) = rhs, stamp.hasClockTime { return withTimeOfDay(span, operation, stamp, now: customization.clock()) }
        let isLong = counted(span).unitExpressionValue?.unit.identifier == .days
        switch (operation, rhs) {
        case (.additionOperator, .percentage(let percentage)), (.subtractionOperator, .percentage(let percentage)), (.multiplicationOperator, .percentage(let percentage)):
            let factor = operation == .multiplicationOperator ? percentage.decimalValue : 1 + (operation == .additionOperator ? 1 : -1) * percentage.decimalValue
            let seconds = Decimal(span.endDate.timeIntervalSince(span.startDate)) * factor
            return .timespan(Timespan(dateComponents: DateComponents(second: seconds.checkedInt ?? 0)))
        case (.divisionOperator, .decimal(let divisor)) where isLong && divisor != 0:
            let seconds = Decimal(span.endDate.timeIntervalSince(span.startDate)) / divisor
            return .timespan(Timespan(dateComponents: Timespans.decomposed(seconds, from: .day), allowsOtherComponentsWhenFormatted: false))
        case (.divisionOperator, .percentage(let percentage)) where percentage.decimalValue != 0:
            let seconds = Decimal(span.endDate.timeIntervalSince(span.startDate)) / percentage.decimalValue
            return .timespan(Timespan(dateComponents: DateComponents(second: seconds.checkedInt ?? 0)))
        case (_, .decimal) where isCounted(span, operation):
            return OperandPair.apply(operation, counted(span), rhs, in: customization)
        case (_, .unitRate) where !span.isReversed, (_, .decimalRate) where !span.isReversed:
            return OperandPair.apply(operation, counted(span), rhs, in: customization)
        case (_, .percentageRate) where span.startDate < span.endDate:
            return measured(span)
        case (.additionOperator, _), (.subtractionOperator, _):
            guard var components = Timespans.components(rhs) else { return operation == .subtractionOperator ? asSeconds(span, operation, rhs, in: customization) : nil }
            if operation == .subtractionOperator {
                guard !Timespans.order.contains(where: { (components.value(for: $0) ?? 0) < 0 }) else { return EvaluationResult.none }
                for component in Timespans.order { if let value = components.value(for: component) { components.setValue(-value, for: component) } }
            }
            guard let end = calendar.date(byAdding: components, to: span.endDate) else { return nil }
            // A timespan shows the new length as one (`Q1 + 1 day 2 hours` = Jan 1 – Apr 2 (3 months 1 day 2 hours)), an amount in
            // days (`Q1 + 26 hours` = Jan 1 – Apr 2 (91 days)).
            let style: DateIntervalFormattingStyle = if case .timespan = rhs { .rangeWithTimespan } else { .rangeWithDays }
            return .datespan(Datespan(startDate: span.startDate, endDate: end, type: .dateInterval, subtype: .notSpecified, preferredFormattingType: style))
        default:
            return operation == .reverseSubtractionOperator ? nil : asSeconds(span, operation, rhs, in: customization)
        }
    }

    /// With an amount of another kind a quarter is its length in seconds and a range its days (`Q1 * $5` = $38.88M, `2-14 * $5` in
    /// a sheet = $60.00, `Q1 - 1 kg` is a unit mismatch).
    private static func asSeconds(_ span: Datespan, _ operation: TokenSubType, _ rhs: EvaluationResult, in customization: EngineCustomization) -> EvaluationResult? {
        guard case .unitExpression(let amount) = rhs, amount.unit.identifier.unitType != .duration, isMeasured(span, operation) else { return nil }
        if Numeric.bitwise.contains(operation) { return .error(.UnitMismatch) }
        return OperandPair.apply(operation, span.type == .dateInterval ? counted(span) : measured(span), rhs, in: customization)
    }

    /// An amount before a span measures it (`$5 - Q1` = Error: incompatible units, `$5 * Q1` = $38.88M,
    /// `5 kg / Q1` = 6.43e-7 kg/s, `5 days + Q1` = 13 weeks 4 days); a product with a duration keeps its unit (`5 days * Q1`
    /// = 38.88M days), and only a duration adds (`$5 + Q1` is none). `to` is left to the line (`5 days to Q1` = 5 days).
    static func apply(amount lhs: EvaluationResult, _ operation: TokenSubType, _ rhs: EvaluationResult, in customization: EngineCustomization) -> EvaluationResult? {
        guard case .datespan(let span) = rhs, case .unitExpression(let amount) = lhs, operation != .reverseSubtractionOperator else { return nil }
        let length = Decimal(span.endDate.timeIntervalSince(span.startDate))
        let isDuration = Timespans.rank(amount.unit.identifier) != nil || Timespans.component(amount.unit.identifier) != nil
        guard isDuration ? operation == .additionOperator || operation == .subtractionOperator || DateArithmetic.isScaling(operation) || Numeric.comparisons.contains(operation) : operation != .additionOperator else { return nil }
        guard isMeasured(span, operation) else { return nil }
        if Numeric.bitwise.contains(operation) { return .error(.UnitMismatch) }
        if operation == .multiplicationOperator, isDuration { return .unitExpression(UnitExpression.with(unit: amount.unit.identifier, and: amount.value * length)) }
        return OperandPair.apply(operation, lhs, measured(span), in: customization)
    }

    /// A number or rate before a span counts its days (`1 - Q1` = -89 days, `2 * Q1` = 180 days, `10 / Q1` = 0.1111111111/day,
    /// `$5/day * Q1` = $450.00), a percentage scales its length (`5% + Q1` = Q1 + 5%), and a percentage or rate over a span
    /// measures it (`10% / Q1` = 0.000001286% / s). A percentage rate leaves only the span (`10%/day * Q1` = 7.776M s).
    static func apply(number lhs: EvaluationResult, _ operation: TokenSubType, _ rhs: EvaluationResult, in customization: EngineCustomization) -> EvaluationResult? {
        guard case .datespan(let span) = rhs, operation != .reverseSubtractionOperator else { return nil }
        switch lhs {
        case .decimal: return isCounted(span, operation) ? OperandPair.apply(operation, lhs, counted(span), in: customization) : nil
        case .percentage where operation != .divisionOperator: return apply(rhs, operation, lhs, in: customization)
        case _ where span.startDate >= span.endDate: return nil
        case .percentageRate: return measured(span)
        case _ where operation == .divisionOperator: return OperandPair.apply(operation, lhs, measured(span), in: customization)
        default: return OperandPair.apply(operation, lhs, counted(span), in: customization)
        }
    }

    /// A span counts beside a number under every operator but the bitwise ones and `to`; one that ends before it starts compares
    /// with nothing (`(Q1 - 1 year) > 5` is none, `(Q1 - 1 year) * 5` = 0 s).
    private static func isCounted(_ span: Datespan, _ operation: TokenSubType) -> Bool {
        !Numeric.bitwise.contains(operation) && operation != .reverseSubtractionOperator && !(span.isReversed && Numeric.comparisons.contains(operation))
    }

    /// A span that ends before it starts meets an amount only in a sum, product or quotient (`(Q1 - 1 year) mod 5 kg` is none).
    private static func isMeasured(_ span: Datespan, _ operation: TokenSubType) -> Bool {
        !span.isReversed || operation == .additionOperator || operation == .subtractionOperator || DateArithmetic.isScaling(operation)
    }

    /// Two spans: `-` and `to` are the interval between their starts, earlier first, and `+` adds their lengths in seconds
    /// (`Q1 2024 to Q3 2024` = `Q1 2024 - Q3 2024` = 6 months).
    private static func spans(_ first: Datespan, _ operation: TokenSubType, _ second: Datespan) -> EvaluationResult? {
        switch operation {
        case .subtractionOperator, .reverseSubtractionOperator:
            guard first.startDate != second.startDate else { return .unitExpression(UnitExpression.with(unit: .months, and: 0)) }
            return Intervals.timespan(min(first.startDate, second.startDate), max(first.startDate, second.startDate), calendar: calendar)
        case .additionOperator:
            let lengths = first.endDate.timeIntervalSince(first.startDate) + second.endDate.timeIntervalSince(second.startDate)
            return .timespan(Timespan(dateComponents: DateComponents(second: Int(lengths))))
        default:
            return nil
        }
    }
}
