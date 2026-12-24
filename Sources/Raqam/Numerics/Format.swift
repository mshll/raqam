import Foundation

extension Engine {
    func format(_ result: EvaluationResult, tokens: TokenList?, preferences: FormattingPreferences?) -> CalculationResult {
        var formatter = ResultFormatter(customization: customization, preferences: preferences ?? FormattingPreferences(), tokens: tokens)
        formatter.namedScale = formatter.namedScale(of: result)
        let (formatted, text) = formatter.format(result)
        return CalculationResult(evaluationResult: formatted, stringValue: formatter.preferences.disableFormatting ? "" : text, parsedExpression: tokens)
    }
}

struct ResultFormatter {
    static let infinityText = EvaluationError.Infinity.displayText

    let customization: EngineCustomization
    let preferences: FormattingPreferences
    var tokens: TokenList?
    /// The thousands, millions or billions the line asks to be shown in.
    var namedScale: Decimal?

    var locale: Locale { customization.locale }

    func format(_ result: EvaluationResult) -> (EvaluationResult, String) {
        switch result {
        case .decimal(let value):
            if value.isInteger && 0 <= value && value < 1000 && namedScale == nil {
                return (result, locale.numberingSystem == .latin ? String(NSDecimalNumber(decimal: value).intValue) : plainText(value, minimumFractionDigits: 0))
            }
            guard let text = decimalText(value) else { return (.error(.Infinity), Self.infinityText) }
            return (result, text)
        case .scientificNotation(let value):
            guard let text = decimalText(value, scientific: true) else { return (.error(.Infinity), Self.infinityText) }
            return (result, text)
        // A NaN percentage, from an overflow, is nothing (`5% + 2^10000`, `(2^10000)%`).
        case .percentage(let percentage) where percentage.decimalValue.isNaN: return (.none, "")
        case .percentage(let percentage):
            guard let text = percentageText(percentage.decimalValue) else { return (.error(.Infinity), Self.infinityText) }
            return (result, text)
        case .fraction(let fraction): return (result, fractionResultText(fraction))
        case .binary(let value): return (result, "0b" + String(value, radix: 2))
        case .octal(let value): return (result, "0o" + String(value, radix: 8))
        case .hex(let value): return (result, "0x" + String(value, radix: 16, uppercase: true))
        case .multiplier(let multiplier): return (result, (decimalText(multiplier.decimalValue) ?? Self.infinityText) + "x")
        case .gpsCoordinates(let coordinates): return (result, gpsText(coordinates))
        case .boolean(let value): return (result, value ? "true" : "false")
        case .rawString(let text): return (result, text)
        case .cadence(let cadence): return (result, cadence.sourceText)
        case .unitExpression(let expression): return unitExpression(expression)
        case .unitRate(let rate): return unitRate(rate)
        case .decimalRate(let rate): return (result, decimalRateText(rate))
        case .percentageRate(let rate): return (result, percentageRateText(rate))
        case .addingContext(let context, let inner):
            let (formatted, text) = format(inner)
            return (.addingContext(context: context, toResult: formatted), "\(text) (\(context))")
        case .variable(let variable): return (result, variableText(variable.definition ?? .none))
        case .error(.Other): return (.none, "")
        case .error(let error): return (result, error.displayText)
        case .pending: return (result, "pending…")
        case .failed: return (result, "⚠️")
        case .none: return (.none, "")
        case .date, .datespan, .iso8601, .timespan, .laptime, .pace, .frametime, .timestamp:
            return (result, DateFormatting(customization: customization) { decimalText($0) ?? Self.infinityText }.text(result) ?? "")
        default: return (result, otherResultText(result))
        }
    }

    func fractionResultText(_ fraction: Fraction) -> String {
        let text = fractionText(fraction) ?? Self.infinityText
        // Only a shown ratio carries the unit; a value shown as a decimal (whole, negative, no ratio) drops it: `$50 as fraction` = 50,
        // `-$1.5 as fraction` = -1.5.
        guard let unit = fraction.unitValue, text != decimalText(fraction.decimalValue) else { return text }
        return text + " " + unitName(unit, amount: fraction.decimalValue)
    }

    func unitExpression(_ expression: UnitExpression) -> (EvaluationResult, String) {
        if expression.value.isNaN { return (.unitExpression(expression), Self.infinityText) }
        guard let precision = CurrencyPrecision(expression.unit) else {
            return (.unitExpression(expression), unitExpressionText(expression))
        }
        let (stored, number) = currencyAmount(expression.value, unit: expression.unit, precision: precision)
        let rounded = UnitExpression(value: stored, unit: expression.unit, prefersCompoundUnitFormatting: expression.prefersCompoundUnitFormatting, label: expression.label)
        if expression.unit.unitDescription?.representsCustomUnit == true { return (.unitExpression(rounded), unitExpressionText(rounded)) }
        return (.unitExpression(rounded), currencyText(number ?? Self.infinityText, unit: expression.unit))
    }

    func variableText(_ definition: EvaluationResult) -> String {
        if case .decimal(let value) = definition { return decimalText(value) ?? Self.infinityText }
        guard case .unitExpression(let expression) = definition, !expression.value.isNaN, CurrencyPrecision(expression.unit) != nil else {
            return format(definition).1
        }
        let number = decimalText(expression.value, currencyScalars: currencyScalarSystem(expression.unit), dp: preferences.dp, minimumFractionDigits: 2)
        return currencyText(number ?? Self.infinityText, unit: expression.unit)
    }

    func currencyText(_ number: String, unit: RaqamUnit) -> String {
        guard let entry = currencySymbol(unit) else { return number + " " + unit.symbol }
        let symbol = entry.replacementSymbol
        switch entry.position {
        case .before: return number.hasPrefix("-") ? "-" + symbol + number.dropFirst() : symbol + number
        case .beforeWithSpace: return symbol + " " + number
        case .after: return number + symbol
        case .afterWithSpace: return number + " " + symbol
        }
    }

    func displaysCurrencySymbol(_ unit: RaqamUnit) -> Bool {
        currencySymbol(unit) != nil
    }

    private func currencySymbol(_ unit: RaqamUnit) -> UnitSymbolReplacement? {
        guard preferences.currencyFormattingPreferences.useCurrencySymbols, unit.isCurrency else { return nil }
        return CurrencyCatalogue.current(customization).display[unit.identifier]
    }

    /// The unit after `/` in a rate: a currency shows its symbol (`5/€`, `0.1% / $`), a declared unit its name (`19 kg/box`).
    func perUnitName(_ unit: RaqamUnit) -> String {
        guard unit.unitDescription?.representsCustomUnit != true else { return unit.symbol }
        return currencySymbol(unit)?.replacementSymbol ?? unitName(unit, amount: 1)
    }

    func decimalRateText(_ rate: DecimalRate) -> String {
        (decimalText(rate.value) ?? Self.infinityText) + "/" + perUnitName(rate.perUnit)
    }

    func percentageRateText(_ rate: PercentageRate) -> String {
        (percentageText(rate.percentage.decimalValue) ?? Self.infinityText) + " / " + perUnitName(rate.perUnit)
    }
}

extension EvaluationError {
    var displayText: String {
        switch self {
        case .UnitMismatch: "Error: incompatible units"
        case .UnsupportedUnitMultiplication: "Error: unsupported multiplicative unit"
        case .UnsupportedRate: "Error: unsupported unit in rate"
        case .UnsupportedExponentOperation: "Error: unsupported exponent operation"
        case .Infinity: "Error: ∞"
        case .ImaginaryNumber: "Error: imaginary number"
        case .DivideByZero: "Error: divide by zero"
        case .BadDivision: "Error: division without divisor"
        case .ImpreciseResult: "Error: imprecision due to magnitude"
        case .SilentError, .Other: ""
        }
    }
}

private extension Locale.NumberingSystem {
    static let latin = Locale.NumberingSystem("latn")
}
