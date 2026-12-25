import Foundation
import Testing
@testable import Raqam

/// A fixed table: units of each currency per US dollar.
private final class FixedRates: CurrencyRateProvider, @unchecked Sendable {
    static let unitsPerUSD: [String: Decimal] = [
        "USD": 1, "EUR": 0.9, "GBP": 0.8, "JPY": 150, "CAD": 1.35, "CHF": 0.88, "INR": 83, "KWD": 0.31, "MXN": 17, "BTC": 0.00002, "ETH": 0.0003,
    ]

    private let calls = Mutex<[String]>([])
    var requests: [String] { calls.withLock { $0 } }

    func rateFor(request: CurrencyRateRequest) -> Decimal? {
        calls.withLock { $0.append(request.toCurrency) }
        return Self.unitsPerUSD[request.toCurrency]
    }
}

private func customization(_ provider: FixedRates = FixedRates(), defaults: Bool = false) -> EngineCustomization {
    var customization = EngineCustomization.notepad
    customization.currencyRateProvider = provider
    customization.featureFlags.useDefaultRatesForUnhandledCurrencies = defaults
    return customization
}

private func value(_ expression: String, _ customization: EngineCustomization = customization()) -> String {
    Calculator(customization: customization).calculate(expression).stringValue
}

@Test(arguments: [
    ("$10", "$10.00"), ("10 EUR", "€10.00"), ("-$10", "-$10.00"), ("$-10", "-$10.00"), ("EUR -10", "-€10.00"), ("US$10", "$10.00"),
    ("10 KWD", "10.000 KWD"), ("150000 KWD", "150k KWD"), ("150000 CHF", "CHF 150K"), ("10 pound sterling", "£10.00"),
    ("80000mexican pesos", "80,000.00 MXN"), ("1 1/2 USD", "$1.50"), ("-1 1/2 USD", "-$1.50"), ("10 TZS", "10"),
])
func recognisesAndFormatsAmounts(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("$10 + €5", "€14.00"), ("€2 $3", "$5.22"), ("$5 to €2", "-€2.50"), ("$10 + €5 - £1", "€12.87"), ("€0.125 in EUR", "€0.12"),
    ("10 / $2", "5/$"), ("10% / $100", "0.1% / $"), ("2 ^ $3", "$8.00"),
    ("$10 ^ 4", "Error: unsupported multiplicative unit"), ("$2 ^ 0.5", "Error: unsupported exponent operation"),
    ("$1 / €0", "Error: ∞"), ("$10 mod 0", "Error: ∞"), ("USD35 - 23%", "$26.95"), ("10EUR -5", "€5.00"), ("5 - € +3", "2"),
    ("5 * EUR", "€5.00"), ("EUR + 5", "5"), ("5 abc -$3", "-$3.00"), ("5 abc -3 EUR", "-€3.00"), ("5 abc - $3", "$2.00"),
])
func evaluatesCurrencyArithmetic(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("$10 in EUR", "€9.00"), ("$11 in EUR 23", "€0.43"), ("1 BTC in sats", "丰100M"),
    ("1 ETH in gwei", "1G GWEI"), ("EUR in USD", "$1.11"), ("$50 as %", "5,000%"), ("$50.5 as fraction", "50 ½ USD"),
])
func convertsCurrencies(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(.disabled("needs the bound-division, explicit-rate and cross-word join changes routed to Parser/ and Evaluator/"), arguments: [
    ("10 / 2 USD", "$5.00"), ("1/2/2 USD", "1/$"), ("$100 in EUR at 0.85", "€85.00"), ("rent $3 food €2", "€4.70"), ("$3 abc -$2", "$1.00"),
    ("$3 abc 2 abc €2", "€2.00"),
])
func needsRoutedParserChanges(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// The `.none` currency set of `EngineCustomization(locale:)`: codes, `euro(s)` and symbols only.
@Test(arguments: [
    ("en_AU", "A$5", "$5.00"), ("en_AU", "AU$5", "5"), ("en_CA", "US$5", "US$5.00"), ("es_MX", "$5", "5"), ("en_NZ", "$5", "5"),
    ("en_US", "5 EURO", "€5.00"), ("en_US", "5 euro cents", "€5.00"), ("en_US", "₿5", "5"), ("en_US", "5 AUD in A$", "A$5.00"),
    ("en_US", "$AUD5", ""), ("en_US", "5 gbp", "£5.00"),
])
func noneCurrencySetKnowsCodesEurosAndSymbols(_ locale: String, _ expression: String, _ expected: String) {
    #expect(value(expression, EngineCustomization(locale: Locale(identifier: locale))) == expected)
}

@Test func basicPresetsUseTheNoneCurrencySet() {
    #expect(Calculator.basic.calculate("₿5").evaluationResult == .decimal(5))
    #expect(Calculator.basic.calculate("5 gbp").evaluationResult.unitExpressionValue?.unit.identifier == .currencyGBP)
    let sheet = LineCollection.basic
    _ = sheet.addLine("₿5")
    _ = sheet.addLine("5 gbp")
    sheet.evaluateAll()
    #expect(sheet[0].result?.evaluationResult == .decimal(5))
    #expect(sheet[1].result?.evaluationResult.unitExpressionValue?.unit.identifier == .currencyGBP)
}

@Test func symbolsCanBeTurnedOff() {
    let calculator = Calculator(customization: customization())
    var preferences = FormattingPreferences()
    preferences.currencyFormattingPreferences.useCurrencySymbols = false
    calculator.formattingPreferences = preferences
    #expect(calculator.calculate("$10").stringValue == "10.00 USD")
    #expect(calculator.calculate("150000 CHF").stringValue == "150k CHF")
}

@Test func requestsOneRatePerTokenAndRetriesWords() {
    let provider = FixedRates()
    _ = value("$10 + 10 USD + 10 cents", customization(provider))
    #expect(provider.requests.isEmpty)
    _ = value("10 GBP in EUR", customization(provider))
    #expect(provider.requests == ["GBP", "EUR"])
    let unrated = FixedRates()
    #expect(value("10 TZS", customization(unrated)) == "10")
    #expect(unrated.requests == ["TZS", "TZS"])
}

@Test func fallsBackToBundledRatesWhenAsked() {
    let provider = FixedRates()
    #expect(value("10 TZS", customization(provider, defaults: true)) == "10.00 TSh")
    #expect(provider.requests == ["TZS"])
}

@Test func bundledRatesKeepTheirLiteralDigits() {
    let request = CurrencyRateRequest(to: .currencyAED, code: "AED")
    #expect(StaticCurrencyRateProvider.shared.rateFor(request: request) == Decimal(string: "3.6725"))
    #expect(value("10 AED", .notepad) == "AED 10.00")
}

@Test func backgroundFetchDefaultsToNothing() async {
    let request = CurrencyRateRequest(to: .currencyEUR, code: "EUR")
    #expect(await FixedRates().fetchRateInBackgroundFor(request: request) == nil)
}

@Test func automaticSymbolsFollowTheLocaleCurrency() {
    let canada = UnitSymbolReplacement.standardCustomSymbolsFor(locale: Locale(identifier: "en_CA"))
    #expect(canada.contains(UnitSymbolReplacement(original: "CAD", replacement: "$", position: .before)))
    #expect(canada.contains(UnitSymbolReplacement(original: "USD", replacement: "US$", position: .before)))
    #expect(!canada.contains(UnitSymbolReplacement(original: "CAD", replacement: "C$", position: .before)))
    #expect(value("$10", customization().convertTo(locale: Locale(identifier: "en_CA"))) == "$10.00")
}

private let ecbFixture = """
<?xml version="1.0" encoding="UTF-8"?>
<gesmes:Envelope xmlns:gesmes="http://www.gesmes.org/xml/2002-08-01" xmlns="http://www.ecb.int/vocabulary/2002-08-01/eurofxref">
<Cube><Cube time="2026-10-09">
<Cube currency="USD" rate="2"/><Cube currency="GBP" rate="0.5"/><Cube currency="GBP" rate="1"/><Other currency="CHF" rate="4"/>
<Cube currency="JPY" rate="abc"/><Cube currency="SEK" rate="1,5"/><Cube currency="usd" rate="8"/><Cube currency="EUR" rate="3"/>
</Cube></Cube>
</gesmes:Envelope>
"""

@Test func ecbRatesAreStoredPerDollar() {
    let rates = ECBCurrencyRateProvider.rates(XMLParser(data: Data(ecbFixture.utf8)))
    #expect(rates == ["GBP": 0.5, "CHF": 2, "JPY": 0, "SEK": 0.5, "usd": 4, "EUR": 1.5])
}

@Test func ecbWithoutDollarsOrBrokenXMLHasNoRates() {
    #expect(ECBCurrencyRateProvider.rates(XMLParser(data: Data("<Cube><Cube currency=\"GBP\" rate=\"1\"/></Cube>".utf8))).isEmpty)
    #expect(ECBCurrencyRateProvider.rates(XMLParser(data: Data("<Cube><Cube currency=\"USD\" rate=\"2\"/>".utf8))).isEmpty)
    #expect(ECBCurrencyRateProvider.rates(nil).isEmpty)
}

@Test func ecbFailedUpdateEmptiesTheTable() {
    let provider = ECBCurrencyRateProvider()
    let request = CurrencyRateRequest(to: .currencyGBP, code: "GBP")
    #expect(provider.rateFor(request: request) == nil)
    #expect(provider.store(ECBCurrencyRateProvider.rates(XMLParser(data: Data(ecbFixture.utf8)))))
    #expect(provider.rateFor(request: request) == 0.5)
    #expect(!provider.store([:]))
    #expect(provider.rateFor(request: request) == nil)
}

@Test(arguments: [
    ("US", 100000.0, "12889.5"), ("US", 17000, "40"), ("US", -5000, "0"), ("GB", 99999, "27431.6"), ("GB", 100001, "27432.6"), ("GB", 125140, "42516"),
    ("GB", 150000, "53703"), ("DE", 50000, "10549.026431006414848"),
])
func incomeTaxFollowsTheBrackets(_ country: String, _ income: Double, _ expected: String) {
    #expect(IncomeTaxRates.byCountry[country].map { "\(Decimal($0.tax(on: income)))" } == expected)
}

@Test func incomeTaxQueriesConvertToTheCountryCurrency() {
    let rates = customization()
    #expect(IncomeTaxRates.evaluate(.afterTax, amount: .decimal(-100), countryCode: "US", customization: rates) == .decimal(-100))
    #expect(IncomeTaxRates.evaluate(.effectiveRate, amount: .decimal(60000), countryCode: "GB", customization: rates) == .percentage(Percentage(decimalValue: Decimal(11432.0 / 60000))))
    #expect(IncomeTaxRates.evaluate(.effectiveRate, amount: .decimal(0), countryCode: "US", customization: rates) == EvaluationResult.none)
    #expect(IncomeTaxRates.evaluate(.tax, amount: .decimal(50000), countryCode: "BR", customization: rates) == EvaluationResult.none)
    let pounds = UnitExpression(value: 100000, unit: .currency(.currencyGBP, factor: 1.25))
    #expect(IncomeTaxRates.evaluate(.tax, amount: .unitExpression(pounds), countryCode: "US", customization: rates)?.unitExpressionValue.map { "\($0.value) \($0.unit.identifier)" } == "18389.5 currencyUSD")
}

/// Answers only 2020 (CPI 120), so 1990 falls back to the USD table.
private final class Only2020: InflationDataProvider {
    func cpiFor(request: InflationDataRequest) -> Decimal? {
        request.year == 2020 ? 120 : nil
    }
}

@Test func inflationUsesTheUSDTableOrTheProvider() {
    let usd = customization().convertTo(locale: Locale(identifier: "en_US"))
    var provided = usd
    provided.inflationDataProvider = Only2020()
    let euros = EvaluationResult.unitExpression(UnitExpression(value: 100, unit: .currency(.currencyEUR, factor: 1)))
    let adjusted = { (amount: EvaluationResult, from: Int, to: Int, customization: EngineCustomization) in
        Inflation.adjusted(amount, from: (from, nil), to: (to, nil), customization: customization, currentYear: 2026)
    }
    #expect(adjusted(.decimal(500), 1990, 2026, usd) == .decimal(Decimal(string: "1231.6105585309872128")!))
    #expect(adjusted(.decimal(50), 1960, 1990, usd) == .decimal(Decimal(string: "220.777027027027072")!))
    #expect(adjusted(.decimal(100), 2027, 2026, usd) == EvaluationResult.none)
    #expect(adjusted(.decimal(100), 1912, 2026, usd) == EvaluationResult.none)
    #expect(adjusted(euros, 1990, 2020, usd) == EvaluationResult.none)
    #expect(adjusted(.decimal(100), 1990, 2020, provided) == .decimal(Decimal(100 * (120 / 130.7))))
    #expect(adjusted(euros, 1990, 2020, provided) == EvaluationResult.none)
    #expect(Inflation.predictedWorth(.decimal(500), year: 2030, rate: 0.05, currentYear: 2026) == .decimal(Decimal(string: "411.351237395940864")!))
    #expect(Inflation.predictedWorth(.decimal(500), year: 2020, rate: 0.05, currentYear: 2026) == EvaluationResult.none)
}

/// Answers 1990 (CPI 90) and the current month (March 2026, CPI 130) and records every request.
private final class CurrentMonthOnly: InflationDataProvider {
    var requests: [String] = []
    func cpiFor(request: InflationDataRequest) -> Decimal? {
        requests.append("\(request.currencyCode) \(request.year) \(request.month.map(String.init) ?? "nil")")
        return request.year == 1990 ? 90 : request.year == 2026 && request.month == 3 ? 130 : nil
    }
}

@Test func inflationAsksAgainWithTheCurrentMonth() {
    let provider = CurrentMonthOnly()
    var usd = customization().convertTo(locale: Locale(identifier: "en_US"))
    usd.inflationDataProvider = provider
    let march = usd.calendar.date(from: DateComponents(year: 2026, month: 3, day: 15))!
    usd.clock = { march }
    #expect(Inflation.adjusted(.decimal(100), from: (2026, nil), to: (2020, nil), customization: usd, currentYear: 2026)
        == .decimal(Decimal(100 * (Inflation.usdTable[2020]! / 130))))
    #expect(provider.requests == ["USD 2026 nil", "USD 2026 3", "USD 2020 nil"])
    provider.requests = []
    _ = Inflation.adjusted(.decimal(100), from: (2026, 3), to: (2025, nil), customization: usd, currentYear: 2026)
    #expect(provider.requests == ["USD 2026 3", "USD 2025 nil"])
    provider.requests = []
    let euros = EvaluationResult.unitExpression(UnitExpression(value: 100, unit: .currency(.currencyEUR, factor: 1)))
    #expect(Inflation.adjusted(euros, from: (1990, nil), to: (2026, nil), customization: usd, currentYear: 2026) == EvaluationResult.none)
    #expect(provider.requests == ["EUR 1990 nil", "EUR 2026 nil"])
}

/// Decimals reach `Double` correctly rounded, and predicted worth multiplies by the inverse growth (`income tax on 1e30 in US`, `what will
/// 1e30 be worth in 2100 with 2/3 inflation`).
@Test func taxAndInflationKeepTheirLastDigits() {
    let rates = customization()
    let tax = { (query: IncomeTaxRates.Query, income: String, country: String) in
        IncomeTaxRates.evaluate(query, amount: .decimal(Decimal(string: income)!), countryCode: country, customization: rates)
    }
    #expect(IncomeTaxRates.double(Decimal(string: "1e30")!) == 1e30)
    #expect(tax(.tax, "1e30", "US") == .decimal(Decimal(string: "370000000000000000000000000000")!))
    #expect(tax(.afterTax, "1e30", "GB") == .decimal(Decimal(string: "550000000000000204800000000000")!))
    #expect(tax(.tax, "1e25", "US") == .decimal(Decimal(string: "3700000000000001024000000")!))
    let worth = { (value: String, rate: Decimal, year: Int) in
        Inflation.predictedWorth(.decimal(Decimal(string: value)!), year: year, rate: rate, currentYear: 2026)
    }
    #expect(worth("1e30", Decimal(2) / 3, 2100) == .decimal(Decimal(string: "38299449212538.19392")!))
    #expect(worth("1e30", Decimal(2) / 3, 2031) == .decimal(Decimal(string: "77760000000000051200000000000")!))
    #expect(worth("1e30", Decimal(1) / 3, 2031) == .decimal(Decimal(string: "237304687500000051200000000000")!))
    #expect(worth("-50", Decimal(string: "0.07")!, 2100) == .decimal(Decimal(string: "-0.3346343012009513984")!))
}

/// Answers a fixed CPI per call in order: `from` first, then `to`.
private final class FixedCPI: InflationDataProvider, @unchecked Sendable {
    private var values: [Decimal?]
    init(_ values: Decimal?...) { self.values = values }
    func cpiFor(request: InflationDataRequest) -> Decimal? { values.isEmpty ? nil : values.removeFirst() }
}

/// An infinite Double is `Error: ∞` (`with -100% inflation`, a zero start CPI).
@Test func infiniteInflationResultsAreInfinityInsteadOfACrash() {
    let usd = customization().convertTo(locale: Locale(identifier: "en_US"))
    #expect(value("what will 100 be worth in 2030 with -100% inflation", usd) == "Error: ∞")
    #expect(value("what will $100 be worth in 2500 with -99% inflation", usd) == "Error: ∞")
    #expect(value("what will 0 be worth in 2031 with -100% inflation", usd) == "Error: ∞")
    var provided = usd
    provided.inflationDataProvider = FixedCPI(0, 100)
    #expect(value("$100 from 1990 in 2020", provided) == "Error: ∞")
}

/// The current year still goes through Double (`1/3 … in 2026` = 0.333333333333333248); an amount in the country's
/// currency is not converted (`income tax on ¥1e25 in Japan`); another unit has no inflation, also with a provider.
@Test func currentYearSameCurrencyAndOtherUnits() {
    #expect(Inflation.predictedWorth(.decimal(Decimal(1) / 3), year: 2026, rate: 0.03, currentYear: 2026) == .decimal(Decimal(string: "0.333333333333333248")!))
    #expect(Inflation.predictedWorth(.decimal(Decimal(string: "1e30")!), year: 2026, rate: 0.03, currentYear: 2026) == .decimal(Decimal(string: "1000000000000000409600000000000")!))
    let rates = customization()
    let yen = UnitExpression(value: Decimal(string: "1e25")!, unit: IncomeTaxRates.currencyUnit("JPY", rates)!)
    #expect(IncomeTaxRates.evaluate(.tax, amount: .unitExpression(yen), countryCode: "JP", customization: rates)?.unitExpressionValue?.value == Decimal(string: "4594500000000001024000000"))
    var provided = customization().convertTo(locale: Locale(identifier: "en_US"))
    provided.inflationDataProvider = FixedCPI(130.7, 258.811)
    #expect(value("100 kg from 1990 in 2020", provided) == "")
    #expect(value("$100 from 1990 in 2020", provided) == "$198.02")
}

/// `in` with an amount after the target: an amount already in that currency gives way to the quantity, so repeats hold (`$5 in EUR` x3 =
/// €5.00); a plain number does too, other number forms stay; a fraction made by a converter stays a fraction.
@Test func amountConvertersInChains() {
    let usd = customization().convertTo(locale: Locale(identifier: "en_US"))
    let repeated = { (part: String, count: Int) in value(Array(repeating: part, count: count).joined(separator: " "), usd) }
    #expect(repeated("$5 in EUR", 2) == "€0.90")
    #expect(repeated("$5 in EUR", 3) == "€5.00")
    #expect(repeated("5 in USD", 3) == "$5.00")
    #expect(repeated("1 in USD", 25) == "$1.00")
    #expect(repeated("1 in EUR", 25) == "€1.00")
    #expect(value("€6 in EUR 7", usd) == "€7.00")
    #expect(value("$6 in EUR $7 in EUR $8 in GBP", usd) == "£7.11")
    #expect(value("1 in hex $1 in USD 2", usd) == "$2.00")
    #expect(value("1 in % $1 in USD 2", usd) == "100%")
    #expect(value("1.5 in fraction in USD", usd) == "1 ½")
    #expect(value("3/2 in USD", usd) == "$1.50")
}

/// The country currency's rate is asked for only when the amount needs converting.
@Test func incomeTaxAsksForTheCountryCurrencyOnlyToConvert() {
    let requests = { (expression: String) in
        let provider = FixedRates()
        _ = value(expression, customization(provider))
        return provider.requests
    }
    #expect(requests("income tax on €50000 in Germany") == ["EUR"])
    #expect(requests("income after tax on 50000 EUR in Germany") == ["EUR"])
    #expect(requests("income tax on £50000 in Germany") == ["GBP", "EUR"])
    #expect(requests("income tax on $50000 in Germany") == ["EUR"])
}

@Test(arguments: [
    ("$50 to EUR 2025-03-03", "€39.00"), ("$50 to EUR on 2025-03-03", "€39.00"), ("5 in EUR 2025-03-03", "-€1.00"),
    ("$50 to EUR 2025-03-03 * 2", "€36.00"), ("$50 to EUR 2025-02-30", "€1,948.00"), ("EUR 2025-03-03", "March 3, 2025"),
    ("5 kg in g 3 + 1", "5,001 g"), ("$50 in EUR (2025) - 3 - 3", "€39.00"), ("$50 in EUR today + 1", "€46.00"),
])
func isoDatesAfterAConversionAreTheirParts(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("1.5", "$x", "$1.50"), ("1.5", "USD x", "$1.50"), ("1.5", "-$x", "-$1.50"), ("1.5", "5 - $x", "$3.50"), ("1.5", "€ x", "€1.50"),
    ("€2", "$x", "$2.22"), ("€2", "$x + 1", "$3.22"), ("1.5", "$-x", "-$1.50"), ("1.5", "$ -x", "-$1.50"), ("€2", "$x%", ""), ("$2", "$50 into EUR x", "€45.00"), ("$2", "5 kg $x", "$2.00"), ("$2", "5 $x", "$10.00"),
])
func currenciesBeforeVariablesAreAmounts(_ definition: String, _ expression: String, _ expected: String) {
    let sheet = LineCollection(customization: customization())
    _ = sheet.addLine("x = \(definition)")
    _ = sheet.addLine(expression)
    sheet.evaluateAll()
    #expect(sheet[1].result?.stringValue == expected)
}

@Test(arguments: [
    ("EUR 0001-01-01", "-€1.00"), ("EUR 9999-12-31", "€9,956.00"), ("$50 to EUR 0001-01-01", "-€46.00"),
])
func isoDatesBesideACurrencyAreFrom1900To3000(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// x = 4.
@Test(arguments: [
    ("5 kg in g 3^2", "5,000 g"), ("5 kg in g 5% + 1", "5,001 g"), ("5 kg in g $3 + 1", "5,001 g"), ("5 kg in g (3) (4)", "20,000 g"),
    ("255 in hex abc 3 + 1", "0x100"), ("255 to binary $x", "0b11111111"), ("255 in hex $x", "0x4"), ("5 to 2 dp $x", "5"),
    ("5 kg in g 3 x", "5,000 g"), ("5 kg in g 3 x 2", "5,000 g"), ("3 x 2", "24"), ("5 $x", "$4.00"), ("5 €x + 1", "€5.00"),
    ("1.5 in fraction (3) 4", "6"), ("5 to binary (3) 4", "0b10100"), ("5 in hex abc 3^2", "0x5"), ("5 kg in g abc 3^2", "5,000 g"),
])
func aConvertedValueReplacesTheNextTerm(_ expression: String, _ expected: String) {
    let sheet = LineCollection(customization: customization())
    _ = sheet.addLine("x = 4")
    _ = sheet.addLine(expression)
    sheet.evaluateAll()
    #expect(sheet[1].result?.stringValue == expected)
}

@Test(arguments: [
    ("$10 per week in $ per year", "$521.78/year"), ("$30 per week in $ per year", "$1,565.33/year"), ("$10 per day in $ per year", "$3,652.43/year"),
])
func convertedRatesStayExact(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("$5 ^ 10^30", "1"), ("$5 ^ 9223372036854775808", "1"), ("$5 ^ -9223372036854775809", "1"), ("$5 ^ 10^30 + 1", "2"),
    ("$5 ^ 9223372036854775807", "Error: unsupported multiplicative unit"), ("$5 ^ 3", "$125.00"),
])
func moneyToAnExponentOutsideInt64IsOne(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("March 3 USD", "March 3"), ("March 3 $ in hex", ""), ("03/03/2025 USD", "March 3, 2025"), ("2025-03-03 USD in hex", ""),
    ("March 3 2025 USD", "$2,025.00"), ("0001-01-01 EUR", "-€1.00"), ("2025-03-03 kg in hex", ""),
])
func strayCurrencyAfterADate(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test func strayCurrencyBeforeAConverterIsABareUnit() {
    #expect(value("March 3 USD in EUR") == value("USD in EUR"))
    #expect(value("2025-03-03 USD in EUR") == value("USD in EUR"))
}

/// a sign after the symbol leaves the scale letter one multiplication.
@Test(arguments: [
    ("$-3k", "-$3,000.00"), ("$-3K", "-$3,000.00"), ("$ -3k", "-$3,000.00"), ("$−3k", "-$3,000.00"), ("€-3k", "-€3,000.00"), ("£-2.5k", "-£2,500.00"), ("¥-3k", "-¥3,000"),
    ("EUR -3k", "-€3,000.00"), ("USD-3k", "-$3,000.00"), ("$-3M", "-$3M"), ("$-3mn", "-$3M"), ("$-3bn", "-$3B"), ("$-3b", "-$3B"), ("$-3G", "-$3B"), ("$-3T", "-$3T"),
    ("$-3tn", "-$3T"), ("-$-3k", "$3,000.00"), ("$-3k/month", "-$3,000.00/month"), ("$-3k + $5k", "$2,000.00"),
    ("-$3k", "-$3,000.00"), ("$3k", "$3,000.00"), ("$-3", "-$3.00"), ("$-3 million", "-$3M"), ("$-3hundred", "-$300.00"), ("$-3m", "-3 m"), ("-3k USD", "-$3,000.00"),
])
func aSignedSymbolAmountScalesOnce(_ expression: String, _ expected: String) {
    #expect(Calculator(customization: .notepad).calculate(expression).stringValue == expected)
}
