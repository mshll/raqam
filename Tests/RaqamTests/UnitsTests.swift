import Foundation
import Testing
@testable import Raqam

@Test func catalogueKeepsBinarySymbolsAndCoefficients() {
    #expect(UnitIdentifier.days.unit.symbol == "day")
    #expect(UnitIdentifier.kilometersPerHour.unit.converter.coefficient.description == "0.277777777777777777777777777777777777777")
    #expect(UnitIdentifier.fahrenheit.unit.baseUnitValue.description == "255.92777777777777777777777777777777777")
    #expect(UnitIdentifier.weekdays.unit.converter.coefficient == 120960)
    #expect(String(reflecting: UnitExpression.with(unit: .days, and: 6)) == "6 day")
    #expect(UnitIdentifier.astronomicalUnits.unitType == .other)
    #expect(UnitIdentifier.astronomicalUnits.unit.unitType == .length)
    #expect(UnitIdentifier.inches.motherUnitIdentifier == .feet)
}

@Test func convertedToFollowsTheLinearConverters() {
    #expect(UnitExpression.with(unit: .meters, and: 1).convertedTo(unit: .centimeters)?.value == 100)
    #expect(UnitExpression.with(unit: .kilowattHours, and: 1).convertedTo(unit: .newtonMeters)?.value == 3_600_000)
    #expect(UnitExpression.with(unit: .milesPerGallon, and: 30).convertedTo(unit: .litersPer100Kilometers) == nil)
    #expect(UnitExpression.with(unit: .liters, and: 1).convertedTo(unit: .gallons)?.value == Decimal(string: "0.264172"))
}

@Test func unitEqualityComparesSymbolAndConverter() {
    #expect(UnitIdentifier.pints.unit != UnitIdentifier.imperialPints.unit)
    #expect(UnitList.unit(.gallons, symbol: "gal", baseFontSize: 16, hoursPerWorkday: 8) == UnitIdentifier.gallons.unit)
}

private func value(_ expression: String) -> String {
    Calculator(customization: .notepad).calculate(expression).stringValue
}

@Test(arguments: [
    ("5 km in m", "5,000 m"), ("10 kg in lb", "22.0462262185 lb"), ("5 km * 3 km", "15 km²"), ("10 km / 2 h", "5 km/hour"),
    ("60 km/h * 30 min", "30 km"), ("10 / 2 km", "5 km"), ("10 ÷ 2 km", "5/km"), ("5 kg abc 3 kg", "8 kg"), ("3 inches 5 ft", "5 feet 3 inches"),
    ("1 workday in hours", "8 hours"), ("5 m/s in km/h", "18 km/h"), ("1.5 tsp in ml", "7.3933823906 mL"), ("30 km/h for 2 hours", "60 km"),
    ("10 / €5 * 3", "6/€"), ("5 kg * $2", "$10.00"), ("$10/hour in per day", "$240.00/day"),
])
func evaluatesAmountsAndRates(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("kg in g", "0.001 kg"), ("cm to m", "0.01 m"), ("mi in km²", "0.3861021585 mi²"), ("1 sq mi in km²", "2.5899881103 km²"), ("(kg in g) * 2", "0.002 kg"),
])
func convertsBareUnits(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("1 cup of flour in g", "124.989565343 g"), ("200 g of sugar in cups", "0.999942 cups"), ("A4 in Hz", "440 Hz"), ("440 Hz in pitch", "A4"),
    ("45.5042 degrees in dms", "45° 30′ 15.12″"), ("2.5 hours in hms", "2h 30m 0s"), ("5 ft 3 in in cm", "160.02 cm"),
    ("70 kg in lb and oz", "154 lb 5.1773364706 oz"), ("30 mpg in L/100km", "7.840486119 L/100km"), ("5 L/100km in mpg", "47.0429167143 MPG"),
])
func convertsSubstancesNotationsAndReciprocals(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("5:30 per km in km/h", "10.9090909091 km/h"), ("12 km/h in per km", "05:00/km"), ("10 km at 5:30 per km", "55 min"),
    ("10 km in 50 min", "05:00/km"), ("5:30 per km * 2", "11:00/km"), ("10 km in 1:45:00", "10:30/km"), ("5 in 1:45:00", "01:45:00"),
])
func evaluatesPaces(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("Q4 - 1 week", "Oct 1\u{2009}–\u{2009}Dec 25 (85 days)"), ("AUD -2 ₿", "-₿2"), ("AUD -2", "-A$2.00"), ("1kg200g", "1.2 kg"),
    ("5 + km in m", "Error: incompatible units"), ("March 3 2025 dollars", "$2,025.00"), ("60 mph for 2 hours", "120 mi"),
])
func readsSignsDatesAndGluedRuns(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: ["5 kg in hms", "5 km in dms"])
func sexagesimalOfAnotherKindIsAMismatch(_ expression: String) {
    #expect(value(expression) == "Error: incompatible units")
}

/// Glued amounts split only within the longest unit word, so long digit runs stay linear;
/// unit demotion and bracketed conversions look back a bounded way.
@Test(.serialized, arguments: ["x1", "1", "1.", "1e", "1k", "1,", "1_", "5New ", "5e3：：", "(km in USD) * ", "March 4 km in m ", "5 in ct ", "now kg ", "$5 in 2020 USD "])
func longDigitRunsParseInLinearTime(_ pattern: String) {
    /// The fastest of five runs in CPU time, so other processes on a busy machine do not count.
    func duration(_ length: Int) -> Duration {
        let expression = String(repeating: pattern, count: length / pattern.count)
        return (0..<5).map { _ in calculationCPUTime(expression) }.min()!
    }
    /// 8x the length: linear is 8x the time, quadratic 64x; the margin absorbs a loaded machine.
    let short = duration(1_000), long = duration(8_000)
    #expect(long < short * 24 + .milliseconds(50))
}

@Test func longMixedCurrencyJuxtapositionReturns() {
    let result = Calculator(customization: .notepad).calculate(String(repeating: "$1€2", count: 250)).evaluationResult
    #expect(result.unitExpressionValue?.unit.identifier == .currencyEUR)
    #expect((result.unitExpressionValue?.value ?? 0) > 500)
}

/// A power past the integer range or an overflowed one leads to no unit; Raqam trapped on both once.
@Test(arguments: [
    "9 m⁴ ** 92", "9 m ^ 10000000000000000000", "9 m ^ -10000000000000000000", "9 m ^ 3 ^ 50", "9 m ^ 10^400", "5 km ^ 10^400", "3 days ^ 10^400",
    "2 hours ^ 10^400", "5 kg ^ (10^400)",
])
func hugeUnitPowersFail(_ expression: String) {
    #expect(value(expression) == "Error: unsupported multiplicative unit")
}

/// A negative span into compound calendar units (ko `-8 days to 주일`) has no represented interval; Raqam trapped in DateInterval.
@Test(arguments: [("-8 days in weeks and days", "-1 week 1 day"), ("-800 days in weeks and days", "-114 weeks 2 days")])
func negativeSpansIntoCalendarUnitsReturn(_ expression: String, _ expected: String) {
    let result = Calculator(customization: .notepad).calculate(expression)
    #expect(result.stringValue == expected)
    guard case .timespan(let span) = result.evaluationResult else {
        Issue.record("not a timespan")
        return
    }
    #expect(span.representedInterval == nil)
}

@Test func sheetUnitDeclarationsReachTheLinesBelowUpToADivider() {
    let lines = ["1 widget = $5", "3 widget in USD", "2 widget + $1", "widget", "1 crate = 3 kg", "1 pallet = 10 crate", "2 pallet in kg",
                 "1 gizmo = 2.5", "4 gizmo", "\u{2063}", "2 widget in USD"]
    let collection = LineCollection(multiLineText: lines.joined(separator: "\n"), customization: .notepad)
    collection.unitDeclarations = true
    collection.evaluateAll()
    let values = lines.indices.map { collection[$0].result?.stringValue ?? "" }
    #expect(values == ["$5.00", "$15.00", "$11.00", "", "3 kg", "10 crate", "20 kg", "2.5", "4", "", "$2.00"])
}

@Test(arguments: [("5 km to nearest 0 + 1", "km"), ("1e1000 km + 1", "km"), ("1e1000 kg + 1 lb", "kg"), ("1e100 km * 1e100 km", "km²"), ("1e1000 / 5 kg", "kg")])
func overflowedAmountsStayAmounts(_ expression: String, _ symbol: String) {
    let result = Calculator(customization: .notepad).calculate(expression)
    #expect(result.stringValue == "Error: ∞")
    #expect(result.evaluationResult.unitExpressionValue?.value.isNaN == true)
    #expect(result.evaluationResult.unitExpressionValue?.unit.symbol == symbol)
}

@Test(arguments: [("1e100 km + 1", "1e100 km"), ("1e100 km mod 3", "1e62 km"), ("1e100 + 1", "Error: imprecision due to magnitude")])
func amountsSkipTheMagnitudeCheck(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

private func sheet(_ lines: [String]) -> [String] {
    let collection = LineCollection(multiLineText: lines.joined(separator: "\n"), customization: .notepad)
    collection.unitDeclarations = true
    collection.evaluateAll()
    return lines.indices.map { collection[$0].result?.stringValue ?? "" }
}

@Test func aDeclarationUnderAVariableNameReassignsIt() {
    #expect(sheet(["1 jar = 8", "1 jar = 2 days", "3 jar in hours"]) == ["8", "2 days", "3 hours"])
    #expect(sheet(["1 box = March 5", "1 box = 3 kg", "2 box in g"]).last == "2 g")
}

@Test func declarationsTakeRatesAndKeepTheirName() {
    #expect(sheet(["1 boxes = $10/hour", "3 boxes", "1 boxes"]) == ["$10.00/hour", "3", "1"])
    #expect(sheet(["1 day = $32", "3 day"]).last == "3 day")
    #expect(sheet(["1 pound = CHF 45", "3 pound"]).last == "£3.00")
    #expect(sheet(["1 slice = €19", "11 slice as EUR"]).last == "€209.00")
    #expect(Calculator(customization: .notepad).calculate("$60 in pound").evaluationResult.unitExpressionValue?.unit.identifier == .currencyGBP)
    #expect(sheet(["1 dollar = $8/hour", "1 dollar = 0.5 m", "3 dollar"]) == ["$8.00/hour", "0.5 m", "$3.00"])
}

/// An ISO date after a unit converter is written in the calendar's zone, never the machine's.
@Test(arguments: [("UTC", "2026-03-04T10:00:00Z"), ("Asia/Kuwait", "2026-03-04T13:00:00+03:00")])
func isoDatesBeforeAUnitFollowTheCalendarZone(_ zone: String, _ expected: String) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    let customization = EngineCustomization.standardWith(locale: Locale(identifier: "en_US"), calendar: calendar)
    #expect(Calculator(customization: customization).calculate("2026-03-04T10:00:00Z in mi").stringValue == expected)
}

/// A duration divided by an overflow is zero.
@Test(arguments: [("3 days / 10^400", "0 days"), ("5 min / 10^400", "0 min"), ("1 week / 10^400", ""), ("2 hours / 1e400", "0 hours"),
                  ("3 days / 10^400 + 1 day", "1 day")])
func durationsOverAnOverflowAreZero(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test func durationsOverAnOverflowThenScaledAreZeroSeconds() {
    #expect(value("2 hours / 10^308 * 10^10") == "0 s")
    #expect(value("(2 hours / 10^30) / 5") == "0 s")
}

@Test(arguments: [
    ("1 day 2 hours / 10^400", "0 days"), ("2 hours 15 min / 10^400", "0 hours"), ("1:30:00 / 10^400", "00:00:00"),
    ("$10/hour / 10^400", "Error: ∞/hour"), ("5 kg/day / 10^400", "Error: ∞/day"), ("$10/hour * 10^400", "Error: ∞/hour"),
    ("1 day 2 hours * 1e400", "Error: ∞"), ("3 days 4 hours - (1 day 2 hours * 1e400)", "Error: ∞"), ("(3 days 4 hours - 10^309) / 1 day 2 hours", "Error: ∞"),
    ("(2h15m * 10^400 * 0) / 1 day 2 hours", "Error: ∞"), ("(5 min / 10^-400 * 10^400) / 1 day 2 hours", "Error: divide by zero"),
])
func spansAndRatesOverAnOverflow(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// After `in` a year keeps its number and the unit after it is a word.
@Test(arguments: [
    ("$5 in 2020 USD", "$5.00"), ("$5 in 2020 km", "$5.00"), ("$100 in 1990 in 2020 dollars", "$198.02"), ("5 kg in 2020g", "5 kg"),
    ("in 12 dollars", "$12.00"), ("$5 in 12 USD", "$12.00"), ("$5 at 2020 dollars", "$2,025.00"), ("in 2020 dollars", "$2,020.00"),
])
func yearsAfterInTakeNoUnit(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A time of day reads the stamp's calendar zone, never the machine's (a +14 zone no machine here uses).
@Test(arguments: [("5pm in minutes", "1,020 min"), ("3pm in seconds", "54,000 s"), ("midnight in HR", "0 hours")])
func timesOfDayReadTheCalendarZone(_ expression: String, _ expected: String) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Pacific/Kiritimati")!
    let customization = EngineCustomization.standardWith(locale: Locale(identifier: "en_US"), calendar: calendar)
    #expect(Calculator(customization: customization).calculate(expression).stringValue == expected)
}

/// Money not written currency first after the `/` makes the pound sterling, so the quotient is a number.
@Test(arguments: ["58 POUNDS / 5 USD", "$1 / 3 pounds", "3 pounds / (CHF 8)"])
func poundsOverMoneyWrittenNumberFirstAreSterling(_ expression: String) {
    #expect(Calculator(customization: .notepad).calculate(expression).evaluationResult.decimalValue != nil)
}

@Test func declarationsDeclareMoneyRatesAndPluraliseLengthsAndDurations() {
    #expect(sheet(["1 slice = 50% / day", "1 slice + 1"]).last == "150% / day")
    #expect(sheet(["1 box = 90 min", "1 box = 10 per day", "1 box + 1"]).last == "11/day")
    #expect(sheet(["1 bag = $2/hour", "1 bag = 1,500 cu dm", "12 bag - 1 bag"]).last == "11 bag")
    #expect(sheet(["1 day = 2 days", "9 day"]).last == "9 days")
    #expect(sheet(["1 day = 2 km", "3 day"]).last == "3 days")
    #expect(sheet(["1 day = 2 kg", "3 day"]).last == "3 day")
    #expect(sheet(["1 box = 5 kg", "19 kg per box", "$5 / box", "19 / box"]).suffix(3) == ["3.8", "$5.00/box", "19/box"])
    #expect(sheet(["0.5 day = $5", "19 day per day * 2 days"]).last == "38 days")
}

/// Raqam crashed (SIGSEGV) on an empty timespan as a rate's duration.
@Test(arguments: ["$5/hour for a 0 days 0 hours", "5 km/hour for a 0 days 0 hours", "$5/hour for a 0 min 0 s"])
func emptySpansForARateAreZero(_ expression: String) {
    #expect(Calculator(customization: .notepad).calculate(expression).evaluationResult.unitExpressionValue?.value == 0)
}

@Test(arguments: [
    ("twice kg g", ""), ("twice km m", ""), ("kg g 5", "5"), ("ng yard 5", "5"), ("kg g", "1,000 g"), ("twice kg in g", "0.001 kg"),
    ("20% to / month", "20%"), ("20% to per month", "20%"), ("20% to ÷ month", "20%"),
])
func bareUnitRunsAndPercentagesIntoRateTargets(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// Raqam overflowed its stack on a span ending in a part of a second beside a rate.
@Test(arguments: [
    ("$5/hour * 1 min 1.5 s", "$0.09"), ("$5/hour for a 1 min 1.5 s", "$0.09"), ("1 min 1.5 s * $5/hour", "$0.09"),
    ("60 mph * 61.5 s", "1.025 mi"), ("5 kg/hour for 1 hour 0.5 s", "5.0006944444 kg"),
    ("60 mph * 1 min 1 s", "1.0166666667 mi"), ("107 km/h * 1 hour 30 s", "107.8916666667 km"),
])
func spansWithPartsOfASecondBesideRates(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// The `m` after hours is minutes before `/` too; a lone `15m` before `/` is metres.
@Test(arguments: [
    ("2h15m / 10", "13 min 30 s"), ("1h30m / 4", "22 min 30 s"), ("2h15m / 2 hours", "1.125"), ("2h15m ÷ 10", "13 min 30 s"), ("2h15m * 2", "4 hours 30 min"),
    ("15m / 10 in hours", "Error: incompatible units"), ("15m * 2 in hours", "0.5 hours"), ("15 oz / 2 in ml", "221.8014717188 mL"),
])
func writtenSpansBeforeASlashKeepTheirMinutes(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("$1.23456 per week to 3 dp", "$1.24/week"), ("$10 per week in $ per year rounded", "$522.00/year"), ("1.23456/week to 2 dp", "1.23/week"),
    ("20.555%/year to 1 dp", "20% / year"), ("¥1.234/week to 1 dp", "¥1/week"), ("$1.23456/week rounded up", "$2.00/week"),
    ("$1.23456/week to nearest 0.5", "1"),
])
func roundingKeepsARate(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// An overflowed duration in hms returns 0h 0m 0s in both.
@Test func overflowedLengthsInHMSAndDurationsInDMSAreInfinity() {
    #expect(sheet(["x = 5 m / -10^400", "x in hms"]).last == "Error: ∞")
    for expression in ["5 m / 1e400 in hms", "5 km / 1e400 in dms", "5 km * 1e400 in hms", "5 hours * 1e400 in dms"] {
        #expect(value(expression) == "Error: ∞")
    }
    #expect(value("5 hours * 1e400 in hms") == "0h 0m 0s")
    #expect(value("1 day 2 hours * 1e400 in hms") == "0h 0m 0s")
}

@Test(arguments: [
    ("1 s 500 ms", "1.5 s"), ("2 s 250 ms", "2.25 s"), ("1 s 1500 ms", "2.5 s"), ("1 min 2500 ms", "1 min 2.5 s"), ("50% off 1 s 500 ms", "0.75 s"),
])
func millisecondsJoinACompoundSpan(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("(5) kg USD", ""), ("(5) B$", ""), ("(5) kg g", ""), ("(5) EUR USD", ""), ("(5) kg km + 1", "Error: incompatible units"), ("((5) kg km) + 1", "1"),
    ("1 + (5) kg g", "6 kg"), ("3 (5) kg km", "15 kg"), ("(5) kg abc 3", "3"), ("(5 kg) g lb", ""), ("(5) % kg g", ""), ("5 kg g km", "5,000 g"),
    ("5 kg g lb", "11.0231131092 lb"), ("(5) kg", "5 kg"), ("(5) kg (2)", "2 kg"), ("(5) kg (5) kg", "5 kg"),
])
func aUnitAfterACastStartsAValueOfItsOwn(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: ["(x) kg", "(x) kg USD", "(abc) kg USD", "(abc) kg g", "(x) EUR", "(+) kg"])
func unitsAfterABracketWithoutAValueAreNothing(_ expression: String) {
    #expect(value(expression) == "")
}

@Test(arguments: [
    ("(abc) kg + 1", "Error: incompatible units"), ("5 (abc) kg", "5 kg"), ("(abc) kg in g", "0.001 kg"), ("(abc def) kg + 1", "1"),
])
func aUnitAfterABracketOfWordsStaysAUnit(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("GBP1.5mn", "£1.5M"), ("SEK1.5k", "1,500.00 SEK"), ("HKD1.5k", "HK$1,500.00"), ("GBP1.5k", "£1,500.00"), ("USD1.5k", "$1,500.00"), ("kg g abc 5", "5"), ("kg g", "1,000 g"),
])
func splitLettersAndUnitRunsBeforeWordsAreWords(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [("(5) - 53 INR", "₹ -48.00"), ("(5) - 53 km", "-48 km"), ("sqrt(4) - 53 km", "-51 km"), ("2 * (5) - 53 km", "-43 km"), ("true km", "true"), ("true kg + 1", "2")])
func signsAfterBracketsAndUnitsAfterBooleans(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [("2025-03-03kg", "March 3, 2025"), ("12/25/2024kg", "December 25, 2024"), ("1/2kg", "0.5 kg"), ("5-3kg", "2 kg")])
func aDateTakesTheNumberGluedToAUnit(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("10 / 2h15m", "4.4444444444/hour"), ("2h15m mod 10", "2 hours 15 min"), ("2h15m mod 2", "0.25 hours"), ("10 mod 2h15m", "1 hour"),
    ("$10 / 2h15m", "$4.44/hour"), ("2 h 3 m - 1 m", "2 hours 2 min"), ("15m 2h / 10", "27 min"), ("5.55 kg/h to 1 sf", "1"),
])
func spansOverNumbersAndRatesBeforeTo(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test func variablesCastLikeBrackets() {
    #expect(sheet(["x = 5", "x kg g", "x kg km"]) == ["5", "5,000 g", "5 kg"])
    #expect(sheet(["y = 5 kg", "y g lb", "y g"]) == ["5 kg", "", "5,000 g"])
}

@Test(arguments: [
    ("1 day 2 hours * 0.5", "0.5416666667 days"), ("1 day 2 hours * 0.25", "6 hours 30 min"), ("1 day 2 hours * 10^-5", "0.0000108333 days"),
    ("2 years 3 months / 10^8", "2.25e-8 years"), ("2 years 3 months / 10^-5", "225k years"), ("2 years 3 months / 1e400", "Error: ∞"),
    ("1 hour / 10^-10", "10G hours"), ("1 day 2 hours / 0", "Error: divide by zero"), ("1/3 days in hms", "8h 0m 0s"),
    ("90.0005 seconds in hms", "0h 1m 30s"), ("1/3 weeks in hms", "55h 59m 60s"), ("2^63 seconds in hms", "0h 0m 0s"),
])
func spansScaleIntoSharesAndHmsSplitsThroughDates(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("Hr -3", [TokenType.wordComment, .operator, .number]), ("km -ten", [.wordComment, .operator, .number]),
    ("Day -3 + 5", [.wordComment, .operator, .number, .operator, .number]), ("EUR -10", [.unitExpression]), ("$-ten", [.unitExpression]),
])
func aMinusAfterAUnitOtherThanMoneyStaysAnOperator(_ expression: String, _ types: [TokenType]) {
    #expect(Calculator(customization: .notepad).calculate(expression).parsedExpression?.tokens.filter { !$0.isWhitespace }.map(\.type) == types)
}

@Test(arguments: [
    ("5 m s", "300 s"), ("5 m h", "0.0833333333 hours"), ("5 m min", "5 min"), ("2 hours m", "120 min"), ("5 s min", "0.0833333333 min"),
    ("5 km min", "5 km"), ("5 m km", "0.005 km"), ("5 m kg", "5 m"), ("5 kg g km + 1", "5,001 g"),
])
func aClashingMinuteConvertsBesideATimeUnit(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("5 km / 1:00:00 * 2", "10 km/hour"), ("5 km / 1:00:00 - 2", "3 km/hour"), ("5 / 1:00:00", "01:00:00"), ("1:00:00 / 1:00:00", "1"),
    ("1:00:00 / 0", "Error: divide by zero"), ("1:00:00 mod 2", "01:00:00"), ("1:00:00 ^ 2", "01:00:00"), ("5 km / 1:00:00 + 1 km", "6 km/hour"),
])
func laptimesBesideOtherKinds(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("1 day 2 hours / -2^2", "-2 days 22 hours"), ("1 day 2 hours * -2^2", "-4 days 8 hours"), ("1:00:00 / -2^2", "01:00:00"), ("5 / -2^2", "-9"),
])
func aSpanOrLaptimeKeepsItsSignBeforeASignedSum(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("10 km in 1:00:00 * -2", "-12:00/km"), ("10 km in 1:00:00 * 4.4*10^10", "4400000000:00:00/km"), ("5:30 per km - 6:00 per km", "00:-30/km"),
    ("5:30 per km * 10^20", "4423994432:30:00/km"), ("10 km in 1:00:00 * 10^400", "-30:00/km"), ("5:31 per km / 2", "02:46/km"),
    ("5:31 per km / 2 * 2", "05:31/km"), ("5:30 per km * 1.00001 * 100000", "9166:45:00/km"), ("10 km in 1:00:00 * 4.42*10^10", "4420000000:00:00/km"),
    ("5:30 per km / 0", "Error: divide by zero"), ("5:30 per km + 5:30 per mile + 2", "2"), ("5:30 per km + 5:30 per kilometer", "11:00/km"),
])
func paceArithmeticKeepsMillisecondsBetweenTheFirstAndLastDates(_ expression: String, _ expected: String) {
    var customization = EngineCustomization.notepad
    customization.clock = { Date(timeIntervalSince1970: 1_773_847_800) }
    #expect(Calculator(customization: customization).calculate(expression).stringValue == expected)
}

@Test(arguments: [
    ("1 day 2 hours ^ 3", "Error: unsupported multiplicative unit"), ("1 day 2 hours ^ 2", "Error: unsupported multiplicative unit"), ("1 day 2 hours ^ 1", "1 day 2 hours"),
    ("1 day 2 hours ^ -1", "0.0000106838 Hz"), ("2 ^ 1 day 2 hours", "2 days 2 hours 51 min 15.223 s"), ("2 years 3 months ^ 3", "Error: unsupported multiplicative unit"),
    ("2 days 0 hours ^ 3", "Error: unsupported multiplicative unit"), ("0 ^ 1 day 2 hours", "0 days"), ("1 day 2 hours ^ 1 * 2", "2 days 4 hours"),
])
func aPowerReadsASpanAsItsLargestUnit(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("5hm1#", "5 hours"), ("5tg1#", "5 t"), ("5h m1", "5 hours"), ("5h m 1", "300 min"), ("5 m h1", "5 min"), ("5 oz ml1", "5 fl oz"), ("5m h1 + 2", "7 min"),
])
func aConvertingUnitGluedToANumberIsAWord(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test func anImplicitConverterShowsAsItsUnitInTheRawView() {
    var customization = EngineCustomization.notepad
    customization.featureFlags.preserveAllParsedTokenTypes = true
    let tokens = Calculator(customization: customization).calculate("5 kg m + 1 + 5h m").parsedExpression?.tokens.filter { !$0.isWhitespace }.map(\.type)
    #expect(tokens == [.unitExpression, .unit, .operator, .number, .operator, .unitExpression, .unit])
}

@Test func aWorkdayFollowsHoursPerWorkdayAcrossCalculations() {
    var short = EngineCustomization.notepad
    short.hoursPerWorkday = 6
    #expect(value("1 workday in hours") == "8 hours")
    #expect(Calculator(customization: short).calculate("1 workday in hours").stringValue == "6 hours")
    #expect(value("1 workday in hours") == "8 hours")
}

/// A frequency names a MIDI number from 26 Hz up to 127; zero, negative and NaN frequencies name none instead of trapping.
@Test(arguments: [
    ("0 hz to midi", ""), ("-5 hz to midi", ""), ("1e1631 hz to midi", ""), ("1e-400 hz to midi", ""), ("0 hz to pitch", ""),
    ("25.99 hz to midi", ""), ("26 hz to midi", "20"), ("12911.3 hz to midi", "127"), ("12912 hz to midi", ""), ("1e30 hz to midi", ""),
])
func namesMIDINumbersOnlyInRange(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("time kg mo", ["wordComment", "wordComment", "wordComment"]), ("foo kg mo", ["wordComment", "wordComment", "wordComment"]),
    ("today kg mo", ["datestamp", "wordComment", "wordComment"]), ("mo time kg mo time kg mo time kg", Array(repeating: "wordComment", count: 9)),
    ("kg mo", ["unit", "unit"]), ("today kg mo foo in g", ["datestamp", "unit", "unit", "wordComment", "converter"]),
    ("/ now t€", ["operator", "datestamp", "unit", "unit"]), ("today km/h min", ["datestamp", "unit", "unit"]),
])
func bareUnitRunsAfterWordsAreWords(_ expression: String, _ expected: [String]) {
    let tokens = Calculator(customization: .notepad).calculate(expression).parsedExpression?.tokens.filter { !$0.isWhitespace } ?? []
    #expect(tokens.map { "\($0.type)" } == expected)
}

/// A time unit before a converter ending in `n/m` is a word only where the dates stage reads `n/m` as a date, so without calendar
/// calculations it stays a unit.
@Test(arguments: [
    ("hours to nearest 1/40", true, "0 hours"), 
    ("hours to nearest 1/4", false, "0 hours"), ("(hours to nearest 13/4) + 1", false, "1 hour"), ("hours to nearest 2/30", false, "0 hours"),
])
func aTimeUnitBeforeANumericDateFollowsTheDatesStage(_ expression: String, _ calendarCalculations: Bool, _ expected: String) {
    var customization = EngineCustomization.notepad
    customization.featureFlags.calendarCalculations = calendarCalculations
    #expect(Calculator(customization: customization).calculate(expression).stringValue == expected)
}

/// With units off a number glued to a scalar and a unit stays an amount, a number glued to a unit name and more digits stays a number
/// before words, an hour in `h` with its minutes is a clock, and a sign after a statistic word is binary.
@Test(arguments: [
    ("5kg", "5,000 g"), ("5Kft", "5,000 feet"), ("5BUSD", "$5B"), ("5KUSD", "$5,000.00"), ("5mm", "5M m"), ("5km/h", "5,000 m"),
    ("2Mft2", "2M ft²"), ("5kg + 1", "5,001 g"), ("5Kft + 1 ft", "5,001 feet"), ("5kg2", "5"), ("5h60", "5"), ("10h30m", "10"),
    ("5hr30", "5"), ("5g2", "5"), ("1h30m + 5 mi", "6"), ("5h30", "5:30 AM"), ("23h59", "11:59 PM"), ("005h30", "5:30 AM"),
    ("24h00", "24"), ("5h1", "5"), ("5.5h30", "5.5"), ("count -2", "-2"), ("count -2 + 1", "-1"), ("5 count -2", "3"), ("min -2", "-2"),
    ("5g", ""), ("5ft", ""), ("5 kg", "5"), ("5.5kg", ""), ("-5kg", ""), ("5Kft5", ""),
    ("1 1/2kg", "1.5"), ("1 1/2USD + 1", "2.5"), ("1 1/2kg in abc", "1.5"), ("3 1/4kg + 1", "4.25"), ("1 1/2Kft", "1.5"), ("1 1/2BUSD", "1.5"),
    ("1  1/2kg", "1.5"), ("1 1/2h30 + 1", "2.5"), ("1 1/2kg2", "1.5"), ("1/2kg + 1", "1.0005 g"), ("5/2kg", "0.0025 g"),
])
func unitsOffKeepsScaledAndGluedAmounts(_ expression: String, _ expected: String) {
    var customization = EngineCustomization.notepad
    customization.featureFlags.units = false
    #expect(Calculator(customization: customization).calculate(expression).stringValue == expected)
}

/// An hour amount in `h` with glued minutes is a clock when the hour is a whole number under 24, the minutes digits under 60, and both are
/// written in three characters or more.
@Test(arguments: [
    ("5h30", "5:30 AM"), ("05h1", "5:01 AM"), ("5h000", "5:00 AM"), ("15h1", "3:01 PM"), ("00h5", "12:05 AM"), ("012h30", "12:30 PM"),
    ("5h0001", "5:01 AM"), ("5h1", "5 hours"), ("0h5", "0 hours"), ("5h60", "5 hours"), ("24h00", "24 hours"), ("5.5h30", "5.5 hours"),
])
func anHourWithGluedMinutesIsAClock(_ expression: String, _ expected: String) {
    #expect(Calculator(customization: .notepad).calculate(expression).stringValue == expected)
}

/// A lone unit after words or a sign, before `in`, `as` or `to` with no unit to convert into, is a word; after `*` it stays a unit (`5 * kg
/// in -4`).
@Test(arguments: [
    ("foo kg in -4", "-4"), ("foo week in -4", "-4"), ("foo kg as -4", "-4"), ("foo kg to -4", "-4"), ("the kg in -4", "-4"),
    ("foo, kg in -4", "-4"), ("yes kg in -4", "-4"), ("foo $ in -4", "-4"), ("+ kg in -4", "-4"), ("foo kg in -4 + 1", "-3"),
    ("5 + kg in -4", "1"), ("5 + kg in", "5"), ("foo week in -4 %", "-4%"), ("foo kg in km", ""),
    ("foo kg in (4)", "4"), ("kg in -4", "-4"), ("this kg in -4", "-4"), ("next kg in -4", "-4"), ("this kg in km", ""),
    ("this kg", ""), ("this kg + 1", "1"), ("kg next week + 1", "1"), ("kg next week to London", ""),
])
func aLoneUnitBeforeAConverterWordWithoutATargetIsAWord(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [("this week in -4 %", "-4%"), ("this week to +4 % + 1", "104%"), ("this week in -4", "-4"), ("this week today +4 %", "4%")])
func aLoneCalendarUnitIsAWordWithCalendarCalculationsOff(_ expression: String, _ expected: String) {
    var customization = EngineCustomization.notepad
    customization.featureFlags.calendarCalculations = false
    #expect(Calculator(customization: customization).calculate(expression).stringValue == expected)
}

/// feet and `in` inches are one amount, as feet and `inches` or pounds and ounces are.
@Test(arguments: [
    ("5 ft 6 in * 2", "11 feet"), ("5 ft 6 in / 2", "2 feet 9 inches"), ("6 ft 2 in * 2", "12 feet 4 inches"), ("2 * 5 ft 6 in", "11 feet"),
    ("5 feet 6 in * 2", "11 feet"), ("5ft 6in * 2", "11 feet"), ("(5 ft 6 in) * 2", "11 feet"), ("(5 ft 6 in + 6 in) * 2", "12 feet"),
    ("5 ft 6 in ^ 2", "30.25 ft²"), ("5 ft 6 in * 10%", "6.6 inches"), ("10% of 5 ft 6 in", "6.6 inches"), ("5 ft 6 in * 2 ft", "11 ft²"),
    ("5 ft 6 in / 2 ft", "2.75"), ("5 ft 6 in", "5 feet 6 inches"), ("5 ft 6 in cm", "167.64 cm"), ("in 5 ft 6 in", "5 feet 6 inches"),
    ("5 ft 6 in in cm", "167.64 cm"), ("5 ft 6 in to cm", "167.64 cm"), ("5 ft 6 in + 1 ft", "6 feet 6 inches"), ("1 ft - 5 ft 6 in", "-4 feet -6 inches"),
    ("5 ft 6 in ft", "5.5 feet"), ("5 ft 6 in inches", "5 feet 6 inches"), ("20% off 5 ft 6 in", "4 feet 4.8 inches"), ("5 ft 6 in * 2 in cm", "335.28 cm"), ("5 ft 6 in (2)", "11 feet"), ("5 ft 6 in 2", "5 feet 6 inches"),
    ("6 ft 2 in x 3 ft 6 in", "21.5833333333 ft²"), ("$6/ft * 5 ft 6 in", "$33.00"), ("5 ft 6 in 5 ft 6 in", "11 feet"), ("1 yd 2 ft 3 in * 2", "3.5 yd"),
    ("5 - 13 ft 2 in", "-8 feet -2 inches"), ("10 - 3 ft 2 in", "6 feet 10 inches"), ("5 - 13 ft", "5 - 13 feet"),
    ("5 ft 6 inches * 2", "11 feet"), ("5 lb 4 oz * 2", "10 lb 8 oz"), ("1 h 30 min * 2", "3 hours"), ("3 in * 2", "6 inches"), ("5 yd 9 in", "5 yd"),
])
func feetAndInInchesAreOneAmount(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// `in` after feet and an operator is inches.
@Test(arguments: [
    ("2 ft + 3 in", "2 feet 3 inches"), ("2 ft - 3 in", "1 foot 9 inches"), ("6 ft - 4 in", "5 feet 8 inches"), ("5 ft + 3 in cm", "160.02 cm"),
    ("2 ft + 3 in * 2", "2 feet 6 inches"), ("2ft+3in", "2 feet 3 inches"), ("2 ft + -3 in", "1 foot 9 inches"), ("2 ft * 3 in", "0.5 ft²"), ("2 ft / 3 in", "8"),
    ("2 ft > 3 in", "true"), ("3 in + 2 ft + 4 in", "2 feet 7 inches"), ("1 m + 2 ft + 3 in", "1.6858 m"), ("2 ft + 3 in to cm", "68.58 cm"),
    ("two ft + three in", "2 feet 3 inches"), ("3 yd + 5 in", "3.1388888889 yd"), ("2 m + 3 in", "2.0762 m"), ("3 in + 2 ft", "2 feet 3 inches"),
])
func inIsInchesAfterFeetAndAnOperator(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// later `in` amounts of a sum with feet are inches too.
@Test(arguments: [
    ("5 ft 6 in + 3 in", "5 feet 9 inches"), ("5 ft 6 inches - 3 in", "5 feet 3 inches"), ("2 ft + 3 in + 1 in", "2 feet 4 inches"), ("2 ft + 3 in - 1 in cm", "66.04 cm"),
    ("5 ft 6 + 3 in", "5 feet 9 inches"), ("(2 ft) + 3 in", "2 feet 3 inches"), ("2 ft + (3 in)", "2 feet 3 inches"), ("2 ft * 2 + 3 in", "4 feet 3 inches"),
    ("2 ft + 1 yd + 3 in", "1.75 yd"), ("5 ft 6 in + 3 in + 3 in", "6 feet"), ("5 ft 6 in cm", "167.64 cm"),
])
func laterInAmountsOfASumWithFeetAreInches(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// The sign of a compound length or weight covers every part.
@Test(arguments: [
    ("-5 ft 6 in", "-5 feet -6 inches"), ("-5 ft 6 inches", "-5 feet -6 inches"), ("- 5 ft 6 in", "-5 feet -6 inches"), ("-5 ft 6 in * 2", "-11 feet"), ("-5 ft 6", "-5 feet -6 inches"),
    ("-1'5", "-1 foot -5 inches"), ("-5 lb 4 oz", "-5 lb -4 oz"), ("-5 kg 200 g", "-5.2 kg"), ("-1 yd 2 ft 6 inches", "-1.8333333333 yd"), ("2 * -5 ft 6 inches", "-11 feet"),
    ("10 ft + -5 ft 6 in", "4 feet 6 inches"), ("10 ft - 5 ft 6 in", "4 feet 6 inches"), ("-(5 ft 6 in)", "-5 feet -6 inches"), ("-5 ft 6 inches in cm", "-167.64 cm"),
    ("-5' 6\"", "-5 feet -6 inches"), ("-30° 15 arcmin", "-30.25°"), ("-1 h 30 min * 2", "-1 hour"), ("-(1 h 30 min) * 2", "-3 hours"), ("10 h - 1 h 30 min", "8.5 hours"),
])
func theSignOfACompoundCoversEveryPart(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// two temperatures add and subtract on the answer's scale; kelvins beside another scale are a difference.
@Test(arguments: [
    ("50 F + 10 C", "20 °C"), ("10 C + 50 F", "20 °C"), ("10 C - 32 F", "10 °C"), ("32 F - 10 C", "-18 °F"), ("50 F + 10 C + 10 C", "30 °C"),
    ("50 F + 10 C in F", "68 °F"), ("sum of 50 F and 10 C", "20 °C"), ("10 C to 50 F", "0 °F"),
    ("10 C + 10 K", "20 °C"), ("10 K + 10 C", "20 °C"), ("10 C - 10 K", "0 °C"), ("50 F + 10 K", "68 °F"), ("300 K - 10 C", "16.85 K"), ("10 K + 10 K", "20 K"),
    ("20 C + 5 C", "25 °C"), ("50 F + 50 F", "100 °F"), ("50 F in C", "10 °C"), ("10 C * 2", "20 °C"), ("10 C > 32 F", "true"),
])
func temperaturesAddOnTheAnswersScale(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// The members of an average are temperatures, kelvins too.
@Test(arguments: [
    ("average of 50 F and 10 C", "10 °C"), ("average of 10 C and 283.15 K", "10 °C"), ("average of 283.15 K, 50 F and 10 C", "10 °C"),
    ("average of 50 F, 50 F and 10 C", "10 °C"), ("what % is 10 C with 50 F", "50%"),
    ("median of 50 F and 10 C", "10 °C"), ("midpoint of 50 F and 10 C", "10 °C"), ("midpoint of 10 C and 283.15 K", "10 °C"),
    ("average of 20 C and 30 C", "25 °C"), ("average of 280 K and 290 K", "285 K"), ("average of 1 km and 500 m", "0.75 km"),
])
func averagesReadEveryTemperature(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// the whole part of a negative amount goes toward zero, and one sign stands for every part.
@Test(arguments: [
    ("-0.5° in dms", "-0° 30′ 0″"), ("-12.5° in dms", "-12° 30′ 0″"), ("-12.504° in dms", "-12° 30′ 14.4″"), ("-1° in dms", "-1° 0′ 0″"),
    ("-1.5 hours in hms", "-1h 30m 0s"), ("-0.5 hours in hms", "-0h 30m 0s"), ("-90.5 min in hms", "-1h 30m 30s"), ("-2 in hms", "-0h 8m 0s"),
    ("-(2 hours 30 min) in hms", "-2h 30m 0s"), ("-12.5° in dms in degrees", "-12.5°"), ("-0.5° in dms in degrees", "-0.5°"),
    ("-12° 30′ 0″", "-12° 30′ 0″"), ("-12° 30′ 0″ in degrees", "-12.5°"), ("-12° 30′ 0″ in hms", "-0h 50m 0s"),
    ("12.5° in dms", "12° 30′ 0″"), ("0° in dms", "0° 0′ 0″"), ("1.5 hours in hms", "1h 30m 0s"), ("-5.5 ft", "-5 feet -6 inches"),
    ("-5.25 lb in lb oz", "-5 lb -4 oz"), ("-90 min as hours and minutes", "-1 hour 30 min"),
])
func negativeSexagesimalsTruncate(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// money per unit times a unit it does not hold is an error; the unit is not dropped.
@Test(arguments: [
    "$5/kg * 1 m", "1 m * $5/kg", "$5/hour * 2 kg", "€5/m² * 2 kg", "$5/km * 3 m²", "$5/L * 30 mpg", "$5/kg * 2 m * 3 kg", "$5/km * 2 hours", "2 days * 3 days",
])
func unitsWithoutAProductDoNotMultiply(_ expression: String) {
    #expect(value(expression) == "Error: unsupported multiplicative unit")
}

@Test(arguments: [
    ("$5 * 2 kg", "$10.00"), ("2 kg * $5", "$10.00"), ("$5/kg * 2 kg", "$10.00"), ("$5/kg * 500 g", "$2.50"), ("60 km/h * 2 h", "120 km"),
    ("2 m * 3 m", "6 m²"), ("2 kW * 3 h", "6 kWh"), ("$5/kWh * 3 kW", "$15.00/hour"), ("3 kW * $5/kWh", "$15.00/hour"), ("$5/kWh * 3 h", "$15.00/kW"),
    ("$0.12/kWh * 2 kW * 3 h", "$0.72"), ("$5/m² * 3 m", "$15.00/m"), ("$5/m³ * 3 m", "$15.00/m²"), ("$5/m³ * 3 m²", "$15.00/m"),
    ("$5/ft² * 10 ft * 12 ft", "$600.00"), ("5 kg/m² * 3 m", "15 kg/m"), ("5/m² * 3 m", "15/m"), ("$5/mile * 60 mph", "$300.00/hour"),
    ("$5/hour * 1h30m", "$7.50"), ("$5/kg * 3", "$15.00/kg"), ("2 hours * 3", "6 hours"), ("2 s * 3 Hz", "6"),
    ("8 hours * 5 days", "40 hours"), ("2 weeks * 5 days", "10 days"), ("8 hours * 5 days * $20", "$800.00"), ("2 hours * 3 minutes", "6 min"), ("2 m * 3 s", "6 s"),
])
func unitsThatCancelOrHaveAProductMultiply(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// a power raises the unit with the value, and one that leads to no unit is an error.
@Test(arguments: [
    ("4 m^2 ^ 1.5", "8 m³"), ("4 ft² ^ 1.5", "8 ft³"), ("8 m³ ^ (2/3)", "4 m²"), ("4 m² ^ -0.5", "0.5/m"), ("4 m² ^ 0.5", "2 m"), ("8 m³ ^ (1/3)", "2 m"),
    ("2 m ^ 2", "4 m²"), ("2 m ^ 3", "8 m³"), ("5 kg ^ 1", "5 kg"), ("5 kg ^ 0", "1"), ("5 kg ^ -1", "0.2/kg"), ("5 m ^ -2", "0.04/m²"), ("2 ^ 3 kg", "8 kg"),
    ("$5 ^ 2", "$25.00"), ("$5 ^ 1.5", "$11.18"), ("4 kg ^ 0.5", "Error: unsupported exponent operation"),
])
func powersRaiseTheUnit(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: ["2 m ^ 1.5", "2 m ^ 4", "4 m² ^ 2", "4 m² ^ 2.5", "5 kg ^ 2", "5 kg ^ 3", "5 kg ^ -3", "2 kg ^ 1.5", "2 s ^ 3", "1h30m ^ 1.5", "2 Hz ^ 2", "10 C ^ 3", "5 km/h ^ 3"])
func powersWithoutAUnitFail(_ expression: String) {
    #expect(value(expression) == "Error: unsupported multiplicative unit")
}

@Test(arguments: [
    ("2 h 30 min in m", "150 min"), ("90 min - 45 s in m", "89.25 min"), ("90 min / 45 s in m", "120 min"), ("90 min / 2 in m", "45 min"), ("10% of 2 hours in m", "12 min"),
    ("$20 / 2 hours in m", "$0.17/min"), ("2 h 30 min in m * 2", "300 min"), ("2 hours in m", "120 min"), ("5 km in m", "5,000 m"), ("60 km/h * 2 hours in m", "120k m"),
    ("$20/hour in m", "Error: incompatible units"), ("5 km / 2 hours in m", "2,500 m/hour"), ("2 hours 5 km in m", "5,000 m"),
])
func readsAnMTargetAfterADurationAsMinutes(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("6 ft in in", "72 inches"), ("6 feet tall in in", "72 inches"), ("(6 ft) to in", "72 inches"), ("6'2\" in in", "74 inches"), ("3 yd + 3 in in", "3.0833333333 yd"),
    ("2 m - 3 in in in", "75.7401574803 inches"), ("5 in in", "5"), ("3 in in in", "3"), ("(3 + 4) in in", "7"), ("3 in + 2 in in", "5 inches"), ("3 in in cm", "7.62 cm"),
])
func readsInAfterAConverterAsInches(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("6'2\" + 6'2\"", "12 feet 4 inches"), ("6'2\" - 5'6\"", "8 inches"), ("9\" - 28\"", "-1 foot -7 inches"), ("- 28\" + 3\"", "-2 feet -1 inch"), ("9\" -28\"", "9"), ("5'6\" + 5'6\" + 5'6\"", "16 feet 6 inches"), ("3 mi + 6'2\" + 6'2\"", "3.0023358586 mi"),
    ("12\" + 12\"", "2 feet"), ("12\" * 2", "2 feet"), ("8.5\" x 11\"", "93.5 in²"), ("3/4\" + 1/2\"", "1.25 inches"), ("the 5\" screen and 6\" phone", "11 inches"),
    ("5\"abc\" + 6", "11"), ("5\" + 6\"x", "5"), ("\"abc\" 5\" + 6", "11"), ("(5\" + 6)", "11"), ("-5\" + 6", "1"), ("1 1/2\" + 6", "7.5"), ("1 1/2\" - 1 1/2\"", "1.5"), ("10 \"five\" + 2", "12"),
])
func readsInchMarksWhenEveryQuoteEndsANumber(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("100 Mbps + 20 MB/s", "32.5 MB/s"), ("20 MB/s - 100 Mbps", "7.5 MB/s"), ("100 Mbps - 20 MB/s", "-60 Mbps"), ("100 Mbps + 20 MB/s + 100 Mbps", "45 MB/s"),
    ("5 GB/hour + 100 Mbps", "50 GB/hour"), ("100 Mbps - 10 MB/minute", "740 MB/min"), ("60 km/h + 1 km/minute", "120 km/hour"), ("60 km/h - 1 km/minute", "0 km/min"),
    ("100 Mbps + $5/s", "Error: incompatible units"),
])
func addsUnitsAndRatesOfTheSameParts(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("$15/hour to $20/hour", "$5.00/hour"), ("$1200/month to $15,000/year", "$50.00/month"), ("3/day to 5/day", "2/day"), ("$1200/month / $3/kg", "400 kg/month"),
    ("$3/kg / $15 per hour", "0.2 hours/kg"), ("40 hours/week / 8 hours", "5/week"), ("8 hours/day / 30 min", "16/day"), ("20 MB/s / 2 weeks", "10 MB/s/week"),
    ("$20/hour / $5/day", "96"), ("$5/kg / 2 lb", "$2.50/lb"), ("$20/hour to $30", "$30.00"),
])
func subtractsAndDividesRates(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("2 h 30 min / $20", "0.125 hours/$"), ("1 week 2 days * $5", "$45.00"), ("1 day 2 hours * $5", "$130.00"), ("1 year 2 months / $5", "0.2333333333 years/$"),
    ("5 min 30 s * $5", "$27.50"), ("$5 * 2 days 12 hours", "$12.50"), ("1 day 2 hours / 5 kg", "0.2166666667 days/kg"),
])
func countsATimespanBeforeMoneyInItsHoursOrDays(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("$20 a day", "$20.00/day"), ("$1200 a month for a year", "$14,400.00"), ("$20 a month for 3 months", "$60.00"), ("5 days a week", "5 days/week"), ("5 km a day * 3 days", "15 km"),
    ("10 hours a week * 4 weeks", "40 hours"), ("1 a day for 30 days", "30"), ("$0.12 a kWh * 300 kWh", "$36.00"), ("$1200 a month in USD per year", "$14,400.00/year"), ("$20 a day + $5", "$25.00/day"),
    ("1 1/2 cups a day for 4 days", "6 cups"), ("$5 a day to $7 a day", "$2.00/day"), ("$20 A day", "$20.00/day"),
    ("$20 an hour", "$20.00/hour"), ("$20 a 2 days", "$20.00"), ("$5 a piece", "$5.00"), ("20% a year", "20% / year"), ("1/2 a day", "0.5"), ("2 1/2 a day", "2.5"), ("5 a-day", "5"),
    ("5pm a day", "5:00 PM"), ("March 4 a day", "March 4"), ("3 times a day", "3"), ("$5/kg a day", "$5.00/kg"), ("a day", ""), ("2/3 kg a day", "0.6666666667 kg"),
    ("12:30 a day", "12:30 PM"), ("1:30:00 a day", "01:30:00"), ("2025-03-03 a day", "March 3, 2025"), ("1:2 a day", "2/day"), ("10 - 3 - 2 a day", "5/day"),
])
func readsABetweenAnAmountAndAUnitAsPer(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("25 mpg for 300 miles", "12 gal"), ("300 miles at 25 mpg", "12 gal"), ("100 km / 40 mpg", "1.5534279806 gal"), ("5 A at 12 V", "60 W"), ("12 V at 5 A", "60 W"),
    ("5000 mAh at 3.7 V", "18.5 Wh"), ("5 kg goes into 20 kg", "4"), ("1/3 cup * 3", "1 cup"),
])
func readsAtAndForBetweenAmounts(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("2 hours 15 minutes a day", "2.25 hours/day"), ("1h30m per day * 5 days", "7.5 hours"), ("2 hours 15 minutes / week", "2.25 hours/week"), ("1 min 30 s per km", "1.5 min/km"),
    ("1 day 2 h 15 m per week", "1.09375 days/week"), ("$20/hour * 2 hours 15 minutes per day", "$45.00/day"),
    ("1h30m / day", "1.5 hours/day"), ("2 hours 15 minutes / 3", "45 min"), ("2 hours 15 minutes per person", "2 hours 15 min"), ("3 hours 2 days per week", "3 hours"), ("30 min per day", "30 min/day"),
])
func ratesTakeEveryPartOfADuration(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}
