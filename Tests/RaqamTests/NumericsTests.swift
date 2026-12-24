import Foundation
import Testing
@testable import Raqam

/// Foundation's operators and Raqam's are both visible here; the test module's own win.
extension Decimal {
    static func * (lhs: Decimal, rhs: Decimal) -> Decimal { lhs.multiplying(by: rhs, .plain).value }
    static func / (lhs: Decimal, rhs: Decimal) -> Decimal { lhs.dividing(by: rhs, .plain).value }
}

private func decimal(_ text: some StringProtocol) -> Decimal? {
    Decimal(string: String(text), locale: Locale(identifier: "en_US_POSIX"))
}

private let subunitIdentifiers: [String: UnitIdentifier] = [
    "cents": .currencyDollarCents, "euro cents": .currencyEuroCents, "pence": .currencyBritishPence, "Satoshi": .currencySatoshi,
]

private func currencyUnit(_ text: String) -> RaqamUnit? {
    guard let identifier = subunitIdentifiers[text] ?? UnitIdentifier(rawValue: "currency" + text) else { return nil }
    let unit = RaqamUnit(identifier: identifier, symbol: text, converter: RaqamUnitConverterLinear(coefficient: 1))
    return CurrencyPrecision(unit) == nil ? nil : unit
}

private func formatted(_ result: EvaluationResult, _ preferences: FormattingPreferences? = nil) -> CalculationResult {
    EvaluationResultFormatter(customization: .notepad, formattingPreferences: preferences).format(result: result)
}

private func variable(_ definition: EvaluationResult?) -> EvaluationResult {
    var variable = Variable(name: "x")
    variable.definition = definition
    return .variable(variable)
}

private let fiveMeters = EvaluationResult.unitExpression(UnitExpression(value: 5, unit: RaqamUnit(identifier: .meters, symbol: "m", converter: RaqamUnitConverterLinear(coefficient: 1))))

@Test(arguments: [
    (EvaluationResult.decimal(Decimal(1) / Decimal(3)), "0.3333333333", EvaluationResult.decimal(Decimal(1) / Decimal(3))),
    (.decimal(1_234_567), "1.234567M", .decimal(1_234_567)),
    (.decimal(.nan), "Error: ∞", .error(.Infinity)),
    (.decimal(Decimal(string: "-0.0000000001")!), "-1e-10", .decimal(Decimal(string: "-0.0000000001")!)),
    (.scientificNotation(1234), "1,234", .decimal(1234)),
    (.scientificNotation(Decimal(string: "1e20")!), "1e20", .decimal(Decimal(string: "1e20")!)),
    (.hex(UInt.max), "0xFFFFFFFFFFFFFFFF", .hex(UInt.max)),
    (.octal(64), "0o100", .octal(64)),
    (.binary(0), "0b0", .binary(0)),
    (.percentage(Percentage(value: 12.5)), "1,250%", .percentage(Percentage(value: 12.5))),
    (.fraction(Fraction(decimalValue: 0.375, preferredDenominator: 16)), "0.375", .decimal(0.375)),
    (.fraction(Fraction(decimalValue: -0.75)), "-0.75", .decimal(-0.75)),
    (.addingContext(context: "ctx", toResult: .decimal(5)), "5", .decimal(5)),
    (.addingContext(context: "c", toResult: .percentage(Percentage(value: 0.5))), "50%", .percentage(Percentage(value: 0.5))),
    (.addingContext(context: "c", toResult: .multiplier(Multiplier(decimalValue: 2))), "2x", .multiplier(Multiplier(decimalValue: 2))),
    (.addingContext(context: "c", toResult: .hex(255)), "", .none),
    (.addingContext(context: "c", toResult: fiveMeters), "5 m (c)", .addingContext(context: "c", toResult: fiveMeters)),
    (variable(.scientificNotation(decimal("1234.5")!)), "1,234.5", .decimal(decimal("1234.5")!)),
    (variable(nil), "", .none),
    (.percentage(Percentage(value: .nan)), "", .none),
    (.error(.Other), "", .none),
    (.error(.SilentError), "", .error(.SilentError)),
    (.pending, "pending…", .pending),
    (.failed, "⚠️", .failed),
])
func evaluationResultFormatterReevaluates(result: EvaluationResult, text: String, reevaluated: EvaluationResult) {
    let calculation = formatted(result)
    #expect(calculation.stringValue == text)
    #expect(calculation.evaluationResult == reevaluated)
}

@Test func evaluationResultFormatterUsesItsPreferences() {
    var twoPlaces = FormattingPreferences()
    twoPlaces.dp = 2
    #expect(formatted(.scientificNotation(Decimal(1) / Decimal(3)), twoPlaces).stringValue == "0.33")
    #expect(formatted(.decimal(Decimal(string: "1234567.123456789123")!), .unformatted).stringValue == "1234567.123456789123")
}

@Test func percentageWhoseDisplayOverflowsIsInfinityInsteadOfACrash() {
    let uncompacted = Decimal(_exponent: 125, _length: 1, _isNegative: 0, _isCompact: 0, _reserved: 0, _mantissa: (10, 0, 0, 0, 0, 0, 0, 0))
    for value in [decimal("1e126")!, uncompacted] {
        let calculation = Engine(customization: .notepad).format(.percentage(Percentage(value: value)), tokens: nil, preferences: nil)
        #expect(calculation.evaluationResult == .error(.Infinity))
        #expect(calculation.stringValue == "Error: ∞")
    }
    #expect(formatted(.percentage(Percentage(value: decimal("1.2e126")!))).stringValue.hasSuffix("%"))
}

@Test func emptyVariableFormatsAsEmptyResult() {
    #expect(formatted(variable(nil)).isEmptyResult)
}

@Test func disabledFormattingStillRoundsCurrency() {
    var preferences = FormattingPreferences()
    preferences.disableFormatting = true
    let dollars = RaqamUnit(identifier: .currencyUSD, symbol: "USD", converter: RaqamUnitConverterLinear(coefficient: 1))
    let calculation = Engine(customization: .notepad).format(.unitExpression(UnitExpression(value: Decimal(string: "10.555")!, unit: dollars)), tokens: nil, preferences: preferences)
    #expect(calculation.stringValue == "")
    #expect(calculation.evaluationResult.unitExpressionValue?.value == Decimal(string: "10.56")!)
}

@Test(arguments: [
    ("0.1234567890123425", "0.123456789012342"), ("0.1234567890123435", "0.123456789012344"), ("1234567890123425", "1234567890123420"),
    ("0.12345678901234250000000000000000000049", "0.123456789012343"), ("1.23456789012345678e-25", "0.00000000000000000000000012345678901"),
    ("1e-35", "0.00000000000000000000000000000000001"), ("1e-36", "0"), ("2.5e-35", "0.00000000000000000000000000000000002"), ("-1e-36", "-0"),
    ("123456789012345678901234567890123456789", "123456789012346000000000000000000000000"),
])
func stringValueKeepsFifteenSignificantDigitsAndThirtyFiveDecimals(input: String, expected: String) {
    #expect(EvaluationResult.decimal(decimal(input)!).stringValue == expected)
}

@Test func stringValueOfOtherNumericCases() {
    #expect(EvaluationResult.percentage(Percentage(value: Decimal(2) / Decimal(3))).stringValue == "66.666666666666666666666666666666666666%")
    #expect(EvaluationResult.multiplier(Multiplier(decimalValue: 3)).stringValue == "3x")
    #expect(EvaluationResult.hex(255).stringValue == nil)
    #expect(EvaluationResult.error(.DivideByZero).stringValue == "Error: divide by zero")
    #expect(variable(.decimal(decimal("2.5")!)).stringValue == "2.5")
    #expect(variable(nil).stringValue == "x")
}

private func changed(_ change: (inout FormattingPreferences) -> Void) -> FormattingPreferences {
    var preferences = FormattingPreferences()
    change(&preferences)
    return preferences
}

@Test(arguments: [
    (changed { $0.dp = 4 }, #"{"precision":4}"#),
    (changed { $0.notationPreferences.notationStyle = .off }, #"{"disableNotation":true}"#),
    (changed { $0.notationPreferences.notationStyle = .on }, "{}"),
    (changed { $0.notationPreferences.upperNotationThreshold = .million }, "{}"),
    (changed { $0.disableFormatting = true }, "{}"),
    (changed { $0.currencyFormattingPreferences.preferredScalarSystem = .currencyBritish },
     #"{"currencyFormattingPreferences":{"preferredScalarSystem":"currencyBritish","roundResults":true,"showTrailingZeros":true,"useCurrencySymbols":true}}"#),
    (changed { $0.currencyFormattingDisabled = true }, #"{"currencyFormattingPreferences":{"roundResults":false,"showTrailingZeros":true,"useCurrencySymbols":true}}"#),
    (changed { $0.timespanFormattingPreferences.displayStyle = .weeksAndDays }, #"{"timespanFormattingPreferences":{"displayStyle":"weeksAndDays"}}"#),
    (changed { $0.tripDurationUnit = .days }, #"{"tripDurationUnit":"days"}"#),
])
func formattingPreferencesEncodeOnlyChangedKeys(preferences: FormattingPreferences, json: String) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    #expect(String(decoding: try encoder.encode(preferences), as: UTF8.self) == json)
}

@Test func formattingPreferencesDecodeLeniently() throws {
    let decode = { (json: String) in try JSONDecoder().decode(FormattingPreferences.self, from: Data(json.utf8)) }
    #expect(try decode(#"{"precision":-2}"#).dp == -2)
    #expect(try decode(#"{"disableNotation":true}"#).notationPreferences == NotationPreferences(notationStyle: .off, upperNotationThreshold: .hundredThousand))
    #expect(try decode(#"{"disableCurrenciesFormatting":true}"#).currencyFormattingPreferences.roundResults == false)
    #expect(try decode(#"{"currencyFormattingPreferences":{"roundResults":false}}"#).currencyFormattingPreferences == .standard)
    #expect(try decode(#"{"disableCurrenciesFormatting":true,"currencyFormattingPreferences":{"useCurrencySymbols":true,"roundResults":true,"showTrailingZeros":true}}"#).currencyFormattingPreferences.roundResults)
    #expect(try decode(#"{"disableCurrenciesFormatting":true,"currencyFormattingPreferences":{"roundResults":true}}"#).currencyFormattingPreferences.roundResults == false)
    #expect(try decode(#"{"timespanFormattingPreferences":{"displayStyle":"bogus"}}"#) == FormattingPreferences())
    #expect(throws: DecodingError.self) { try decode(#"{"precision":"3"}"#) }
    #expect(throws: DecodingError.self) { try decode(#"{"tripDurationUnit":"bogus"}"#) }
    #expect(throws: DecodingError.self) { try decode("[]") }
}

@Test func fractionizeWherePossibleIsInert() {
    var preferences = FormattingPreferences()
    preferences.fractionizeWherePossible = true
    #expect(!preferences.fractionizeWherePossible)
    #expect(preferences == FormattingPreferences())
}

struct CurrencyCase: CustomTestStringConvertible, Sendable {
    let locale: String
    let dp: Int
    let round: Bool
    let showTrailingZeros: Bool
    let symbols: Bool
    let amount: String
    let unit: String
    let number: String
    let stored: String

    init(_ line: String) {
        let fields = line.split(separator: "|").map(String.init)
        (locale, dp, round, showTrailingZeros, symbols) = (fields[0], Int(fields[1])!, fields[2] == "1", fields[3] == "1", fields[4] == "1")
        (amount, unit, number, stored) = (fields[5], fields[6], fields[7], fields[8])
    }

    var testDescription: String { "\(amount) \(unit) \(locale) dp \(dp)" }
}

private func currencyCalculation(_ sample: CurrencyCase, flags: (inout EngineFeatureFlags) -> Void = { _ in }, typed: String? = nil) -> (number: String, stored: Decimal?) {
    var customization = EngineCustomization.notepad.convertTo(locale: Locale(identifier: sample.locale))
    flags(&customization.featureFlags)
    var preferences = FormattingPreferences()
    preferences.dp = sample.dp
    preferences.currencyFormattingPreferences.roundResults = sample.round
    preferences.currencyFormattingPreferences.showTrailingZeros = sample.showTrailingZeros
    preferences.currencyFormattingPreferences.useCurrencySymbols = sample.symbols
    let unit = currencyUnit(sample.unit)!
    let amount = UnitExpression(value: decimal(sample.amount)!, unit: unit)
    let tokens = typed.map { literal in
        let number = Token(type: .number, stringValue: literal, range: .zero, metadata: TokenMetadata(value: .decimal(amount.value)))
        return TokenList(tokens: [Token(type: .unitExpression, stringValue: literal, range: .zero, subtokens: TokenList(tokens: [number]), metadata: TokenMetadata(value: .unitExpression(amount)))])
    }
    let calculation = Engine(customization: customization).format(.unitExpression(amount), tokens: tokens, preferences: preferences)
    let text = calculation.stringValue
    let symbol = sample.symbols ? CurrencyCatalogue.current(customization).display[unit.identifier]?.replacementSymbol : nil
    let number = text.hasSuffix(" " + unit.symbol) ? String(text.dropLast(unit.symbol.count + 1)) : symbol.map { text.replacingOccurrences(of: $0, with: "").trimmingCharacters(in: .whitespaces) } ?? text
    return (number, calculation.evaluationResult.unitExpressionValue?.value)
}

@Test(arguments: [
    "en_US|-1|1|1|1|1.5|BTC|0|0", "en_US|-1|1|1|1|12.5|USD|10.00|10", "en_US|-1|1|1|1|0.005|USD|0.00|0", "en_US|-1|0|1|1|12.5|USD|13|12.5",
    "en_US|-1|1|0|1|12.5|USD|10|10", "en_US|-1|0|0|1|999.995|KWD|1,000|999.995", "en_US|-1|1|1|1|-1.2345|KRW|-1|-1", "en_US|1|1|1|1|9.999|USD|10.00|10",
    "en_US|3|1|1|1|0.0096|USD|0.01|0.01", "en_US|1|1|0|1|12|USD|12|12", "en_US|1|0|0|1|82000|INR|82,000|82000", "en_US|4|1|1|1|0.005|USD|0.0050|0.005",
    "en_US|10|1|1|1|0.005|USD|0.005|0.005", "en_US|5|1|1|1|-0.005|USD|-0.01|-0.01", "en_US|4|1|1|1|1.5|BTC|1.5000|1.5", "en_US|5|1|1|1|1.5|BTC|1.5|1.5",
    "en_US|0|1|1|1|0.75|JPY|0.75|0.75", "en_US|2|1|1|1|-0.5|JPY|-1|-1", "en_US|5|1|1|1|0.0094218|KRW|0.01|0.01", "en_US|10|1|1|1|0.0048637|KRW|0|0",
    "en_US|5|1|1|1|0.0089493|BHD|0.009|0.009", "en_US|1|1|1|1|1.25|BHD|1.250|1.25", "en_US|2|1|0|1|5|BHD|5.000|5", "en_US|2|0|0|1|5.5|BHD|5.50|5.5",
    "en_US|2|1|1|1|0.999|cents|1.00|0.999", "en_US|2|1|1|1|-0.5|cents|-1|-0.5", "en_US|2|1|1|1|0|cents|0|0", "en_US|6|0|1|1|0.003365|cents|0.003365|0.003365",
    "en_US|2|1|1|1|1234567.2345|cents|1.235M|1234567.2345", "en_US|2|1|1|0|1234567.2345|USD|1.235M|1234567.235", "en_US|2|1|1|1|150000|cents|150k|150000",
    "en_GB|2|1|1|0|150000|GBP|150k|150000", "en_GB|2|1|1|1|150000|GBP|150k|150000", "ru_RU|2|1|1|0|150000|USD|150 тыс.|150000", "zh_CN|2|1|1|0|150000|USD|150千|150000",
].map(CurrencyCase.init))
func currencyDigits(sample: CurrencyCase) {
    let (number, stored) = currencyCalculation(sample)
    #expect(number == sample.number)
    #expect(stored == decimal(sample.stored))
}

@Test func commaLocaleKeepsThreeTypedFractionDigits() {
    let typed = CurrencyCase("de_DE|3|1|1|1|10.555|USD|10,555|10.555")
    #expect(currencyCalculation(typed, typed: "10,555") == ("10,555", decimal("10.555")))
    #expect(currencyCalculation(CurrencyCase("de_DE|3|0|1|1|10.555|USD|10,555|10.555"), typed: "10,555") == ("10,555", decimal("10.555")))
    #expect(currencyCalculation(CurrencyCase("de_DE|3|1|1|1|10.5|USD|10,500|10.5"), typed: "10,500") == ("10,500", decimal("10.5")))
    #expect(currencyCalculation(typed) == ("10,56", decimal("10.56")))
    #expect(currencyCalculation(typed, flags: { $0.cosmeticallyLenientInterpretationOfCommaAsThousandsSeparatorForEuropeans = false }, typed: "10,555") == ("10,56", decimal("10.56")))
    #expect(currencyCalculation(CurrencyCase("de_DE|2|1|1|1|10.555|USD|10,56|10.56"), typed: "10,555") == ("10,56", decimal("10.56")))
    #expect(currencyCalculation(CurrencyCase("de_DE|3|1|1|1|10.5555|USD|10,56|10.56"), typed: "10,5555") == ("10,56", decimal("10.56")))
    #expect(currencyCalculation(CurrencyCase("en_US|3|1|1|1|10.555|USD|10.56|10.56"), typed: "10.555") == ("10.56", decimal("10.56")))
}

/// Whole numbers take the locale's digits, in a variable and alone.
@Test func variablesShowLocaleDigitsForWholeNumbers() {
    let text = { (expression: String, locale: String) in
        Calculator(customization: EngineCustomization.notepad.convertTo(locale: Locale(identifier: locale))).calculate(expression).stringValue
    }
    #expect(text("x = 5", "ar_SA") == "٥")
    #expect(text("x = 5 + 5", "fa_IR") == "۱۰")
    #expect(text("5", "ar_SA") == "٥")
    #expect(text("x = 5", "en_US") == "5")
}

/// The checked conversion refuses NaN and amounts past Int, and cuts toward zero like `intValue` within it.
@Test func checkedIntRefusesNaNAndAmountsPastInt() {
    #expect(Decimal.nan.checkedInt == nil)
    #expect(Decimal(string: "1e40")!.checkedInt == nil)
    #expect((Decimal(Int.max) + 1).checkedInt == nil)
    #expect((Decimal(Int.min) - 1).checkedInt == nil)
    #expect(Decimal(Int.max).checkedInt == .max)
    #expect(Decimal(Int.min).checkedInt == .min)
    #expect(Decimal(string: "-2.7")!.checkedInt == -2)
}

private func everyStepNewton(from start: Decimal, steps: Int, step: (Decimal) -> Decimal, isDone: (Decimal) -> Bool) -> Decimal {
    var guess = start
    for count in 1...steps {
        guess = step(guess)
        if isDone(guess) || count == steps { break }
    }
    return guess
}

@Test func newtonReadsTheLastGuessOfACycle() {
    for period in 1...7 {
        for steps in [1, 2, 3, 10, 999, 1000] {
            let step = { (guess: Decimal) in guess < Decimal(period) ? guess + 1 : 1 }
            let never = { (_: Decimal) in false }
            #expect(MathFunctions.newton(from: 0, steps: steps, step: step, isDone: never) == everyStepNewton(from: 0, steps: steps, step: step, isDone: never))
        }
    }
}

private func referenceConverged(_ difference: Decimal) -> Bool {
    var distance = difference, zero = Decimal(0), tolerance = Decimal(sign: .plus, exponent: -64, significand: 1)
    if NSDecimalCompare(&distance, &zero) == .orderedAscending { distance = distance.multiplying(by: -1).value }
    return NSDecimalCompare(&distance, &tolerance) == .orderedAscending
}

@Test func rootsMatchEveryStepNewtonBitForBit() throws {
    let inputs = ["190257.8", "10", "-908.85", "2", "0.5", "1e-30", "123456789012345678901234567890", "7", "16", "0.000123", "99.99", "-27"]
        .map { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX"))! }
    for x in inputs where !x.isSignMinus {
        var start = x
        if 1 < x { start = start / Arithmetic.power(10, MathFunctions.logarithm(x, base: 10)) }
        let expected = everyStepNewton(from: start, steps: 1000) { (x.dividing(by: $0).value + $0).dividing(by: 2).value } isDone: { referenceConverged($0 * $0 - x) }
        #expect(DecimalBits(MathFunctions.squareRoot(x)) == DecimalBits(expected), "sqrt \(x)")
    }
    var compared = 0
    for x in inputs {
        for n in ["2.5", "3", "8", "0.5", "1.7"].map({ Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX"))! }) where !x.isSignMinus || n == 3 {
            let expected = everyStepNewton(from: x, steps: 1000) { guess in
                ((n - Decimal(floatLiteral: 1.0)) * guess + x.dividing(by: Arithmetic.power(guess, n - Decimal(floatLiteral: 1.0))).value).dividing(by: n).value
            } isDone: { referenceConverged(x - Arithmetic.power($0, n)) }
            guard abs(pow(expected.parsedDouble, n.parsedDouble) / x.parsedDouble - 1) < 1e-9 else { continue }
            compared += 1
            #expect(try DecimalBits(MathFunctions.root(x, degree: n)) == DecimalBits(expected), "root \(n) of \(x)")
        }
    }
    #expect(compared == 47)
}

@Test func wholeNumbersParseToTheBitsOfDecimalString() {
    var texts = ["", "0", "00", "007", "42", "3000", "255", "100000", "999999999999999999", "000000000000000001", "120000000000000000"]
    for length in 1...18 { texts.append(String((0..<length).map { "9876543210"[String.Index(utf16Offset: $0 % 10, in: "9876543210")] })) }
    for text in texts {
        let expected = Decimal(string: "0" + text, locale: NumberSyntax.posix)!
        #expect(DecimalBits(NumberSyntax.parse(text, "")!) == DecimalBits(expected), "\(text)")
    }
}

private func answer(_ expression: String) -> String {
    Calculator(customization: .notepad).calculate(expression).stringValue
}

@Test(arguments: [
    ("0.5^500", "0"), ("0.1^129", "0"), ("(-0.1)^129", "0"), ("1e-90*1e-90", "0"), ("1e-60 * 1e-60 * 1e-60", "0"), ("1e-50^3", "0"), ("1e-129", "0"), ("1e-200", "0"),
    ("0.5^-500", "3.2733906079e150"), ("0.1^-200", "Error: ∞"), ("1e-50^1.5 * 1e75", "1"), ("1e-50^-1.5", "1e75"), ("(-1e-50)^(5/3)", "0"),
    ("1e-90 kg * 1e-90", "0 kg"), ("$1e-90 * 1e-90", "$0.00"), ("1e-80 m * 1e-80 m", "0 m²"), ("1e-90 km/h * 1e-90 h", "0 km"), ("0.1^128 * 1e127", "0.1"),
])
func productsBelowTheRangeAreZero(_ expression: String, _ expected: String) {
    #expect(answer(expression) == expected)
}

@Test(arguments: [
    ("1e-100", "0"), ("1e-100 * 1e100", "1"), ("-1e-100 * 1e100", "-1"), ("1e-127 * 1e127", "1"), ("1234567e-130 * 1e124", "1.2346"), ("10^-128 * 1e127", "0.1"),
    ("1e-64 / 1e64 * 1e127", "0.1"), ("1 / 1e127 * 1e127", "1"), ("7 mod 1e127", "7"), ("1e-100 + 1", "1"), ("ln(1e-100)", "-230.2585092994"), ("cos(1e-100)", "1"),
    ("1 m / 1e91 * 1e91", "1 m"), ("$3 / 1e95 * 1e95", "$3.00"), ("1e-90 mm in km", "0 km"), ("2^-400 * 1e121", "3.8725919"), ("1 / 1e-127", "1e127"),
])
func smallValuesAreHeld(_ expression: String, _ expected: String) {
    #expect(answer(expression) == expected)
}

@Test(arguments: [
    ("1e200", "Error: ∞"), ("1e128", "Error: ∞"), ("1e90 * 1e90", "Error: ∞"), ("-1e100 * 1e100", "Error: ∞"), ("1e127 * 10", "Error: ∞"), ("1e43^1.5", "Error: ∞"),
    ("10^128", "Error: ∞"), ("1e100 / 1e-100", "Error: ∞"), ("fact(104)", "Error: ∞"), ("5 mod 0", "Error: ∞"), ("0^-1", "Error: ∞"),
    ("1e-50*1e-50*1e100", "1"), ("(1/3)*3 - 1", "0"), ("(1/3*3 - 1) * 1e38", "-1"), ("1e-35", "1e-35"), ("1/1e100", "0"),
])
func overflowAndRoundingStay(_ expression: String, _ expected: String) {
    #expect(answer(expression) == expected)
}

@Test(arguments: [
    ("sqrt(1e66)", "1e33"), ("sqrt(1e80)", "1e40"), ("sqrt(1e100)", "1e50"), ("sqrt(2e80)", "1.4142135624e40"), ("sqrt(1e127)", "3.1622776602e63"), ("√(1e80)", "1e40"),
    ("sqrt(1e-100) * 1e50", "1"), ("sqrt 1e-100", "0"), ("sqrt(1e-80) * 1e40", "1"), ("sqrt(1e-60)", "1e-30"), ("sqrt(1e80 m2)", "1e40 m"), ("sqrt(1e200)", "Error: ∞"),
    ("sqrt(1e200 m2)", "Error: ∞"), ("sqrt($1e200)", "Error: ∞"), ("sqrt(10^400)", "Error: ∞"), ("sqrt($16)", "Error: unsupported multiplicative unit"),
    ("cbrt(1e90)", "1e30"), ("cbrt(-8e90)", "-2e30"), ("cbrt(1e-90) * 1e30", "1"), ("square root of 1e80", "1e40"), ("5 root of 1e100", "1e20"), ("2.5 root of 1e100", "1e40"),
    ("-3 root of 8", "0.5"), ("1000 root of 5", "1.0016107338"), ("1000 root of 0.5", "0.999307093"), ("1e30 root of 0.5", "1"), ("0 root of 5", "Error: ∞"), ("growth every 100 weeks from 30 to 20 over 99.99 hours", "-100%"),
    ("sqrt(2)", "1.4142135624"), ("0.5 root of 4", "16"),
])
func rootsOfLargeAndSmallNumbers(_ expression: String, _ expected: String) {
    #expect(answer(expression) == expected)
}

@Test(arguments: [
    ("square root of -4", "Error: imaginary number"), ("4 root of -16", "Error: imaginary number"), ("2.5 root of -8", "Error: imaginary number"),
    ("-2 root of -4", "Error: imaginary number"), ("square root of -16 m2", "Error: imaginary number"), ("sqrt(-4)", "Error: imaginary number"), ("sqrt(-$4)", "Error: imaginary number"),
    ("growth every 1 year from 5 to -10 over 4 years", "Error: imaginary number"), ("growth every 1 year from 5 to -40 over 3 years", "-300%"),
    ("cube root of -8", "-2"), ("5 root of -32", "-2"), ("cbrt(-27)", "-3"), ("cube root of -8 m3", "-2 m"), ("square root of 0", "0"), ("(-8)^(1/3)", "-2"),
])
func evenRootsOfNegativeNumbersAreImaginary(_ expression: String, _ expected: String) {
    #expect(answer(expression) == expected)
}

@Test(arguments: [
    ("int 2.9", "2"), ("int(-2.5)", "-2"), ("int(-0.5)", "0"), ("int(5.7 kg)", "5"), ("int($5.7)", "5"), ("int(150%)", "1"), ("int(5)", "5"), ("int(0xff)", "255"),
    ("round(2.9)", "3"), ("round(-2.5)", "-3"), ("floor(-2.5)", "-3"), ("ceil(-2.5)", "-2"),
])
func intTruncates(_ expression: String, _ expected: String) {
    #expect(answer(expression) == expected)
}

@Test(arguments: [
    ("fact(-3)", "Error: ∞"), ("fact(-1)", "Error: ∞"), ("1 + fact(-3)", "Error: ∞"), ("fact(-0.5)", "1.7724538509"), ("fact(-1.5)", "-3.5449077018"), ("fact(0)", "1"), ("fact(5)", "120"),
])
func factorialOfNegativeWholeNumbersFails(_ expression: String, _ expected: String) {
    #expect(answer(expression) == expected)
}

@Test(arguments: [
    ("gcd of -12 and 18", "6"), ("gcd of -12 and -18", "6"), ("gcd of 12, -18, 24", "6"), ("gcd of 0, -5", "5"), ("gcd of -5", "5"), ("gcd of 1.5 and -2.5", "0.5"),
    ("lcm of -4 and -6", "12"), ("lcm of -4 and 6", "12"), ("lcm of -5 and 0", "5"), ("lcm of 5 and 0", "5"), ("lcm of 0 and 5", "0"), ("gcd of 12 and 18", "6"),
])
func divisorsAndMultiplesArePositive(_ expression: String, _ expected: String) {
    #expect(answer(expression) == expected)
}

@Test(arguments: [
    ("0.9999999999999999 as fraction", "1"), ("1.9999999999999999 as fraction", "2"), ("0.9999999999999999 kg as fraction", "1"), ("1999999.9999999999999999 as fraction", "2M"),
    ("1/3 as fraction", "⅓"), ("1.5 kg as fraction", "1 ½ kg"), ("0.9995 as fraction", "1999/2000"), ("0.5 to nearest 4th", "2/4"),
])
func fractionsThatRoundToAWholeAreWhole(_ expression: String, _ expected: String) {
    #expect(answer(expression) == expected)
}

@Test(arguments: [
    ("tan(90°)", "Error: ∞"), ("tand(90)", "Error: ∞"), ("tan(-90°)", "Error: ∞"), ("tan(450°)", "Error: ∞"), ("cot(180°)", "Error: ∞"), ("cscd(360)", "Error: ∞"),
    ("tan(pi/2)", "16.3312393532P"), ("tan(45°)", "1"), ("tan(180°)", "0"), ("cot(90°)", "0"), ("csc(90°)", "1"), ("cot(0°)", ""), ("tan(89.9999999°)", "572.9577873425M"),
])
func tangentsAtTheirPolesFail(_ expression: String, _ expected: String) {
    #expect(answer(expression) == expected)
}
