import Foundation

/// Unit arithmetic: sums and differences in base units, products and quotients through the relations, numbers scale the amount.
enum UnitArithmetic {
    /// An overflow keeps the unit (`1e1000 km + 1` = Error: ∞ as a unit expression).
    static func amount(_ result: EvaluationResult?, _ unit: RaqamUnit) -> EvaluationResult? {
        let result = result == .error(.Infinity) ? .decimal(.nan) : result
        guard case .decimal(let value) = result else { return result }
        return .unitExpression(UnitExpression(value: value, unit: unit, prefersCompoundUnitFormatting: true))
    }

    /// Amounts skip the magnitude check (`1e100 km + 1` = 1e100 km, `1e100 km mod 3` = 1e62 km); an overflowed side
    /// overflows the result (`1e100 km + 1e1000 km`).
    private static func arithmetic(_ operation: TokenSubType, _ a: Decimal, _ b: Decimal) -> EvaluationResult? {
        if a.isNaN || b.isNaN { return .error(.Infinity) }
        switch operation {
        case .additionOperator: return Arithmetic.result(a + b)
        case .subtractionOperator: return Arithmetic.result(a - b)
        case .reverseSubtractionOperator: return Arithmetic.result(b - a)
        case .modOperator: return Arithmetic.result(Arithmetic.floorModulo(a, b))
        default: return Numeric.arithmetic(operation, a, b)
        }
    }

    static func base(_ expression: UnitExpression) -> Decimal {
        UnitConversion.base(expression.value, expression.unit)
    }

    /// Torque and energy convert into each other but do not combine: `5 J + 1 N⋅m` is none, `6 J / 2 N⋅m` = 3 J/N⋅m.
    static func expressions(_ operation: TokenSubType, _ lhs: UnitExpression, _ rhs: UnitExpression) -> EvaluationResult? {
        let (lhs, rhs) = (lhs.calendarDays, rhs.calendarDays)
        if isTimespan(operation, lhs.unit, rhs.unit) { return nil }
        if lhs.unit.baseIdentifier != rhs.unit.baseIdentifier, UnitConversion.areConvertible(lhs.unit, rhs.unit) {
            switch operation {
            case .multiplicationOperator: return .error(.UnsupportedUnitMultiplication)
            case .divisionOperator, .rateFormingDivisionOperator: return .unitRate(UnitRate(value: CurrencyArithmetic.ratio(lhs.value, rhs.value), ofUnit: lhs.unit, perUnit: rhs.unit))
            default: return EvaluationResult.none
            }
        }
        switch operation {
        case .additionOperator: return sum(lhs, rhs)
        case .subtractionOperator: return difference(lhs, rhs)
        case .reverseSubtractionOperator: return difference(rhs, lhs)
        case .multiplicationOperator: return UnitRelations.product(lhs, rhs)
        case .divisionOperator, .rateFormingDivisionOperator: return UnitRelations.quotient(lhs, rhs)
        case .modOperator where lhs.unit == rhs.unit:
            return amount(arithmetic(.modOperator, lhs.value, rhs.value), lhs.unit)
        case _ where Numeric.comparisons.contains(operation):
            guard UnitConversion.areConvertible(lhs.unit, rhs.unit) else { return .error(.UnitMismatch) }
            return .boolean(Numeric.compare(operation, base(lhs), base(rhs)))
        default:
            // Any other operator on amounts of different kinds is a mismatch (`5000 m mod 2 kg`, `180 min ^ 2 kg`, `5 kg & 1 hour`); of one kind it is none.
            return UnitConversion.areConvertible(lhs.unit, rhs.unit) ? EvaluationResult.none : .error(.UnitMismatch)
        }
    }

    /// Two clock or calendar components at least one of which is a minute or longer add up to a timespan, which the
    /// datetime pair builds: `3 days + 4 hours`, `1 minute + 1 ms`, `1 day + 1 workhour`; `1 s + 1 ms` = 1.001 s,
    /// `1 year + 1 day` stays an amount, and so does a workhour with anything under a day (`2 workhours + 30 min` = 2.5
    /// workhours, `2 workhours - 30 min` = 1.5 workhours) but minutes less workhours (`30 min - 2 workhours` is a timespan).
    /// A difference needs a minute or longer first: `10 min - 7 weeks` is a timespan, `10 s - 7 weeks` = -4.23359M s; so does
    /// minutes to weeks less years or months (`1 day - 1 year` = -52 weeks 5 hours 49 min 12 s, `1 workhour - 1 year` and
    /// `1 night - 1 year` stay amounts).
    static func isTimespan(_ operation: TokenSubType, _ lhs: RaqamUnit, _ rhs: RaqamUnit) -> Bool {
        let (minuend, subtrahend) = operation == .reverseSubtractionOperator ? (rhs, lhs) : (lhs, rhs)
        if [.subtractionOperator, .reverseSubtractionOperator].contains(operation), [.years, .months].contains(subtrahend.identifier),
           minuend.identifier != .workhours, let rank = timespanComponents[minuend.identifier] { return rank >= 3 }
        guard let a = timespanComponents[lhs.identifier], let b = timespanComponents[rhs.identifier], max(a, b) >= 3 else { return false }
        if [lhs.identifier, rhs.identifier].contains(.workhours), max(a, b) < 5 {
            return operation == .subtractionOperator && lhs.identifier == .minutes && rhs.identifier == .workhours
        }
        guard a != b else { return false }
        switch operation {
        case .additionOperator: return true
        case .subtractionOperator: return a >= 3
        case .reverseSubtractionOperator: return b >= 3
        default: return false
        }
    }

    private static let timespanComponents: [UnitIdentifier: Int] = [
        .picoseconds: 1, .nanoseconds: 1, .microseconds: 1, .milliseconds: 1, .seconds: 2, .minutes: 3, .hours: 4, .workhours: 4, .days: 5, .weeks: 6,
    ]

    /// The larger unit answers, the right one on a tie; one unit adds plain values (`20 C + 5 C` = 25 °C). Two temperatures on scales with
    /// their own zero add as the answer's scale shows them (`50 F + 10 C` = 20 °C, `10 C - 32 F` = 10 °C), and kelvins are a difference
    /// beside one (`10 C + 10 K` = 20 °C).
    static func sum(_ lhs: UnitExpression, _ rhs: UnitExpression) -> EvaluationResult? {
        if lhs.unit == rhs.unit { return amount(arithmetic(.additionOperator, lhs.value, rhs.value), rhs.unit) }
        if let value = perTime(lhs, rhs) { return amount(arithmetic(.additionOperator, value, rhs.value), rhs.unit) }
        guard UnitConversion.areConvertible(lhs.unit, rhs.unit) else { return .error(.UnitMismatch) }
        let unit = lhs.unit.baseUnitValue > rhs.unit.baseUnitValue ? lhs.unit : rhs.unit
        return inUnit(arithmetic(.additionOperator, base(lhs) - countedZero(lhs, rhs, in: unit), base(rhs)), unit)
    }

    /// The members of an average are temperatures, never differences, so they are read on one scale before they add: the
    /// one a sum answers in (`average of 10 C and 283.15 K` = 10 °C, `average of 50 F, 50 F and 10 C` = 10 °C).
    static func temperatures(_ members: [EvaluationResult], in scale: RaqamUnit? = nil) -> [EvaluationResult] {
        let units = members.compactMap { $0.resolved.unitExpressionValue?.unit }.filter { $0.baseIdentifier == .kelvin }
        guard let first = units.first, units.contains(where: { $0 != first }), let scale = scale ?? units.max(by: { $0.baseUnitValue < $1.baseUnitValue }) else { return members }
        return members.map { member in
            guard let amount = member.resolved.unitExpressionValue, UnitConversion.areConvertible(amount.unit, scale) else { return member }
            return .unitExpression(UnitExpression(value: UnitConversion.value(amount.value, from: amount.unit, to: scale), unit: scale, prefersCompoundUnitFormatting: true))
        }
    }

    static func difference(_ lhs: UnitExpression, _ rhs: UnitExpression) -> EvaluationResult? {
        if lhs.unit == rhs.unit { return amount(arithmetic(.subtractionOperator, lhs.value, rhs.value), lhs.unit) }
        if let value = perTime(lhs, rhs) { return amount(arithmetic(.subtractionOperator, value, rhs.value), rhs.unit) }
        guard UnitConversion.areConvertible(lhs.unit, rhs.unit) else { return .error(.UnitMismatch) }
        return inUnit(arithmetic(.subtractionOperator, base(lhs) + countedZero(lhs, rhs, in: lhs.unit), base(rhs)), lhs.unit)
    }

    /// The zero of the answer's scale that two base values both hold, so a sum holds it once too often and a difference not at all.
    private static func countedZero(_ lhs: UnitExpression, _ rhs: UnitExpression, in unit: RaqamUnit) -> Decimal {
        [lhs, rhs].allSatisfy { $0.unit.converter.constant != 0 } ? unit.converter.constant : 0
    }

    /// Per-time units of other kinds add by their time parts alone, in the right one's unit: `1 kbps + 1 km/h` = 3,601 km/h, `1 rpm + 1
    /// km/h` = 61 km/h, `1 Mbps + 1 Hz` = 2 Hz. The left value per the right one's time unit; a frequency counts in hertz (`46 gigahertz -
    /// 43 GBps` = 45.999999957G GBps) and never meets rpm (`2 Hz + 3 rpm` is a mismatch).
    private static func perTime(_ lhs: UnitExpression, _ rhs: UnitExpression) -> Decimal? {
        guard !UnitConversion.areConvertible(lhs.unit, rhs.unit), let a = time(lhs.unit), let b = time(rhs.unit) else { return nil }
        let identifiers: Set = [lhs.unit.identifier, rhs.unit.identifier]
        if identifiers.contains(.revolutionsPerMinute), [lhs, rhs].contains(where: { $0.unit.unitType == .frequency }) { return nil }
        let value = lhs.unit.unitType == .frequency ? UnitConversion.base(lhs.value, lhs.unit) : lhs.value
        let scale = rhs.unit.unitType == .frequency ? UnitConversion.base(1, rhs.unit) : 1
        return CurrencyArithmetic.ratio(value * UnitConversion.value(1, from: b.unit, to: a.unit), scale)
    }

    private static func time(_ unit: RaqamUnit) -> UnitIdentifier? {
        if unit.unitType == .frequency { return .seconds }
        guard let (_, per) = UnitRelations.parts(unit.identifier), per.unit.unitType == .duration else { return nil }
        return per
    }

    static func inUnit(_ base: EvaluationResult?, _ unit: RaqamUnit) -> EvaluationResult? {
        guard case .decimal(let value) = base else { return amount(base, unit) }
        return amount(.decimal(UnitConversion.fromBase(value, unit)), unit)
    }

    static func withNumber(_ operation: TokenSubType, _ expression: UnitExpression, _ number: Decimal, unitFirst: Bool) -> EvaluationResult? {
        let expression = [.additionOperator, .subtractionOperator, .reverseSubtractionOperator].contains(operation) ? expression.calendarDays : expression
        let (a, b) = unitFirst ? (expression.value, number) : (number, expression.value)
        if Numeric.comparisons.contains(operation) { return .boolean(Numeric.compare(operation, a, b)) }
        switch operation {
        case .divisionOperator where !unitFirst, .rateFormingDivisionOperator where !unitFirst:
            if a.isNaN || b.isNaN { return amount(.decimal(.nan), expression.unit) }
            guard case .decimal(let value) = Numeric.arithmetic(.divisionOperator, a, b) else { return Numeric.arithmetic(.divisionOperator, a, b) }
            if expression.unit.unitType == .frequency, case .decimal(let period) = Numeric.arithmetic(.divisionOperator, a, base(expression)) {
                return .unitExpression(UnitExpression(value: period, unit: UnitIdentifier.seconds.unit))
            }
            return .decimalRate(DecimalRate(value: value, perUnit: expression.unit))
        case .divisionOperator, .rateFormingDivisionOperator:
            return amount(arithmetic(operation, a, b), UnitClash.settled(expression.unit))
        case .additionOperator, .subtractionOperator, .reverseSubtractionOperator, .multiplicationOperator, .modOperator:
            return amount(arithmetic(operation, a, b), expression.unit)
        case .powerOperator where unitFirst:
            return UnitRelations.power(expression, number)
        case .powerOperator:
            return amount(Numeric.arithmetic(operation, a, b), expression.unit)
        default:
            return EvaluationResult.none
        }
    }

    /// A percentage keeps the amount's formatting: a converted `lb` stays decimal (`5 kg as lb * 4%` = 0.4409245244 lb,
    /// `11 lb * 4%` = 7.04 oz).
    static func withPercentage(_ operation: TokenSubType, _ expression: UnitExpression, _ percentage: Decimal, unitFirst: Bool) -> EvaluationResult? {
        let value = expression.value
        let amount = { (result: EvaluationResult?) -> EvaluationResult? in
            guard case .unitExpression(let scaled)? = Self.amount(result, expression.unit) else { return Self.amount(result, expression.unit) }
            return .unitExpression(UnitExpression(value: scaled.value, unit: scaled.unit, prefersCompoundUnitFormatting: expression.prefersCompoundUnitFormatting))
        }
        switch operation {
        case .additionOperator: return amount(Arithmetic.result(value * (1 + percentage)))
        case .subtractionOperator: return amount(Arithmetic.result(value * (1 - percentage)))
        case .multiplicationOperator: return amount(Arithmetic.result(value * percentage))
        case .divisionOperator where unitFirst: return amount(Numeric.checked(value, percentage, Arithmetic.divide))
        case .divisionOperator, .rateFormingDivisionOperator: return .percentageRate(PercentageRate(percentage: Percentage(decimalValue: CurrencyArithmetic.ratio(percentage, value)), perUnit: expression.unit))
        default: return EvaluationResult.none
        }
    }

    /// Money against an amount: a product is money, a quotient a rate, the rest a mismatch (`$5 * 2 kg` = $10, `2 kg / $5` = 0.4 kg/$).
    static func withCurrency(_ operation: TokenSubType, _ lhs: UnitExpression, _ rhs: UnitExpression) -> EvaluationResult {
        let (lhs, rhs) = (lhs.calendarDays, rhs.calendarDays)
        switch operation {
        case .multiplicationOperator:
            return CurrencyArithmetic.currency(Numeric.arithmetic(operation, lhs.value, rhs.value), lhs.unit.unitType == .currency ? lhs.unit : rhs.unit) ?? EvaluationResult.none
        case .divisionOperator, .rateFormingDivisionOperator:
            return .unitRate(UnitRate(value: CurrencyArithmetic.ratio(lhs.value, rhs.value), ofUnit: lhs.unit, perUnit: rhs.unit))
        default:
            return .error(.UnitMismatch)
        }
    }
}

extension Operation {
    /// `10 / 2 km` is (10/2) km: a division binds tighter between a number and a number-first amount (`1/2/2 km` = 1/km).
    /// An overflow keeps the unit (`1e1000 / 5 kg`, `5 / 1e1000 kg` = Error: ∞ as a unit expression).
    static func boundDivision(_ lhs: EvaluationResult, _ rhs: EvaluationResult) -> EvaluationResult? {
        guard case .unitExpression(let expression) = rhs else { return nil }
        if expression.unit.isCurrency { return CurrencyArithmetic.isNumber(lhs) ? CurrencyArithmetic.boundDivision(lhs, rhs) : nil }
        guard CurrencyArithmetic.isNumber(lhs) || lhs == .error(.Infinity) else { return nil }
        let result = Numeric.arithmetic(.divisionOperator, lhs.decimalValue ?? .nan, expression.value)
        guard case .decimal(let value) = result == .error(.Infinity) ? .decimal(.nan) : result else { return result }
        return .unitExpression(UnitExpression(value: value, unit: expression.unit))
    }
}

extension OperandPair {
    private static var rates: [OperandPair] {
        let rates: [OperandKind] = [.unitRate, .decimalRate, .percentageRate]
        let operands: [OperandKind] = rates + [.decimal, .percentage, .fraction, .multiplier, .binary, .octal, .hex, .unitExpression, .currency, .laptime, .other]
        return rates.flatMap { rate in
            operands.flatMap { operand in
                [OperandPair(lhs: rate, rhs: operand, apply: { operation, lhs, rhs, customization in RateArithmetic.apply(operation, lhs, rhs) })] + (rates.contains(operand) ? [] : [OperandPair(lhs: operand, rhs: rate, apply: { operation, lhs, rhs, customization in RateArithmetic.apply(operation, lhs, rhs) })])
            }
        }
    }

    /// A number with a bare unit other than by `*`, `/` or `to` is a mismatch (`5 + km in m`, `5 abc-dollar in USD`, `5 mod kg g`), and so
    /// is a bare unit with a number (`km − 9,221` and `kg & 2` with every parsed type preserved, `kg g ^ 2`; `&` is a word after a unit
    /// otherwise, `kg km & 2` = 2); two bare units do not multiply or divide (`km * inches` is unsupported,
    /// `kg / g` incompatible); an amount or money over one is a rate (`(5 kg/m/m)/m` = 5 kg/m, `($5) / h` = $5.00/hour), and so
    /// is one under it, the same way up (`kg / $2` = $2.00/kg, `km / 5 km` = 5 km/km).
    private static var bareUnits: [OperandPair] {
        [OperandPair(lhs: .decimal, rhs: .other) { operation, _, b, customization in
            guard case .unit = b, ![.multiplicationOperator, .divisionOperator, .rateFormingDivisionOperator, .reverseSubtractionOperator].contains(operation) else { return nil }
            return .error(.UnitMismatch)
        }, OperandPair(lhs: .other, rhs: .decimal) { operation, a, _, customization in
            guard case .unit = a, ![.multiplicationOperator, .divisionOperator].contains(operation) else { return nil }
            return .error(.UnitMismatch)
        }, OperandPair(lhs: .other, rhs: .other) { operation, a, b, customization in
            guard case .unit = a, case .unit = b else { return nil }
            switch operation {
            case .multiplicationOperator: return .error(.UnsupportedUnitMultiplication)
            case .divisionOperator: return .error(.UnitMismatch)
            default: return nil
            }
        }] + [OperandKind.unitExpression, .currency].map { kind in
            OperandPair(lhs: kind, rhs: .other) { operation, a, b, customization in
                guard case .unitExpression(let amount) = a, case .unit(let per) = b else { return nil }
                // A bare unit multiplies an amount as one of it (`5 km * m` = 5,000 m², `5 kg * kg` = Error: unsupported multiplicative unit).
                if operation == .multiplicationOperator {
                    // Money keeps itself (`$5 * m` = $5.00).
                    return kind == .currency ? a : OperandPair.apply(operation, a, .unitExpression(UnitExpression(value: 1, unit: per)), in: customization)
                }
                guard operation == .divisionOperator else { return nil }
                return .unitRate(UnitRate(value: amount.value, ofUnit: amount.unit, perUnit: per))
            }
        } + [OperandKind.unitExpression, .currency].map { kind in
            OperandPair(lhs: .other, rhs: kind) { operation, a, b, customization in
                guard case .unit = a, [.multiplicationOperator, .divisionOperator].contains(operation) else { return nil }
                return OperandPair.apply(operation, b, a, in: customization)
            }
        }
    }

    /// An amount, rate or money times a timespan takes it in its largest unit, money after it in `amountBesideMoney` (`$5/hour * 1h30m` = $7.50, `$5 * 2 days 12 hours` = $12.50,
    /// `60 mph * 1 min 1 s` = 1.0167 mi, `107 km/h * 1 hour 30 s` = 107.89 km). A percentage rate leaves only the span
    /// (`10%/day mod 1 week 2 days` = 1.2857142857 weeks) unless it multiplies (`10%/day * 1 week 2 days` = 90%).
    private static var timespans: [OperandPair] {
        [OperandKind.currency, .unitExpression, .unitRate, .decimalRate, .decimal, .percentage].flatMap { kind in
            [OperandPair(lhs: kind, rhs: .timespan) { operation, a, b, customization in
                spanProduct(operation, a, b, spanFirst: false, in: customization)
            }, OperandPair(lhs: .timespan, rhs: kind) { operation, a, b, customization in
                spanProduct(operation, b, a, spanFirst: true, in: customization)
            }]
        } + [
            OperandPair(lhs: .percentageRate, rhs: .timespan) { operation, rate, span, _ in besidePercentageRate(operation, rate, span) },
            OperandPair(lhs: .timespan, rhs: .percentageRate) { operation, span, rate, _ in besidePercentageRate(operation, rate, span) },
        ]
    }

    private static func besidePercentageRate(_ operation: TokenSubType, _ rate: EvaluationResult, _ span: EvaluationResult) -> EvaluationResult? {
        guard operation != .reverseSubtractionOperator else { return nil }
        let amount = UnitWordFunctions.amount(span, largest: true)
        return operation == .multiplicationOperator ? RateArithmetic.apply(operation, rate, amount) : amount
    }

    /// After the date pairs, an amount or rate beside a timespan takes the span in its largest unit, so the units decide
    /// (`5 kg - 1 day 2 hours` = Error: incompatible units, `5 kg / 1 week 2 days` = 3.8888888889 kg/week, `5 hours mod 2 hours
    /// 30 minutes` = 0 hours). A sum with an amount stays void (`$5 + 1 day 2 hours` is none), and money after a span takes
    /// `amountBesideMoney` (`2 h 30 min / $20` = 0.125 hours/$).
    static var spanAmounts: [OperandPair] {
        [OperandKind.currency, .unitExpression, .unitRate, .decimalRate].flatMap { kind in
            [OperandPair(lhs: kind, rhs: .timespan) { operation, a, b, customization in
                spanAmount(operation, a, b, spanFirst: false, in: customization)
            }, OperandPair(lhs: .timespan, rhs: kind) { operation, a, b, customization in
                spanAmount(operation, b, a, spanFirst: true, in: customization)
            }]
        }
    }

    private static func spanAmount(_ operation: TokenSubType, _ value: EvaluationResult, _ span: EvaluationResult, spanFirst: Bool, in customization: EngineCustomization) -> EvaluationResult? {
        let kind = OperandKind(value)
        let amount = spanFirst && kind == .currency ? UnitWordFunctions.amountBesideMoney(span) : UnitWordFunctions.amount(span, largest: true)
        guard operation != .additionOperator || [.unitRate, .decimalRate].contains(kind), case .unitExpression = amount else { return nil }
        return spanFirst ? OperandPair.apply(operation, amount, value, in: customization) : OperandPair.apply(operation, value, amount, in: customization)
    }

    /// A span that gives no amount multiplies nothing, so the pair never comes back to itself. A number, percentage or money over a
    /// span, and `mod` either way, also take the span in its largest unit (`10 / 2h15m` = 4.4444444444/hour, `10 mod 2h15m` = 1 hour,
    /// `2h15m mod 2` = 0.25 hours); a remainder that is the whole span stays the span (`2h15m mod 10` = 2 hours 15 min). An `m`
    /// amount beside a span is minutes (`2 h 3 m - 1 m` = 2 hours 2 min).
    private static func spanProduct(_ operation: TokenSubType, _ value: EvaluationResult, _ span: EvaluationResult, spanFirst: Bool, in customization: EngineCustomization) -> EvaluationResult? {
        if case .unitExpression(let expression) = value, (expression.unit as? ClashingUnit)?.alternative == .minutes, [.additionOperator, .subtractionOperator].contains(operation) {
            let minutes = EvaluationResult.unitExpression(UnitExpression(value: expression.value, unit: UnitIdentifier.minutes.unit))
            return spanFirst ? OperandPair.apply(operation, span, minutes, in: customization) : OperandPair.apply(operation, minutes, span, in: customization)
        }
        let amount = spanFirst && OperandKind(value) == .currency ? UnitWordFunctions.amountBesideMoney(span) : UnitWordFunctions.amount(span, largest: true)
        guard case .unitExpression = amount else { return nil }
        let isNumber = OperandKind(value) == .decimal
        switch operation {
        case .multiplicationOperator where !isNumber && OperandKind(value) != .percentage: break
        case .divisionOperator where !spanFirst && [.decimal, .percentage, .currency].contains(OperandKind(value)): break
        case .modOperator where isNumber:
            let remainder = spanFirst ? OperandPair.apply(operation, amount, value, in: customization) : OperandPair.apply(operation, value, amount, in: customization)
            return spanFirst && remainder.unitExpressionValue?.value == amount.unitExpressionValue?.value ? span : remainder
        default: return nil
        }
        return spanFirst ? OperandPair.apply(operation, amount, value, in: customization) : OperandPair.apply(operation, value, amount, in: customization)
    }

    /// A fraction from `in fraction` or `as fraction` takes no amount or rate after it, whatever the operator: the line is void
    /// (`1.5 in fraction + $1`, `1.5 in fraction > $1` and `2 + (1.5 in fraction * 1 kg)` are none; `$1 + 1.5 in fraction` = 2 ½ USD).
    private static var derivedFractions: [OperandPair] {
        [OperandKind.currency, .unitExpression, .unitRate, .decimalRate, .percentageRate].map { amount in
            OperandPair(lhs: .fraction, rhs: amount) { _, a, _, _ in
                guard case .fraction(let fraction) = a, fraction.style == .derived else { return nil }
                return .error(.Other)
            }
        }
    }

    static var units: [OperandPair] {
        derivedFractions + rates + paces + bareUnits + timespans + [
            OperandPair(lhs: .unitExpression, rhs: .unitExpression) { operation, a, b, customization in
                guard case .unitExpression(let lhs) = a, case .unitExpression(let rhs) = b else { return nil }
                if let (lhs, rhs) = UnitClash.reread(operation, lhs, rhs) { return OperandPair.apply(operation, .unitExpression(lhs), .unitExpression(rhs), in: customization) }
                let result = UnitArithmetic.expressions(operation, lhs, rhs)
                guard case .unitExpression(let expression)? = result, expression.unit != lhs.unit, expression.unit != rhs.unit else { return result }
                return .unitExpression(UnitExpression(value: expression.value, unit: UnitList.current(customization).localized(expression.unit), prefersCompoundUnitFormatting: expression.prefersCompoundUnitFormatting, label: expression.label))
            },
            OperandPair(lhs: .currency, rhs: .unitExpression) { operation, a, b, customization in
                guard case .unitExpression(let lhs) = a, case .unitExpression(let rhs) = b else { return nil }
                return UnitArithmetic.withCurrency(operation, lhs, rhs)
            },
            OperandPair(lhs: .unitExpression, rhs: .currency) { operation, a, b, customization in
                guard case .unitExpression(let lhs) = a, case .unitExpression(let rhs) = b else { return nil }
                return UnitArithmetic.withCurrency(operation, lhs, rhs)
            },
            OperandPair(lhs: .unitExpression, rhs: nil) { operation, a, b, customization in
                guard case .unitExpression(let expression) = a else { return nil }
                if case .percentage(let percentage) = b { return UnitArithmetic.withPercentage(operation, expression, percentage.decimalValue, unitFirst: true) }
                guard CurrencyArithmetic.isNumber(b), let number = b.decimalValue else { return nil }
                return UnitArithmetic.withNumber(operation, expression, number, unitFirst: true)
            },
            OperandPair(lhs: nil, rhs: .unitExpression) { operation, a, b, customization in
                guard case .unitExpression(let expression) = b else { return nil }
                if case .percentage(let percentage) = a { return UnitArithmetic.withPercentage(operation, expression, percentage.decimalValue, unitFirst: false) }
                guard CurrencyArithmetic.isNumber(a), let number = a.decimalValue else { return nil }
                return UnitArithmetic.withNumber(operation, expression, number, unitFirst: false)
            },
        ]
    }
}

extension UnitExpression {
    /// Arithmetic counts a workday as one calendar day: `1 workday + 1 day` = 2 days, `6 workdays / 2 L` = 3 days/L.
    var calendarDays: UnitExpression {
        unit.identifier == .weekdays ? UnitExpression(value: value, unit: UnitIdentifier.days.unit, prefersCompoundUnitFormatting: prefersCompoundUnitFormatting) : self
    }
}
