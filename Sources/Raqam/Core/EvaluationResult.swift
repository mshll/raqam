import Foundation

public enum EvaluationError: Error, Hashable, Sendable {
    case UnitMismatch
    case UnsupportedUnitMultiplication
    case UnsupportedRate
    case UnsupportedExponentOperation
    case Infinity
    case ImaginaryNumber
    case DivideByZero
    case BadDivision
    case ImpreciseResult
    case SilentError
    case Other
}

// WARNING: `String(reflecting:)` of this enum is compared as text, so case order, payload types and stored fields must stay.
public indirect enum EvaluationResult: Hashable, @unchecked Sendable {
    case rawString(String)
    case decimal(Decimal)
    case percentage(Percentage)
    case fraction(Fraction)
    case scientificNotation(Decimal)
    case binary(UInt)
    case octal(UInt)
    case hex(UInt)
    case multiplier(Multiplier)
    case boolean(Bool)
    case unitExpression(UnitExpression)
    case decimalRate(DecimalRate)
    case unitRate(UnitRate)
    case percentageRate(PercentageRate)
    case unitRange(UnitRange)
    case date(Datestamp)
    case datespan(Datespan)
    case iso8601(iso8601)
    case timestamp(Timestamp)
    case timespan(Timespan)
    case laptime(Laptime)
    case pace(Pace)
    case frametime(Frametime)
    case gpsCoordinates(GPSCoordinates)
    case degreesMinutesSeconds(DegreesMinutesSeconds)
    case resolution(Resolution)
    case salesTax(SalesTax)
    case pitch(Pitch)
    case unit(RaqamUnit)
    case substance(Substance)
    case place(Place)
    case periodicity(Periodicity)
    case cadence(Cadence)
    case dynamicPlace(String)
    case customType(CustomType)
    case statisticType(StatisticType)
    case list(List)
    case variable(Variable)
    case addingContext(context: String, toResult: EvaluationResult)
    case error(EvaluationError)
    case customUnit(CustomUnit)
    case pending
    case failed
    case none
}

extension EvaluationResult {
    public var decimalValue: Decimal? {
        switch self {
        case .decimal(let value), .scientificNotation(let value): value
        case .percentage(let percentage): percentage.decimalValue
        case .fraction(let fraction): fraction.decimalValue
        case .multiplier(let multiplier): multiplier.decimalValue
        case .binary(let value), .octal(let value), .hex(let value): Decimal(value)
        case .unitExpression(let expression): expression.value
        case .unitRate(let rate): rate.value
        case .decimalRate(let rate): rate.value
        case .percentageRate(let rate): rate.percentage.decimalValue
        case .timestamp(let timestamp): timestamp.decimalValue
        case .variable(let variable): variable.definition?.decimalValue
        case .addingContext(_, let result): result.decimalValue
        default: nil
        }
    }

    public var unitExpressionValue: UnitExpression? {
        switch self {
        case .unitExpression(let expression): expression
        case .variable(let variable): variable.definition?.unitExpressionValue
        case .addingContext(_, let result): result.unitExpressionValue
        default: nil
        }
    }

    public var rateValue: UnitRate? {
        if case .unitRate(let rate) = self { return rate }
        if case .variable(let variable) = self { return variable.definition?.rateValue }
        return nil
    }

    public var booleanValue: Bool? {
        if case .boolean(let value) = self { return value }
        if case .variable(let variable) = self { return variable.definition?.booleanValue }
        return nil
    }

    public var percentageValue: Percentage? {
        if case .percentage(let value) = self { return value }
        if case .variable(let variable) = self { return variable.definition?.percentageValue }
        return nil
    }

    public var unitRangeValue: UnitRange? {
        if case .unitRange(let value) = self { return value }
        return nil
    }

    public var datestampValue: Datestamp? {
        switch self {
        case .date(let value): value
        case .iso8601(let value): value.datestamp
        case .variable(let variable): variable.definition?.datestampValue
        default: nil
        }
    }

    public var datespanValue: Datespan? {
        if case .datespan(let value) = self { return value }
        if case .variable(let variable) = self { return variable.definition?.datespanValue }
        return nil
    }

    public var placeValue: Place? {
        if case .place(let value) = self { return value }
        return nil
    }

    public var timespanValue: Timespan? {
        if case .timespan(let value) = self { return value }
        if case .variable(let variable) = self { return variable.definition?.timespanValue }
        return nil
    }

    public var unitValue: RaqamUnit? {
        if case .unit(let value) = self { return value }
        return nil
    }

    public var substanceValue: Substance? {
        if case .substance(let value) = self { return value }
        return nil
    }

    public var gpsCoordinatesValue: GPSCoordinates? {
        if case .gpsCoordinates(let value) = self { return value }
        return nil
    }

    public var dmsValue: DegreesMinutesSeconds? {
        if case .degreesMinutesSeconds(let value) = self { return value }
        return nil
    }

    public var variableValue: Variable? {
        if case .variable(let value) = self { return value }
        return nil
    }

    public var errorValue: EvaluationError? {
        if case .error(let value) = self { return value }
        if case .variable(let variable) = self { return variable.definition?.errorValue }
        return nil
    }
}
