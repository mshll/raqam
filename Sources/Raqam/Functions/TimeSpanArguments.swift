import Foundation

/// Time span arguments of the general and percentage functions. Each span counts as its leading amount: the span itself when it is a whole
/// number of one calendar unit, otherwise its seconds in its largest component (`0.5 weeks` = 3 days 12 hours is 3.5 days, `7.5 days` is
/// 7.5 days, `90 ms` is 0.09 s). The handler runs on the plain amounts in the largest leading unit, and the function's form shows the
/// result in it.
enum SpanForm {
    /// Always a time span; a whole amount stays one component (`50% of 2 years` = 1 year, `20% of 0.5 s` = 0.1 s). A
    /// sub-second span counts unrounded (`50% of 2.5 ms` = 0.001 s).
    case percentage
    /// A unit expression when the leading unit is seconds, months or years and the result has at most one component
    /// (`half of 2 years` = 1 year, `half of 1000 ms` = 0.5 s); otherwise one component when whole, a leading zero below
    /// one minute, hour or day (`half of 1 hour` = 0 hours 30 min), else split (`2 weeks divided by 2` = 1 week).
    case division
    /// The winning span, a zero kept (`lesser of 0.5 ms and 1.5 ms` = 0 s).
    case kept
    /// The plain-number handler on the amount, in seconds (`round 90 min to nearest 7` = 1 min 31 s).
    case plain
    /// The leading unit kept: a unit expression with one component, else a time span (`remainder of 1.5 min divided by 7`
    /// = 1 min 30 s).
    case remainder
}

extension WordFunctionHandler {
    static let spanForms: [FunctionIdentifier: SpanForm] = [
        .halfOf: .division, .dividedBy: .division, .midpoint: .division, .isPercentOfWhat: .division, .isPercentOfWhatClassic: .division,
        .isPercentOffWhat: .division, .isPercentOffWhatClassic: .division, .percentOf: .percentage, .percentOff: .percentage,
        .percentOn: .percentage, .isPercentOnWhat: .percentage, .isPercentOnWhatClassic: .percentage, .lesserOf: .kept, .greaterOf: .kept,
        .roundXToNearestY: .plain, .roundUpXToNearestY: .plain, .roundDownXToNearestY: .plain, .clamp: .plain, .remainder: .remainder,
    ]

    var spanning: WordFunctionHandler {
        let evaluate = evaluate, form = identifiers.lazy.compactMap { Self.spanForms[$0] }.first
        return WordFunctionHandler(identifiers) { call in
            let now = call.customization.clock()
            let leads = call.arguments.map { SpanLead($0, rounded: form != .percentage, now: now) }
            guard let unit = leads.compactMap({ $0?.component }).max(by: { Timespans.seconds(of: $0) < Timespans.seconds(of: $1) }) else { return evaluate(call) }
            if Self.voided.contains(call.identifier) { return .none }
            if call.identifier == .percentageRuleOfThree {
                let arguments = zip(call.arguments, leads).map { $1 == nil ? $0 : WordFunctionArgument(matchedToken: $0.matchedToken, functionArgument: .none) }
                return evaluate(WordFunctionCall(identifier: call.identifier, prototypeExpression: call.prototypeExpression, arguments: arguments, token: call.token, evaluator: call.evaluator))
            }
            guard let form, Self.fits(form, call, leads) else { return Self.legacySpanning(call, evaluate) }
            if [.percentOf, .percentOff, .percentOn].contains(call.identifier), call.values.contains(where: \.resolved.isFraction) { return .none }
            if let span = Self.spanPercentage(call, evaluate, now: now) { return span }
            if let span = Self.nanoseconds(call, leads) ?? Self.spanFirstOff(call, leads, now: now) ?? Self.partialMilliseconds(call, leads, now: now) { return span }
            // Bounds that are spans too are read in the clamped span's unit (`clamp 2 hours between 1 hour and 90 min` = 1 hour 30 min).
            let clamped = call.identifier == .clamp && !leads.contains { $0 == nil } ? leads.first??.component : nil
            let scale = clamped ?? (form == .plain ? .second : unit)
            let arguments = zip(call.arguments, leads).map { argument, lead in
                lead.map { WordFunctionArgument(matchedToken: argument.matchedToken, functionArgument: .decimal(form == .plain && clamped == nil ? $0.value : $0.value(in: scale))) } ?? argument
            }
            let result = evaluate(WordFunctionCall(identifier: call.identifier, prototypeExpression: call.prototypeExpression, arguments: arguments, token: call.token, evaluator: call.evaluator))
            guard let value = result.decimalValue, !result.isPercentage else { return result }
            if form == .kept, value != 0, let winner = leads.lazy.compactMap({ $0 }).first(where: { $0.value(in: unit) == value }) {
                return .timespan(Timespan(dateComponents: winner.components))
            }
            let shown = SpanLead.shown(value, scale, form, now: now)
            if call.identifier == .midpoint, leads.contains(where: { $0 == nil }), case .timespan(let span) = shown {
                return .timespan(Timespan(dateComponents: span.dateComponents, allowsOtherComponentsWhenFormatted: false))
            }
            return shown
        }
    }

    /// `X off` / `X on` a span with a part of a second (a compound one too, in a bracket, variable or line as well: `12.5% off 1 min 0.5 s` = 60.5 s - 7.563 s =
    /// 52.937 s, `50% off 1 hour 0.0025 s` = 30 min 0.001 s) adds the share to the written span in whole milliseconds, each
    /// measured by a trip from now and back, so a half millisecond falls either way (`20% off 1.5 ms` = 2 ms - 0 ms, `20% on
    /// 2.5 ms` = 3 ms + 0 ms, `50% off 3 ms` = 1 ms, `12.5% off 1.5 sec` = 1.312 s, `50% off 1.0025 s` = 1.003 s - 0.501 s,
    /// `50% off 1.0035 s` = 1.003 s - 0.502 s, `200% off 1.0005 s` = 1 s - 2.001 s, ko `3 ms 에서 50% 할인` = 0.001 s). A span
    /// and a share under a second stay in nanoseconds (`100% on 0.5025 s` = `nanosecond: 1006000000`; `200% on 0.5025 s` =
    /// 1 s 508 ms). `on` with the span in the first slot reads the share as the base: the rounded share times one
    /// plus the rate (ko `3 ms 에 200% 추가` = 6 ms × 3 = 0.018 s, `3 ms 에 90% 추가` = 3 ms × 1.9 = 0.006 s; `off` is
    /// spanFirstOff); a share that rounds to nothing is `second: 0` (`1.5 ms 에 10% 추가`), and the scaled share is never kept
    /// in nanoseconds (`0.25 s 에 200% 추가` = 1 s 500 ms). A zero keeps the largest component of the measured span (`100%
    /// off 3 ms` = `nanosecond: 0`, `100% off 1.5 s` and `20% off 0.5 ms` = `second: 0`). Spans written in nanoseconds are
    /// `nanoseconds`.
    private static func partialMilliseconds(_ call: WordFunctionCall, _ leads: [SpanLead?], now: Date) -> EvaluationResult? {
        guard [.percentOff, .percentOn].contains(call.identifier), let index = leads.firstIndex(where: { $0 != nil }), let raw = leads[index],
              case let compound = OperandKind(call.arguments[index].functionArgument.resolved) == .timespan && (raw.components.nanosecond ?? 0) != 0, raw.component == .second || compound,
              case let written = compound ? Timespans.seconds(raw.components) : Self.writtenSeconds(call.arguments[index]) ?? raw.value, !written.isInteger,
              case let nano = Self.writtenUnit(call.arguments[index]) == .nanoseconds, !nano || written == raw.value,
              let rate = call.values.lazy.compactMap(WordFunctionHandler.fraction).first else { return nil }
        let seconds = UnitIdentifier.seconds.unit
        let part = Change.timespanComponents(rate * written, seconds, now: now)
        let share = Timespans.seconds(part)
        let span = nano ? SpanLead(call.arguments[index], rounded: true, now: now)?.components ?? DateComponents()
            : compound ? raw.components : Change.timespanComponents(written, seconds, now: now)
        let whole = Timespans.seconds(span)
        let scaled = !call[0].resolved.isPercentage && (share != 0 || !nano)
        let total = switch call.identifier {
        case _ where scaled: Timespans.seconds(Change.timespanComponents(share * (1 + rate), seconds, now: now))
        case .percentOff: whole - share
        default: whole + share
        }
        let largest: Calendar.Component = scaled ? .second : Timespans.order.first { (span.value(for: $0) ?? 0) != 0 } ?? .second
        guard total != 0 else {
            var zero = DateComponents()
            zero.setValue(0, for: largest)
            return .timespan(Timespan(dateComponents: zero))
        }
        guard !scaled, !nano, largest == .nanosecond, Timespans.order.allSatisfy({ $0 == .nanosecond || part.value(for: $0) == nil }) else {
            return .timespan(Timespan(dateComponents: Change.timespanComponents(total, seconds, now: now, splits: compound)))
        }
        return .timespan(Timespan(dateComponents: DateComponents(nanosecond: (total * 1_000_000_000).roundedInt)))
    }

    /// A span written in nanoseconds. `of`, and `off` or `on` with the share first and a whole span, are exact arithmetic
    /// in them: a whole result is that many nanoseconds, any other or a zero rate is empty (`50% of 500 ns` = `nanosecond:
    /// 250`, `100% off 500 ns` = `nanosecond: 0`, `150% off 500 ns` = `nanosecond: -250`, `200% of 2.5 ns` = `nanosecond: 5`;
    /// `12.5% of 500 ns`, `10% off 7 ns` and `0% off 7 ns` are empty). Otherwise a whole share is empty and any other share
    /// is `second: 0`, as is a share that comes to nothing at the rate (`200% on 2.5 ns` and ko `500 ns 에 25% 추가` are empty;
    /// `10% off 2.5 ns`, `0% on 2.5 ns`, ko `7 ns 에서 10% 할인`, `7 ns 에서 100% 할인` and `500 ns 에 12.5% 추가` are `second: 0`).
    private static func nanoseconds(_ call: WordFunctionCall, _ leads: [SpanLead?]) -> EvaluationResult? {
        guard [.percentOf, .percentOff, .percentOn].contains(call.identifier), let index = leads.firstIndex(where: { $0 != nil }),
              let written = written(call.arguments[index]), written.unit.identifier == .nanoseconds,
              let rate = call.values.lazy.compactMap(WordFunctionHandler.fraction).first else { return nil }
        let share = rate * written.value
        guard call.identifier == .percentOf || call[0].resolved.isPercentage && written.value.isInteger else {
            let empty = share.isInteger && share * (call.identifier == .percentOff ? 1 - rate : 1 + rate) != 0
            return .timespan(Timespan(dateComponents: empty ? DateComponents() : DateComponents(second: 0)))
        }
        let total = switch call.identifier {
        case .percentOf: share
        case .percentOff: written.value - share
        default: written.value + share
        }
        guard rate != 0, total.isInteger, let count = total.roundedInt else { return .timespan(Timespan(dateComponents: DateComponents())) }
        return .timespan(Timespan(dateComponents: DateComponents(nanosecond: count)))
    }

    /// `off` with the span first (ko `S 에서 P% 할인`) is the share, measured by a trip, times one minus the rate, shown in the
    /// span's leading unit: `1 min 0.5 s 에서 12.5% 할인` = 7.563 s × 0.875 = 6.618 s, `1.0025 s 에서 50% 할인` = 0.501 s × 0.5
    /// = 0.25 s, `2 hours 에서 10% 할인` = 10 min 48 s, `3 days 에서 200% 할인` = `day: -6`; a zero keeps the unit (`1 min 에서 100%
    /// 할인` = `minute: 0`, `1.5 ms 에서 10% 할인` = `second: 0`).
    private static func spanFirstOff(_ call: WordFunctionCall, _ leads: [SpanLead?], now: Date) -> EvaluationResult? {
        guard call.identifier == .percentOff, !call[0].resolved.isPercentage, let lead = leads.lazy.compactMap({ $0 }).first,
              let rate = call.values.lazy.compactMap(WordFunctionHandler.fraction).first else { return nil }
        let unit = (Timespans.unit(lead.component) ?? .seconds).unit
        let share = Timespans.seconds(Change.timespanComponents(rate * lead.value(in: .second), UnitIdentifier.seconds.unit, now: now, splits: true))
        let total = share * (1 - rate) / Timespans.seconds(of: lead.component)
        guard total != 0 else {
            var zero = DateComponents()
            zero.setValue(0, for: lead.component)
            return .timespan(Timespan(dateComponents: zero))
        }
        return .timespan(Timespan(dateComponents: Change.timespanComponents(total, unit, now: now)))
    }

    /// `P% of`, `off` and `on` a timespan (a compound, a bracket, a variable, a span between dates) are the span's own
    /// arithmetic: `S * P%`, `S - S * P%`, `S * P% + S` (`200% off 1 hour 9223372036854775807 ms` = 1 hour, `1e37% on 1 week
    /// 1 day` = 26.3333M weeks 1 day 8 hours 30 min, `1e15% of 1 hour 30 minutes` = `hour: 15000000000000`). A written amount
    /// is share-first: the share in the written unit and the amount each become a span, then add or subtract (`10% on 1e19
    /// days` = `day: 1000000000000000000`, `1e37% on 1 week` = 1 week).
    private static func spanPercentage(_ call: WordFunctionCall, _ evaluate: (WordFunctionCall) -> EvaluationResult, now: Date) -> EvaluationResult? {
        guard [.percentOf, .percentOff, .percentOn].contains(call.identifier), call.arguments.count == 2, case .percentage(let rate) = call[0].resolved else { return nil }
        let argument = call.arguments[1]
        let amount: UnitExpression
        switch argument.functionArgument.resolved {
        case .timespan:
            guard argument.matchedToken.children.first?.type == .unitExpression, let expression = written(argument) else { return evaluate(call) }
            amount = expression
        case .unitExpression(let expression) where argument.matchedToken.type == .timespan && expression.unit.unitType == .duration: amount = expression
        default: return nil
        }
        guard !Self.subSecond.contains(amount.unit.identifier) else { return nil }
        let span = { (value: Decimal) in EvaluationResult.timespan(Timespan(dateComponents: Self.amountComponents(value, amount.unit, now: now))) }
        let share = span(amount.value * rate.decimalValue)
        return switch call.identifier {
        case .percentOf: share
        case .percentOff: Operation.binary(.subtractionOperator, span(amount.value), share, in: call.customization)
        default: Operation.binary(.additionOperator, share, span(amount.value), in: call.customization)
        }
    }

    /// An amount as a span: a whole one is its unit alone, 0 past Int, no weeks for 0 (`1e37% of 1 week` = no component);
    /// a workday is a workday part.
    private static func amountComponents(_ value: Decimal, _ unit: RaqamUnit, now: Date) -> DateComponents {
        if let component = Timespans.component(unit.identifier) ?? (unit.identifier == .weekdays ? .weekday : nil), value.isNaN || value.isInteger {
            return Timespans.whole(value, of: component)
        }
        return Change.timespanComponents(value, unit, now: now)
    }

    private static let subSecond: Set<UnitIdentifier> = [.seconds, .milliseconds, .microseconds, .nanoseconds, .picoseconds]

    private static func writtenSeconds(_ argument: WordFunctionArgument) -> Decimal? {
        written(argument).map(Timespans.seconds)
    }

    private static func writtenUnit(_ argument: WordFunctionArgument) -> UnitIdentifier? {
        written(argument)?.unit.identifier
    }

    private static func written(_ argument: WordFunctionArgument) -> UnitExpression? {
        guard case .unitExpression(let expression)? = argument.matchedToken.children.first?.value?.resolved, expression.unit.unitType == .duration else { return nil }
        return expression
    }

    /// Rounding up, down or to decimal places is none on a span (`round 90 min up`, `round 1.25 hours to 1 dp`); in the
    /// rule of three a span has no value, like a number word (`if 30 min is 20%, what is 50%` none, `… what is 60` = 20%).
    /// lesser and greater give the winning span as written (`greater of 90 min and 1 hour` = `minute: 90`), and a
    /// midpoint with a plain number does not allow other components (`midpoint between 3 and 2 weeks`).
    private static let voided: Set<FunctionIdentifier> = [.roundXUp, .roundXDown, .roundXToDP]

    /// The forms read a span as the subject: the first argument of round and clamp, the dividend alone of `divided by` a number,
    /// one side of remainder (`remainder of 21 divided by 7 weeks` = 0 weeks), both sides of lesser and greater. Other
    /// shapes take the legacy path (`21 divided by 7 weeks` = 3/week, `2 weeks divided by 1 week` = 2, `round 21 to
    /// nearest 7 weeks` = 21, `lesser of 3 and 2 weeks` = 2).
    private static func fits(_ form: SpanForm, _ call: WordFunctionCall, _ leads: [SpanLead?]) -> Bool {
        switch form {
        case .kept: !leads.contains { $0 == nil }
        case .plain: leads.first.map { $0 != nil } ?? false
        case .remainder: leads.contains { $0 == nil }
        case .division where call.identifier == .dividedBy:
            leads.first.map { $0 != nil } ?? false && leads.dropFirst().allSatisfy { $0 == nil } && !Self.unitOperands.contains(OperandKind(call[1].resolved))
        case .division, .percentage: true
        }
    }

    private static let quotients: Set<FunctionIdentifier> = [.isWhatPercentOf, .xOfY, .xOutOfY]

    private static func quotientAmount(_ value: EvaluationResult) -> EvaluationResult {
        guard case .timespan(let span) = value.resolved else { return value.spanned }
        if let seconds = Timespans.intervalSeconds(span) { return .unitExpression(UnitExpression.with(unit: .seconds, and: seconds)) }
        return Timespans.unitAmount(span.dateComponents).map { .unitExpression($0.calendarDays) } ?? value.spanned
    }

    private static let unitOperands: Set<OperandKind> = [.unitExpression, .currency, .unitRate, .decimalRate, .percentageRate]

    /// Beside an amount, money or a rate a span counts in its largest unit, as `/` and `*` read it (`$3k divided by 1h30m` = $2,000.00/hour,
    /// `1h30m multiplied by $20` = $30.00, `45 s divided by 2 ft` = 22.5 s/foot).
    private static func scalesUnits(_ call: WordFunctionCall) -> Bool {
        [.dividedBy, .multipliedBy].contains(call.identifier) && call.values.contains { OperandKind($0.resolved) != .timespan }
    }

    /// Functions without a form compute on the span's amount; a duration comes back split.
    private static func legacySpanning(_ call: WordFunctionCall, _ evaluate: (WordFunctionCall) -> EvaluationResult) -> EvaluationResult {
        let amount: (EvaluationResult) -> EvaluationResult = if quotients.contains(call.identifier) {
            quotientAmount
        } else if scalesUnits(call) {
            { UnitWordFunctions.amount($0.resolved, largest: true) }
        } else {
            { $0.spanned }
        }
        let arguments = call.arguments.map { WordFunctionArgument(matchedToken: $0.matchedToken, functionArgument: amount($0.functionArgument)) }
        let result = evaluate(WordFunctionCall(identifier: call.identifier, prototypeExpression: call.prototypeExpression, arguments: arguments, token: call.token, evaluator: call.evaluator))
        guard case .unitExpression(let amount) = UnitWordFunctions.amount(result), amount.unit.unitType == .duration else { return result }
        return .timespan(Timespan(dateComponents: Change.timespanComponents(amount.value, amount.unit, now: call.customization.clock(), splits: true)))
    }
}

struct SpanLead {
    let value: Decimal
    let component: Calendar.Component
    let components: DateComponents

    private static let calendarUnits: [Calendar.Component] = [.second, .minute, .hour, .day, .weekOfYear, .month, .year]

    /// A sub-second amount in a time span slot is a span of whole milliseconds unless `rounded` is off (`half of 2.5 ms`
    /// = 0.0015 s).
    init?(_ argument: WordFunctionArgument, rounded: Bool, now: Date) {
        let components: DateComponents
        var interval: Decimal?
        switch argument.functionArgument.resolved {
        case .timespan where !rounded && Self.writtenDuration(argument)?.unit.identifier == .seconds:
            (value, component, self.components) = (Timespans.seconds(Self.writtenDuration(argument)!), .second, DateComponents())
            return
        case .timespan(let span): (components, interval) = (span.dateComponents, Timespans.intervalSeconds(span))
        case .unitExpression(let expression) where argument.matchedToken.type == .timespan && expression.unit.unitType == .duration:
            guard rounded else {
                (value, component, self.components) = (Timespans.seconds(expression), .second, DateComponents())
                return
            }
            components = Change.timespanComponents(expression.value, expression.unit, now: now)
        default: return nil
        }
        self.components = components
        let set = Self.calendarUnits.filter { components.value(for: $0) != nil }
        if set.count == 1, components.nanosecond == nil, (components.weekday ?? 0) == 0, interval == nil, let value = components.value(for: set[0]) {
            (self.value, component) = (Decimal(value), set[0])
            return
        }
        let unit = Self.calendarUnits.last { (components.value(for: $0) ?? 0) != 0 } ?? .second
        (value, component) = ((interval ?? Timespans.seconds(components)) / Timespans.seconds(of: unit), unit)
    }

    /// A share of seconds reads them as written, not the milliseconds the timespan keeps (`10% of 2.0045 s` = 0.2 s).
    private static func writtenDuration(_ argument: WordFunctionArgument) -> UnitExpression? {
        guard argument.matchedToken.type == .timespan, case .unitExpression(let expression)? = argument.matchedToken.children.first?.value?.resolved,
              expression.unit.unitType == .duration else { return nil }
        return expression
    }

    func value(in unit: Calendar.Component) -> Decimal {
        unit == component ? value : value * Timespans.seconds(of: component) / Timespans.seconds(of: unit)
    }

    static func shown(_ value: Decimal, _ component: Calendar.Component, _ form: SpanForm, now: Date) -> EvaluationResult {
        let unit = (Timespans.unit(component) ?? .seconds).unit
        let components = Self.components(value, component, now: now)
        let count = (calendarUnits + [.nanosecond]).filter { components.value(for: $0) != nil }.count
        switch form {
        case .percentage:
            return .timespan(Timespan(dateComponents: Change.timespanComponents(value, unit, now: now)))
        case .kept, .plain:
            return .timespan(Timespan(dateComponents: components))
        case .remainder:
            return count <= 1 ? .unitExpression(UnitExpression(value: value, unit: unit)) : .timespan(Timespan(dateComponents: components))
        case .division:
            if [.second, .month, .year].contains(component), count <= 1 { return .unitExpression(UnitExpression(value: value, unit: unit)) }
            if value.isInteger { return .timespan(Timespan(dateComponents: components, allowsOtherComponentsWhenFormatted: false)) }
            guard [.minute, .hour, .day].contains(component), abs(value) < 1 else { return .timespan(Timespan(dateComponents: components)) }
            var leading = components
            leading.setValue(0, for: component)
            return .timespan(Timespan(dateComponents: leading, allowsOtherComponentsWhenFormatted: false))
        }
    }

    /// One component when whole, zero included (`round 3 s to nearest 7` = 0 s); else the weeks ... nanoseconds split.
    static func components(_ value: Decimal, _ component: Calendar.Component, now: Date) -> DateComponents {
        guard value.isInteger, let whole = value.roundedInt else {
            return Change.timespanComponents(value, (Timespans.unit(component) ?? .seconds).unit, now: now, splits: true)
        }
        var single = DateComponents()
        single.setValue(whole, for: component)
        return single
    }
}

extension EvaluationResult {
    var isPercentage: Bool {
        if case .percentage = resolved { return true }
        return false
    }
}
