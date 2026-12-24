import Foundation

extension RaqamUnit {
    static func angle(_ identifier: UnitIdentifier) -> RaqamUnit {
        identifier.unit
    }
}

extension ConverterTarget {
    static var units: [ConverterTarget] {
        [
            ConverterTarget(identifier: .toUnit) { $0.type == .unit && $0.value?.unitValue?.isCurrency == false },
            ConverterTarget(identifier: .toUnitExpression) { $0.type == .unitExpression },
        ]
    }
}

extension ConverterHandler {
    /// Number forms read the amount (`10 kg as %` = 1,000%, `5.5 kg as fraction` = 5 ½ kg); scientific notation and
    /// multipliers keep it (`10 kg to sci` = 10 kg).
    private static var unitNumberForms: [ConverterHandler] {
        let numbers: [ConverterIdentifier] = [.toPercentage, .toHexadecimal, .toBinary, .toOctal, .toBaseX, .toDecimal]
        return numbers.map { identifier in
            ConverterHandler(identifier: identifier) { value, token, customization in amount(value).map { convert(.decimal($0.value), token, in: customization) } }
        } + [.toScientificNotation, .toMultiplier].map { identifier in
            ConverterHandler(identifier: identifier) { value, _, customization in amount(value).map { _ in value } }
        } + [
            ConverterHandler(identifier: .toFraction) { value, _, customization in amount(value).map { .fraction(Fraction(decimalValue: $0.value, unitValue: $0.unit)) } },
        ]
    }

    /// An area or a volume into a length answers in its square or cube (`5 qt in km` = km³), else in m² or m³.
    private static func poweredLength(_ unit: RaqamUnit, for type: UnitType) -> RaqamUnit {
        guard unit.unitType == .length, let index = [UnitType.area, .volume].firstIndex(of: type) else { return unit }
        return (lengthPowers[unit.identifier].map { [$0.0, $0.1][index] } ?? [.squareMeters, .cubicMeters][index]).unit
    }

    private static let lengthPowers: [UnitIdentifier: (UnitIdentifier, UnitIdentifier)] = [
        .kilometers: (.squareKilometers, .cubicKilometers), .meters: (.squareMeters, .cubicMeters), .decimeters: (.squareDecimeters, .cubicDecimeters),
        .centimeters: (.squareCentimeters, .cubicCentimeters), .millimeters: (.squareMillimeters, .cubicMillimeters), .nanometers: (.squareNanometers, .cubicNanometers),
        .inches: (.squareInches, .cubicInches), .feet: (.squareFeet, .cubicFeet), .miles: (.squareMiles, .cubicMiles),
    ]

    private static func amount(_ value: EvaluationResult) -> UnitExpression? {
        guard case .unitExpression(let expression) = value, !expression.unit.isCurrency else { return nil }
        return expression
    }

    private static func targetAmount(_ token: Token) -> UnitExpression? {
        switch (token.type, token.value) {
        case (.unitExpression, .unitExpression(let amount)?): amount
        case (.laptime, .laptime(let laptime)?): UnitExpression(value: Laptimes.seconds(laptime), unit: UnitIdentifier.seconds.unit)
        case (.timespan, .timespan(let timespan)?): UnitExpression(value: Timespans.seconds(timespan.dateComponents), unit: UnitIdentifier.seconds.unit)
        default: nil
        }
    }

    /// A fraction a converter made stays one (`1.5 in fraction in kg` = 1 ½); a written ratio converts (`1/2 in kg` = 0.5 kg).
    private static var derivedFractions: [ConverterHandler] {
        [ConverterHandler(identifier: .toUnit) { value, _, customization in
            if case .fraction(let fraction) = value, fraction.style == .derived { value } else { nil }
        }]
    }

    static var units: [ConverterHandler] {
        derivedFractions + unitDeclarations + unitNumberForms + rates + notations + [
            ConverterHandler(identifier: .toUnitExpression) { value, token, customization in
                let bare = value.unitValue.map { EvaluationResult.unitExpression(UnitExpression(value: 1, unit: $0)) }
                guard let target = token.children.firstMap(targetAmount) else { return nil }
                if case .timespan = value, target.unit.unitType != .duration { return EvaluationResult.none }
                if case .timestamp = value { return .error(.SilentError) }
                guard case .unitExpression(let source) = bare ?? value else { return nil }
                let isTimed = token.children.contains { $0.type == .laptime || $0.type == .timespan && $0.children.first?.type != .compoundUnitExpression }
                let expression = isTimed ? source : UnitClash.reread(source, into: target.unit)
                if expression.unit.unitType == .length, target.unit.unitType == .duration { return PaceArithmetic.pace(distance: expression, time: target, now: customization.clock()) }
                guard UnitConversion.areConvertible(expression.unit, target.unit) else { return .error(.UnitMismatch) }
                if expression.unit == target.unit { return .unitExpression(target) }
                let converted = UnitConversion.value(expression.value, from: expression.unit, to: target.unit)
                return .unitExpression(UnitExpression(value: CurrencyArithmetic.ratio(converted, target.value), unit: target.unit))
            },
            ConverterHandler(identifier: .toUnit) { value, token, customization in
                token.children.firstMap({ $0.type == .unit ? $0.value?.unitValue : nil }).flatMap { unit in
                    guard case .unit(let source) = value else { return converted(value, to: unit) }
                    guard !source.isCurrency else { return .error(.UnitMismatch) }
                    if !token.children.contains(where: { $0.type == .converterSymbol }), source == unit || !UnitConversion.areConvertible(source, unit) { return EvaluationResult.none }
                    guard token.children.contains(where: { $0.subType == .converterSymbolIn }) else { return converted(.unitExpression(UnitExpression(value: 1, unit: source)), to: unit) }
                    guard UnitConversion.areConvertible(poweredLength(source, for: unit.unitType), unit),
                          case .unitExpression(let result)? = converted(.unitExpression(UnitExpression(value: 1, unit: unit)), to: source) else { return EvaluationResult.none }
                    return .unitExpression(UnitExpression(value: result.value, unit: result.unit, prefersCompoundUnitFormatting: true))
                }
            },
        ]
    }

    /// Frames, revolutions and hertz count cycles a second, so they convert into each other (`24.16 fps in kHz` = 0.02416 kHz,
    /// `10 rpm in Hz` = 0.1666666667 Hz, `10 Hz in fps` = 10 fps, `10 Hz in rad/s` = 62.8318530718 rad/s).
    private static let twoPi = Decimal(string: "6.283185307179586")!

    private static func cyclesPerSecond(_ expression: UnitExpression) -> Decimal? {
        switch expression.unit.unitType {
        case .frequency, .frameRate: UnitConversion.base(expression.value, expression.unit)
        case .angularVelocity: CurrencyArithmetic.ratio(UnitConversion.base(expression.value, expression.unit), twoPi)
        default: nil
        }
    }

    /// A time into a duration is its time of day in its own zone or its calendar's, never the machine's (`3pm in hours` = 15
    /// hours, `now in mo`); a date alone converts to nothing.
    private static let timedDates: Set<Datestamp.DatestampType> = [
        .clockTime, .utcTime, .now, .nowInTimezone, .weekdayWithClockTime, .dayMonthYearWithClockTimeDownToMinutes,
        .dayMonthYearWithClockTimeDownToSeconds, .dayMonthYearWithClockTimeDownToSubSeconds,
    ]

    /// An amount into a unit; a range and an ISO date stay (`2026-03-04T10:00:00Z in mi`). A duration is an hour angle (`1 hour in degrees` = 15°, `90 degrees in hours` = 6h 0m 0s), a
    /// rate unit into one of its parts is a rate (`5 mph in ft` = 26,400 feet/hour), and into a currency a mismatch.
    static func converted(_ value: EvaluationResult, to unit: RaqamUnit) -> EvaluationResult? {
        if case .unitRange = value { return value }
        if case .iso8601 = value { return value }
        if case .date(let stamp) = value, unit.unitType == .duration, timedDates.contains(stamp.type) {
            var calendar = Calendar(identifier: .gregorian)
            // A date-seeking answer's clock is the machine's (`3 hours` then `line1 in minutes` = 1,290 min on a +03 machine).
            calendar.timeZone = stamp.debugZone ?? stamp.timezone ?? stamp.calendarEnvironment.calendar.timeZone
            let seconds = Decimal(stamp.date.timeIntervalSince(calendar.startOfDay(for: stamp.date)).rounded(.down))
            return .unitExpression(UnitExpression(value: UnitConversion.value(seconds, from: UnitIdentifier.seconds.unit, to: unit), unit: unit))
        }
        if case .timestamp(let timestamp) = value {
            guard unit.unitType == .duration else { return .error(.UnitMismatch) }
            return converted(.unitExpression(UnitExpression(value: timestamp.decimalValue, unit: UnitIdentifier.seconds.unit)), to: unit)
        }
        if case .pitch = value, unit.unitType == .duration { return .error(.UnitMismatch) }
        if case .pitch(let pitch) = value { return converted(.unitExpression(Music.frequency(pitch)), to: unit) }
        // An angle is nothing of any other unit than an angle or a time (`5 in dms in km` = 0 km).
        if case .degreesMinutesSeconds = value, ![.angle, .duration].contains(unit.unitType) { return .unitExpression(UnitExpression(value: 0, unit: unit)) }
        if case .degreesMinutesSeconds(let dms) = value { return converted(.unitExpression(Sexagesimal.degrees(dms)), to: unit) }
        if case .pace(let pace) = value { return unit.unitType == .speed ? PaceArithmetic.speed(pace, in: unit) : .error(.UnitMismatch) }
        if case .percentageRate(let rate) = value { return RateArithmetic.converted(rate, per: unit) }
        if case .unitExpression(let expression) = value, let cycles = cyclesPerSecond(expression), cyclesPerSecond(UnitExpression(value: 1, unit: unit)) != nil,
           unit.unitType != expression.unit.unitType {
            return .unitExpression(UnitExpression(value: CurrencyArithmetic.ratio(cycles, cyclesPerSecond(UnitExpression(value: 1, unit: unit))!), unit: unit))
        }
        if let rate = RateArithmetic.rate(value) {
            if let amount = RateArithmetic.fuelAmount(rate, into: unit) { return converted(.unitExpression(amount), to: unit) }
            return RateArithmetic.inUnit(rate, unit) ?? RateArithmetic.retargeted(rate, unit)
        }
        guard !unit.isCurrency else {
            guard case .unitExpression(let expression) = value, !expression.unit.isCurrency else { return nil }
            return .error(.UnitMismatch)
        }
        switch value {
        case .unitExpression(let expression):
            let expression = UnitClash.reread(expression, into: unit)
            let unit = poweredLength(UnitClash.target(unit, for: expression.unit), for: expression.unit.unitType)
            if let reciprocal = UnitConversion.reciprocal(expression, to: unit) { return .unitExpression(reciprocal) }
            if expression.unit.unitType == .duration, unit.unitType == .angle {
                return .unitExpression(UnitExpression(value: UnitConversion.fromBase(CurrencyArithmetic.ratio(UnitArithmetic.base(expression), 240), unit), unit: unit))
            }
            if expression.unit.unitType == .angle, unit.identifier == .hours { return Sexagesimal.dms(.unitExpression(expression), representation: .hours) }
            if !UnitConversion.areConvertible(expression.unit, unit), let (of, per) = UnitRelations.parts(expression.unit.identifier),
               UnitConversion.areConvertible(of.unit, unit) || UnitConversion.areConvertible(per.unit, unit) {
                return RateArithmetic.retargeted(UnitRate(value: expression.value, ofUnit: of.unit, perUnit: per.unit), unit)
            }
            guard UnitConversion.areConvertible(expression.unit, unit) else { return .error(.UnitMismatch) }
            return .unitExpression(UnitExpression(value: Workdays.value(expression.value, from: expression.unit, to: unit), unit: unit))
        case .percentage, .boolean:
            return value
        default:
            guard CurrencyArithmetic.isNumber(value), let number = value.decimalValue else { return nil }
            return .unitExpression(UnitExpression(value: number, unit: unit))
        }
    }
}

extension Juxtaposition {
    /// Adjacent amounts of one kind add (`5 kg 3 kg` = 8 kg, `3 inches 5 ft` = 5 feet 3 inches), and so does an angle
    /// right before a length or time (`6° 2 km` is a mismatch, `6° at 2 km` = 2 km). An amount divides by one that one of some unit times gives one
    /// of it (`100 W 5 V` = 20 amps, `6 km 2 hours` = 3 km/hour); other kinds stay apart (`6 km 2 s` = 2 s).
    static var units: [Juxtaposition] {
        [
            Juxtaposition { left, right in
                guard left.type == .unitExpression, right.type == .unitExpression, case .unitExpression(let a) = left.result, case .unitExpression(let b) = right.result,
                      !a.unit.isCurrency, !b.unit.isCurrency else { return nil }
                let (x, y) = UnitClash.reread(.additionOperator, a, b) ?? (a, b)
                if x.unit.unitType == y.unit.unitType { return (.additionOperator, 3) }
                if !right.followsWord, x.unit.unitType == .angle && [.length, .duration].contains(y.unit.unitType) || x.unit.unitType == .frames && y.unit.unitType == .duration {
                    return (.additionOperator, 3)
                }
                return UnitRelations.divides(a.unit, b.unit) ? (.divisionOperator, 2) : nil
            },
        ]
    }
}
