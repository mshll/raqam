import Foundation

/// Binary operators on dates and durations.
extension OperandPair {
    static var datetime: [OperandPair] {
        (stampPairs + radixSpanPairs).map(isoAware)
    }

    /// A hex, octal or binary number beside a timespan or datespan counts as its decimal value (`March 12-14 + 0x10` = 18 days,
    /// `0x10 * (1 day 2 hours)` = 2 weeks 3 days 8 hours, `0x10 / Q1` = 0.1777777778/day), but compares with neither (`Q1 > 0x10` is none).
    private static var radixSpanPairs: [OperandPair] {
        let radixes: [OperandKind] = [.hex, .octal, .binary]
        let asDecimal: @Sendable (EvaluationResult) -> EvaluationResult = { value in
            [OperandKind.hex, .octal, .binary].contains(OperandKind(value)) ? value.decimalValue.map { .decimal($0) } ?? value : value
        }
        return [OperandKind.timespan, .datespan].flatMap { span in
            radixes.flatMap { radix in
                [(span, radix), (radix, span)].map { lhsKind, rhsKind in
                    OperandPair(lhs: lhsKind, rhs: rhsKind) { operation, lhs, rhs, customization in
                        Numeric.comparisons.contains(operation) ? nil : OperandPair.apply(operation, asDecimal(lhs), asDecimal(rhs), in: customization)
                    }
                }
            }
        }
    }

    /// An ISO 8601 operand computes as its datestamp with a duration or another ISO date, and a date result keeps the ISO form
    /// (`<iso> + 4 days`, `<iso> - <iso>` = 3 days); beside another date it is itself (`today - <iso>`), and `to` between two is
    /// none; beside a number, percentage, fraction, radix number, boolean or multiplier it voids the line (`<iso> - 3 + 7` is none);
    /// beside anything else none.
    private static func isoAware(_ pair: OperandPair) -> OperandPair {
        OperandPair(lhs: pair.lhs, rhs: pair.rhs) { operation, lhs, rhs, customization in
            let isISO = { (value: EvaluationResult) in if case .iso8601 = value { true } else { false } }
            guard isISO(lhs) || isISO(rhs) else { return pair.apply(operation, lhs, rhs, customization) }
            let other = isISO(lhs) ? rhs : lhs
            if case .date = other { return isISO(lhs) ? lhs : rhs }
            if operation == .reverseSubtractionOperator, isISO(other) { return EvaluationResult.none }
            if isoVoiding.contains(OperandKind(other)) { return .error(.Other) }
            guard isISO(other) || OperandKind(other) == .timespan || other.unitExpressionValue?.unit.identifier.unitType == .duration else { return EvaluationResult.none }
            let stamp = { (value: EvaluationResult) -> EvaluationResult in if case .iso8601(let iso) = value { .date(iso.datestamp) } else { value } }
            guard case .date(let date)? = pair.apply(operation, stamp(lhs), stamp(rhs), customization) else { return pair.apply(operation, stamp(lhs), stamp(rhs), customization) }
            return .iso8601(iso8601(datestamp: date.with(date: date.date, type: .iso8601)))
        }
    }

    private static let isoVoiding: Set<OperandKind> = [.decimal, .percentage, .fraction, .hex, .octal, .binary, .boolean, .multiplier, .scientificNotation]

    /// `1:30 * 2` = 3 hours, `$20/hour * 1:30` = $30.00, `1:30 / 2` = 45 min.
    private static var clockLengths: [OperandPair] {
        [OperandKind.decimal, .fraction, .unitRate].flatMap { kind in
            [OperandPair(lhs: .date, rhs: kind) { operation, lhs, rhs, customization in
                guard DateArithmetic.isScaling(operation), let length = DateArithmetic.length(lhs) else { return nil }
                return OperandPair.apply(operation, length, rhs, in: customization)
            }, OperandPair(lhs: kind, rhs: .date) { operation, lhs, rhs, customization in
                guard operation == .multiplicationOperator, let length = DateArithmetic.length(rhs) else { return nil }
                return OperandPair.apply(operation, lhs, length, in: customization)
            }]
        }
    }

    private static var stampPairs: [OperandPair] {
        clockLengths + [
            OperandPair(lhs: .date, rhs: .unitExpression) { operation, lhs, rhs, customization in DateArithmetic.date(lhs, operation, rhs, in: customization) },
            OperandPair(lhs: .unitExpression, rhs: .date) { operation, lhs, rhs, customization in
                if case .unitExpression(let amount) = lhs, amount.unit.identifier.unitType != .duration, operation != .reverseSubtractionOperator { return lhs }
                return operation == .additionOperator || operation == .subtractionOperator ? DateArithmetic.date(rhs, operation, lhs, in: customization) : nil
            },
            OperandPair(lhs: .date, rhs: .timespan) { operation, lhs, rhs, customization in operation == .reverseSubtractionOperator ? rhs : DateArithmetic.date(lhs, operation, rhs, in: customization) },
            OperandPair(lhs: .date, rhs: .datespan) { operation, lhs, rhs, customization in
                operation == .reverseSubtractionOperator ? lhs : DateConversion.toTimespan(rhs, now: customization.clock()).flatMap { DateArithmetic.date(lhs, operation, $0, in: customization) }
            },
            OperandPair(lhs: .timespan, rhs: .date) { operation, lhs, rhs, customization in
                if operation == .reverseSubtractionOperator { return rhs }
                return DateArithmetic.timespan(lhs, operation, clock: rhs, now: customization.clock())
                    ?? (operation == .additionOperator ? DateArithmetic.date(rhs, operation, lhs, in: customization) : nil) ?? EvaluationResult.none
            },
            OperandPair(lhs: .date, rhs: .decimal) { operation, lhs, rhs, customization in DateArithmetic.date(lhs, operation, number: rhs) },
            OperandPair(lhs: .date, rhs: .percentage) { operation, _, rhs, customization in
                guard case .percentage(let percentage) = rhs, operation == .subtractionOperator else { return DateArithmetic.beside(operation, rhs, in: customization) }
                return .decimal(-percentage.decimalValue)
            },
            OperandPair(lhs: .date, rhs: .fraction) { operation, lhs, rhs, customization in DateArithmetic.date(lhs, operation, count: rhs) },
        ] + [OperandKind.currency, .multiplier, .boolean, .unitRate, .decimalRate, .percentageRate].map { kind in
            OperandPair(lhs: .date, rhs: kind) { operation, _, rhs, customization in DateArithmetic.beside(operation, rhs, in: customization) }
        } + [OperandKind.hex, .octal, .binary].map { kind in
            OperandPair(lhs: .date, rhs: kind) { operation, lhs, rhs, customization in
                rhs.decimalValue.flatMap { DateArithmetic.date(lhs, operation, number: .decimal($0)) }.map { operation == .reverseSubtractionOperator ? rhs : $0 }
            }
        } + [OperandKind.decimal, .hex, .octal, .binary, .fraction].map { kind in
            // A sum has no order (`1 + today` = `today + 1`); any other operator keeps the number (`1 - today` = 1).
            OperandPair(lhs: kind, rhs: .date) { operation, lhs, rhs, customization in
                operation == .additionOperator ? DateArithmetic.date(rhs, operation, count: lhs) : lhs
            }
        } + [OperandKind.percentage, .currency, .multiplier, .scientificNotation, .unitRate, .decimalRate, .percentageRate].map { kind in
            OperandPair(lhs: kind, rhs: .date) { _, lhs, _, customization in lhs }
        } + [
            OperandPair(lhs: .boolean, rhs: .date) { operation, lhs, rhs, customization in operation == .reverseSubtractionOperator ? rhs : lhs },
            OperandPair(lhs: .date, rhs: .date) { operation, lhs, rhs, customization in DateArithmetic.dates(lhs, operation, rhs) },
            OperandPair(lhs: .timespan, rhs: .timespan) { operation, lhs, rhs, customization in
                switch operation {
                case .multiplicationOperator: .error(.UnsupportedUnitMultiplication)
                case .divisionOperator, .rateFormingDivisionOperator: DateArithmetic.ratio(lhs, rhs)
                case .reverseSubtractionOperator: DateArithmetic.timespans(rhs, .subtractionOperator, lhs, now: customization.clock())
                default: DateArithmetic.timespans(lhs, operation, rhs, now: customization.clock())
                }
            },
            OperandPair(lhs: .timespan, rhs: .percentage) { operation, lhs, rhs, customization in DateArithmetic.timespan(lhs, operation, percentage: rhs, now: customization.clock()) },
            OperandPair(lhs: .percentage, rhs: .timespan) { operation, lhs, rhs, customization in
                operation == .divisionOperator ? nil : DateArithmetic.timespan(rhs, operation, percentage: lhs, now: customization.clock())
            },
            OperandPair(lhs: .timespan, rhs: .unitExpression) { operation, lhs, rhs, customization in DateArithmetic.timespans(lhs, operation, rhs, now: customization.clock()) },
            OperandPair(lhs: .unitExpression, rhs: .timespan) { operation, lhs, rhs, customization in
                lhs.unitExpressionValue?.value.isNaN == true && operation == .divisionOperator ? .error(.Infinity) : DateArithmetic.timespans(lhs, operation, rhs, now: customization.clock())
            },
            OperandPair(lhs: .unitExpression, rhs: .unitExpression) { operation, lhs, rhs, customization in
                operation == .reverseSubtractionOperator
                    ? DateArithmetic.durations(rhs, .subtractionOperator, lhs, now: customization.clock())
                    : DateArithmetic.durations(lhs, operation, rhs, now: customization.clock())
            },
            OperandPair(lhs: .timespan, rhs: .decimal) { operation, lhs, rhs, customization in
                if Numeric.comparisons.contains(operation) { return DateArithmetic.compared(lhs, operation, rhs, in: customization) }
                if operation == .powerOperator { return DateArithmetic.power(lhs, rhs, in: customization) }
                return DateArithmetic.timespan(lhs, operation, rhs, now: customization.clock()) ?? DateArithmetic.timespan(lhs, operation, number: rhs, numberFirst: false, now: customization.clock())
            },
            OperandPair(lhs: .decimal, rhs: .timespan) { operation, lhs, rhs, customization in
                if Numeric.comparisons.contains(operation) { return DateArithmetic.compared(lhs, operation, rhs, in: customization) }
                if operation == .powerOperator { return DateArithmetic.power(lhs, rhs, in: customization) }
                if operation != .multiplicationOperator, lhs.decimalValue?.isNaN == true { return .error(.Infinity) }
                return operation == .multiplicationOperator ? DateArithmetic.timespan(rhs, operation, lhs, now: customization.clock()) : DateArithmetic.timespan(rhs, operation, number: lhs, numberFirst: true, now: customization.clock())
            },
            OperandPair(lhs: .unitExpression, rhs: .decimal) { operation, lhs, rhs, customization in DateArithmetic.divided(lhs, operation, rhs, now: customization.clock()) },
            OperandPair(lhs: .frametime, rhs: nil) { operation, lhs, rhs, customization in Laptimes.withFrametime(lhs, operation, rhs, now: customization.clock()) },
            OperandPair(lhs: nil, rhs: .frametime) { operation, lhs, rhs, customization in Laptimes.withFrametime(lhs, operation, rhs, now: customization.clock()) },
            OperandPair(lhs: .laptime, rhs: nil) { operation, lhs, rhs, customization in Laptimes.apply(lhs, operation, rhs, now: customization.clock()) },
            OperandPair(lhs: nil, rhs: .laptime) { operation, lhs, rhs, customization in Laptimes.apply(lhs, operation, rhs, now: customization.clock()) },
            OperandPair(lhs: .datespan, rhs: nil) { operation, lhs, rhs, customization in Datespans.apply(lhs, operation, rhs, in: customization) },
            OperandPair(lhs: .unitExpression, rhs: .datespan) { operation, lhs, rhs, customization in Datespans.apply(amount: lhs, operation, rhs, in: customization) },
            OperandPair(lhs: .currency, rhs: .datespan) { operation, lhs, rhs, customization in Datespans.apply(amount: lhs, operation, rhs, in: customization) },
        ] + [OperandKind.decimal, .percentage, .decimalRate, .unitRate, .percentageRate].map { kind in
            OperandPair(lhs: kind, rhs: .datespan) { operation, lhs, rhs, customization in Datespans.apply(number: lhs, operation, rhs, in: customization) }
        }
    }
}

enum DateArithmetic {
    static func isScaling(_ operation: TokenSubType) -> Bool {
        operation == .multiplicationOperator || operation == .divisionOperator
    }

    /// A date only takes sums, differences and `to` (`today * 2`, `5pm ^ 2`, `today mod 2%`, `today > 5 kg`, `today & 3` fail).
    private static func failsOnDate(_ operation: TokenSubType) -> Bool {
        ![.additionOperator, .subtractionOperator, .reverseSubtractionOperator].contains(operation)
    }

    private static func sign(_ operation: TokenSubType) -> Decimal? {
        switch operation {
        case .additionOperator: 1
        case .subtractionOperator: -1
        default: nil
        }
    }

    // MARK: Date and duration

    static func date(_ lhs: EvaluationResult, _ operation: TokenSubType, _ rhs: EvaluationResult, in customization: EngineCustomization) -> EvaluationResult? {
        guard case .date(let stamp) = lhs else { return nil }
        // Beside a duration there is no value instead (`today * 2 days` is none), and a frequency stays (`today - 2 Hz` = 2 Hz).
        if rhs.unitExpressionValue?.unit.unitType == .frequency { return rhs }
        if failsOnDate(operation) { return Laptimes.durationSeconds(rhs) == nil ? .error(.SilentError) : EvaluationResult.none }
        guard let sign = sign(operation) else { return nil }
        if stamp.type == .nakedMonth, let seconds = Laptimes.durationSeconds(rhs), seconds.magnitude < 86400 { return EvaluationResult.none }
        switch rhs {
        case .unitExpression(let expression) where expression.unit.identifier.unitType != .duration:
            return beside(operation, rhs, in: customization)
        case .unitExpression(let expression):
            // `today - -1 day` is none and a negative count of workdays leaves the date (`today + -1 workday` = today).
            if expression.value < 0, expression.unit.identifier == .weekdays { return .date(stamp) }
            if expression.value < 0, sign < 0 { return EvaluationResult.none }
            return adding(stamp, amount: expression.value, sign: sign, unit: expression.unit.identifier).map { .date($0) }
        case .timespan(let timespan):
            // Subtracting a span that moves the date later is none (`today - -1 day 2 hours`; `today - -1 hour 70 minutes` = 11:50 AM).
            let moved = adding(stamp, timespan.dateComponents, sign: sign)
            return sign < 0 && moved.date > stamp.date ? EvaluationResult.none : .date(moved)
        default:
            return nil
        }
    }

    static func date(_ lhs: EvaluationResult, _ operation: TokenSubType, number rhs: EvaluationResult) -> EvaluationResult? {
        guard case .date(let stamp) = lhs, case .decimal(let value) = rhs else { return nil }
        if failsOnDate(operation) { return .error(.SilentError) }
        if operation == .reverseSubtractionOperator { return rhs }
        guard let sign = sign(operation) else { return nil }
        // A date converted to a zone moves by hours only as a clock (`3pm in UTC + 1` = 4:00 PM; `today in UTC + 1` fails).
        if stamp.isZoneConversion, stamp.type != .clockTime { return .error(.SilentError) }
        // Less a negative number a clock is the time to that hour before midnight, any other date nothing (`5pm - -1` = 6 hours, `today - -1`
        // is none).
        if sign < 0, value < 0 {
            if stamp.type == .clockTime, let hours = interval(stamp, minus: value) { return hours }
            return EvaluationResult.none
        }
        return adding(stamp, amount: value, sign: sign, unit: stamp.type == .clockTime ? .hours : .days).map { .date($0) }
    }

    /// Money, a rate, a multiplier or a boolean after a date: a sum or `to` gives it, a difference its negation (a boolean stays
    /// itself), and any other operator fails (`friday - $5` = -$5.00, `friday * $5` = error).
    static func beside(_ operation: TokenSubType, _ other: EvaluationResult, in customization: EngineCustomization) -> EvaluationResult {
        if case .boolean = other { return other }
        if failsOnDate(operation) { return .error(.SilentError) }
        return operation == .subtractionOperator ? Operation.negate(other, in: customization) : other
    }

    /// `5pm + 1/2` = `1/2 + 5pm` = 5:30 PM: a fraction, or a number before the date, moves a clock by hours and other dates by days;
    /// `to` gives its value.
    static func date(_ lhs: EvaluationResult, _ operation: TokenSubType, count rhs: EvaluationResult) -> EvaluationResult? {
        guard case .date(let stamp) = lhs, let value = rhs.decimalValue else { return nil }
        if operation == .reverseSubtractionOperator { return .decimal(value) }
        if failsOnDate(operation) { return .error(.SilentError) }
        guard let sign = sign(operation) else { return nil }
        return adding(stamp, amount: value, sign: sign, unit: stamp.type == .clockTime ? .hours : .days).map { .date($0) }
    }

    /// `5pm - 3`, `March 4 - 10` as written: the interval to that hour or day, or nil to leave the minus to evaluation.
    static func interval(_ stamp: Datestamp, minus value: Decimal) -> EvaluationResult? {
        guard let number = Int(exactly: NSDecimalNumber(decimal: value).doubleValue.rounded()) else { return nil }
        if stamp.type == .clockTime { return Intervals.toHour(stamp, hour: number) }
        return dayOfMonthTypes.contains(stamp.type) ? Intervals.toDayOfMonth(stamp, day: number) : nil
    }

    /// Dates written with a day: `<date> - N` is the interval to day N; other dates step back N days (`tomorrow - 10`).
    static let dayOfMonthTypes: Set<Datestamp.DatestampType> = [
        .dayAndMonth, .dayMonthYear, .dayMonthYearAndWeekday, .dayAndMonthAndWeekday, .dayMonthYearWithClockTimeDownToMinutes,
        .dayMonthYearWithClockTimeDownToSeconds, .dayMonthYearWithClockTimeDownToSubSeconds,
    ]

    /// `date - date` is the interval between them; `date + date` has no answer, but two times
    /// written `H:MM` add as lengths of time (`4:30 + 0:45` = 5 hours 15 min). Two zone times differ by their
    /// offsets, the first's less the second's (`time in Paris - time in London` = 1 hour), and `to` counts from the first to the second.
    static func dates(_ lhs: EvaluationResult, _ operation: TokenSubType, _ rhs: EvaluationResult) -> EvaluationResult? {
        guard case .date(let first) = lhs, case .date(let second) = rhs else { return nil }
        if first.type == .nowInTimezone, second.type == .nowInTimezone, operation == .subtractionOperator || operation == .reverseSubtractionOperator {
            let hours = Intervals.offsetHours(from: first, to: second)
            return .unitExpression(UnitExpression.with(unit: .hours, and: operation == .subtractionOperator ? -hours : hours))
        }
        switch operation {
        case .subtractionOperator:
            return Intervals.difference(first, second)
        case .additionOperator where first.isHoursAndMinutes && second.isHoursAndMinutes:
            return .timespan(Timespan(dateComponents: DateComponents(second: secondsIntoDay(first) + secondsIntoDay(second))))
        case .additionOperator where second.isHoursAndMinutes && first.hasClockTime:
            return .date(first.with(date: first.date.addingTimeInterval(TimeInterval(secondsIntoDay(second))), type: first.type))
        case .additionOperator where first.isHoursAndMinutes && second.hasClockTime:
            return dates(rhs, operation, lhs)
        case .multiplicationOperator, .divisionOperator:
            // `5pm * 3pm` is nothing; a date times a number is a silent error (`5pm * 2`).
            return EvaluationResult.none
        default:
            return nil
        }
    }

    /// A time written `H:MM` after a timespan is a length of time (`2 h 30 min + 0:45` = 3 hours 15 min, `(9am to 5pm) - 0:30` = 7 hours
    /// 30 min, `1:30 + 1:30 + 1:30` = 4 hours 30 min); a sum with any other date moves the date (`2 h 30 min + noon` = 2:30 PM).
    static func timespan(_ lhs: EvaluationResult, _ operation: TokenSubType, clock rhs: EvaluationResult, now: Date) -> EvaluationResult? {
        length(rhs).flatMap { timespans(lhs, operation, $0, now: now) }
    }

    /// A time written `H:MM` is a length of time in a product or over a number or amount (`1:30 * 2` = 3 hours, `7:45 * $20/hour` = $155).
    static func length(_ clock: EvaluationResult) -> EvaluationResult? {
        guard case .date(let stamp) = clock, stamp.isHoursAndMinutes else { return nil }
        let minutes = secondsIntoDay(stamp) / 60
        return .timespan(Timespan(dateComponents: DateComponents(hour: minutes / 60, minute: minutes % 60)))
    }

    /// `1 hour 20 minutes / 1 hour 30 minutes` = 0.8888888889.
    static func ratio(_ lhs: EvaluationResult, _ rhs: EvaluationResult) -> EvaluationResult? {
        guard let left = Laptimes.durationSeconds(lhs), let right = Laptimes.durationSeconds(rhs) else { return nil }
        return .decimal(CurrencyArithmetic.ratio(left, right))
    }

    private static func secondsIntoDay(_ stamp: Datestamp) -> Int {
        Int(stamp.timeOfDay.rounded(.down))
    }

    /// An amount past Decimal adds nothing (`today + 1e400 days` = today, `today + 1e400 hours` = 12:00 PM); Int.max as written
    /// leaves the stamp as it is (`today - 9223372036854775807 seconds` = today, `today + -9223372036854775807 seconds` fails).
    static func adding(_ stamp: Datestamp, amount written: Decimal, sign: Decimal = 1, unit: UnitIdentifier) -> Datestamp? {
        if unit == .workhours, let span = workhoursPastEnds(written, now: stamp.calendarEnvironment.now) {
            return sign < 0 && written.isNaN ? nil : adding(stamp, span, sign: sign)
        }
        if written == Decimal(Int.max) { return stamp }
        let amount = written.isNaN ? 0 : written * sign
        let calendar = stamp.calendarEnvironment.calendar
        if unit == .weekdays, amount.isInteger {
            guard let count = Self.count(amount, written: written) else { return stamp.moved(to: stamp.date, wholeDays: true) }
            // Workdays step in the customization calendar's zone, not the stamp's (`November 25 2016 11:30pm Tehran - 10000
            // workdays` on a UTC calendar keeps 20:00 UTC: July 29, 1978 at 1:00 AM).
            return stamp.moved(to: BusinessDays.adding(count, to: stamp.date, environment: stamp.calendarEnvironment, calendar: calendar), wholeDays: true)
        }
        if let component = Self.wholeComponent(unit), amount.isInteger {
            let count = Self.count(amount, written: written)
            let date = count.flatMap { calendar.date(byAdding: component, value: $0, to: stamp.date) } ?? stamp.date
            return stamp.moved(to: date, wholeDays: component != .hour && component != .minute && component != .second,
                               seconds: Self.componentSeconds(component) * amount, inSeconds: component == .second)
        }
        guard unit.unitType == .duration else { return nil }
        let seconds = amount * (unit == .weekdays ? 120_960 : unit.unit.converter.coefficient)
        // Workhours move whole calendar days first, then the rest in elapsed hours, so a day an offset change repeats or
        // shortens counts once: `March 7 2026 9:00am + 30 workhours` in New York = March 8 at 3:00 PM, `today + 24 workhours` = March 19.
        // The days go as whole weeks, then the days left, so a week that lands in a skipped hour keeps the later clock time
        // (London `April 2 2017 1:30am - 240 workhours` = March 23 at 2:30 AM, through March 26 at 1:30 AM). Both go in one
        // call: a second call from a date far back clamps it to 4714 BC (`- 2147483648 workhours`).
        if unit == .workhours, let days = (amount < 0 ? -(-amount / 24).floored : (amount / 24).floored).checkedInt,
           let date = calendar.date(byAdding: DateComponents(day: days % 7, weekOfYear: days / 7), to: stamp.date) {
            let rest = (amount - Decimal(days) * 24) * 3600
            return stamp.moved(to: date.addingTimeInterval(NSDecimalNumber(decimal: rest).doubleValue), wholeDays: rest == 0, seconds: seconds)
        }
        // A day or longer moves whole calendar days, then the rest in elapsed seconds; an hour or shorter moves elapsed time:
        // in New York `March 9 2026 9am - 2.5 days` = March 6, 2026 at 9:00 PM, `- 60 hours` = 8:00 PM, `now - 1.5 months` =
        // January 31, 2026 at 7:46 PM; a day landing in a gap keeps its instant (Lord Howe `April 5 2026 2:15am + 0.5 years`
        // = October 4, 2026 at 5:39 PM).
        if unit != .weekdays, unit.unit.converter.coefficient >= 86400, let days = (seconds < 0 ? -(-seconds / 86400).floored : (seconds / 86400).floored).checkedInt,
           let date = calendar.date(byAdding: .day, value: days, to: stamp.date) {
            let rest = seconds - Decimal(days) * 86400
            return stamp.moved(to: date.addingTimeInterval(NSDecimalNumber(decimal: rest).doubleValue), wholeDays: false, seconds: seconds,
                               subSecond: seconds.magnitude < 1)
        }
        return stamp.moved(to: stamp.date.addingTimeInterval(NSDecimalNumber(decimal: seconds).doubleValue), wholeDays: false, seconds: seconds,
                           subSecond: seconds.magnitude < 1)
    }

    /// Workhours whose seconds from now pass the last or first date are the span from now to that date, added as a span
    /// (`today + 1e40 workhours` = February 6, 506713 at 8:30 PM, `today - 4423994440 workhours` = August 25, 502652 BC at
    /// 3:30 AM, `today + -1e40 workhours` = January 1, 4713 BC at 8:30 AM); a NaN count is the span to the first date.
    private static func workhoursPastEnds(_ written: Decimal, now: Date) -> DateComponents? {
        let seconds = written * 3600
        let room = (Decimal(Timespans.lastDate.timeIntervalSince(now)), Decimal(Timespans.firstDate.timeIntervalSince(now)))
        guard written.isNaN || seconds > room.0 || seconds < room.1 else { return nil }
        let end = written.isNaN ? room.1 : max(min(seconds, room.0), room.1)
        return Timespans.spread(end, from: .weekOfYear, now: now)
    }

    /// A count written past Int leaves the date where it is (`today + 1e30` = today, `today - 9223372036854775808 days` =
    /// today; `today + -9223372036854775808 days` moves and fails).
    private static func count(_ amount: Decimal, written: Decimal) -> Int? {
        written.checkedInt == nil ? nil : amount.checkedInt
    }

    private static func wholeComponent(_ unit: UnitIdentifier) -> Calendar.Component? {
        switch unit {
        case .years: .year
        case .months: .month
        case .weeks: .weekOfYear
        case .days, .nights: .day
        case .hours: .hour
        case .minutes: .minute
        case .seconds: .second
        default: nil
        }
    }

    private static func componentSeconds(_ component: Calendar.Component) -> Decimal {
        switch component {
        case .hour: 3600
        case .minute: 60
        case .second: 1
        default: 0
        }
    }

    static func adding(_ stamp: Datestamp, _ components: DateComponents, sign: Decimal) -> Datestamp {
        let signed = { (value: Int) in sign < 0 && value != .min ? -value : value }
        var scaled = DateComponents()
        for component in [Calendar.Component.year, .month, .weekOfYear, .day, .hour, .minute, .second, .nanosecond] {
            if let value = components.value(for: component), value != 0 { scaled.setValue(signed(value), for: component) }
        }
        let calendar = stamp.calendarEnvironment.calendar
        var date = calendar.date(byAdding: scaled, to: stamp.date) ?? stamp.date
        // `tomorrow - 15 months 9 workdays` = March 8: with workdays in the span only they move the date.
        if let workdays = components.weekday, workdays != 0 {
            date = BusinessDays.adding(signed(workdays), to: stamp.date, environment: stamp.calendarEnvironment, calendar: calendar)
        }
        // A written zero times the date and a part under a second does not type it (`today + 1 day 0 hours` = Tomorrow at
        // 12:00 PM, `today - 1 minute 500 ms` = 11:58 AM, `today + 2 days 500 ms` = March 20).
        let seconds = Decimal(scaled.hour ?? 0) * 3600 + Decimal(scaled.minute ?? 0) * 60 + Decimal(scaled.second ?? 0)
        let clocked = components.hour != nil || components.minute != nil || components.second != nil
        let timed = clocked || scaled.nanosecond != nil
        return stamp.moved(to: date, wholeDays: !timed, seconds: seconds, inSeconds: components.second != nil, subSecond: !clocked)
    }

    // MARK: Durations

    /// Two time units of different sizes: a sum answers in the larger unit and a difference in the left one, then weeks, days,
    /// hours and minutes spread over the smaller units (`2 s + 1 h` = 1 hour 0 min 2 s, `1 min - 1 day` = -1439 min).
    /// Years or months taken from minutes up to weeks are the left unit alone when whole, else spread from weeks (`1 min - 5 years`
    /// = -2.629745M min, `1 min - 1 year` = -52 weeks 1 day 5 hours 48 min 12 s, a workday a day); so is a difference that is not
    /// whole in the left unit (`0.5 days - 4 weeks` = -3 weeks 6 days 12 hours).
    static func durations(_ lhs: EvaluationResult, _ operation: TokenSubType, _ rhs: EvaluationResult, now: Date) -> EvaluationResult? {
        guard let sign = sign(operation), case .unitExpression(let left) = lhs, case .unitExpression(let right) = rhs else { return nil }
        if sign < 0, [.years, .months].contains(right.unit.identifier), let first = Timespans.rank(left.unit.identifier), first >= 3,
           let component = left.unit.identifier == .weekdays ? .day : Timespans.component(left.unit.identifier) {
            return .timespan(Timespan(dateComponents: Timespans.wholeOrSpread(Timespans.seconds(left) - Timespans.seconds(right), largest: component, now: now, carrying: true)))
        }
        guard let first = Timespans.rank(left.unit.identifier), let second = Timespans.rank(right.unit.identifier), first != second,
              max(first, second) >= 3 else { return nil }
        let unit = sign < 0 || first > second ? left.unit.identifier : right.unit.identifier
        let total = Timespans.seconds(left) + sign * Timespans.seconds(right)
        guard let component = unit == .weekdays ? .day : Timespans.component(unit), component != .second else {
            return .unitExpression(UnitExpression.with(unit: unit, and: total / unit.unit.converter.coefficient))
        }
        guard !total.isNaN, (total / Timespans.seconds(of: component)).isInteger, ![.year, .month].contains(component) else {
            let whole = (total / Timespans.seconds(of: component)).isInteger
            return .timespan(Timespan(dateComponents: Timespans.spread(total, from: whole ? component : .weekOfYear, now: now, carrying: true)))
        }
        return .timespan(Timespan(dateComponents: Timespans.wholeOrSpread(total, largest: component, now: now)))
    }

    /// A sum of a timespan with a duration or another timespan spreads its total from the largest component, and one with years
    /// or months takes `unitSum`; a difference with the duration's own unit stays an amount of that unit (`1 h 30 min - 1 h` =
    /// 0.5 hours), one with an amount and years or months on the left follows `calendarDifference`, the rest `unitDifference`.
    static func timespans(_ lhs: EvaluationResult, _ operation: TokenSubType, _ rhs: EvaluationResult, now: Date, joined: Bool = false) -> EvaluationResult? {
        guard let sign = sign(operation) else { return nil }
        // A NaN amount after a written span with years or months makes NaN of its largest unit (`1 year 2 months + 1e1631
        // seconds` = Error: ∞ in years).
        if sign > 0, rhs.unitExpressionValue?.value.isNaN == true, case .timespan(let span) = lhs, Timespans.intervalSeconds(span) == nil,
           let first = Timespans.order.first(where: { (span.dateComponents.value(for: $0) ?? 0) != 0 }), [.year, .month].contains(first), let unit = Timespans.unit(first) {
            return .unitExpression(UnitExpression.with(unit: unit, and: .nan))
        }
        let (lhs, rhs) = sign > 0 ? (Timespans.addedAsComponent(lhs, zeroingNaN: true), Timespans.addedAsComponent(rhs, zeroingNaN: !joined)) : (lhs, rhs)
        guard let left = Timespans.measure(lhs, inSum: sign > 0), let right = Timespans.measure(rhs, inSum: sign > 0) else { return nil }
        // Less a NaN amount, the span zeroes in its own largest unit (`1 hour 30 minutes - 1e1631 weeks` = 0 hours).
        let largest = sign < 0 && isNaNDuration(rhs) ? left.largest : Timespans.sizeOrder.first { $0 == left.largest || $0 == right.largest } ?? .second
        let total = left.seconds + sign * right.seconds
        // Seconds or smaller, or workhours, less a timespan stay that unit (`9 workhours - 2 days 3 hours` = -42 workhours).
        if sign < 0, case .unitExpression(let expression) = lhs, let rank = Timespans.rank(expression.unit.identifier), rank <= 2 || expression.unit.identifier == .workhours {
            // The amount's own workhours unit, whose name is plural (the catalogue's reads `workhour`).
            let unit = expression.unit.identifier == .workhours ? expression.unit : expression.unit.identifier.unit
            return .unitExpression(UnitExpression(value: total / expression.unit.converter.coefficient, unit: unit))
        }
        let isInterval = { (value: EvaluationResult) in if case .timespan(let span) = value { Timespans.intervalSeconds(span) != nil } else { false } }
        // A span counted in seconds less an amount is seconds: an interval with years or months, one under a minute
        // (`(3pm - 3:00:10pm) - 1 hour` = -3,590 s), a written one (`1 s 500 ms - 1 hour`) or an empty one (`(3 days / 10^400) - 1 hour`).
        if sign < 0, !left.isAmount, left.largest == .second || left.largest == .nanosecond, right.isAmount { return .unitExpression(UnitExpression.with(unit: .seconds, and: total)) }
        let isWritten = { (value: EvaluationResult) in if case .timespan(let span) = value { span.representedInterval == nil } else { false } }
        if isInterval(lhs) && isWritten(rhs) || isWritten(lhs) && isInterval(rhs) {
            return .timespan(Timespan(dateComponents: Timespans.spread(total, from: .weekOfYear, now: now, carrying: true)))
        }
        let sameUnit = left.isAmount != right.isAmount && left.largest == right.largest
        if sign < 0, sameUnit, let unit = Timespans.unit(largest) {
            return .unitExpression(UnitExpression.with(unit: unit, and: total / Timespans.seconds(of: largest)))
        }
        if sign < 0, ![.year, .month].contains(left.largest) || !left.isAmount && !right.isAmount, let difference = Timespans.unitDifference(lhs, rhs, now: now) { return difference }
        if sign < 0, largest == .year || largest == .month { return calendarDifference(left, right, total: total, now: now) }
        if sign > 0, largest == .year || largest == .month, let sum = Timespans.unitSum(lhs, rhs) { return .timespan(Timespan(dateComponents: sum(now))) }
        return .timespan(Timespan(dateComponents: Timespans.wholeOrSpread(total, largest: largest, now: now, carrying: true)))
    }

    /// A NaN amount joined after a span with no written operator zeroes the span in its largest unit (`1 hour 30 minutes
    /// 1e1631 seconds` = 0 hours), where a written `+` adds 0 (`1 hour 30 minutes + 1e1631 seconds` = 1 hour 30 min).
    static func joined(_ lhs: EvaluationResult, _ rhs: EvaluationResult, now: Date) -> EvaluationResult? {
        guard case .timespan = lhs, isNaNDuration(rhs) else { return nil }
        return timespans(lhs, .additionOperator, rhs, now: now, joined: true)
    }

    static func isNaNDuration(_ result: EvaluationResult) -> Bool {
        guard let amount = result.unitExpressionValue else { return false }
        return amount.value.isNaN && amount.unit.unitType == .duration
    }

    /// A difference with years or months counts in the left side's largest unit: an amount when either side is one (`3 months
    /// - 1 year 3 months` = -12 months), else that unit alone when the two sides' counts of it differ by a whole number
    /// (`1 year 6 months - 2 years 6 months` = `year: -1`, `1 year 2 months - 1 year 2 months` = `year: 0`). The other
    /// differences spread from weeks (`1 year 2 months - 1 year 1 month` = 4 weeks 2 days 10 hours 29 min 6 s).
    private static func calendarDifference(_ left: (seconds: Decimal, largest: Calendar.Component, isAmount: Bool),
                                           _ right: (seconds: Decimal, largest: Calendar.Component, isAmount: Bool), total: Decimal, now: Date) -> EvaluationResult {
        let size = Timespans.seconds(of: left.largest)
        if [.year, .month].contains(left.largest), let unit = Timespans.unit(left.largest) {
            if left.isAmount || right.isAmount { return .unitExpression(UnitExpression.with(unit: unit, and: total / size)) }
            let difference = left.seconds / size - right.seconds / size
            if difference.isInteger { return .timespan(Timespan(dateComponents: Timespans.whole(difference, of: left.largest))) }
        }
        return .timespan(Timespan(dateComponents: Timespans.spread(total, from: .weekOfYear, now: now, carrying: true)))
    }

    /// `1.5 weeks / 4` = 2 days 15 hours: weeks, days, hours and minutes divide into a timespan from their own unit.
    static func divided(_ lhs: EvaluationResult, _ operation: TokenSubType, _ rhs: EvaluationResult, now: Date) -> EvaluationResult? {
        guard operation == .divisionOperator, case .unitExpression(let expression) = lhs, case .decimal(let factor) = rhs, factor != 0,
              let component = Timespans.component(expression.unit.identifier), [.weekOfYear, .day, .hour, .minute].contains(component) else { return nil }
        // A whole quotient is that many of the unit, past Int64 none of it (`1 hour / 10^-10` = 10G hours, `1 hour / 10^-20` = 0 hours).
        let amount = expression.value / factor
        if !amount.isNaN, amount.isInteger {
            var single = DateComponents()
            single.setValue(amount.checkedInt ?? 0, for: component)
            return .timespan(Timespan(dateComponents: single, allowsOtherComponentsWhenFormatted: false))
        }
        return .timespan(Timespan(dateComponents: Timespans.spread(Timespans.seconds(expression) / factor, from: component, leadingZeros: true, now: now), allowsOtherComponentsWhenFormatted: false))
    }

    /// `(5pm - 3) + 2` = 12 hours: a number beside a timespan counts in its largest unit, or in seconds of the interval when a
    /// span between dates has months or years. A whole result, or one that spreads into one part or none, is an amount of that
    /// unit, else a timespan of either sign spread from weeks (`(5pm - 3) - 11.5` = -1 hour 30 min, `1 day 3 hours
    /// - 2` = -0.875 days, `1 hour 30 minutes 15 seconds - 1` = 30 min 15 s, `1 year 0 days - 2` = -1 year, `2 - 1 year 3 days` = 51
    /// weeks 5 days 5 hours 49 min 12 s, `1 year 3 days - 1` = 0.008213721 years, `1 year 8 days - 1` = 1 week 1 day). A span led by
    /// workdays counts them by the unit route, then reads the count as days (`3 workdays 20 minutes + 1` = 4 days 14 min 17.143 s,
    /// `5 workdays 0 hours + 1` = 6 days).
    static func timespan(_ timespan: EvaluationResult, _ operation: TokenSubType, number: EvaluationResult, numberFirst: Bool, now: Date) -> EvaluationResult? {
        let flipped: TokenSubType = operation == .reverseSubtractionOperator ? .subtractionOperator : operation
        guard case .timespan(let span) = timespan, case .decimal(let value) = number, let sign = sign(flipped) else { return nil }
        let components = span.dateComponents
        let largest = Timespans.sizeOrder.first { (components.value(for: $0) ?? 0) != 0 } ?? .second
        let component = largest == .weekday ? .day : largest == .nanosecond || [.year, .month].contains(largest) && span.representedInterval != nil ? Calendar.Component.second : largest
        guard let unit = Timespans.unit(component) else { return nil }
        if value.isNaN { return .unitExpression(UnitExpression.with(unit: unit, and: value)) }
        let size = Timespans.seconds(of: component)
        let first = numberFirst != (operation == .reverseSubtractionOperator)
        let seconds = if largest == .weekday, let workdays = Timespans.unitCount(components, in: .weekday) {
            workdays * size
        } else {
            component == largest ? Timespans.seconds(components) : span.representedInterval.map { Decimal($0.duration) } ?? Timespans.seconds(components)
        }
        let total = first ? value * size + sign * seconds : seconds + sign * value * size
        let amount = total / size
        let spread = Timespans.spread(total, from: .weekOfYear, now: now)
        guard !amount.isInteger, Timespans.order.filter({ (spread.value(for: $0) ?? 0) != 0 }).count > 1 else {
            return .unitExpression(UnitExpression.with(unit: unit, and: amount))
        }
        return .timespan(Timespan(dateComponents: spread))
    }

    /// A comparison with a number reads a span as an amount of its largest unit (`4 days 2 hours > 4` is true).
    static func compared(_ lhs: EvaluationResult, _ operation: TokenSubType, _ rhs: EvaluationResult, in customization: EngineCustomization) -> EvaluationResult {
        OperandPair.apply(operation, Timespans.largestAmount(lhs) ?? lhs, Timespans.largestAmount(rhs) ?? rhs, in: customization)
    }

    /// A power reads a span as an amount of its largest unit, a span between dates with months or years as seconds, and gives a
    /// time that is not whole back as a span spread from weeks (`1 day 2 hours ^ 3` = 1 day 6 hours 30 min 50 s, `2 ^ 1 day 2 hours`
    /// = 2 days 2 hours 51 min 15.223 s, `2 days 0 hours ^ 3` = 8 days, `1 day 2 hours ^ 2` = Error: unsupported multiplicative unit).
    static func power(_ lhs: EvaluationResult, _ rhs: EvaluationResult, in customization: EngineCustomization) -> EvaluationResult {
        let result = OperandPair.apply(.powerOperator, Timespans.largestAmount(lhs) ?? lhs, Timespans.largestAmount(rhs) ?? rhs, in: customization)
        guard case .unitExpression(let amount) = result, amount.unit.unitType == .duration, !amount.value.isNaN, !amount.value.isInteger else { return result }
        // A result that spreads into one part or none stays an amount (`0.5 ^ (2 hours 0 minutes)` = 0.25 hours, `(0 hours 3 ms) ^ 1` = 0.003 s).
        let spread = Timespans.spread(Timespans.seconds(amount), from: .weekOfYear, now: customization.clock())
        guard Timespans.order.filter({ (spread.value(for: $0) ?? 0) != 0 }).count > 1 else { return result }
        return .timespan(Timespan(dateComponents: spread))
    }

    /// A percentage scales the timespan: plus or minus it adds or takes that share of the span (`a ± a * p`, which rounds unlike
    /// `a * (1 ± p)`: `1 day 8 hours - 700%` = `day: -8`; `a` counted as `unitCount`, so `2 hours 53 minutes 20 seconds - 1000%` =
    /// -1 day 2 hours), times or over it by the percentage. The
    /// span counted in its largest unit, then scaled, gives that unit alone when whole, 0 past Int and weeks then nothing
    /// (`(5pm - 3) * 2000%` = `hour: 200`, `(5pm - 3) + 1e15%` = `hour: 100000000000010`, `1 hour 30 minutes + 1e40%` = 0 hours,
    /// `1 year 6 months * 200%` = `year: 3`, `1 year 2 months * 0%` = `year: 0`); the count is a decimal, so a repeating one is
    /// never whole (`1 hour 20 minutes * 1800%` = 1 day, `1 year 2 months * 600%` spreads). The rest spread from weeks
    /// (`(5pm - 3) + 2%` = 10 hours 12 min, `1 hour 30 minutes + 2000%` = 1 day 7 hours 30 min).
    static func timespan(_ lhs: EvaluationResult, _ operation: TokenSubType, percentage rhs: EvaluationResult, now: Date) -> EvaluationResult? {
        guard case .timespan(let timespan) = lhs, case .percentage(let percentage) = rhs else { return nil }
        let share = percentage.decimalValue
        let scale: (Decimal) -> Decimal
        switch operation {
        case .additionOperator, .subtractionOperator:
            let signed = operation == .additionOperator ? share : -share
            scale = { $0 + $0 * signed }
        case .multiplicationOperator: scale = { $0 * share }
        case .divisionOperator where share != 0: scale = { $0 / share }
        default: return nil
        }
        // A span with no part set scales to 0 s (`(2 hours / 10^30) + 50%`, `(1 week 2 days - 100%) * 0%`).
        guard let first = Timespans.sizeOrder.first(where: { (timespan.dateComponents.value(for: $0) ?? 0) != 0 }) else {
            return .timespan(Timespan(dateComponents: DateComponents(second: 0)))
        }
        // A part of a second counts in seconds and lands on whole milliseconds (`(1e40 days 1 ms) * -50% + (1e40 days 1 ms)`
        // = 0.001 s, `(1e40 days 59 ms) * 33.333%` = 0.02 s, `(1 minute 30 ms) * 1e21%` = 0 min).
        let subSecond = (timespan.dateComponents.nanosecond ?? 0) != 0
        let largest = first == .nanosecond ? .second : first
        if let seconds = Timespans.intervalSeconds(timespan) {
            let total = scale(seconds)
            let components = total.isInteger ? DateComponents(second: total.checkedInt ?? 0) : Timespans.spread(total, from: .weekOfYear, now: now)
            return .timespan(Timespan(dateComponents: components))
        }
        let seconds = Timespans.seconds(timespan.dateComponents)
        let unitCount = isScaling(operation) ? nil : Timespans.unitCount(timespan.dateComponents, in: largest)
        let amount = scale(unitCount ?? seconds / Timespans.seconds(of: largest))
        guard amount.isNaN || amount.isInteger else {
            let spread = subSecond ? Change.timespanComponents(scale(seconds), UnitIdentifier.seconds.unit, now: now, splits: true) : Timespans.spread(scale(seconds), from: .weekOfYear, now: now)
            return .timespan(Timespan(dateComponents: spread))
        }
        return .timespan(Timespan(dateComponents: Timespans.whole(amount, of: largest)))
    }

    /// A timespan times or over a number. A product whole in the largest unit is an amount of it (`(5pm - 3) * 2` = 20 hours); a
    /// quotient whole in it, or under one of it and whole in the next unit, keeps that unit (`1 day 2 hours / 2` = `day: 0 hour: 13`,
    /// `1 week 1 day / 2` = `day: 4`);
    /// the rest spread from weeks (`3 weeks 1 day / 3` = 1 week 8 hours). A span between dates with months or years scales its
    /// interval's seconds, a whole result being seconds (`today to christmas / 2` = 12.1824M s). An empty span scales to 0 s
    /// (`(2 hours / 10^30) * 5`), and one over an overflow is 0 of its largest unit (`1 day 2 hours / 10^400` = 0 days).
    static func timespan(_ lhs: EvaluationResult, _ operation: TokenSubType, _ rhs: EvaluationResult, now: Date) -> EvaluationResult? {
        guard case .timespan(let timespan) = lhs, case .decimal(let factor) = rhs, isScaling(operation) else { return nil }
        let components = timespan.dateComponents
        guard operation == .multiplicationOperator || factor != 0 else { return .error(.DivideByZero) }
        let scale = { (seconds: Decimal) in operation == .multiplicationOperator ? seconds * factor : seconds / factor }
        if let seconds = Timespans.intervalSeconds(timespan) {
            let total = scale(seconds)
            if total.isInteger { return .unitExpression(UnitExpression.with(unit: .seconds, and: total)) }
            return .timespan(Timespan(dateComponents: Timespans.spread(total, from: .weekOfYear, now: now)))
        }
        let total = scale(Timespans.seconds(components))
        guard let first = Timespans.sizeOrder.first(where: { (components.value(for: $0) ?? 0) != 0 }) else { return .unitExpression(UnitExpression.with(unit: .seconds, and: total.isNaN ? total : 0)) }
        // A span of only a part of a second counts in seconds (`(1e40 hours 3 ms) * 1e10` = 30M s).
        let largest = first == .nanosecond ? .second : first
        let size = Timespans.seconds(of: largest)
        // Years, months, workdays or seconds over an overflow or into a whole amount are that amount (`2 years 3 months / 1e400` =
        // Error: ∞, `2 years 3 months / 10^-5` = 225k years, `1 workday 0 minutes / 0.25` = 4 workdays, `(0 minutes 3 seconds) / 3` = 1 s).
        let quotientIsAmount = [.year, .month, .weekday, .second].contains(largest)
        if operation == .divisionOperator, quotientIsAmount, let unit = Timespans.unit(largest), total.isNaN || (total / size).isInteger {
            return .unitExpression(UnitExpression.with(unit: unit, and: total.isNaN ? total : total / size))
        }
        // `1 day 2 hours / 1e400` = 0 days: a divisor past Decimal's range leaves the largest unit at zero, weeks nothing.
        if total.isNaN, operation != .multiplicationOperator {
            var zero = DateComponents()
            if largest != .weekOfYear { zero.setValue(0, for: largest) }
            return .timespan(Timespan(dateComponents: zero, allowsOtherComponentsWhenFormatted: false))
        }
        let spread = Timespans.spread(total, from: .weekOfYear, now: now)
        // A product is whole when the span's unit-route count times the factor is, so a repeating count never is (`1 day 8 hours * 3`
        // = 4 days by the share below, `1 day 1 hour * 24` = 3 weeks 4 days, `2 workdays 1 day * 7` spreads; `5 workdays 0 hours * 2`
        // = 10 workdays). Past the last date a whole product spreads to it (`3 hours 20 minutes * 4423994433` = 26.3333M weeks 1 day 8 hours 30 min),
        // except in seconds (`(0 hours 3 seconds) * 1e30` = 3e30 s).
        let product = Timespans.unitCount(components, in: largest).map { $0 * factor } ?? total / size
        if operation == .multiplicationOperator, let unit = Timespans.unit(largest), product.isInteger, largest == .second || Timespans.seconds(spread) == total {
            return .unitExpression(UnitExpression.with(unit: unit, and: product))
        }
        // A product, or a quotient of years, months, workdays or seconds, that spreads into one part or none is a share of the largest unit to
        // 15 digits (`1 day 2 hours * 0.5` = 0.541666666666667 days, `2 years 3 months / 10^8` = 2.25e-8 years, `1 workday 0 minutes / 1.4` =
        // 0.714285714285714 workdays, `(0 hours 3 ms) / 7` = 0.000428571428571429 s; `1 day 2 hours * 0.25` = 6 hours 30 min).
        let isSinglePart = Timespans.order.filter({ (spread.value(for: $0) ?? 0) != 0 }).count <= 1
        if operation == .multiplicationOperator || quotientIsAmount, let unit = Timespans.unit(largest), isSinglePart {
            return .unitExpression(UnitExpression.with(unit: unit, and: Decimal(finite: (total / size).parsedDouble).isNaN ? .nan : Decimal(string: String(format: "%.15g", (total / size).parsedDouble)) ?? 0))
        }
        if operation == .divisionOperator, let next = Self.nextUnit[largest] {
            var single = DateComponents()
            if (total / size).isInteger {
                single.setValue((total / size).checkedInt ?? 0, for: largest)
                return .timespan(Timespan(dateComponents: single, allowsOtherComponentsWhenFormatted: false))
            }
            if total.magnitude < size, (total / Timespans.seconds(of: next)).isInteger {
                if largest != .weekOfYear { single.setValue(0, for: largest) }
                single.setValue(NSDecimalNumber(decimal: total / Timespans.seconds(of: next)).intValue, for: next)
                return .timespan(Timespan(dateComponents: single, allowsOtherComponentsWhenFormatted: false))
            }
        }
        // A quotient in one part or none keeps the zero units above it (`1 day 2 hours / 30` = `day: 0 hour: 0 minute: 52`).
        if operation == .divisionOperator, isSinglePart {
            let parts = largest == .weekOfYear || Timespans.order.allSatisfy({ (spread.value(for: $0) ?? 0) == 0 })
                ? spread : Timespans.spread(total, from: largest, leadingZeros: true, now: now)
            return .timespan(Timespan(dateComponents: parts, allowsOtherComponentsWhenFormatted: false))
        }
        return .timespan(Timespan(dateComponents: spread))
    }

    private static let nextUnit: [Calendar.Component: Calendar.Component] = [.weekOfYear: .day, .day: .hour, .hour: .minute, .minute: .second]
}

extension Timespans {
    static let order: [Calendar.Component] = [.year, .month, .weekOfYear, .day, .hour, .minute, .second, .nanosecond]

    /// `order` with the workday part, 1.4 days, between weeks and days.
    static let sizeOrder: [Calendar.Component] = [.year, .month, .weekOfYear, .weekday, .day, .hour, .minute, .second, .nanosecond]

    /// A span of only a part of a second counts in seconds (`(0 hours 3 ms) ^ 1` = 0.003 s).
    static func largestAmount(_ result: EvaluationResult) -> EvaluationResult? {
        guard case .timespan = result, let (total, measured, _) = measure(result) else { return nil }
        let largest = measured == .nanosecond ? .second : measured
        guard let unit = unit(largest) else { return nil }
        return .unitExpression(UnitExpression.with(unit: unit, and: total / seconds(of: largest)))
    }

    /// The number a time reads as: its count of its largest unit (`1h30m as number` = 1.5, `0:45:30 as number` = 45.5), or its seconds
    /// between dates a month or more apart (`March 3 to April 9 as number` = 3.1968M).
    static func number(_ result: EvaluationResult) -> Decimal? {
        switch result {
        case .laptime(let laptime):
            let seconds = Laptimes.seconds(laptime)
            return seconds >= 3600 ? seconds / 3600 : seconds >= 60 ? seconds / 60 : seconds
        case .timespan(let span):
            if let interval = span.representedInterval, (Datespans.calendar.dateComponents([.month], from: interval.start, to: interval.end).month ?? 0) != 0 {
                return Decimal(interval.duration)
            }
            return largestAmount(result)?.decimalValue
        default: return nil
        }
    }

    /// A sum takes an amount of a calendar unit as a date component: past Int, or at Int.max (no component), it adds 0 of its
    /// unit (`1 hour 30 minutes + 1e40 seconds` = 1 hour 30 min, `1e40 days + 1 hour 30 minutes` = 1 hour 30 min). A NaN
    /// amount is one of these on either side of a written `+` (`1e1631 seconds + 1 hour 30 minutes` = `1 hour 30 minutes +
    /// 1e1631 seconds` = 1 hour 30 min) but not joined after a span (`1 hour 30 minutes 1e1631 seconds` = 0 hours).
    static func addedAsComponent(_ result: EvaluationResult, zeroingNaN: Bool = false) -> EvaluationResult {
        guard case .unitExpression(let expression) = result, zeroingNaN || !expression.value.isNaN,
              component(expression.unit.identifier) != nil || [.workhours, .weekdays].contains(expression.unit.identifier) else { return result }
        if !expression.value.isNaN, let count = expression.value.checkedInt, count != NSDateComponentUndefined { return result }
        return .unitExpression(UnitExpression.with(unit: expression.unit.identifier, and: 0))
    }

    static func components(_ result: EvaluationResult) -> DateComponents? {
        switch result {
        case .timespan(let timespan):
            return timespan.dateComponents
        case .unitExpression(let expression):
            guard let component = component(expression.unit.identifier), expression.value.isInteger else { return nil }
            // Past Int is 0 of the unit (`1e40 hours ago` = now); Int.max sets none.
            var components = DateComponents()
            components.setValue(expression.value.checkedInt ?? 0, for: component)
            return components
        default:
            return nil
        }
    }

    /// A span less a span or a time amount takes the unit route: each side as a unit amount (`unitAmount`), the difference in the left
    /// one's unit, that unit alone when whole and else spread from weeks. A repeating fraction rounds, so `1 day 1 hour - 9 days 1 hour` =
    /// -1 week 1 day while `2 days 1 hour - 11 days 1 hour` = `day: -9`, and `1 hour 30 minutes - 6 days 1 hour 30 minutes` = -144 hours,
    /// `45 minutes - 1 day 45 minutes` = -1,440 min, `(5pm - 3) - 86400 years` = -757.366838M hours, `1 years 6 months 1 days - 6 months 1
    /// days` = 52 weeks 1 day 5 hours 49 min 12 s. Against an amount a workday is a calendar day, and two amounts of one unit stay an
    /// amount: `5 workdays 1 hour - 1 day` = 4.0297619048 days (the span is 5.0297619 workdays), `(5pm - 3) - 7 workdays` = -158 hours; two
    /// spans keep workdays (`5 workdays 0 hours - 1 day 9 hours 36 minutes` = 4 workdays).
    static func unitDifference(_ lhs: EvaluationResult, _ rhs: EvaluationResult, now: Date) -> EvaluationResult? {
        let isAmount = { (value: EvaluationResult) in if case .unitExpression = value { true } else { false } }
        guard isAmount(lhs) || isAmount(rhs) else {
            return unitAmount(lhs).flatMap { left in unitAmount(rhs).flatMap { unitRoute(left, $0, UnitArithmetic.difference) } }.map { .timespan(Timespan(dateComponents: $0(now))) }
        }
        let inDays = { (value: EvaluationResult) in
            if case .unitExpression(let amount) = value, amount.unit.identifier == .weekdays { amount.calendarDays } else { unitAmount(value)?.calendarDays }
        }
        guard let left = inDays(lhs), let right = inDays(rhs) else { return nil }
        if left.unit == right.unit { return UnitArithmetic.difference(left, right) }
        return unitRoute(left, right, UnitArithmetic.difference).map { .timespan(Timespan(dateComponents: $0(now))) }
    }

    /// A sum with years or months takes the same route in the larger unit, so a total whole only by size spreads and one that
    /// cancels out to a rounding residue is empty: `1 year 6 months + 1 year 6 months` = `year: 3`, `1 year 2 months + 10
    /// months` = 104 weeks 2 days 11 hours 38 min 24 s, `(1 year 2 months * -1) + 1 year 2 months` = no component, `(1 year 3
    /// days * -1) + 1 year 3 days` = `year: 0`. A span with workdays takes none (`13 months 8 workdays + 7 months` = 88 weeks
    /// 3 days 22 hours 30 min).
    static func unitSum(_ lhs: EvaluationResult, _ rhs: EvaluationResult) -> ((Date) -> DateComponents)? {
        let hasWorkdays = { (value: EvaluationResult) in if case .timespan(let span) = value { (span.dateComponents.weekday ?? 0) != 0 } else { false } }
        guard !hasWorkdays(lhs), !hasWorkdays(rhs), let left = unitAmount(lhs), let right = unitAmount(rhs) else { return nil }
        return unitRoute(left, right, UnitArithmetic.sum)
    }

    private static func unitRoute(_ left: UnitExpression, _ right: UnitExpression,
                                  _ combine: (UnitExpression, UnitExpression) -> EvaluationResult?) -> ((Date) -> DateComponents)? {
        guard case .unitExpression(let result) = combine(left, right), !result.value.isNaN,
              let component = sizeOrder.first(where: { unit($0) == result.unit.identifier }) else { return nil }
        if result.value.isInteger { return { _ in whole(result.value, of: component) } }
        return { spread(result.value * seconds(of: component), from: .weekOfYear, now: $0, carrying: true) }
    }

    private static func unitAmount(_ result: EvaluationResult) -> UnitExpression? {
        switch result {
        case .timespan(let span) where intervalSeconds(span) == nil: unitAmount(span.dateComponents)
        case .unitExpression(let amount) where [.years, .months].contains(amount.unit.identifier) || ![.workhours, .weekdays].contains(amount.unit.identifier) && rank(amount.unit.identifier) != nil: amount
        default: nil
        }
    }

    /// The span counted in `largest` the unit route's way, which rounds unlike seconds over the unit's size; nil for a span with
    /// an Int.max part, which the route skips.
    static func unitCount(_ components: DateComponents, in largest: Calendar.Component) -> Decimal? {
        guard !sizeOrder.contains(where: { components.value(for: $0) == Int.max }),
              let amount = unitAmount(components), amount.unit.identifier == unit(largest) else { return nil }
        return amount.value
    }

    /// A span as a unit amount: its components added from the smallest up, each sum in the larger unit, so `1 day 1 hour` = 1.041666… days
    /// and `5 workdays 1 hour` = 5.0297619… workdays.
    static func unitAmount(_ components: DateComponents) -> UnitExpression? {
        var total = UnitExpression.with(unit: .seconds, and: 0)
        for component in sizeOrder.reversed() {
            guard let count = components.value(for: component), count != 0, count != Int.max else { continue }
            guard let unit = component == .nanosecond ? .nanoseconds : unit(component),
                  case .unitExpression(let sum) = UnitArithmetic.sum(total, UnitExpression.with(unit: unit, and: Decimal(count))) else { return nil }
            total = sum
        }
        return total
    }

    static func seconds(of component: Calendar.Component) -> Decimal {
        switch component {
        case .year: 31_556_952
        case .month: 2_629_746
        case .weekOfYear: 604_800
        case .weekday: 120_960
        case .day: 86400
        case .hour: 3600
        case .minute: 60
        case .second: 1
        case .nanosecond: Decimal(string: "0.000000001")!
        default: 0
        }
    }

    static func seconds(_ components: DateComponents) -> Decimal {
        (order + [.weekday]).reduce(Decimal(0)) { $0 + Decimal(components.value(for: $1) ?? 0) * seconds(of: $1) }
    }

    static func unit(_ component: Calendar.Component) -> UnitIdentifier? {
        switch component {
        case .year: .years
        case .month: .months
        case .weekOfYear: .weeks
        case .day: .days
        case .hour: .hours
        case .minute: .minutes
        case .second: .seconds
        case .weekday: .weekdays
        default: nil
        }
    }

    /// Size order of the time units whose sums form timespans: sub-second, second, minute, hour, day, week.
    static func rank(_ identifier: UnitIdentifier) -> Int? {
        switch identifier {
        case .picoseconds, .nanoseconds, .microseconds, .milliseconds: 1
        case .seconds: 2
        case .minutes: 3
        case .hours, .workhours: 4
        case .days, .weekdays: 5
        case .weeks: 6
        default: nil
        }
    }

    static func seconds(_ expression: UnitExpression) -> Decimal {
        if let component = component(expression.unit.identifier) { return expression.value * seconds(of: component) }
        return expression.value * (expression.unit.identifier == .weekdays ? 86400 : expression.unit.converter.coefficient)
    }

    /// `today to christmas + 1 day` = `day: 283`: a span between dates with months or years counts as its interval's seconds.
    static func intervalSeconds(_ timespan: Timespan) -> Decimal? {
        guard let interval = timespan.representedInterval, let largest = order.first(where: { (timespan.dateComponents.value(for: $0) ?? 0) != 0 }),
              largest == .year || largest == .month else { return nil }
        return Decimal(interval.duration)
    }

    /// Seconds and largest component of a timespan or a time amount. In a sum a workdays amount is a workday part, 1.4 days
    /// (`1 hour 30 minutes + 7 workdays` = 1 week 2 days 20 hours 42 min, `1 day 9 hours 36 minutes + 1 workday` = 2 workdays);
    /// elsewhere a day (`1 hour 30 minutes - 7 workdays` = -6 days 22 hours 30 min).
    static func measure(_ result: EvaluationResult, inSum: Bool = false) -> (seconds: Decimal, largest: Calendar.Component, isAmount: Bool)? {
        switch result {
        case .timespan(let timespan):
            if let interval = intervalSeconds(timespan) { return (interval, .second, false) }
            let components = timespan.dateComponents
            return (seconds(components), sizeOrder.first { (components.value(for: $0) ?? 0) != 0 } ?? .second, false)
        case .unitExpression(let expression):
            let identifier = expression.unit.identifier
            if inSum, identifier == .weekdays { return (expression.value * seconds(of: .weekday), .weekday, true) }
            guard let largest = component(identifier) ?? [UnitIdentifier.workhours: .hour, .weekdays: .day][identifier] ?? (rank(identifier) == 1 ? .second : nil) else { return nil }
            return (seconds(expression), largest, true)
        default:
            return nil
        }
    }

    /// Whole units toward zero from `start`, leading zeros dropped, down to the first unit that leaves no remainder;
    /// a zero total is `start` at 0, or nothing from weeks.
    /// Leading zero units stay only for a quotient (`3 days / 7` has `day: 0`); a sum drops them (`1 day - 3 hours` = `hour: 21`).
    /// A NaN total, from a division by an overflow, is zero (`3 days / 10^400` = 0 days); the split runs through dates from now
    /// (`split`), so a long total stops at the last date (`1 day 2 hours * 10^16` = 26.3333M weeks 1 day 8 hours 30 min).
    static func spread(_ total: Decimal, from start: Calendar.Component, leadingZeros: Bool = false, now: Date, carrying: Bool = false) -> DateComponents {
        var components = DateComponents()
        let units: [Calendar.Component] = [.weekOfYear, .day, .hour, .minute, .second]
        guard let first = units.firstIndex(of: start) else { return components }
        let split = split(total.isNaN ? 0 : total, units[first...], now: now, carrying: carrying)
        let values = units[first...].map { split.value(for: $0) ?? 0 }
        let nanosecond = split.nanosecond ?? 0
        let last = nanosecond != 0 ? values.count - 1 : values.lastIndex(where: { $0 != 0 }) ?? -1
        var started = leadingZeros
        for (offset, component) in units[first...].enumerated() where offset <= last {
            if values[offset] == 0, component == .weekOfYear || !started { continue }
            started = true
            components.setValue(values[offset], for: component)
        }
        if nanosecond != 0 { components.nanosecond = nanosecond }
        if total.isNaN || total == 0, start != .weekOfYear { components.setValue(0, for: start) }
        return components
    }

    /// A result whole in `largest` is that unit alone, uncapped, 0 past Int or NaN, weeks then nothing (`2 hours + 3.6e16 seconds`
    /// = `hour: 10000000000002`, `1 week - 7 days` = no component); the rest spread from weeks (`1 hour 30 minutes + 100000
    /// seconds` = 1 day 5 hours 16 min 40 s).
    static func wholeOrSpread(_ total: Decimal, largest: Calendar.Component, now: Date, carrying: Bool = false) -> DateComponents {
        let amount = total / seconds(of: largest)
        guard total.isNaN || ![.year, .month].contains(largest) && amount.isInteger else { return spread(total, from: .weekOfYear, now: now, carrying: carrying) }
        return whole(total.isNaN ? .nan : amount, of: largest)
    }

    /// `amount` of `largest` alone, 0 past Int or NaN, and nothing for 0 weeks.
    static func whole(_ amount: Decimal, of largest: Calendar.Component) -> DateComponents {
        var whole = DateComponents()
        if let count = amount.checkedInt, count != 0 || largest != .weekOfYear {
            whole.setValue(count, for: largest)
        } else if largest != .weekOfYear {
            whole.setValue(0, for: largest)
        }
        return whole
    }

    /// Dates run from Julian day 0 to 15,927,175,497,600 s after 2001.
    static let firstDate = Date(timeIntervalSinceReferenceDate: -211_845_067_200)
    static let lastDate = Date(timeIntervalSinceReferenceDate: 15_927_175_497_600)

    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    /// Seconds split through dates: now plus the binary seconds, within the first and last dates, read back from now in UTC, the
    /// nanoseconds rounded to the millisecond (`1/3 hours` = 20 min; `0.0005 s` is 0 on 18 March 2026). In a sum a millisecond rounded up
    /// to a whole second carries (`1 day 2 hours + -0.5 ms` = 1 day 2 hours on 18 March 2026); a conversion keeps it (`59.9995 s to
    /// timespan` = 60 s).
    static func split(_ seconds: Decimal, _ units: some Sequence<Calendar.Component>, now: Date, carrying: Bool = false) -> DateComponents {
        let value = Double("\(seconds)") ?? 0
        let end = min(max(now.addingTimeInterval(value.isNaN ? 0 : value), firstDate), lastDate)
        let set = Set(units).union([.nanosecond])
        var components = utc.dateComponents(set, from: now, to: end)
        guard let nanosecond = components.nanosecond else { return components }
        let rounded = NSDecimalNumber(decimal: (Decimal(nanosecond) / 1_000_000).rounded(0, .plain) * 1_000_000).intValue
        components.nanosecond = rounded
        if carrying, rounded.magnitude == 1_000_000_000, let carried = utc.date(byAdding: components, to: now) {
            components = utc.dateComponents(set, from: now, to: carried)
            components.nanosecond = 0
        }
        return components
    }

    /// Whole units from `start` down to the first unit that leaves no remainder.
    static func decomposed(_ total: Decimal, from start: Calendar.Component) -> DateComponents {
        var components = DateComponents()
        var remaining = total
        let units: [Calendar.Component] = [.day, .hour, .minute, .second]
        guard let first = units.firstIndex(of: start) else { return components }
        for component in units[first...] {
            let size = seconds(of: component)
            let amount = component == .second ? remaining.floored : (remaining / size).floored
            // Past Int the unit is 0 and the smaller ones are none (`Q1 / 1e-20` = 0 days).
            guard let whole = amount.checkedInt else {
                components.setValue(0, for: component)
                return components
            }
            components.setValue(whole, for: component)
            remaining -= amount * size
            if remaining == 0 { break }
        }
        if remaining > 0 { components.nanosecond = NSDecimalNumber(decimal: remaining.rounded(3, .plain) * 1_000_000_000).intValue }
        return components
    }
}

extension Calendar {
    /// Seconds into the day as the clock shows them, also after the clock has changed that day.
    func timeOfDay(_ date: Date) -> TimeInterval {
        let day = 86400.0
        let seconds = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: day) + TimeInterval(timeZone.secondsFromGMT(for: date))
        return (seconds + 2 * day).truncatingRemainder(dividingBy: day)
    }
}

extension Datestamp {
    var calendar: Calendar {
        var calendar = calendarEnvironment.calendar
        if let timezone { calendar.timeZone = timezone }
        return calendar
    }

    /// Seconds into the day, as written where the clock skips the time.
    var timeOfDay: TimeInterval { writtenTime ?? calendar.timeOfDay(date) }

    /// As `calendar`, but the machine's calendar.
    var machineCalendar: Calendar {
        var calendar = calendarEnvironment.machineCalendar
        if let timezone { calendar.timeZone = timezone }
        return calendar
    }

    func with(date: Date, type: DatestampType) -> Datestamp {
        var stamp = Datestamp(date: date, type: type, timezone: timezone, calendarEnvironment: calendarEnvironment)
        stamp.specialDayType = specialDayType
        stamp.dateFormatTemplate = dateFormatTemplate
        stamp.representedComponents = representedComponents
        stamp.debugZone = debugZone
        if isHoursAndMinutes { stamp.writtenTime = date == self.date ? writtenTime : calendar.timeOfDay(date) }
        stamp.isMovedClock = isMovedClock
        return stamp
    }

    /// A clock moved off today in the machine zone shows its date, by days or by time (`2024-03-04 - 22 hours 1 hr` = March 3,
    /// 2024 at 3:00 PM; on a UTC machine `5pm PST + 1 hour` and `5pm PST - 0 days`), even when its own zone keeps the day; one
    /// moved onto that today is a clock time again (`11pm PST - 1 day`).
    private func movedClock(to date: Date) -> Datestamp {
        let today = calendarEnvironment.machineCalendar.isDate(date, inSameDayAs: calendarEnvironment.now)
        var moved = with(date: date, type: today ? .clockTime : .dayMonthYearWithClockTimeDownToMinutes)
        moved.isMovedClock = true
        return moved
    }

    var hasClockTime: Bool {
        switch type {
        case .clockTime, .utcTime, .dayMonthYearWithClockTimeDownToMinutes, .dayMonthYearWithClockTimeDownToSeconds, .dayMonthYearWithClockTimeDownToSubSeconds,
             .weekdayWithClockTime, .now, .nowInTimezone, .unixTimestamp, .iso8601:
            true
        default:
            false
        }
    }

    /// The stamp moved to `date`, retyped by what the move added . Seconds added to a date without a clock show them (`today + 60 seconds`
    /// = March 18, 2026 at 12:01:00 PM).
    func moved(to date: Date, wholeDays: Bool, seconds: Decimal = 0, inSeconds: Bool = false, subSecond: Bool = false) -> Datestamp {
        if wholeDays {
            switch type {
            case .weekDay:
                let inWindow = DateFormatting.isInWeekWindow(date, now: calendarEnvironment.now, calendar: machineCalendar)
                return with(date: date, type: inWindow ? .weekDay : .dayMonthYearAndWeekday)
            case .clockTime:
                return movedClock(to: date)
            default:
                return with(date: date, type: type)
            }
        }
        switch type {
        case .clockTime:
            return movedClock(to: date)
        case _ where hasClockTime:
            return with(date: date, type: type)
        // Under a second a date without a clock moves as whole days do (`today + 500 ms` = today, `monday + 500 ms` = Monday,
        // March 23).
        case _ where subSecond:
            return moved(to: date, wholeDays: true)
        default:
            let wholeMinutes = (seconds / 60).isInteger
            return with(date: date, type: wholeMinutes && !inSeconds ? .clockTime : .dayMonthYearWithClockTimeDownToSeconds)
        }
    }
}

enum BusinessDays {
    /// Steps over weekends and holidays in either direction and lands on a workday; the start day never counts. Whole weeks are jumped.
    /// Past the first or last date a step stays put, so a count that reaches either end stops there.
    static func adding(_ count: Int, to date: Date, environment: CalendarEnvironment, calendar: Calendar) -> Date {
        guard count != 0 else { return date }
        var walk = Walk(date: date, environment: environment, calendar: calendar, direction: count > 0 ? 1 : -1)
        guard walk.advance() else { return date }
        var remaining = count.magnitude
        while true {
            remaining -= walk.leap(below: remaining)
            if isWorkday(walk.date, environment, calendar) { remaining -= 1 }
            if remaining == 0 { return walk.date }
            guard walk.advance() else { return walk.date }
        }
    }

    /// Workdays from `begin` up to, not including, `finish`; a finish past the last date counts up to it.
    static func count(from begin: Date, before finish: Date, environment: CalendarEnvironment, calendar: Calendar) -> Int {
        var walk = Walk(date: begin, environment: environment, calendar: calendar, direction: 1)
        var count: UInt = 0
        while walk.date < finish {
            count += walk.leap(below: .max, before: finish)
            if isWorkday(walk.date, environment, calendar) { count += 1 }
            guard walk.advance() else { break }
        }
        return Int(count)
    }

    static func isWorkday(_ date: Date, _ environment: CalendarEnvironment, _ calendar: Calendar) -> Bool {
        guard !calendar.isDateInWeekend(date) else { return false }
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return !environment.holidayLookup.holidays.contains(DateComponents(year: day.year, month: day.month, day: day.day))
    }

    /// Visits a day, then steps one day in `direction`.
    private struct Walk {
        var date: Date
        let environment: CalendarEnvironment
        let calendar: Calendar
        let direction: Int

        /// Steps one day; false at the first or last date, where a step returns the same date.
        mutating func advance() -> Bool {
            guard let next = calendar.date(byAdding: .day, value: direction, to: date), next != date else { return false }
            date = next
            return true
        }

        /// Jumps whole weeks whose visited days hold fewer than `remaining` workdays, landing no later than `finish`, and
        /// returns how many they hold, counted on the next seven days in the walk's direction. Days near either end of the calendar are left to single steps, and so is a
        /// daylight-saving gap holding the walk's clock time: a day step moves that clock on the gap day and it stays moved,
        /// where a jump over the day would not move it.
        mutating func leap(below remaining: UInt, before finish: Date? = nil) -> UInt {
            let margin: TimeInterval = 4000 * 86400
            let week: TimeInterval = 7 * 86400
            guard Timespans.firstDate.addingTimeInterval(margin) < date, date < Timespans.lastDate.addingTimeInterval(-margin) else { return 0 }
            let perWeek = UInt((0..<7).compactMap { calendar.date(byAdding: .day, value: $0 * direction, to: date) }.filter { !calendar.isDateInWeekend($0) }.count)
            let room = direction > 0 ? Timespans.lastDate.timeIntervalSince(date) : date.timeIntervalSince(Timespans.firstDate)
            var weeks = min((remaining - 1) / max(perWeek, 1), UInt((room - margin) / week))
            if let finish { weeks = min(weeks, UInt(max(0, min(finish, Timespans.lastDate).timeIntervalSince(date) / week - 1))) }
            if weeks > 0, let gap = clockGap(within: TimeInterval(weeks + 1) * week) {
                weeks = min(weeks, UInt(max(0, gap.timeIntervalSince(date).magnitude / week - 1)))
            }
            guard perWeek > 0, weeks > 0, let landing = landing(after: weeks),
                  let lastVisited = calendar.date(byAdding: .day, value: -direction, to: landing) else { return 0 }
            let weekdays = weeks * perWeek
            let holidays = holidays(from: min(date, lastVisited), through: max(date, lastVisited))
            guard holidays <= weekdays else { return 0 }
            date = landing
            return weekdays - holidays
        }

        /// The date `weeks` whole weeks on, or nil when Foundation moves the clock there, which day steps never do: a long add
        /// that lands beside an offset change can (Tehran `November 25 2016 11:30pm` back 13,993 days = August 5, 1978 at
        /// 12:00 AM, where day steps keep 11:30 PM).
        private func landing(after weeks: UInt) -> Date? {
            let clock: Set<Calendar.Component> = [.hour, .minute, .second]
            guard let landing = calendar.date(byAdding: .day, value: 7 * Int(weeks) * direction, to: date),
                  calendar.dateComponents(clock, from: landing) == calendar.dateComponents(clock, from: date) else { return nil }
            return landing
        }

        /// The daylight-saving gap nearest the walk, within `span` in its direction, whose skipped wall times hold the walk's
        /// clock time (`12:30 AM` on a midnight gap in São Paulo), or a repeated day, which day steps visit twice (Sitka
        /// 1867). Gaps it misses, and repeated hours, leave the clock alone.
        private func clockGap(within span: TimeInterval) -> Date? {
            let zone = calendar.timeZone
            let wall = date.timeIntervalSinceReferenceDate + TimeInterval(zone.secondsFromGMT(for: date))
            let clock = wall - (wall / 86400).rounded(.down) * 86400
            let (start, end) = direction > 0 ? (date, date.addingTimeInterval(span)) : (date.addingTimeInterval(-span), date)
            var cursor = start
            var nearest: Date?
            while let transition = zone.nextDaylightSavingTimeTransition(after: cursor), transition <= end {
                let before = TimeInterval(zone.secondsFromGMT(for: transition.addingTimeInterval(-1)))
                let skipped = TimeInterval(zone.secondsFromGMT(for: transition)) - before
                let gapStart = transition.timeIntervalSinceReferenceDate + before
                let firstClock = (gapStart / 86400).rounded(.down) * 86400 + clock
                let holdsClock = skipped > 0 && (gapStart..<gapStart + skipped).contains(firstClock < gapStart ? firstClock + 86400 : firstClock)
                if holdsClock || skipped <= -86400 {
                    nearest = transition
                    if direction > 0 { break }
                }
                cursor = transition
            }
            return nearest
        }

        /// Holidays on weekdays from `first` through `last`, both at the walk's clock time. A holiday matches by year, month
        /// and day without the era, as `isWorkday` does, so it is looked up in every era the span covers: a year before Christ,
        /// a Japanese era year (Reiwa 2026 for a typed 2026).
        private func holidays(from first: Date, through last: Date) -> UInt {
            let time = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
            var days = Set<Date>()
            for holiday in environment.holidayLookup.holidays {
                for era in calendar.component(.era, from: first)...calendar.component(.era, from: last) {
                    var components = holiday
                    components.era = era
                    components.hour = time.hour
                    components.minute = time.minute
                    components.second = time.second
                    components.nanosecond = time.nanosecond
                    guard let day = calendar.date(from: components), first <= day, day <= last, !calendar.isDateInWeekend(day) else { continue }
                    let read = calendar.dateComponents([.year, .month, .day], from: day)
                    if DateComponents(year: read.year, month: read.month, day: read.day) == holiday { days.insert(day) }
                }
            }
            return UInt(days.count)
        }
    }
}
