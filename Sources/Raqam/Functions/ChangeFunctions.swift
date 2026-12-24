import Foundation

/// Growth, decay and duration functions.
extension WordFunctionHandler {
    static var change: [WordFunctionHandler] {
        [
            WordFunctionHandler([.exponentialGrowth, .exponentialDecay]) { call in
                guard let amount = call[0].decimalValue, call.arguments.count >= 3 else { return .none }
                // The span stands before the rate (`100 after 3 years at 5% decay every year`) or after it (`100 losing 5% every year for 3 years`).
                let terms = call.arguments.dropFirst(), isSpanFirst = Finance.rate(call[1]) == nil && OperandKind(call[1].resolved) != .percentageRate
                guard let (rate, every) = Change.rate(Array(isSpanFirst ? terms.dropFirst() : terms.dropLast())) else { return .none }
                let value = Change.exponential(amount, elapsed: Change.seconds(isSpanFirst ? call[1] : call[call.arguments.count - 1]) ?? 0, rate: rate, every: every.seconds, decay: call.identifier == .exponentialDecay)
                return FinancialTerms.shaped(value, like: call[0])
            },
            WordFunctionHandler([.timeRequiredForExponentialChange]) { call in
                let arguments = call.arguments, count = arguments.count
                guard count >= 3 else { return .none }
                let rate: Decimal, every: Change.Interval, values: ArraySlice<WordFunctionArgument>
                if case .percentageRate(let percentageRate) = arguments[count - 1].functionArgument.resolved {
                    rate = percentageRate.percentage.decimalValue
                    every = Change.Interval(seconds: Change.converted(Decimal(floatLiteral: 1.0), from: percentageRate.perUnit, toCoefficient: 1), unit: percentageRate.perUnit)
                    values = arguments[..<(count - 1)]
                } else {
                    guard let percentage = Finance.rate(arguments[count - 2].functionArgument), let interval = Change.duration(arguments[count - 1]) else { return .none }
                    rate = percentage
                    let value = Change.whole(UnitExpression(value: interval.value, unit: interval.unit)).value
                    every = Change.Interval(seconds: Change.converted(value, from: interval.unit, toCoefficient: 1), unit: interval.unit)
                    values = arguments[..<(count - 2)]
                }
                guard let end = values.last?.functionArgument.decimalValue else { return .none }
                let start = values.count > 1 ? values[values.endIndex - 2].functionArgument.decimalValue ?? 0 : Decimal(floatLiteral: 1.0)
                guard Change.reaches(end, from: start, rate: rate, decays: Change.decays(call.prototypeExpression, rate: rate)) else { return .none }
                return .unitExpression(UnitExpression(value: Change.exponentialTime(start: start, end: end, rate: rate, every: every), unit: every.unit))
            },
            WordFunctionHandler([.growthOverExponentialChange]) { call in
                guard call.arguments.count == 4, let every = Change.duration(call.arguments[0]), let start = call[1].decimalValue,
                      let end = call[2].decimalValue, case .unitExpression(let span) = Change.written(call.arguments[3]) else { return .none }
                do throws(EvaluationError) {
                    return .percentage(Percentage(decimalValue: try Change.growthOver(every: every, start: start, end: end, over: span)))
                } catch {
                    return .error(error)
                }
            },
            WordFunctionHandler([.timeRequiredForLinearChange]) { call in
                var arguments = call.arguments
                var returnUnit: RaqamUnit?
                if let first = arguments.first, first.matchedToken.type == .unit, let unit = first.matchedToken.value?.unitValue {
                    returnUnit = unit
                    arguments.removeFirst()
                }
                let values = arguments.map { $0.functionArgument.spanned }
                let every = arguments.last.flatMap(Change.duration)
                let now = call.customization.clock()
                if values.count == 2, case .unitExpression(let data) = values[0], case .unitExpression(let speed) = values[1], speed.unit.unitType == .dataTransfer {
                    guard case .unitExpression(let time)? = UnitRelations.quotient(data, speed) else { return .none }
                    return .timespan(Timespan(dateComponents: Change.timespanComponents(time.value, time.unit, now: now)))
                }
                if values.count == 2, case .unitExpression(let amount) = values[0] {
                    let start = EvaluationResult.unitExpression(UnitExpression(value: 0, unit: amount.unit))
                    return Change.linear(start: start, end: values[0], growth: values[1], every: every, returnUnit: returnUnit, now: now)
                }
                guard values.count >= 3 else { return .none }
                return Change.linear(start: values[0], end: values[1], growth: values[2], every: every, returnUnit: returnUnit, now: now)
            },
            WordFunctionHandler([.timeAtMultiplier, .timeSavedAtMultiplier]) { call in
                guard case .unitExpression(let span) = Change.written(call.arguments[0]), let speed = call[1].decimalValue else { return .none }
                let compound = call.arguments[0].matchedToken.children.first?.type == .compoundUnitExpression
                return Change.timeAt(span, speed: speed, saved: call.identifier == .timeSavedAtMultiplier, compound: compound, now: call.customization.clock())
            },
        ]
    }
}

/// The arithmetic of the change functions.
enum Change {
    struct Interval {
        let seconds: Decimal
        let unit: RaqamUnit
    }

    /// `((v * c_from + k) - k) / c_to`.
    static func converted(_ value: Decimal, from unit: RaqamUnit, toCoefficient coefficient: Decimal) -> Decimal {
        ((value * unit.converter.coefficient + unit.converter.constant) - unit.converter.constant) / coefficient
    }

    static func converted(_ seconds: Decimal, to unit: RaqamUnit) -> Decimal {
        ((seconds * 1 + 0) - 0) / unit.converter.coefficient
    }

    /// A span with a part of a second counts it too (`50 after 0.1 years at 200% growth every month` = 186.8596409423).
    static func seconds(_ value: EvaluationResult) -> Decimal? {
        if case .timespan(let span) = value.resolved, span.dateComponents.nanosecond != nil { return Timespans.seconds(span.dateComponents) }
        guard case .unitExpression(let expression) = value.spanned, expression.unit.unitType == .duration else { return nil }
        return converted(whole(expression).value, from: expression.unit, toCoefficient: 1)
    }

    /// An elapsed span or a time-required period in milliseconds counts whole ones (`50 after 3.7 ms at 200% growth every
    /// ms` = 4,050, `time from 20 to 30 at 5% every 3.7 ms` = 33.2415448901 ms); nanoseconds and microseconds stay exact
    /// (`500 after 2 nanoseconds at 50% decay every seconds` = 499.9999993069), and so does a growth period (zh `每 0.5
    /// 毫秒 增长率 从 20 到 30 经过 3 years`).
    static func whole(_ expression: UnitExpression) -> UnitExpression {
        expression.unit.identifier == .milliseconds ? UnitExpression(value: expression.value.rounded(0, .plain), unit: expression.unit) : expression
    }

    /// A span as written: one duration keeps its unit as written (`over 99.99 hours`, `every 0.5 years`, de `alle 2 Jahre` =
    /// `Jahr`, ko `매 3 년` = `년`, ja `毎 3 週` = `週`); a compound one is its amount in its largest unit (`every 2 months
    /// 3 days` = 2.0985626283 months).
    static func written(_ argument: WordFunctionArgument) -> EvaluationResult {
        let token = argument.matchedToken
        if token.type == .timespan, case .unitExpression(let expression)? = (token.value ?? token.children.first?.value)?.resolved,
           expression.unit.unitType == .duration {
            return .unitExpression(expression)
        }
        if case .timespan(let span) = argument.functionArgument.resolved,
           let largest = Timespans.order.first(where: { (span.dateComponents.value(for: $0) ?? 0) != 0 }), let unit = Timespans.unit(largest) {
            return .unitExpression(UnitExpression(value: CurrencyArithmetic.ratio(Timespans.seconds(span.dateComponents), Timespans.seconds(of: largest)), unit: unit.unit))
        }
        return argument.functionArgument.spanned
    }

    /// An `every` interval: a duration amount, or one of a bare duration unit.
    static func duration(_ argument: WordFunctionArgument) -> (value: Decimal, unit: RaqamUnit)? {
        if case .unitExpression(let expression) = written(argument), expression.unit.unitType == .duration { return (expression.value, expression.unit) }
        if argument.matchedToken.type == .unit, let unit = argument.matchedToken.value?.unitValue, unit.unitType == .duration { return (Decimal(floatLiteral: 1.0), unit) }
        return nil
    }

    /// `p% every E` or `p%/unit`: the rate and the interval it applies to.
    static func rate(_ arguments: [WordFunctionArgument]) -> (Decimal, Interval)? {
        guard let first = arguments.first else { return nil }
        if case .percentageRate(let rate) = first.functionArgument.resolved {
            return (rate.percentage.decimalValue, Interval(seconds: converted(Decimal(floatLiteral: 1.0), from: rate.perUnit, toCoefficient: 1), unit: rate.perUnit))
        }
        guard let rate = Finance.rate(first.functionArgument), arguments.count >= 2, let every = duration(arguments[arguments.count - 1]) else { return nil }
        return (rate, Interval(seconds: converted(every.value, from: every.unit, toCoefficient: 1), unit: every.unit))
    }

    static func growthOver(every: (value: Decimal, unit: RaqamUnit), start: Decimal, end: Decimal, over span: UnitExpression) throws(EvaluationError) -> Decimal {
        let interval = converted(every.value, from: every.unit, toCoefficient: span.unit.converter.coefficient)
        var exponent = interval, degree = span.value
        if Decimal(80) < span.value {
            exponent = interval / Decimal(integerLiteral: 1000000)
            degree = span.value / Decimal(integerLiteral: 1000000)
        }
        let power = Arithmetic.power(end / start, exponent)
        guard power.isFinite else { return 0 }
        let root = try MathFunctions.root(power, degree: degree)
        guard root.isFinite else { return 0 }
        return root - Decimal(floatLiteral: 1.0)
    }

    static func exponential(_ amount: Decimal, elapsed: Decimal, rate: Decimal, every: Decimal, decay: Bool) -> Decimal {
        var rate = rate
        if decay { rate.negate() }
        return amount * Arithmetic.power(Decimal(integerLiteral: 1) + rate, elapsed / every)
    }

    private static let growthWords: Set<Substring> = ["growth", "wachstum", "crecimiento", "croissance", "crescita", "增长"]
    private static let decayWords: Set<Substring> = ["decay", "decadencia", "décroissance"]

    /// The direction a line states with a word or a negative rate; nil when it states none (`at 10% every year`).
    static func decays(_ prototypeExpression: String, rate: Decimal) -> Bool? {
        let words = Set(prototypeExpression.split(separator: " "))
        if rate < 0 || !words.isDisjoint(with: decayWords) { return true }
        return words.isDisjoint(with: growthWords) ? nil : false
    }

    /// Growth never comes to a smaller target, decay never to a larger one, and neither to zero or the other sign; at 0% nothing
    /// changes.
    static func reaches(_ end: Decimal, from start: Decimal, rate: Decimal, decays: Bool?) -> Bool {
        if start == end { return true }
        guard rate != 0, start != 0, end != 0, (start < 0) == (end < 0) else { return false }
        return decays.map { $0 == (abs(end) < abs(start)) } ?? true
    }

    /// `log(end / start) / log(1 ± p)` intervals, in the interval's unit; the sign of p follows the direction, and a negative p has it
    /// already (`time from 30 to 20 at -10% every year` = 3.8483591844 years).
    static func exponentialTime(start: Decimal, end: Decimal, rate: Decimal, every: Interval) -> Decimal {
        var rate = rate
        if rate > 0, end < start { rate.negate() }
        return converted(MathFunctions.logarithm(end / start, base: Decimal(integerLiteral: 1) + rate) * every.seconds, to: every.unit)
    }

    /// `(end - start) / growth per second`, shown in the return unit. The growth is a difference, so its unit
    /// converts without the zero point of a temperature scale (`20 F to 30 F at 2 F/day` = 5 days).
    static func linear(start: EvaluationResult, end: EvaluationResult, growth: EvaluationResult, every: (value: Decimal, unit: RaqamUnit)?,
                       returnUnit: RaqamUnit?, now: Date) -> EvaluationResult {
        guard let startBase = base(start), let endBase = base(end) else { return .none }
        let perSecond: Decimal, rateUnit: RaqamUnit
        switch growth {
        case .decimalRate(let rate):
            perSecond = rate.value / rate.perUnit.converter.coefficient
            rateUnit = rate.perUnit
        case .unitRate(let rate):
            guard let numerator = rate.ofUnit else { return .none }
            perSecond = rate.value * numerator.converter.coefficient / rate.perUnit.converter.coefficient
            rateUnit = rate.perUnit
        default:
            guard let amount = growth.unitExpressionValue?.baseValue ?? growth.decimalValue, let every else { return .none }
            perSecond = amount / converted(every.value, from: every.unit, toCoefficient: 1)
            rateUnit = every.unit
        }
        let unit = returnUnit ?? rateUnit
        let value = converted((endBase - startBase) / perSecond, to: unit)
        if returnUnit != nil { return .unitExpression(UnitExpression(value: value, unit: unit)) }
        return .timespan(Timespan(dateComponents: timespanComponents(value, unit, now: now)))
    }

    /// `T / N` or `T - T / N` in T's unit (a compound span in its largest: `2 hours 30 min at 1.25x` = 2 hours): a timespan
    /// when that splits into two or more components. Years and months take `T × (1 / N)`: a whole share of a whole span stays
    /// in the unit (`4 years at 2x` = 2 years, `time saved 4 months at 2x` = 2 months; `2.5 years at 2.5x` = 52 weeks 1 day
    /// 5 hours 49 min 12 s, a fractional span as written always splits; `2 years 6 months at 0.5x` = 5 years), any other is
    /// a timespan, split into weeks and less unless whole, the saved part to 30 places (`3 years at 3x` = 52 weeks 1 day 5
    /// hours 49 min 12 s, `time saved 6 years at 3x` = `year: 4`).
    static func timeAt(_ span: UnitExpression, speed: Decimal, saved: Bool, compound: Bool = false, now: Date) -> EvaluationResult {
        if [.years, .months].contains(span.unit.identifier), speed != 0 {
            let quotient = span.value / speed
            let value = saved ? (span.value - quotient).rounded(30, .plain) : quotient
            let whole = compound || span.value.rounded(0, .plain) == span.value
            if whole, quotient.rounded(0, .plain) == quotient { return .unitExpression(UnitExpression(value: value, unit: span.unit)) }
            return .timespan(Timespan(dateComponents: timespanComponents(value, span.unit, now: now, splits: !whole)))
        }
        let quotient = span.value / speed
        let value = saved ? span.value - quotient : quotient
        let components = timespanComponents(value, span.unit, now: now)
        let counted: [Calendar.Component] = timespanOrder + [.month, .year]
        guard counted.filter({ components.value(for: $0) != nil }).count > 1 else { return .unitExpression(UnitExpression(value: value, unit: span.unit)) }
        return .timespan(Timespan(dateComponents: components))
    }

    private static func base(_ value: EvaluationResult) -> Decimal? {
        switch value {
        case .unitExpression(let expression): expression.value * expression.unit.converter.coefficient + expression.unit.converter.constant
        default: value.decimalValue
        }
    }

    static let timespanOrder: [Calendar.Component] = [.weekOfYear, .day, .hour, .minute, .second, .nanosecond]

    /// UnitExpression.timespan: one component when the amount is whole in a calendar unit, otherwise the seconds split into weeks ...
    /// nanoseconds (milliseconds rounded), with zeros at both ends dropped. `splits` always splits (`1 hour 30 min is 20% of what` = 7
    /// hours 30 min).
    static func timespanComponents(_ value: Decimal, _ unit: RaqamUnit, now start: Date, splits: Bool = false) -> DateComponents {
        let components: [UnitIdentifier: Calendar.Component] = [
            .seconds: .second, .minutes: .minute, .hours: .hour, .days: .day, .weeks: .weekOfYear, .months: .month, .years: .year, .nanoseconds: .nanosecond,
        ]
        if !splits, let component = components[unit.identifier], value.isNaN || value.rounded(0, .plain) == value {
            var single = DateComponents()
            single.setValue(value.isNaN ? 0 : value.roundedInt ?? 0, for: component)
            return trimmed(single)
        }
        let seconds = converted(value, from: unit, toCoefficient: 1)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var split = calendar.dateComponents(Set(timespanOrder), from: start, to: Date(timeInterval: Double(seconds.description) ?? .nan, since: start))
        if let nanoseconds = split.nanosecond, nanoseconds != 0 {
            let milliseconds = (Decimal(nanoseconds) * Decimal(sign: .plus, exponent: -9, significand: 1)) / Decimal(sign: .plus, exponent: -3, significand: 1)
            let back = (milliseconds.rounded(0, .plain) * Decimal(sign: .plus, exponent: -3, significand: 1)) / Decimal(sign: .plus, exponent: -9, significand: 1)
            split.nanosecond = back.rounded(0, .plain).roundedInt ?? 0
        }
        return trimmed(split)
    }

    /// Zeros before the first and after the last set component of weeks ... nanoseconds go; inner zeros stay.
    private static func trimmed(_ components: DateComponents) -> DateComponents {
        let values = timespanOrder.map { components.value(for: $0) }
        let kept = values.indices.filter { values[$0] != 0 }
        var result = DateComponents()
        if let first = kept.first, let last = kept.last {
            for index in first...last { result.setValue(values[index], for: timespanOrder[index]) }
        }
        for component in [Calendar.Component.era, .year, .month, .weekday, .weekdayOrdinal, .quarter, .weekOfMonth, .yearForWeekOfYear] {
            if let value = components.value(for: component) { result.setValue(value, for: component) }
        }
        return result
    }
}

extension EvaluationResult {
    /// A time span slot holds a `Timespan`; these functions read it as an amount of its smallest unit (`3 years`).
    var spanned: EvaluationResult {
        if case .timespan = resolved { return UnitWordFunctions.amount(resolved) }
        return resolved
    }
}
