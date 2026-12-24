import Foundation

/// Pace: a lap time per distance unit, `5:30 per km`.
enum PaceArithmetic {
    static func seconds(_ pace: Pace) -> Decimal {
        Decimal((pace.laptime.hour ?? 0) * 3600 + pace.laptime.minute * 60) + (pace.laptime.seconds ?? 0)
    }

    /// Seconds split through dates from now, kept to the millisecond (`5:30 per km / 7` = 47.143 s) or, for a conversion, rounded to whole
    /// seconds first; they stay between the first and last dates (`5:30 per km * 10^20` = 4423994432:30:00/km on 18 March 2026), a NaN at
    /// the first (`10 km in 1:00:00 * 10^400` = -59066835:30:00/km).
    static func pace(seconds: Decimal, per unit: RaqamUnit, whole: Bool = false, now: Date) -> Pace {
        let value = seconds.isNaN ? Decimal(Timespans.firstDate.timeIntervalSince(now)) : whole ? seconds.rounded(0, .plain) : seconds
        let split = Timespans.split(value, [.hour, .minute, .second], now: now)
        let laptime = Laptime(hour: split.hour ?? 0, minute: split.minute ?? 0, seconds: Decimal(split.second ?? 0) + Decimal(split.nanosecond ?? 0) / 1_000_000_000)
        return Pace(laptime: laptime, distanceUnit: unit)
    }

    /// `5:30 per km in per mile` = 08:51/mi.
    static func pace(_ pace: Pace, per unit: RaqamUnit, now: Date) -> EvaluationResult {
        guard UnitConversion.areConvertible(pace.distanceUnit, unit) else { return .error(.UnitMismatch) }
        return .pace(Self.pace(seconds: seconds(pace) * UnitConversion.value(1, from: unit, to: pace.distanceUnit), per: unit, whole: true, now: now))
    }

    /// `12 km/h in per km` = 05:00/km.
    static func pace(speed: UnitExpression, per unit: RaqamUnit, now: Date) -> EvaluationResult {
        let metersPerSecond = UnitConversion.base(speed.value, speed.unit)
        return .pace(pace(seconds: CurrencyArithmetic.ratio(UnitConversion.base(1, unit), metersPerSecond), per: unit, whole: true, now: now))
    }

    /// `10 km in 50 min` = 05:00/km.
    static func pace(distance: UnitExpression, time: UnitExpression, now: Date) -> EvaluationResult {
        .pace(pace(seconds: CurrencyArithmetic.ratio(UnitConversion.base(time.value, time.unit), distance.value), per: distance.unit, whole: true, now: now))
    }

    /// `5:30 per km in km/h` = 10.9090909091 km/h.
    static func speed(_ pace: Pace, in unit: RaqamUnit) -> EvaluationResult {
        let metersPerSecond = CurrencyArithmetic.ratio(UnitConversion.base(1, pace.distanceUnit), seconds(pace))
        return .unitExpression(UnitExpression(value: UnitConversion.fromBase(metersPerSecond, unit), unit: unit))
    }

    /// `10 km at 5:30 per km` and `10 km / 5:30 per km` = 55 min; another kind of amount is none.
    static func time(_ distance: UnitExpression, _ pace: Pace) -> EvaluationResult {
        guard UnitConversion.areConvertible(distance.unit, pace.distanceUnit) else { return .none }
        let seconds = UnitConversion.value(distance.value, from: distance.unit, to: pace.distanceUnit) * seconds(pace)
        return .unitExpression(UnitExpression(value: seconds / 60, unit: UnitIdentifier.minutes.unit))
    }

    /// `5:30 per km in min/km` = 5.5 min/km.
    static func rate(_ pace: Pace) -> UnitRate {
        UnitRate(value: seconds(pace), ofUnit: UnitIdentifier.seconds.unit, perUnit: pace.distanceUnit)
    }

    /// Numbers scale a pace (`5:30 per km * 2` = 11:00/km), paces of one unit add, of two units give none (`5:30 per km +
    /// 5:30 per mile + 2` = 2), an amount times a pace is a time.
    static func apply(_ operation: TokenSubType, _ lhs: EvaluationResult, _ rhs: EvaluationResult, now: Date) -> EvaluationResult? {
        switch (lhs, rhs) {
        case (.pace(let a), .pace(let b)):
            guard [.additionOperator, .subtractionOperator].contains(operation) else { return nil }
            guard a.distanceUnit.identifier == b.distanceUnit.identifier else { return EvaluationResult.none }
            return .pace(pace(seconds: operation == .additionOperator ? seconds(a) + seconds(b) : seconds(a) - seconds(b), per: a.distanceUnit, now: now))
        case (.pace(let pace), .unitExpression(let distance)) where operation == .multiplicationOperator,
             (.unitExpression(let distance), .pace(let pace)) where [.multiplicationOperator, .divisionOperator].contains(operation):
            return time(distance, pace)
        case (.pace(let pace), _) where CurrencyArithmetic.isNumber(rhs) && [.multiplicationOperator, .divisionOperator].contains(operation):
            guard let number = rhs.decimalValue else { return nil }
            if operation == .divisionOperator, number == 0 { return .error(.DivideByZero) }
            return .pace(Self.pace(seconds: operation == .multiplicationOperator ? seconds(pace) * number : CurrencyArithmetic.ratio(seconds(pace), number), per: pace.distanceUnit, now: now))
        case (_, .pace(let pace)) where CurrencyArithmetic.isNumber(lhs) && operation == .multiplicationOperator:
            return lhs.decimalValue.map { .pace(Self.pace(seconds: seconds(pace) * $0, per: pace.distanceUnit, now: now)) }
        default:
            return nil
        }
    }

    static func text(_ pace: Pace) -> String {
        let seconds = NSDecimalNumber(decimal: (pace.laptime.seconds ?? 0).rounded(0, .plain)).intValue
        let time = String(format: "%02d:%02d", pace.laptime.minute, seconds)
        return (pace.laptime.hour.map { $0 > 0 ? "\($0):" : "" } ?? "") + time + "/" + pace.distanceUnit.symbol
    }
}

extension ParseContext {
    /// `5:30 per km`, `5:30/km`: a lap time (a clockstamp, or minutes and seconds around a colon) over a length unit.
    func paces(_ tokens: [Token]) -> [Token] {
        var result = TokenRewrite(tokens)
        var index = 0
        while index < tokens.count {
            guard let (time, next) = laptime(tokens, at: index) else {
                result.keep(index)
                index += 1
                continue
            }
            let significant = Array((next..<tokens.count).lazy.filter { !tokens[$0].isWhitespace }.prefix(2))
            guard significant.count == 2, tokens[significant.first!].is(.operator, .divisionOperator), let unit = tokens[significant.last!].value?.unitValue,
                  tokens[significant.last!].type == .unit, unit.unitType == .length else {
                result.keep(index)
                index += 1
                continue
            }
            let pace = Pace(laptime: time, distanceUnit: unit)
            result.append(source.token(.pace, spanning: Array(tokens[index...significant.last!]), metadata: TokenMetadata(value: .pace(pace))))
            index = significant.last! + 1
        }
        return result.tokens
    }

    /// An amount converts into a lap time or a clock-like timespan as into its seconds (`10 km in 1:45:00` = 10:30/km); after
    /// anything else `in` stays a word (`5 in 1:45:00` = 01:45:00).
    func timedConverters(_ tokens: [Token]) -> [Token] {
        var result = tokens
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        for (position, index) in significant.enumerated().reversed() where position >= 2 {
            let symbol = significant[position - 1]
            guard [.laptime, .timespan].contains(tokens[index].type), tokens[symbol].type == .converterSymbol, tokens[significant[position - 2]].type == .unitExpression else { continue }
            let unit = tokens[significant[position - 2]].value?.unitExpressionValue?.unit
            let isLength = unit?.unitType == .length && !(unit is ClashingUnit)
            let parts = isLength ? Self.gluedParts(tokens[index]) : []
            var converter = source.token(.converter, spanning: Array(tokens[symbol..<index]) + [parts.first ?? tokens[index]])
            converter.metadata = TokenMetadata(converterIdentifier: .toUnitExpression)
            result.replaceSubrange(symbol...index, with: [converter] + parts.dropFirst())
        }
        return result
    }

    /// After a length a timespan with an `m` part reads it as metres, so only its first part is the target (`38 km in 1h30m` =
    /// 01:35/km, as `38 km in 1h`, `29 km in 2 h 15 m` = 04:08/km; `1 hour in 1h30m` = 0.6666666667 s). A length typed `m` is minutes into a timespan of units
    /// (`29 m in 2h15m` = 0.2148148148 s), not into a clock one (`29 m in 1:45:00` = 03:37/m).
    private static func gluedParts(_ token: Token) -> [Token] {
        guard token.type == .timespan, let compound = token.children.first, compound.type == .compoundUnitExpression,
              compound.children.contains(where: { $0.children.last?.stringValue == "m" }) else { return [] }
        return compound.children
    }

    private func laptime(_ tokens: [Token], at index: Int) -> (Laptime, Int)? {
        if tokens[index].is(.datestamp, .clockstamp) {
            let numbers = tokens[index].children.filter { $0.type == .number }
            guard numbers.count == 2, tokens[index].children.contains(where: { $0.type == .colon }) else { return nil }
            return laptime(numbers[0], numbers[1]).map { ($0, index + 1) }
        }
        guard index + 2 < tokens.count, tokens[index].type == .number, tokens[index + 1].type == .colon, tokens[index + 2].type == .number,
              tokens[index].range.upperBound == tokens[index + 1].range.location, tokens[index + 1].range.upperBound == tokens[index + 2].range.location,
              index == 0 || tokens[index - 1].type != .colon else { return nil }
        return laptime(tokens[index], tokens[index + 2]).map { ($0, index + 3) }
    }

    private func laptime(_ minutes: Token, _ seconds: Token) -> Laptime? {
        guard let minute = Int(minutes.stringValue), let second = Decimal(string: seconds.stringValue, locale: NumberSyntax.posix), seconds.stringValue.count == 2 else { return nil }
        return Laptime(hour: nil, minute: minute, seconds: second)
    }
}

extension OperandPair {
    static var paces: [OperandPair] {
        [OperandPair(lhs: .pace, rhs: nil, apply: { operation, lhs, rhs, customization in PaceArithmetic.apply(operation, lhs, rhs, now: customization.clock()) }), OperandPair(lhs: nil, rhs: .pace, apply: { operation, lhs, rhs, customization in PaceArithmetic.apply(operation, lhs, rhs, now: customization.clock()) })]
    }
}
