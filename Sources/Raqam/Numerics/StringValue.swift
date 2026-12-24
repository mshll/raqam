import Foundation

extension Decimal {
    var significantDescription: String {
        if isNaN { return "" }
        var value = self
        if value != 0 {
            let mostSignificantDigit = Int(exponent) + significand.description.count - 1
            value = rounded(14 - mostSignificantDigit, .bankers)
        }
        return NumberFormat(locale: "en_US_POSIX", grouping: false, roundingMode: .halfEven, maximumFractionDigits: 35).string(value)
    }
}

extension EvaluationResult {
    public var stringValue: String? {
        switch self {
        case .decimal(let value), .scientificNotation(let value): value.significantDescription
        case .fraction(let fraction): fraction.decimalValue.significantDescription
        case .percentage(let percentage): (percentage.decimalValue * 100).description + "%"
        case .multiplier(let multiplier): multiplier.decimalValue.description + "x"
        case .unitExpression(let expression): expression.debugDescription
        case .boolean(let value): value ? "true" : "false"
        case .rawString(let text): text
        case .error(let error): error.displayText
        case .variable(let variable): variable.definition?.stringValue ?? variable.name
        default: nil
        }
    }
}
