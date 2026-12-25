import Foundation

struct ConverterHandler: Sendable {
    let identifier: ConverterIdentifier
    /// The customization is the evaluation's: it carries now and the machine calendar.
    let convert: @Sendable (EvaluationResult, Token, EngineCustomization) -> EvaluationResult?

    private static func numeric(_ value: EvaluationResult) -> Decimal? {
        guard OperandKind(value) != .unitExpression, OperandKind(value) != .currency else { return nil }
        return value.booleanValue.map { $0 ? 1 : 0 } ?? value.decimalValue
    }

    private static func number(_ identifier: ConverterIdentifier, _ convert: @escaping @Sendable (Decimal, Token) -> EvaluationResult?) -> ConverterHandler {
        ConverterHandler(identifier: identifier) { value, token, customization in numeric(value).flatMap { convert($0, token) } }
    }

    /// A format converter leaves the listed kinds as they are (`true as %` = true, `2x as scientific` = 2x).
    private static func format(_ identifier: ConverterIdentifier, keeping kept: Set<OperandKind>, _ convert: @escaping @Sendable (Decimal, Token) -> EvaluationResult?) -> ConverterHandler {
        ConverterHandler(identifier: identifier) { value, token, customization in kept.contains(OperandKind(value)) ? value : numeric(value).flatMap { convert($0, token) } }
    }

    /// Rounding keeps percentages (rounded as shown, in percent), fractions and unit expressions, leaves multipliers
    /// alone and has no result for booleans (`2.5x rounded` = 2.5x, `true rounded` is none). A rate keeps its units, a percentage
    /// rate rounding its fraction (`$1.23456 per week to 3 dp` = $1.24/week, `20.555%/year to 1 dp` = 20% / year).
    private static func rounding(_ identifier: ConverterIdentifier, _ round: @escaping @Sendable (Decimal, Token) -> Decimal?) -> ConverterHandler {
        ConverterHandler(identifier: identifier) { value, token, customization in
            switch value {
            case .percentage(let percentage):
                return round(percentage.decimalValue * 100, token).map { .percentage(Percentage(decimalValue: $0 / 100)) }
            case .boolean: return EvaluationResult.none
            case .multiplier: return value
            case .fraction(let fraction): return round(fraction.decimalValue, token).map { .fraction(Fraction(decimalValue: $0)) }
            case .unitRate(let rate):
                return round(rate.value, token).map { .unitRate(UnitRate(value: $0, ofUnit: rate.ofUnit, perUnit: rate.perUnit, prefersCompoundUnitFormatting: rate.prefersCompoundUnitFormatting)) }
            case .decimalRate(let rate): return round(rate.value, token).map { .decimalRate(DecimalRate(value: $0, perUnit: rate.perUnit)) }
            case .percentageRate(let rate):
                return round(rate.percentage.decimalValue, token).map { .percentageRate(PercentageRate(percentage: Percentage(decimalValue: $0), perUnit: rate.perUnit)) }
            case .unitExpression(let expression):
                return round(expression.value, token).map {
                    .unitExpression(UnitExpression(value: $0, unit: expression.unit, prefersCompoundUnitFormatting: expression.prefersCompoundUnitFormatting, label: expression.label))
                }
            default:
                return numeric(value).flatMap { round($0, token) }.map(Arithmetic.result)
            }
        }
    }

    private static func parameter(_ token: Token) -> Decimal? {
        for child in token.children {
            if [.number, .numberWord, .ordinalNumber, .fraction].contains(child.type), let value = child.value?.decimalValue { return value }
            if child.type == .percentage, let value = parameter(child) { return value / 100 }
            if let value = parameter(child) { return value }
        }
        return nil
    }

    /// Rounds a percentage by its fraction of one (`50% to nearest 10` = 0%), other numbers to decimals. Two numbers leave the
    /// value as it is (zh's literal prototype `56 向上到最近的 10`).
    private static func nearest(_ identifier: ConverterIdentifier, _ mode: NSDecimalNumber.RoundingMode) -> ConverterHandler {
        ConverterHandler(identifier: identifier) { value, token, customization in
            if token.children.filter({ $0.type == .number }).count > 1 { return value }
            switch value {
            case .percentage(let percentage):
                return nearest(percentage.decimalValue, parameter(token), mode).map { .percentage(Percentage(decimalValue: $0)) }
            // To the nearest 0 the amount overflows (`$5 to nearest 0`, `5 km to nearest 0` = Error: ∞ as a unit expression).
            case .unitExpression(let expression) where parameter(token) == 0:
                return .unitExpression(UnitExpression(value: .nan, unit: expression.unit, prefersCompoundUnitFormatting: expression.prefersCompoundUnitFormatting, label: expression.label))
            case .unitExpression(let expression):
                return nearest(expression.value, parameter(token), mode).map {
                    .unitExpression(UnitExpression(value: $0, unit: expression.unit, prefersCompoundUnitFormatting: expression.prefersCompoundUnitFormatting, label: expression.label))
                }
            // Rounding a number to the nearest 0 overflows (`5 to nearest 0` = Error: ∞).
            case _ where parameter(token) == 0 && numeric(value) != nil:
                return .error(.Infinity)
            default:
                return numeric(value).flatMap { nearest($0, parameter(token), mode) }.map(Arithmetic.result)
            }
        }
    }

    /// Halves round toward positive infinity (`-125 to nearest 10` is -120).
    private static func nearest(_ value: Decimal, _ step: Decimal?, _ mode: NSDecimalNumber.RoundingMode) -> Decimal? {
        guard let step = step?.magnitude, step != 0 else { return nil }
        // The multiples of a negative step are those of its size (`37 to nearest -10` = 40).
        let quotient = Arithmetic.quotient(value, step)
        return (mode == .plain ? (quotient + Decimal(string: "0.5")!).rounded(0, .down) : quotient.rounded(0, mode)) * step
    }

    static let core: [ConverterHandler] = [
        number(.toDecimal) { value, _ in .decimal(value) },
        // A ratio as written stays as written (preserve view: `(8/2) as fraction` = 8/2).
        ConverterHandler(identifier: .toFraction) { value, _, customization in
            if case .fraction(let fraction) = value, fraction.style == .literalRatio { return value }
            // A fraction of an amount keeps its unit (`$1.5 in fraction in fraction` = 1 ½ USD).
            if case .fraction(let fraction) = value, fraction.unitValue != nil { return value }
            if case .boolean = value { return value }
            return numeric(value).map { .fraction(Fraction(decimalValue: $0)) }
        },
        format(.toScientificNotation, keeping: [.boolean, .percentage, .multiplier, .fraction]) { value, _ in .scientificNotation(value) },
        format(.toMultiplier, keeping: [.boolean]) { value, _ in .multiplier(Multiplier(decimalValue: value)) },
        format(.toPercentage, keeping: [.boolean]) { value, _ in .percentage(Percentage(decimalValue: value)) },
        number(.toHexadecimal) { value, _ in Radix.converted(.hex, value) },
        number(.toBinary) { value, _ in Radix.converted(.binary, value) },
        number(.toOctal) { value, _ in Radix.converted(.octal, value) },
        number(.toBaseX) { value, token in
            switch parameter(token).map(Radix.integer) {
            case 2: Radix.converted(.binary, value)
            case 8: Radix.converted(.octal, value)
            case 10: .decimal(value)
            case 16: Radix.converted(.hex, value)
            default: EvaluationResult.none
            }
        },
        rounding(.rounded) { value, _ in value.rounded(0, .plain) },
        rounding(.roundedUp) { value, _ in value.rounded(0, .up) },
        rounding(.roundedDown) { value, _ in value.rounded(0, .down) },
        rounding(.roundedToDp) { value, token in value.rounded(parameter(token)?.roundedInt ?? 0, .plain) },
        nearest(.roundedToNearestX, .plain),
        nearest(.roundedUpToNearestX, .up),
        nearest(.roundedDownToNearestX, .down),
        number(.roundedToNearestFraction) { value, token in nearestFraction(value, token, unit: nil) },
        // An amount keeps its unit on the fraction (`1.3 kg to nearest 8th` = 1 2/8 kg, `$1.3 to nearest 8th` = 1 2/8 USD).
        ConverterHandler(identifier: .roundedToNearestFraction) { value, token, customization in
            guard case .unitExpression(let expression) = value else { return nil }
            return nearestFraction(expression.value, token, unit: expression.unit)
        },
    ]

    private static func nearestFraction(_ value: Decimal, _ token: Token, unit: RaqamUnit?) -> EvaluationResult? {
        guard let denominator = parameter(token), denominator > 0, let preferred = Int(denominator.description) else { return nil }
        let steps = (value * denominator).rounded(0, .plain)
        return .fraction(Fraction(decimalValue: steps * Arithmetic.quotient(1, denominator), unitValue: unit, preferredDenominator: preferred))
    }

    static let registry: [ConverterIdentifier: [ConverterHandler]] = Dictionary(grouping: core + currency + units + datetime) { $0.identifier }

    /// Converters with a number of their own convert nothing, and any error but an overflow, as 0 (`(1 2) in base 8` =
    /// 0o0, `(1 2) to nearest 5` = 0, `* 19 to nearest 5` = 0, `6/0 to nearest 10` = 0, `2^10000 to nearest 5` = Error: ∞).
    /// An overflow in a radix is 0 (`9^999 in hex` = 0x0, `3 mod 0 in hex` = 0x0).
    /// An overflow also keeps its kind as a fraction, multiplier or percentage (`2^10000 to fraction` = Error: ∞ as a fraction,
    /// `2^10000 as %` is none).
    private static let radixTargets: Set<ConverterIdentifier> = [.toHexadecimal, .toBinary, .toOctal, .toBaseX, .toFraction, .toMultiplier, .toPercentage]

    private static let zeroForNothing: Set<ConverterIdentifier> = [.toBaseX, .roundedToNearestX, .roundedUpToNearestX, .roundedDownToNearestX, .roundedToNearestFraction]

    private static let nearestSteps: Set<ConverterIdentifier> = [.roundedToNearestX, .roundedUpToNearestX, .roundedDownToNearestX]

    private static let unitPassing: Set<ConverterIdentifier> = [.toHexadecimal, .toBinary, .toOctal, .toScientificNotation, .toFraction, .toPercentage,
                                                                .toMultiplier, .toDecimal, .rounded, .roundedUp, .roundedDown, .roundedToDp, .toDMS]

    private static let datePassing: Set<ConverterIdentifier> = [.toHexadecimal, .toBinary, .toOctal, .toScientificNotation, .toFraction, .toPercentage,
                                                                  .toMultiplier, .rounded, .roundedUp, .roundedDown, .toDMS, .toHMS, .toPitch, .toMIDI]

    static func convert(_ value: EvaluationResult, _ token: Token, in customization: EngineCustomization) -> EvaluationResult {
        if let converted = ConversionOverride.first(value, token) { return converted }
        switch value {
        case .none where token.converterIdentifier.map(zeroForNothing.contains) == true: return convert(.decimal(0), token, in: customization)
        // So does a frametime, a timestamp or a pitch (`00:01:00:12 to nearest 5` = 0), and a unit in a base.
        case .frametime where token.converterIdentifier.map(zeroForNothing.contains) == true, .pitch where token.converterIdentifier.map(zeroForNothing.contains) == true,
             .timestamp where token.converterIdentifier.map(zeroForNothing.contains) == true && token.converterIdentifier != .roundedToNearestFraction, .unit where token.converterIdentifier == .toBaseX:
            return convert(.decimal(0), token, in: customization)
        case .timestamp where [.roundedToDp, .toCurrencyWithExplicitRate].contains(token.converterIdentifier): return .error(.SilentError)
        case .timestamp where [.rounded, .roundedUp, .roundedDown].contains(token.converterIdentifier): return .none
        case .pitch where token.converterIdentifier == .toMultiplier: return .none
        case .pitch where [.rounded, .roundedUp, .roundedDown].contains(token.converterIdentifier): return value
        case .error(let error) where error != .Infinity && token.converterIdentifier.map(zeroForNothing.contains) == true:
            return convert(.decimal(0), token, in: customization)
        case .error(.Infinity) where token.converterIdentifier.map(radixTargets.contains) == true: return convert(.decimal(.nan), token, in: customization)
        case .error, .pending, .failed, .none: return value
        case .variable(let variable): return convert(variable.definition ?? .none, token, in: customization)
        // A multiplier is no amount (`2x in USD`, `CAD (2x)` = 2x).
        case .multiplier where token.converterIdentifier == .toUnit: return value
        // A cadence takes no converter (`every 2 weeks in days` = every 2 weeks).
        case .cadence: return value
        // A bare unit passes a number format or rounding, and rounds to the nearest step or fraction as nothing of it (`5 * (kg as sci)`
        // = 5 kg, `(kg as sci) + 1` = Error: incompatible units, `(kg to nearest 10) + 1` = 1 kg, `kg to nearest 8th` = 0).
        case .unit(let unit) where token.converterIdentifier.map(nearestSteps.contains) == true: return .unitExpression(UnitExpression(value: 0, unit: unit))
        case .unit(let unit) where token.converterIdentifier == .roundedToNearestFraction:
            return convert(.unitExpression(UnitExpression(value: 0, unit: unit)), token, in: customization)
        case .unit where token.converterIdentifier.map(unitPassing.contains) == true: return value
        case .frametime(let frametime): return DateConversion.frametime(frametime, token, now: customization.clock())
        // So does a pitch (`A3 as number` = A3).
        case .pitch where token.converterIdentifier.map(unitPassing.contains) == true: return value
        // A date passes a number format (`March 2024 in hex` = March 2024, `Q1 rounded`, `10:30 to fraction` = 10:30 AM).
        case .date where token.converterIdentifier.map(datePassing.contains) == true, .datespan where token.converterIdentifier.map(datePassing.contains) == true:
            return value
        case .date(let stamp) where token.converterIdentifier == .toDecimal: return .decimal(stamp.decimalValue)
        case .datespan where token.converterIdentifier == .toDecimal: return value
        default: break
        }
        guard let identifier = token.converterIdentifier else { return value }
        // A dose or a slope is its number to a number form (`5 m/km in %` = 0.5%).
        if case .unitRate(let rate) = value, let of = rate.ofUnit, RateArithmetic.isShare(of, rate.perUnit), [.toPercentage, .toDecimal, .toFraction, .toMultiplier, .toScientificNotation].contains(identifier) {
            return convert(.decimal(UnitConversion.value(rate.value, from: of, to: rate.perUnit)), token, in: customization)
        }
        if keptTimes[identifier]?.contains(OperandKind(value)) == true || keepsForm(value, identifier) { return value }
        // Scientific notation is its number to a unit or an angle (`5 as scientific in g` = 5 g, `in dms` = 5° 0′ 0″).
        if case .scientificNotation(let number) = value, [.toUnit, .toDMS, .toHMS, .toPitch].contains(identifier) { return convert(.decimal(number), token, in: customization) }
        return registry[identifier]?.firstMap { $0.convert(value, token, customization) } ?? unread(value, token, identifier, in: customization)
    }

    /// Number forms and rates a converter of plain numbers leaves alone (`0.5 as fraction to date` = ½, `2x in dms` = 2x, `0x1F to
    /// midi` = 0x1F, `5 kg/day as fraction` = 5 kg/day, `51.4 to midi` = 51.4).
    private static func keepsForm(_ value: EvaluationResult, _ identifier: ConverterIdentifier) -> Bool {
        switch value {
        case .fraction(let fraction) where fraction.style == .derived: [.toDate, .toTimestamp, .toISO8601, .toDMS, .toHMS, .toMIDI, .toPitch].contains(identifier)
        case .multiplier: [.toDate, .toTimestamp, .toDMS, .toHMS, .toMIDI, .toPitch].contains(identifier)
        case .hex, .octal, .binary: identifier == .toMIDI
        case .decimal(let number): identifier == .toMIDI && number != number.floored
        case .unitRate, .decimalRate, .percentageRate: [.toDate, .toTimestamp, .toFraction, .toScientificNotation].contains(identifier)
        case .laptime: identifier == .toHMS
        case .timestamp: [.toHexadecimal, .toBinary, .toOctal, .toFraction, .toPercentage, .toScientificNotation, .toDecimal].contains(identifier)
        default: false
        }
    }

    /// What a converter makes of a value it does not read: the value itself (`5 to hours and minutes` = 5, `5% in dms` = 5%, `Q1 to
    /// 2 dp`), none for an amount (`5 kg to date`) or a number whose step is past Int (`2 to nearest 9223372036854775808th`). A time
    /// gives a rounding step or a base its number, or 0 (`1h30m in base 2` = 0b10, `Q1 to nearest 5` = 0), and a day is an error there
    /// (`now to 2 dp`).
    private static func unread(_ value: EvaluationResult, _ token: Token, _ identifier: ConverterIdentifier, in customization: EngineCustomization) -> EvaluationResult {
        let takesNumber = zeroForNothing.contains(identifier)
        switch value {
        case .unitExpression, .unit: return .none
        case .decimal where takesNumber: return .none
        case .date where identifier == .roundedToNearestFraction: return convert(.decimal(0), token, in: customization)
        case .date where takesNumber || [.roundedToDp, .toCurrencyWithExplicitRate].contains(identifier): return .error(.SilentError)
        case .date, .datespan:
            if [.toUnit, .toTimespan, .toDateFormatWithTemplate].contains(identifier) { return .none }
        case .laptime where identifier == .toUnit: return .error(.UnitMismatch)
        case .laptime, .timespan:
            guard takesNumber || identifier == .toDecimal else {
                return OperandKind(value) == .timespan && [.toUnit, .rounded, .roundedUp, .roundedDown, .roundedToDp].contains(identifier) ? .none : value
            }
            guard let number = Timespans.number(value) else { return value }
            if case .laptime = value, takesNumber { return convert(.decimal(0), token, in: customization) }
            let converted = convert(.decimal(number), token, in: customization)
            guard nearestSteps.contains(identifier) else { return converted }
            // A step rounds the number of its largest unit and reads it as seconds (`30 min 30 s to nearest 5` = 30 s).
            return .timespan(Timespan(dateComponents: DateComponents(second: converted.decimalValue?.floored.checkedInt ?? 0)))
        case .pitch where [.toTimezone, .toDateFormatWithTemplate].contains(identifier): return .none
        default: break
        }
        return takesNumber ? convert(.decimal(0), token, in: customization) : value
    }

    /// A display format leaves a time as it is (`5pm to hex` = 5:00 PM, `3 hours 30 min as %` = 3 hours 30 min,
    /// `2:30:00 rounded` = 02:30:00; `3 hours 30 min rounded` is none).
    private static let keptTimes: [ConverterIdentifier: Set<OperandKind>] = {
        let times: Set<OperandKind> = [.date, .timespan, .laptime]
        var kept = Dictionary(uniqueKeysWithValues: [ConverterIdentifier.toHexadecimal, .toBinary, .toOctal, .toScientificNotation, .toPercentage, .toFraction, .toMultiplier].map { ($0, times) })
        kept[.rounded] = [.date, .laptime]
        return kept
    }()
}
