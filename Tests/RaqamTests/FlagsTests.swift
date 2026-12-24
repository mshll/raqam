import Foundation
import Testing
@testable import Raqam

/// The setup (en_US, GMT calendar and machine, now 2026-03-18 15:30 UTC, a Wednesday) with feature flags set by `configure`.
private func value(_ expression: String, _ configure: (inout EngineFeatureFlags) -> Void) -> String {
    result(expression, configure).stringValue
}

private func result(_ expression: String, _ configure: (inout EngineFeatureFlags) -> Void) -> CalculationResult {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "GMT")!
    calendar.locale = Locale(identifier: "en_US")
    var customization = EngineCustomization.standardWith(locale: Locale(identifier: "en_US"), calendar: calendar)
    customization.featureFlags.variableDeclarations = true
    customization.clock = { Date(timeIntervalSince1970: 1_773_847_800) }
    customization.machineTimeZoneOverride = TimeZone(identifier: "GMT")!
    configure(&customization.featureFlags)
    return Calculator(customization: customization).calculate(expression)
}

private let seeksDate: @Sendable (inout EngineFeatureFlags) -> Void = { $0.dateParsingOptions.seeksDate = true }
private let leadingYear: @Sendable (inout EngineFeatureFlags) -> Void = { $0.dateParsingOptions.leadingYearParsing = true }
private let ordinalLabels: @Sendable (inout EngineFeatureFlags) -> Void = { $0.ordinalLabelParsing = true }
private let noonRanges: @Sendable (inout EngineFeatureFlags) -> Void = { $0.dateParsingOptions.defaultTimeForDateRange = .noon }
private let preserve: @Sendable (inout EngineFeatureFlags) -> Void = { $0.preserveAllParsedTokenTypes = true }
private let cadences: @Sendable (inout EngineFeatureFlags) -> Void = { $0.cadenceParsing = true }
private let none: @Sendable (inout EngineFeatureFlags) -> Void = { _ in }

// MARK: seeksDate

@Test(arguments: [
    ("3 hours", "6:30 PM"), ("5 + 1 hour", "9:30 PM"), ("1 hour + 5", "6 hours"), ("10 days", "March 28"), ("1 year 1 week", "March 25, 2027"),
    ("2 weeks", "April 1"), ("3 days to date", "March 21"), ("5 seconds", "March 18, 2026 at 3:30:05 PM"), ("2 kW * 3 h", ""), ("$5 1 hour", "4:30 PM"),
])
func seeksADateAfterALineEndingInADuration(_ expression: String, _ expected: String) {
    #expect(value(expression, seeksDate) == expected)
}

@Test(arguments: [
    ("946684800 s", "January 1, 2000 at 12:00:00 AM GMT"), ("946684799 s", "March 17, 2056 at 3:29:59 PM"),
    ("Q1 2024 + 1 month to date", "May 1, 2024"),
])
func readsLargeSecondsAsUnixTimes(_ expression: String, _ expected: String) {
    #expect(value(expression, seeksDate) == expected)
}

@Test(arguments: [
    ("tod", "March 18"), ("tom", "March 19"), ("yes", "March 17"), ("5p", "5:00 PM"), ("7a", "7:00 AM"), ("5 P", "5"), ("3 d", "March 21"),
    ("a hundred", "100"), ("Feb", "February"),
])
func readsDateShorthands(_ expression: String, _ expected: String) {
    #expect(value(expression, seeksDate) == expected)
}

@Test(arguments: [
    ("oct(8)", "8"), ("oct(-3)", "-3"), ("255 in oct", "0o377"), ("Monday 4 March 2024", "March 4, 2024"),
    ("5:30pm to h:mm a", "5:30"), ("March 4 2024 5:30pm to h:mm a", "5:30"),
])
func splitsDatePartsTheDateSeekingWay(_ expression: String, _ expected: String) {
    #expect(value(expression, seeksDate) == expected)
}

@Test(arguments: [
    ("90 minutes at 1.5x", "1.5"), ("2 hours 30 min at 1.25x", "1.25"), ("3 hours at 6.5%", "3 hours"), ("3 hours at 6.75%", "3 hours"),
    ("3 hours on 6.30", "3 hours"), ("monthly repayment on $300,000 for 30 years at 6.5%", "$300K"), ("$5 at 6.5%", "$5.00"),
])
func keepsAClockNumberAfterADurationPlain(_ expression: String, _ expected: String) {
    #expect(value(expression, seeksDate) == expected)
}

// MARK: leadingYearParsing

@Test(arguments: [
    ("1234 in sci", "1234"), ("1000 // note", "1000"), ("2030 // x", "2,030"), ("2024 March", "2024"), ("2024 Q1", "Jan 1\u{2009}–\u{2009}Mar 31, 2024"),
    ("2024 foo Q3", "January 1, 2024"), ("2024 to date", "2024"), ("5001 foo", "5,001"), ("2024 foo kg", "2,024"), ("2024 rent 500", "500"),
    ("2024 + foo", "2024"), ("2024 x", "2,024"),
])
func readsALeadingYear(_ expression: String, _ expected: String) {
    #expect(value(expression, leadingYear) == expected)
}

@Test(arguments: [("March 2024 in hex", "March 2024"), ("Q1 rounded", "Jan 1\u{2009}–\u{2009}Mar 31, 2026"), ("10:30 to fraction", "10:30 AM")])
func passesDatesThroughNumberFormats(_ expression: String, _ expected: String) {
    #expect(value(expression, none) == expected)
}

// MARK: ordinalLabelParsing

@Test(arguments: [("Day 1", ""), ("Day one", ""), ("Day 1 5", "5"), ("(Day 3)", "3"), ("Day 3%", "3%"), ("USD 10", "$10.00")])
func readsUnitLabels(_ expression: String, _ expected: String) {
    #expect(value(expression, ordinalLabels) == expected)
}

@Test(arguments: [("Day one", "1"), ("km one", "1"), ("foo one", "")])
func convertsANumberWordBesideAUnitWord(_ expression: String, _ expected: String) {
    #expect(value(expression, none) == expected)
}

// MARK: defaultTimeForDateRange, preserveAllParsedTokenTypes

@Test func noonRangesEndAtNoon() {
    guard case .timespan(let timespan) = result("March 4 - 10", noonRanges).evaluationResult else { Issue.record("not a timespan"); return }
    #expect(timespan.representedInterval?.start == Date(timeIntervalSince1970: 1_772_625_600))
    #expect(value("March 30 2026 to Monday", noonRanges) == "0 days")
    #expect(value("March 31 2026 to Monday", noonRanges) == "1 week 1 day")
}

@Test(arguments: [
    ("March 3 -3", "Mar 3, 2026\u{2009}–\u{2009}Mar 3, 2027 (365 days)"), ("today to 23", "Mar 18\u{2009}–\u{2009}23 (5 days)"),
    ("5pm - 10", "5:00\u{2009}–\u{2009}10:00\u{202F}PM (5 hours)"), ("10pm - 3", "10:00\u{202F}PM\u{2009}–\u{2009}3:00\u{202F}AM (0 days)"),
])
func preservedRangesStayRanges(_ expression: String, _ expected: String) {
    #expect(value(expression, preserve) == expected)
}

// MARK: cadenceParsing

@Test(arguments: [
    ("every 3 days", "every 3 days"), ("every other week", "every other week"), ("twice a week", "twice per week"),
    ("every third Monday", "third Monday"), ("first monday of the month", "first monday"), ("third friday", ""),
    ("last Friday of the month", "last Friday of the month"), ("every 2 weeks starting March 3 2027", "every 2 weeks starting 2027-03-03 12:00:00 +0000"),
    ("every week starting March 1 2027", "March 1, 2027"), ("every 1.5 days", ""), ("weekly", "weekly"), ("$5 weekly", "$5.00"),
    ("3 times per week", "3 times per week"), ("3.5 times per week", "3.5/week"), ("(3 times per week)", "3 times per week"),
    ("every 2 weeks in days", "every 2 weeks"),
])
func readsCadences(_ expression: String, _ expected: String) {
    #expect(value(expression, cadences) == expected)
}

// MARK: Round 2

private let seeksAndLeadingYear: @Sendable (inout EngineFeatureFlags) -> Void = {
    $0.dateParsingOptions.seeksDate = true
    $0.dateParsingOptions.leadingYearParsing = true
}
private let leadingYearPreserved: @Sendable (inout EngineFeatureFlags) -> Void = {
    $0.dateParsingOptions.leadingYearParsing = true
    $0.preserveAllParsedTokenTypes = true
}

@Test(arguments: [
    ("5 km / 1 s", "5 km/s"), ("$5 / 1 hour", "$5.00/hour"), ("10 / 1 s", "10 s"), ("1 / 2 hours", "0.5 hours"), ("5 km / 2 d", "2.5 km/day"),
    ("$20/hour * 5 m", "Error: unsupported multiplicative unit"), ("3 days / 1 day / 1 day", "3/day"), ("35 m/s / 7 days", ""), ("5 kWh / 2 hours", ""),
    ("$5/hour / 2 hours", "$2.50/hour"), ("$50000 per year per month", ""), ("1 min + 250 ms", "March 18, 2026 at 3:31:00 PM"),
    ("20 est", "8:00 PM"), ("1730 est", "5:30 PM"), ("20 Est", "20"), ("5 pst", "5"),
])
func seeksADateOnlyAfterADurationDivisorThatIsNoRate(_ expression: String, _ expected: String) {
    #expect(value(expression, seeksDate) == expected)
}

@Test(arguments: [("Hr -3", "-3"), ("km -3 + km -3", "-6"), ("Day -3 + 5", "2"), ("Hour -3 - 5", "-8")])
func keepsASignedNumberOutOfALabel(_ expression: String, _ expected: String) {
    #expect(value(expression, ordinalLabels) == expected)
}

@Test func failsAnOperationOnANumberWordLabel() {
    #expect(result("abc - Day one", ordinalLabels).evaluationResult == .error(.SilentError))
}

@Test(arguments: [
    ("9am to 11:30", "2 hours 30 min"), ("2 + (9am to 11:30)", "4 hours 30 min"), ("2 + (5pm - 3)", "36,002 s"), ("(5pm - 3) * 2", "72,000 s"),
    ("(5pm - 3) / 2", "18,000 s"), ("2 - (5pm - 3)", "-35,998 s"), ("2 + (March 4 - 10)", "8 days"),
])
func measuresPreservedClockRanges(_ expression: String, _ expected: String) {
    #expect(value(expression, preserve) == expected)
}

@Test(arguments: [("2024 March", "March 2024"), ("2024 foo March", "March 2024"), ("4999 March", "March 4999")])
func joinsAMonthToALeadingYearWhenSeekingADate(_ expression: String, _ expected: String) {
    #expect(value(expression, seeksAndLeadingYear) == expected)
}

@Test func keepsAPreservedQuarterAfterAMonth() {
    #expect(value("3000 March Q1", leadingYearPreserved) == "Jan 1\u{2009}–\u{2009}Mar 31, 2026")
    #expect(value("2024 foo Q1 March", leadingYear) == "2024")
}

@Test(arguments: [
    ("every 2 week", "every 2 weeks"), ("every 2 wk", "every 2 weeks"), ("every 1 weeks", "every 1 week"), ("every other weeks", "every other week"),
    ("every 1.5 hours", "every 1 hour"), ("every -2 weeks", "every -2 weeks"), ("every -1 week", "every -1 weeks"), ("every 0.5 hours", ""),
    ("every 2.5 months", ""),
])
func writesCadenceTextFromTheCountAndUnit(_ expression: String, _ expected: String) {
    #expect(value(expression, cadences) == expected)
}

@Test(arguments: [
    ("10:30 to decimal", "10.5"), ("5pm as number", "17"), ("5pm EST to decimal", "17"), ("this year to number", "2,026"),
    ("March 18 to decimal", "0"), ("Q1 to decimal", "Jan 1\u{2009}–\u{2009}Mar 31, 2026"),
])
func readsADateAsANumber(_ expression: String, _ expected: String) {
    #expect(value(expression, none) == expected)
}

@Test func leavesNoBackgroundAnswerForAPreservedYearBesideAQuarter() async {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "GMT")!
    calendar.locale = Locale(identifier: "en_US")
    var customization = EngineCustomization.standardWith(locale: Locale(identifier: "en_US"), calendar: calendar)
    customization.clock = { Date(timeIntervalSince1970: 1_773_847_800) }
    customization.machineTimeZoneOverride = TimeZone(identifier: "GMT")!
    customization.featureFlags.dateParsingOptions.leadingYearParsing = true
    customization.featureFlags.preserveAllParsedTokenTypes = true
    let calculator = Calculator(customization: customization)
    #expect(await calculator.calculateInBackground("3000 March Q1").evaluationResult == .none)
    #expect(await calculator.calculateInBackground("March Q1").stringValue == "Jan 1\u{2009}–\u{2009}Mar 31, 2026")
}

private let singleStartOfDay: @Sendable (inout EngineFeatureFlags) -> Void = { $0.dateParsingOptions.defaultTimeForSingleDate = .startOfDay }

@Test(arguments: [("Q1", TokenType.dateWord), ("q2 5", .dateWord), ("Q1 2024", .dateWord)])
func keepsAPreservedQuarterWordADateWord(_ expression: String, _ expected: TokenType) {
    let span = result(expression, preserve).parsedExpression?.tokens.first { $0.type == .datespan }
    #expect(span?.children.first?.type == expected)
    #expect(result(expression, none).parsedExpression?.tokens.first { $0.type == .datespan }?.children.first?.type == .wordComment)
}

@Test(arguments: [("2024 Q1 Q2", "January 1, 2026"), ("2030 Q2 Q1", "January 1, 2026"), ("2026 Q1 Q2", "January 1"), ("2024 foo Q1 Q2", "January 1, 2026")])
func showsTheYearOnAQuarterPairAfterALeadingYear(_ expression: String, _ expected: String) {
    #expect(value(expression, leadingYear) == expected)
    #expect(value(expression, seeksAndLeadingYear) == expected)
}

@Test(arguments: [
    ("1999 Jan Q1", "January 1, 2026"), ("5000 March Q1", "March 1, 2026"), ("2024 March foo Q1", "March 1, 2026"),
    ("2024 foo March Q1", "March 1, 2026"), ("2026 March Q1", "March 1"), ("2024 March Q1 Q2", "January 1, 2026"), ("2024 March", "March 2024"),
])
func joinsAMonthToAQuarterWhenSeekingADate(_ expression: String, _ expected: String) {
    #expect(value(expression, seeksAndLeadingYear) == expected)
}

/// Brackets nested beside count words are evaluated once each (depth 12 took 90 s CPU before).
@Test(arguments: [
    ("March 4 Q1", "March 4"), ("4 March Q1", "March 4"), ("March 2024 Q1", "March 2024"), ("2024 March Q1", "March 2024"),
    ("March 4 Q1 2025", "March 4, 2025"), ("March 4, Q1", "March 4"), ("12 March Q1", "March 12"), ("3000 March Q1", "3,000"),
    ("3000 March Q2 + 1 day", "March 2"), ("2024 March 5 Q1", "March 5, 2024"),
])
func joinsAQuarterToTheCalendarDateBeforeIt(_ expression: String, _ expected: String) {
    #expect(value(expression, none) == expected)
    #expect(value(expression, preserve) == expected)
}

@Test(arguments: [("March Q1", "March 1"), ("March foo Q1", "March 1"), ("Jan Q1", "January 1"), ("March Q1 + 1 day", "March 2")])
func joinsABareMonthToItsQuarterWhenSeekingADate(_ expression: String, _ expected: String) {
    #expect(value(expression, seeksDate) == expected)
    #expect(value("March Q1", none) == "Jan 1\u{2009}–\u{2009}Mar 31, 2026")
}

@Test(arguments: [
    ("March 4 3pm Q1", "3:00 PM"), ("Monday 3pm Q1", "3:00 PM"), ("3pm Q1 2025", "March 18, 2025 at 3:00 PM"), ("5pm Q1, 2024", "March 18, 2024 at 5:00 PM"),
    ("5pm EST, Q1 2024", "5:00 PM"), ("March 4 foo Q1", "March 4"), ("today foo Q1", "March 18"), ("today March Q1", "March 18"),
    ("2024 March Q1 Q2", "January 1, 2026"), ("2026 March Q1 Q2", "January 1"), ("March 4. 2024", "March 4, 2024"), ("5 + March Q1", "95 days"),
])
func readsQuartersBesideDatesAndClocks(_ expression: String, _ expected: String) {
    #expect(value(expression, none) == expected)
}

@Test func leavesNoBackgroundAnswerForAPreservedDateBesideASpan() async {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "GMT")!
    calendar.locale = Locale(identifier: "en_US")
    var customization = EngineCustomization.standardWith(locale: Locale(identifier: "en_US"), calendar: calendar)
    customization.clock = { Date(timeIntervalSince1970: 1_773_847_800) }
    customization.machineTimeZoneOverride = TimeZone(identifier: "GMT")!
    customization.featureFlags.preserveAllParsedTokenTypes = true
    let calculator = Calculator(customization: customization)
    #expect(await calculator.calculateInBackground("today March Q1").evaluationResult == .none)
    #expect(await calculator.calculateInBackground("5pm foo bar Q1").evaluationResult == .none)
    #expect(await calculator.calculateInBackground("March Q1").stringValue == "Jan 1\u{2009}–\u{2009}Mar 31, 2026")
}

@Test(arguments: [
    ("13/13/2024 + 1 day", "March 20, 2026"), ("March 2024 foo 3 days", "March 21, 2026"), ("13/13/2026 + 1 day", "March 20"),
    ("Mar '24", "March"), ("foo March bar", "March"), ("Mar foo", ""), ("April Q2 2024", "April 2024"),
])
func seeksADateBesideADatedStampOrAMonth(_ expression: String, _ expected: String) {
    #expect(value(expression, seeksDate) == expected)
}

@Test func keepsPreservedDatePunctuation() {
    let tokens = result("March 4, 2024", preserve).parsedExpression?.tokens.first { $0.type == .datestamp }?.children.map(\.type)
    #expect(tokens?.contains(.comma) == true)
    #expect(result("March 4, 2024", none).parsedExpression?.tokens.first { $0.type == .datestamp }?.children.map(\.type).contains(.comma) == false)
}

@Test(.timeLimit(.minutes(1)), arguments: [80, 100])
func answersNoneForDeepNestedCountWordBrackets(_ depth: Int) {
    let line = String(repeating: "( once + ", count: depth) + "1" + String(repeating: " )", count: depth)
    #expect(result(line, none).evaluationResult == .none)
}

@Test(.timeLimit(.minutes(1))) func evaluatesNestedCountWordBracketsOnce() {
    let line = String(repeating: "( once + ", count: 24) + "1" + String(repeating: " )", count: 24)
    #expect(result(line, none).evaluationResult == .none)
}

@Test(arguments: [("April to Wednesday", "1 week"), ("weeks from April to Wednesday", "-1 week")])
func skipsAMoveThatLandsOnTheMonthItself(_ expression: String, _ expected: String) {
    #expect(value(expression, singleStartOfDay) == expected)
}

private func types(_ expression: String, _ configure: (inout EngineFeatureFlags) -> Void) -> [TokenType] {
    result(expression, configure).parsedExpression?.tokens.map(\.type).filter { $0 != .whitespace } ?? []
}

@Test(arguments: [
    ("3rd friday", [TokenType.ordinalNumber, .dateWord]),
    ("every friday", [.wordComment, .dateWord]),
])
func keepsTheWordsACadenceReads(_ expression: String, _ expected: [TokenType]) {
    #expect(types(expression, cadences) == expected)
}

@Test func showsOrdinalLabelsAsWords() {
    #expect(types("Day 3 + Day 4", ordinalLabels) == [.wordComment, .operator, .wordComment])
    #expect(types("Day 3 in km", ordinalLabels) == [.wordComment, .wordComment, .wordComment])
}

@Test(arguments: [
    ("Day 3 + abc", [TokenType.wordComment, .wordComment, .wordComment], false),
    ("Day 3 + km", [.wordComment, .operator, .wordComment], true),
    ("Mar '24", [.wordComment, .wordComment], false),
])
func demotesBesideALabelAsBesideAWord(_ expression: String, _ expected: [TokenType], _ fails: Bool) {
    #expect(types(expression, ordinalLabels) == expected)
    let answer = result(expression, ordinalLabels).evaluationResult
    if case .error = answer { #expect(fails) } else { #expect(!fails && answer == .none) }
}

@Test func keepsAPreservedRangeAndANamedClock() {
    let span = result("today to 23", preserve).parsedExpression?.tokens.first
    #expect(span?.type == .datespan)
    #expect(span?.children.map(\.type).contains(.converterSymbol) == true)
    #expect(result("March 4 noon", none).parsedExpression?.tokens.first?.children.last?.type == .dateComponents)
}

@Test func keepsARelativeDayBeforeALabel() {
    #expect(value("today Day 3", ordinalLabels) == "March 18")
    #expect(types("today Day 3", ordinalLabels) == [.datestamp, .wordComment])
}

@Test func makesABareMonthAPlainWord() {
    let month = result("Mar foo", none).parsedExpression?.tokens.first
    #expect(month?.type == .wordComment)
    #expect(month?.children.isEmpty == true)
    #expect(result("today foo", none).parsedExpression?.tokens.first?.children.isEmpty == false)
}


/// An amount past Decimal (NaN) is no cadence and no nanoseconds to seek by.
@Test func readsNoCountFromAnAmountPastDecimal() {
    #expect(value("every 1e1631 weeks", cadences) == "")
    #expect(value("1e1631 ns", seeksDate) == "March 18")
}


/// A count past Int is no cadence (a rate for `times per`) and no nanoseconds to seek by.
@Test func readsNoCountPastInt() {
    #expect(value("every 1e19 weeks", cadences) == "")
    #expect(value("1e20 times per week", cadences) == "1e20/week")
    #expect(value("1e19 ns", seeksDate) == "March 18")
}
