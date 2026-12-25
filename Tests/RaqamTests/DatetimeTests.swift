import Foundation
import Testing
@testable import Raqam

/// The setup: en_US, a GMT calendar on a GMT machine and now fixed at 2026-03-18 15:30 UTC (a Wednesday).
private func customization(machine: String = "GMT", zone: String = "GMT", now: TimeInterval = 1_773_847_800) -> EngineCustomization {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    calendar.locale = Locale(identifier: "en_US")
    var customization = EngineCustomization.standardWith(locale: Locale(identifier: "en_US"), calendar: calendar)
    customization.featureFlags.variableDeclarations = true
    customization.clock = { Date(timeIntervalSince1970: now) }
    customization.machineTimeZoneOverride = TimeZone(identifier: machine)!
    return customization
}

private let testNow = Date(timeIntervalSince1970: 1_773_847_800)

private func value(_ expression: String) -> String {
    Calculator(customization: customization()).calculate(expression).stringValue
}

private func amount(_ value: Decimal, _ unit: UnitIdentifier) -> EvaluationResult {
    .unitExpression(UnitExpression.with(unit: unit, and: value))
}

private func timespan(_ components: DateComponents) -> EvaluationResult {
    .timespan(Timespan(dateComponents: components))
}

private func text(_ result: EvaluationResult?) -> String? {
    result.flatMap { DateFormatting(customization: customization()).text($0) }
}

@Test(arguments: [
    ("March 4 to 10", "6 days"), ("4-10 March", "6 days"), ("March 4-10", "6 days"), ("March 4 2024-10", "6 days"),
    ("March 4 2024 + March 5 2024", ""), ("March 30 2026 to Monday", "1 week"), ("Q1", "Jan 1\u{2009}–\u{2009}Mar 31, 2026"),
    ("today", "March 18"), ("foo today", ""), ("now in EST", "11:30 AM"), ("EST to PST", ""),
    ("halfway between March 1 2026 and March 11 2026", "March 6"),
])
func evaluatesDates(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("1709573400 to date", "March 4, 2024 at 5:30:00 PM GMT"), ("1709573400.999996 to date", "March 4, 2024 at 5:30:00 PM GMT"),
])
func truncatesTimestampsToTheSecond(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [("500 2025-06-01", "2,018"), ("2025-06-01 500", "2,018"), ("500 March 2025", "2,025"), ("March 2025 500", "500")])
func dashedDatesAndMonthYearsNextToNumbersFallBack(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("Dec 25 - 10", "2 weeks 2 days"), ("March 4 - 4", "1 year"), ("Jan 31 2024 - 30", "January 1, 2024"), ("tomorrow - 10", "March 9"),
    ("5pm - 10", "5 hours"), ("5pm - 12", "5:00 AM"), ("9am - 8", "1:00 AM"), ("March 4 2024 at 9:30 + 2", "March 6, 2024 at 9:30 AM"),
])
func subtractsNumbersFromDates(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("March 4 2024 at 9:30 in PST", "March 4, 2024 at 9:30 AM"), ("now in GMT", "3:30 PM"), ("now in UTC", "15:30"), ("5pm to UTC", "17:00"),
    ("5pm to PST", "10:00 AM"), ("March 4 2024 at 9:30 to PST", "March 4, 2024 at 1:30 AM"), ("March 4 2024 to UTC", "March 4, 2024 at 12:00 PM"),
    ("tomorrow in UTC", "March 19"), ("5pm to UTC to PST", "10:00"), ("5 to PST", "5"), ("(1709573400 to date) to PST", "March 4, 2024 at 5:30:00 PM GMT"),
])
func convertsTimeZones(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("Monday - Friday", "4 days"), ("Wednesday - Monday", "5 days"), ("5pm - 3pm", "2 hours"), ("5pm - tomorrow", "19 hours"),
    ("5pm - Monday", "4 days 7 hours"), ("now - 3pm", "30 min"), ("Monday - 5pm", "17 hours"), ("yesterday to today", "1 day"),
    ("yesterday to Monday", "6 days"), ("last monday to March 2026", "2 weeks 1 day"),
])
func subtractsDatesLikeIntervals(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [("Wednesday to today", UnitIdentifier.days), ("Wednesday to next week", .weeks), ("now to now", .seconds), ("Dec 25 to Christmas", .years)])
func equalEndsGiveZeroInTheEndsUnit(_ expression: String, _ unit: UnitIdentifier) {
    guard case .unitExpression(let result) = Calculator(customization: customization()).calculate(expression).evaluationResult else {
        Issue.record("not an amount")
        return
    }
    #expect(result.value == 0 && result.unit.identifier == unit)
}

@Test func joinsWeekdayZeroOnlyToMixedSpans() {
    guard case .timespan(let whole) = Calculator(customization: customization()).calculate("5pm to March 20 at 5pm").evaluationResult,
          case .timespan(let mixed) = Calculator(customization: customization()).calculate("5pm - yesterday").evaluationResult else {
        Issue.record("not timespans")
        return
    }
    #expect(whole.dateComponents.weekday == nil && mixed.dateComponents.weekday == 0)
}

@Test(arguments: [
    ("-5pm", ""), ("-today", ""), ("6:00:00 to 5:30:00", "00:00:00"), ("-5:30:00", "00:00:00"), ("Monday - March", "Monday"),
    ("March - Monday", ""), ("March + 1", "1"), ("2 * March", "2"), ("March to Monday", "3 weeks 1 day"),
])
func negatesAndWeakens(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [("day of the year March 4", "63"), ("week of year 5pm", "12"), ("time until 17:30", "2 hours"), ("hours until today", "")])
func readsDatesAroundFunctions(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [("date", ""), ("lunar day on March 18 2026", "30"), ("moon phase on March 18 2026", "New Moon")])
func evaluatesDatetimeFunctions(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    (Decimal(2), UnitIdentifier.seconds, TokenSubType.additionOperator, Decimal(1), UnitIdentifier.hours, "1 hour 2 s"),
    (1, .hours, .subtractionOperator, 2, .seconds, "59 min 58 s"),
    (3, .minutes, .additionOperator, 1, .weeks, "1 week 3 min"),
    (1, .weeks, .subtractionOperator, 3, .minutes, "6 days 23 hours 57 min"),
    (2, .minutes, .subtractionOperator, 1, .hours, "-58 min"),
    (1, .hours, .subtractionOperator, 3600, .seconds, "0 hours"),
    (1, .minutes, .subtractionOperator, 1, .days, "-1,439 min"),
    (120, .minutes, .subtractionOperator, 1, .hours, "1 hour"),
    (1, .minutes, .additionOperator, 1, .milliseconds, "1 min 0.001 s"),
])
func spreadsDurationSums(_ left: Decimal, _ leftUnit: UnitIdentifier, _ operation: TokenSubType, _ right: Decimal, _ rightUnit: UnitIdentifier, _ expected: String) {
    #expect(text(DateArithmetic.durations(amount(left, leftUnit), operation, amount(right, rightUnit), now: testNow)) == expected)
}

@Test func keepsZeroComponentsBetweenTheUnits() {
    guard case .timespan(let result)? = DateArithmetic.durations(amount(3, .minutes), .additionOperator, amount(1, .weeks), now: testNow) else {
        Issue.record("not a timespan")
        return
    }
    #expect(result.dateComponents == DateComponents(day: 0, hour: 0, minute: 3, weekOfYear: 1))
}

@Test func differencesFromSecondsStayAmounts() {
    guard case .unitExpression(let result)? = DateArithmetic.durations(amount(2, .seconds), .subtractionOperator, amount(1, .hours), now: testNow) else {
        Issue.record("not an amount")
        return
    }
    #expect(result.value == -3598 && result.unit.identifier == .seconds)
}

@Test func spreadsTimespanSums() {
    let hourAndHalf = timespan(DateComponents(hour: 1, minute: 30))
    #expect(text(DateArithmetic.timespans(hourAndHalf, .subtractionOperator, amount(2, .days), now: testNow)) == "-1 day 22 hours 30 min")
    #expect(text(DateArithmetic.timespans(hourAndHalf, .additionOperator, amount(45, .minutes), now: testNow)) == "2 hours 15 min")
    #expect(text(DateArithmetic.timespans(timespan(DateComponents(day: 2, hour: 3)), .additionOperator, amount(1, .years), now: testNow)) == "52 weeks 3 days 8 hours 49 min 12 s")
    guard case .unitExpression(let result)? = DateArithmetic.timespans(hourAndHalf, .subtractionOperator, amount(2, .hours), now: testNow) else {
        Issue.record("not an amount")
        return
    }
    #expect(result.value == -0.5 && result.unit.identifier == .hours)
}

@Test func formatsEmptyAndNegativeTimespans() {
    #expect(DateFormatting(customization: customization()).timespanText(Timespan(dateComponents: DateComponents())) == "")
    #expect(DateFormatting(customization: customization()).timespanText(Timespan(dateComponents: DateComponents(day: 0))) == "0 days")
    #expect(DateFormatting(customization: customization()).timespanText(Timespan(dateComponents: DateComponents(day: -1, hour: -22, minute: -30))) == "-1 day 22 hours 30 min")
}

@Test(arguments: [
    ("Q1 2024 to Q3 2024", "6 months"), ("Q1 2024 - Q3 2024", "6 months"), ("Q1 2024 + Q1 2024", "26 weeks"), ("March 4 2024 + Q1 2024", "June 4, 2024"),
    ("today - Q1", "December 18, 2025"), ("Q1 2024 - March 4 2024", ""), ("March 4 2024 to Q3 2024", "March 4, 2024"), ("today to Q1", "Jan 1\u{2009}–\u{2009}Mar 31, 2026"),
])
func combinesDatespans(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("noon - 2", "2 hours"), ("1pm - 1", "12 hours"), ("8pm - 6", "10 hours"), ("11pm - 23", "12:00 AM"), ("11:30am - 12", "30 min"),
    ("time until March 18 2026 at 9am", "11 months 3 weeks 6 days 17 hours 30 min"), ("time until March 4 2024 at 9:30", ""),
    ("time until 2026", "9 months 1 week 6 days 8 hours 30 min"), ("time since March 20 2027 at 9am", "-1 day 17 hours 30 min"),
    ("time until 3:30pm", "1 day"), ("time until now", "1 year"),
])
func readsClockNumbersAndRollsTargets(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("5pm to y", "2026"), ("5pm to Z", "+0000"), ("5pm to a", "5:00 PM"), ("5pm to h a", "5 PM"), ("5pm to a h", "5:00 PM"), ("5pm to kk", "5:00 PM"),
    ("March 4 2024 to Mdyy", "March 4, 2024"), ("March 4 2024 to d.M.yy", "4.3.24"), ("March 4 2024 to dd|MM", "04|03"),
    ("March 4 2024 to dd/MM/", "04/03"), ("March 4 2024 to -dd", "March 4, 2024"), ("March 4 2024 to dd MM QQ", "04 03"),
])
func readsTemplatesOfSingleLetterRuns(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [("5pm Est to UTC", "17:00"), ("5pm est to UTC", "21:00"), ("5pm Cet to UTC", "17:00"), ("5pm cet to UTC", "16:00"), ("time in Est", ""), ("5pm Et to UTC", "21:00")])
func readsZoneCodesInOneCase(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("(5pm) - 3", "2:00 PM"), ("5pm + 3 - 1", "7:00 PM"), ("(March 4 2024) - 3", "March 1, 2024"), ("March 4 2024 - 32", "February 1, 2024"),
    ("5pm - 2.5", "10 hours"), ("5pm - 12.5", "4:30 AM"), ("5pm - 3%", "-0.03"), ("5pm - 3x", "-3x"), ("(5pm - 3) + 0.5", "10 hours 30 min"),
    ("(5pm - 3:30pm) + 1", "2 hours 30 min"), ("Monday to (5pm - 1)", "8 hours"), ("(Monday - Friday)", "4 days"), ("(Friday)", ""),
])
func formsMinusNumberIntervalsWhileParsing(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test func minusNumberIntervalIsADatespanToken() {
    let tokens = Calculator(customization: customization()).calculate("5pm - 3 * 2").parsedExpression?.tokens ?? []
    #expect(tokens.map(\.type).filter { $0 != .whitespace } == [.datespan, .operator, .number])
}

@Test(arguments: [("(5pm - 3) + 2", Decimal(12)), ("(5pm - 3) to 2", -8), ("5 * (5pm - 3)", 50)])
func countsNumbersBesideTimespansInTheirUnit(_ expression: String, _ expected: Decimal) {
    guard case .unitExpression(let result) = Calculator(customization: customization()).calculate(expression).evaluationResult else {
        Issue.record("not an amount")
        return
    }
    #expect(result.value == expected && result.unit.identifier == .hours)
}

@Test(arguments: [
    ("2024-04-11T02:14:00Z", "New Moon"), ("2024-04-15T01:14:00Z", "Waxing Crescent"), ("2024-04-18T17:44:00Z", "First Quarter"),
    ("2024-04-26T03:44:00Z", "Full Moon"), ("2024-05-03T07:14:00Z", "Last Quarter"), ("2024-05-07T05:44:00Z", "Waning Crescent"),
])
func readsMoonPhasesAtTheStandardJulianDay(_ instant: String, _ expected: String) {
    #expect(Lunar.phase(ISO8601DateFormatter().date(from: instant)!) == expected)
}

@Test(arguments: [
    ("from 1990", "1990"), ("foo from 1990", "1990"), ("500 from 1990", "500"), ("from 1990 to 2000", "10"), ("from 1990 to 5", "-1,985"),
    ("from 1990 until 2000", "10 years"), ("from 1990 to March", "36 years 2 months"),
])
func readsAYearAfterFrom(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test func equalStoredInstantsGiveZeroHours() {
    guard case .unitExpression(let result) = Calculator(customization: customization()).calculate("5pm - 5pm").evaluationResult else {
        Issue.record("not an amount")
        return
    }
    #expect(result.value == 0 && result.unit.identifier == .hours)
}

@Test(arguments: [
    ("5 * today", "5"), ("20% * friday", "20%"), ("sat * $1,000", ""), ("0x10 + today", "April 3"), ("true * friday", "true"),
    ("june - 5.5%", "-5.5%"), ("jan jan", ""),
])
func pairsDatesWithOtherKinds(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("1,000 - sat 1,000", "0"), ("5 + may 100", "105"), ("March 12024 - Feb 12023", "1"), ("today 23", "23"), ("today 5 6", "6"),
])
func replacesADateInAnOperationWithTheNumberAfterIt(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test func keepsTodayAndTheNumberAfterItApartInStrictMode() {
    var strict = customization()
    strict.featureFlags.inAmbiguityPreferSomethingToNothing = false
    #expect(Calculator(customization: strict).calculate("today 23").stringValue == "")
    #expect(Calculator(customization: strict).calculate("5 + today 23").stringValue == "28")
}

@Test(arguments: [("today (2)", "2"), ("3 (christmas)", "3"), ("5 in Q1", "5"), ("friday to 10", "10"), ("$5 to monday", "$5.00")])
func keepsADateBesideAnotherValueApart(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test func keepsADateBesideAVariableApart() {
    var variable = Variable(name: "x", value: "", type: .local)
    variable.definition = .decimal(50)
    #expect(Calculator(customization: customization()).calculate("today x", with: VariableList(variables: [variable])).stringValue == "50")
}

@Test(arguments: ["black friday = 3", "boxing day = 3", "next week = 3"])
func namesOfSeveralWordsArePhrases(_ expression: String) {
    guard case .variable(let variable) = Calculator(customization: customization()).calculate(expression).evaluationResult else {
        Issue.record("expected a variable")
        return
    }
    #expect(variable.isPhrase == true)
}

@Test(arguments: [
    ("5pm - 3P", ""), ("March 4 2024 - 10000000000000000000", "March 4, 2024"), ("today - 9223372036854775807", "March 18"),
    ("today + 2147483647", ""), ("5pm - 2147483648", "June 8, 242954 at 9:00 AM"), ("5pm + 9223372036854775808", "5:00 PM"),
])
func movesDatesByHugeCountsWithoutTrapping(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("11a.m.", "11:00 AM"), ("10:00P.M.", "10:00 PM"), ("4A.M.", "4:00 AM"), ("11P.m.", "11:00 PM"), ("5:00abc", "5:00 AM"), ("5:00A.M.", "5:00 AM"),
    ("9.00pm", "12:09 AM"), ("9.5pm", "9:50 PM"), ("9.60pm", "9:00 PM"), ("9.010pm", "9:01 PM"), ("24.30pm", "24.3"), ("9.00p.m.", "12:09 AM"),
])
func readsGluedAndDottedMeridiems(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("March, 2024", "March 2024"), ("March, 24", "March 24"), ("March,2024", ""), ("Q1, 2024", "Jan 1\u{2009}–\u{2009}Mar 31, 2024"),
    ("Q1 5", "Jan 1\u{2009}–\u{2009}Mar 31, 2026"), ("Q1 0999", "999"), ("Q1 + 5%", "13 weeks 3 days 12 hours"), ("Q1 - 5%", "12 weeks 1 day 12 hours"),
])
func readsYearsAfterACommaAndCountsSpanDays(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("03-04-2024", "March 4, 2024"), ("13-04-24", "April 13, 2024"), ("12-02-50", "December 2, 1950"), ("09-10-025", "September 10, 2025"),
    ("09-10-125", "-126"), ("3-4-2024", "-2,025"), ("12/02/70", "December 2, 1970"), ("5 + 03-02-1970", "-1,964"), ("03-02-1970 + 1", "March 3, 1970"),
    ("03/02/1970 + 1.5", "March 4, 1970 at 12:00 AM"), ("today - 2025", "1 year"), ("today - 2026", ""), ("March 4 2024 - 2026", "1 year 9 months 4 weeks"),
    ("today - 1900", "January 3, 2021"),
])
func readsNumericDatesAndYearsBesideDates(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("2 hours / 83", "1 min 26.747 s"), ("13 days + 5 hours", "1 week 6 days 5 hours"), ("1 hour - 3600 seconds", "0 hours"),
    ("5pm - 3 hours", "2:00 PM"), ("5pm - 3 km", "-3 km"), ("March 4 2024 - 10 days", "February 23, 2024"),
    ("2024-03-04T10:00:00Z + 4 days", "2024-03-08T10:00:00Z"), ("2024-03-04T10:00:00Z - today", "2024-03-04T10:00:00Z"),
    ("2024-03-04T10:00:00Z + 1", ""), ("5pm - 2147483647", "244.983k years 9 months 6 days 14 hours"),
])
func computesDurationsAndISODates(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test func spreadsQuotientsFromTheirOwnUnit() {
    guard case .timespan(let span) = Calculator(customization: customization()).calculate("3 days / 7").evaluationResult else {
        Issue.record("expected a timespan")
        return
    }
    #expect(span.dateComponents.day == 0 && span.dateComponents.hour == 10 && span.dateComponents.nanosecond == 571_000_000)
}

@Test(arguments: [("ja_JP", "1 weeks 1 days"), ("ru_RU", "1 week 1 day"), ("de_DE", "1 week 1 day")])
func choosesTimespanPluralsByTheEngineLocale(_ identifier: String, _ expected: String) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "GMT")!
    var custom = EngineCustomization.standardWith(locale: Locale(identifier: identifier), calendar: calendar)
    custom.clock = { Date(timeIntervalSince1970: 1_773_847_800) }
    #expect(Calculator(customization: custom).calculate("1 week + 1 day").stringValue == expected)
}

@Test(arguments: [
    ("1 km in 1 hour", "01:00:00/km"), ("1 km in 59 min", "59:00/km"), ("23:00/km", "23:00/km"), ("Q1 - $5", "Error: incompatible units"),
    ("Q1 * $5", "$38.88M"), ("Q1 - -1 day", ""), ("moon phase for May 6 2024", "May 6, 2024"), ("moon phase May 6 2024", "Waning Crescent"),
    ("2028-03-15 18:14:50", "March 15, 2028 at 6:14:50 PM"), ("18:14:50 today", "March 18, 2026 at 6:14:50 PM"), ("18:15:30 Sunday", "18:15:30"),
    ("2028-03-15 25:14:50", "March 16, 2028 at 1:14:50 AM"), ("2028-03-15 18:14:50.25", "March 15, 2028 at 18:14:50.250"),
    ("2024-04-26abc", "April 26, 2024"), ("foo in 2020", "2020"), ("foo in 5001", "5,001"), ("(foo) in 2020", "2,020"), ("today in 2020", "2020"),
])
func formatsPacesAndReadsSpansAsSeconds(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [("Q1 + 1", Decimal(91)), ("1 - Q1", -89), ("2 * Q1", 180), ("Q1 -5", 85)])
func countsSpanDaysBesideNumbers(_ expression: String, _ expected: Decimal) {
    let days = Calculator(customization: customization()).calculate(expression).evaluationResult.unitExpressionValue
    #expect(days?.value == expected)
    #expect(days?.unit.identifier == .days)
}

@Test(arguments: [
    ("1/2 days", "0.5 days"), ("time in 1/2 days", "0.5 days"), ("12/25 foo + 1 day", "1.48 days"), ("1 day + 12/25", "1.48 days"),
    ("3/4 + 2 hours", "2.75 hours"), ("12/25 3pm + 1 day", "December 26, 2026 at 3:00 PM"), ("3/4 + 1 day", "March 5"),
    ("3 days after 1/2", "January 5"), ("days between 3/4 and 3/10", "6 days"), ("3/10 - 3/4 in days", "6 days"),
    ("days to 2030", "1,385 days"), ("grew to 2030 over 1.5 years", "1.5 years"), ("foo to 2030 in days", "2,030 days"),
    ("foo to 2030 + 2 hours", "January 1, 2030 at 2:00 AM"), ("-90.4 s as timespan", "-1 min 29.6 s"), ("-0.4 seconds in timespan", "--0.4 s"),
])
func keepsYearlessSlashFractionsAndReadsNegativeSeconds(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("5 - 2028-02-10", "5 days"), ("12 - 2028-03-10", "3 weeks 6 days"), ("29 - 2028-03-10", "-2,012"), ("12 - Jan 10", "12"),
    ("31 - 2028-04-10", "1 week 3 days"), ("2028-02-10 - 29", "January 12, 2028"), ("2025-05-28T23:09:38Z - 2028-02-10", "2025-05-28T23:09:38Z"),
    ("today to date", "March 18"), ("Q2 to date", "July 1"), ("3 days to date", "March 21"), ("10 hours to date", "Tomorrow at 1:30 AM"),
    ("2 seconds to date", "March 18, 2026 at 3:30:02 PM"), ("2025-08-20T10:00:00Z to date", "August 20, 2025 at 10:00 AM"),
])
func readsReversedDayRangesAndDatesToDate(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("Feb 10 2024 - 29", "January 12, 2024"), ("Feb 29 2024 - 29", "January 31, 2024"), ("5pm EST - 3", "6 hours"), ("5pm PST - 3", "3 hours"),
    ("5pm IST - 3", "2:00 PM"), ("5pm foo + 3", "3"), ("5pm + foo 3", "3"), ("5pm Utc-3", "-3"), ("5pm foo + 3 hours", "8:00 PM"),
])
func readsClockTargetsInTheCalendarZoneAndNumbersAcrossWords(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("5pm UTC +3", "5:00 PM"), ("5pm UTC + 3", "8:00 PM"), ("5pm (foo) + 3", "3"), ("time in Paris - time in London", "1 hour"),
    ("New York time - London time", "-4 hours"), ("2024 + 1 day", "2024"), ("2024 + 2 hours", "2,026 hours"), ("1900 + 1 day", "1,901 days"),
    ("13/13/2024 + 1 day", "2 days"),
])
func readsSpacedOffsetsZoneDifferencesAndShiftedYears(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test func buildsSecondTimestampsFromTheReferenceDate() {
    guard case .timestamp(let stamp) = Calculator(customization: customization()).calculate("1709573400.123456789 to date to timestamp").evaluationResult else {
        Issue.record("expected a timestamp")
        return
    }
    #expect(stamp.decimalValue == Decimal(string: "1709573400.1234571264"))
}

@Test(arguments: [
    ("sunset in Tokyo", "5:51 PM"), ("Central time", "10:30 AM"), ("Eastern Time", "11:30 AM"), ("5pm May", "May 18, 2026 at 5:00 PM"),
    ("17:00 JAN", "January 18, 2026 at 5:00 PM"), ("20 PST", "8:00 PM"), ("March 20 PST", "March 20"), ("today 20 PST", "20"),
    ("3pm March 4 EST time", "March 4, 2026 at 3:00 PM"), ("2:00 CLT on Sun", "Sunday"), ("5pm PST Friday", "5:00 PM"),
    ("5pm EST tomorrow", "Tomorrow at 5:00 PM"),
])
func readsZonedClocksAndClockMonths(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("en_GB", "28.9.2028", "28 September 2028"), ("en_GB", "1.2.3", "1 February 2003"), ("en_GB", "2028.10.31", "31 October 2028"),
    ("en_GB", "28.13.2028", ""), ("en_US", "28.9.2028", ""), ("de_DE", "15.05.25", "15. Mai 2025"),
])
func readsDottedDatesOutsideMonthFirstLocales(_ identifier: String, _ expression: String, _ expected: String) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "GMT")!
    var custom = EngineCustomization.standardWith(locale: Locale(identifier: identifier), calendar: calendar)
    custom.clock = { Date(timeIntervalSince1970: 1_773_847_800) }
    #expect(Calculator(customization: custom).calculate(expression).stringValue == expected)
}

@Test(arguments: [
    ("last Christmas", "December 25, 2025"), ("last Valentine's Day", "February 14, 2025"), ("next Valentine's Day", "February 14, 2027"),
    ("last Good Friday", "April 18, 2025"), ("2024-08-15 to previous Xmas", "1 year 4 months 1 week 3 days"), ("last Dec", ""), ("next Mar + 1 day", "March"),
])
func qualifiesSpecialDaysAndWeakensQualifiedMonths(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("7:60:59", "08:00:59"), ("9:60:60", "10:01:00"), ("9:60:00 AM", "10:00 AM"), ("11:60:00 pm", "12:00 PM"), ("1:59:75 pm", "2:00 PM"),
    ("1:60:00 yesterday", "March 17, 2026 at 2:00:00 AM"), ("9:60", "60"), ("2:59:15 pm - 3:59:30 pm", "1 hour"), ("2:59:15 pm - 2:59:45 pm", "30 s"),
])
func carriesMinutesAndSecondsPastFiftyNine(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("today to 23", "5 days"), ("noon to 23.5", "6 days"), ("March to 23", "3 weeks 1 day"), ("yesterday to 20", "3 days"), ("today to 13", "13"),
    ("today to 18", "0 months"), ("noon to 18", "1 day"), ("monday to 23", "1 week"), ("April to 1", "1 year"), ("Feb 10 2028 to 29", "29"),
])
func readsDateToLaterDayOfMonth(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("60 to timestamp", "60"), ("1 hour to timestamp", "3600"), ("5 km to timestamp", "0"), ("3/4 to timestamp", "0.75"), ("22:00:15 to timestamp", "22:00:15"),
    ("9 / 31 / 2026 to timestamp", "0.000143298410979843"), ("2027-11-13T10:55:07.123456Z to timestamp", "1826103307.123"), ("5 days to iso", "5 days"),
    ("22:00:15 to iso", "22:00:15"), ("5% to date", "5%"), ("true to iso", "true"),
])
func convertsOtherValuesToTimestampsAndISO(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("5pm + 1:30:00", "6:30 PM"), ("1:30:00 + 5pm", "18:30:00"), ("1:30:00 - 5pm", "3:30 PM"), ("23:59:00 - 7:30", "16:29:00"),
    ("5pm to 1:30:00", "01:30:00"), ("1:30:00 to 5pm", "5:00 PM"), ("17:45 to 19:59:59", "19:59:59"), ("5 to 2:05:30", "02:05:30"),
    ("1:30:00 + today", ""), ("Wednesday at 8:59:30", "March 25, 2026 at 8:59 AM"), ("8:59:30 on thurs", "Thursday 8:59 AM"), ("Wednesday 8:59:30", "08:59:30"),
])
func movesDatesByLaptimes(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("1:30:0", "01:30:00"), ("1:3:05", "01:03:05"), ("1:300:00", "06:00:00"), ("1:30:0 pm", "1:30 PM"), ("1:30:5 yesterday", "March 17, 2026 at 1:30:05 AM"),
    ("1:3 pm", "3"), ("9 business days ago", "March 5"), ("51 days + 23 ns", "7 weeks 2 days"), ("1 day + 0.5 ms", "1 day"),
    ("today to christmas in months and days", "9 months 7 days"),
])
func readsShortLaptimesWorkdaysAgoAndSplitIntervals(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("90% off -3 s", ""), ("100% off 1 min 1.5 s", "0 min"), ("1 hour 1.5 min", "1 hour 1 min 30 s"), ("1 year 1.5 months", "1 year 6 weeks 3 days 15 hours 43 min 39 s"),
    ("1 min 1.5 s * 2", "2 min 3 s"), ("growth from 1000 to 2000 over 5 years", "1,000"), ("from 2000 to 2010 over 5 years", "10"),
    ("5 days from 2000 to 2010", "10 years"), ("from 1990 until 2000", "10 years"),
])
func readsFractionalCompoundsAndYearsWithoutContext(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("100% off 3 ms", "0 s"), ("150% off 1 ms", ""), ("-1 day -2 hours ago", ""), ("today - -1 day", ""), ("today + -1 workday", "March 18"),
    ("5pm foo tomorrow", "Tomorrow at 5:00 PM"), ("March 5 foo 5pm", "March 5, 2026 at 5:00 PM"), ("5pm foo monday", "5:00 PM"),
    ("time tomorrow", ""), ("tomorrow time", "March 19"), ("€20 CLT", "8:00 PM"), ("€5 CLT", "€5.00"), ("noon June", "12:00 PM"),
    ("5pm JAN", "January 18, 2026 at 5:00 PM"), ("5pm EST to local", "5:00 PM"), ("in local time", ""),
])
func joinsWordsBetweenClocksAndDaysAndReadsLocalAsAWord(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("5pm EST in minutes", "1,020 min"), ("2024-03-04T17:30:00Z - 38 min in days", "2024-03-04T16:52:00Z"), ("Q4 2026 in days", "92 days"),
    ("0.5 days - 4 weeks", "-3 weeks 6 days 12 hours"), ("1 day - 1 week", "-6 days"), ("11 fortnights before 2024-03-04T17:30:00Z", "22 weeks"),
    ("2024-03-04T17:30:00Z 11", "11"), ("March 2024 3 years", "March 3, 2024"), ("March 2024 33 years", "33 years"),
])
func convertsClocksToUnitsAndReadsMonthYearDay(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("15 months 9 workdays", "15 months 9 workdays"), ("9 workdays 3 days", "3 days 9 workdays"), ("tomorrow - 15 months 9 workdays", "March 6"),
    ("today + 9 workdays 3 days", "March 31"), ("9 workdays 3 days in days", "15.6 days"), ("1.5 workdays 2 hours", "2 days 4 hours 24 min"),
    ("2024-03-04 - 22 hours 1 hr", "March 3, 2024 at 3:00 PM"), ("5pm + 1 hour", "6:00 PM"),
])
func readsWorkdaysInCompoundSpans(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("now in UTC time", "now", "GMT"), ("now in EST time zone", "now", "America/New_York"), ("today in EST time", "nowInTimezone", "America/New_York"),
    ("tomorrow 3pm in EST time", "dayMonthYearWithClockTimeDownToMinutes", "America/New_York"),
    ("March 5 3pm in EST time", "nowInTimezone", "America/New_York"),
])
func readsZoneTimeAfterNowAndRelativeDays(_ expression: String, _ type: String, _ zone: String) {
    guard case .date(let stamp) = Calculator(customization: customization()).calculate(expression).evaluationResult else {
        Issue.record("not a date")
        return
    }
    #expect("\(stamp.type)" == type)
    #expect(stamp.timezone?.identifier == zone)
}

@Test(arguments: [
    ("2000 to March 3", "26 years 2 months 2 days"), ("2000 to March 3 2010", "10 years 2 months 2 days"),
    ("1850 to tomorrow 5pm", "176 years 2 months 2 weeks 4 days 17 hours"), ("5001 to March 3", "5,001"), ("2000 to next Monday", "2,000"),
    ("2000 to now", "26 years"), ("today to christmas in days", "282 days"), ("today to christmas - 1 week", "23.76M s"),
    ("today to christmas / 7", "5 weeks 5 days 6 hours 51 min 25.714 s"), ("today to christmas + 33.3%", "53 weeks 4 days 21 hours 44 min 38.4 s"),
])
func readsYearsToDatesAndIntervalsAsSeconds(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("1:59:59 Tuesday 20 March", "March 20, 2026 at 1:59:59 AM"), ("5pm Tuesday 20 March", "March 20"), ("5pm Friday 20 March", "March 20"),
    ("1:59:59 Tuesday March 20", "March 20, 2026 at 1:59:59 AM"),
])
func readsWeekdaysBetweenClocksAndDates(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("now St Punta Cana", "3:30 PM"), ("now kg foo", "3:30 PM"), ("today St Punta Cana", "March 18"), ("foo kg now", ""), ("March kg foo", ""),
])
func keepsRelativeDatesBeforeUnitWords(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("Q1 in days", "90 days"), ("Q1 in days 5", "90 days"), ("next quarter in days 5", "91 days"), ("Q1 in kg", ""), ("Q1 in days and hours", "90 days"),
    ("Q1 in months and days", "Jan 1\u{2009}–\u{2009}Mar 31, 2026"), ("Q1 in PST 5", "5"), ("now UTC time", ""), ("March 5 UTC time", "March 5"),
    ("now Tokyo time", ""), ("9am EST UTC time", "3:30 PM"), ("5pm * 3pm", ""), ("noon per time in Tokyo", ""),
])
func convertsDatespansAndReadsZoneTimeAfterDates(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("today - EST time", "3 hours 30 min"), ("3 days ago - 3pm", "2 days 23 hours 30 min"), ("3 days ago - March 18", "2 days 20 hours 30 min"),
    ("now - EST time", "0 hours"), ("Monday - EST time", "4 days 20 hours 30 min"), ("yesterday - EST time", "1 day 3 hours 30 min"),
    ("Q1 - EST time", "12 weeks 5 days 12 hours 30 min"), ("Q1 - 5pm EST", "12 weeks 5 days 7 hours"), ("months in Q1", "3 months"),
    ("months left in Q1", "0.4387495979 months"),
])
func countsTimedDatesAsStoredAndMonthsInQuarters(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("tomorrow - 3 days after March 3", "1 week 6 days"), ("March 20 - 3 days after March 3", "2 weeks"), ("3 days ago - now", "3 days"),
    ("0 days in weeks and days", ""), ("0 s in minutes and seconds", ""), ("time until time in Paris", ""), ("days until time in Paris", "0 days"),
    ("5pm to EST time", "1 hour 30 min"), ("now to JFK time", "0 hours"), ("today to JFK time", "3 hours 30 min"),
])
func countsComputedDatesAsStoredAndZeroSpansWithoutText(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("time in Paris to JFK time", "-5 hours"), ("time in Paris to time in Paris", "0 hours"), ("3pm in hms", "3:00 PM"),
    ("3pm in hours and minutes", "15 hours"), ("3pm in weeks and days", "15 hours"), ("today in hours and minutes", ""),
    ("3:15:20 pm in minutes and seconds", "915 min 20 s"),
])
func convertsTimesIntoCompoundsAndComparesZoneTimes(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// An ISO date shows in the calendar's zone.
@Test(arguments: [
    ("2026-03-18T15:30:00Z", "2026-03-18T18:30:00+03:00"), ("2026-03-18T15:30:00+05:00", "2026-03-18T13:30:00+03:00"),
    ("2026-03-18T15:30:00Z + 1 hour", "2026-03-18T19:30:00+03:00"), ("5pm to iso", "2026-03-18T17:00:00+03:00"),
    ("5pm EST to iso", "2026-03-18T17:00:00-04:00"), ("2026-03-18T15:30:00Z to date", "6:30 PM"),
])
func writesISODatesInTheCalendarZone(_ expression: String, _ expected: String) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Kuwait")!
    calendar.locale = Locale(identifier: "en_US")
    var customization = EngineCustomization.standardWith(locale: Locale(identifier: "en_US"), calendar: calendar)
    customization.clock = { Date(timeIntervalSince1970: 1_773_847_800) }
    #expect(Calculator(customization: customization).calculate(expression).stringValue == expected)
}

@Test(arguments: [
    ("today to christmas + 1 day", DateComponents(day: 283)), ("today to christmas + 1 day 2 hours", DateComponents(day: 3, hour: 2, weekOfYear: 40)),
    ("today to christmas + 5pm to 7pm", DateComponents(hour: 6770)), ("1 day + 168 hours", DateComponents(day: 8)), ("86400 s + 1 hour", DateComponents(hour: 25)),
    ("1 week 2 days * 2", DateComponents(day: 4, weekOfYear: 2)), ("1 day 2 hours / 2", DateComponents(day: 0, hour: 13)),
    ("1 week 1 day / 2", DateComponents(day: 4)), ("3 weeks 1 day / 3", DateComponents(day: 0, hour: 8, weekOfYear: 1)), ("(5pm - 3) / 2", DateComponents(hour: 5)),
])
func scalesAndSumsTimespansInTheirUnits(_ expression: String, _ expected: DateComponents) {
    guard case .timespan(let span) = Calculator(customization: customization()).calculate(expression).evaluationResult else {
        Issue.record("not a timespan")
        return
    }
    #expect(span.dateComponents == expected)
}

/// Day starts, weekday and seconds clocks, and a converted time's today are the machine zone's.
@Test(arguments: [
    ("now to tomorrow", "5 hours 30 min"), ("today to 11am", "1 day 14 hours"), ("5pm to March 4 2024", "2 years 2 weeks 20 hours"),
    ("March to May", "2 months"), ("March 4 2024 - 1", "March 3, 2024"), ("hours until tomorrow", "5.5 hours"), ("days since Q1 2024", "807 days"),
    ("workdays between March 1 2024 and March 31 2024", "22 workdays"), ("work hours between March 4 2024 and March 8 2024", "24 hours"),
    ("months between Jan 31 2024 and Feb 29 2024", "0.9527916384 months"), ("Saturday 5pm", "Saturday 8:00 PM"), ("Saturday 11pm", "March 21, 2026 at 11:00 PM"),
    ("March 4 2024 + 100 seconds", "March 4, 2024 at 3:01:40 PM"), ("3pm LAX to SYD", "Today at 9:00 AM"), ("7pm to Tokyo", "4:00 AM"),
    ("sunset in Tokyo", "5:51 PM"), ("5pm PST - 3 hours", "2:00 PM"),
])
func readsTheMachineZone(_ expression: String, _ expected: String) {
    #expect(Calculator(customization: customization(machine: "Asia/Kuwait")).calculate(expression).stringValue == expected)
}

/// An hour before a zoned clock starts on the end's day by the machine's clock, also when the end falls before the start (`2 - 5pm Tokyo`).
@Test(arguments: [
    ("GMT", "2 - 5pm Tokyo", "6 hours"), ("GMT", "2 - 5am Tokyo", "18 hours"), ("GMT", "12 - 5pm Tokyo", "12"), ("GMT", "2 to 5pm Tokyo", "2"),
    ("GMT", "9am - 5pm Tokyo", "1 hour"), ("GMT", "2:30 - 5:30pm PST", "10 hours"), ("GMT", "2 - 5pm PST", "2"),
    ("Asia/Kuwait", "2 - 5pm Tokyo", "9 hours"), ("Asia/Kuwait", "2 - 5pm PST", "1 hour"), ("Asia/Kuwait", "2 - 5pm Kolkata", "30 min"),
])
func rangesAnHourToAZonedClock(_ machine: String, _ expression: String, _ expected: String) {
    #expect(Calculator(customization: customization(machine: machine, zone: machine)).calculate(expression).stringValue == expected)
}

/// On a 25-hour day an unzoned range still compares written clocks (2026-11-01, New York falls back).
@Test(arguments: ["5:30pm - 5pm", "18 - 5:30pm", "1:30am - 1am", "2 - 5pm Tokyo", "1am - 5pm PST"])
func rangesOnAFallBackDayWithoutTrapping(_ expression: String) {
    _ = Calculator(customization: customization(machine: "America/New_York", zone: "America/New_York", now: 1_793_547_000)).calculate(expression).stringValue
}

/// A long colon run reads each start's run up to five parts: `30:5:` x4000 took 14.7 s user in release before, 0.19 s after.
@Test func readsALongColonRunInLinearTime() {
    let line = String(repeating: "30:5:", count: 4000)
    #expect(value(line) == "30:05:30:05")
    #expect(calculationCPUTime(line) < .seconds(5))
}

/// A label before a bare weekday is a word, `x:` too, whose `x` reads as times.
@Test(arguments: [("x: Monday", ""), ("x:Monday", ""), ("x: Monday + 1", "Tuesday, March 24"), ("Rent: Monday 5pm", "March 23, 2026 at 5:00 PM")])
func readsALabelBeforeAWeekdayAsAWord(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A converted time shows its day unless it is today in the machine zone too; a clock made in its zone counts its own day.
@Test(arguments: [("6pm LAX to Tokyo", "Today at 10:00 AM"), ("11pm PST in Tokyo", "Today at 3:00 PM"), ("time in 12 hours in Tokyo", "12:30 PM")])
func showsTheDayOfConvertedTimes(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// Laptimes stop at 4423994432:30:00 and keep three places of seconds; a timespan over a divisor past Decimal's range is zero.
@Test(arguments: [
    ("1:30:00 * 10^30 * 10^30", "4423994432:30:00"), ("1:00:00 * 4 * 10^9", "4000000000:00:00"), ("1:00:00 * 4423994433", "4423994432:30:00"),
    ("1:00:00 / 7", "00:08:34.286"), ("0:00:01 / 10^20", "00:00:00"), ("1:30:00 * 10^30 * 10^30 / 10^60", "00:00:00"),
    ("1 day 2 hours / 1e400", "0 days"), ("3 days 4 hours / 1e400", "0 days"), ("1 week 2 days / 1e400", ""), ("2 hours 30 min / 1e400", "0 hours"),
])
func capsLaptimesAndScalesByHugeDivisors(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A clock moved by hours keeps its clock type only while it is today in the machine zone.
@Test(arguments: [("5pm PST + 1 hour", "dayMonthYearWithClockTimeDownToMinutes"), ("5pm Tokyo - 1 hour", "clockTime"), ("5pm PST - 3 hours", "clockTime")])
func retypesClocksMovedOffTodayInTheCalendarZone(_ expression: String, _ type: String) {
    guard case .date(let stamp) = Calculator(customization: customization()).calculate(expression).evaluationResult else { Issue.record("no date"); return }
    #expect("\(stamp.type)" == type)
}

/// A month between a converter word and `time` is the month; a month only beside `time` is a word.
@Test(arguments: [("3pm in Jan time", "January"), ("kg as Jan time", "January"), ("kg in March time", "March"), ("Jan time", ""), ("time Jan", ""), ("5 as Jan time", "5")])
func readsAMonthBeforeTime(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// `to laptime` keeps a number, percentage or date; a date without a year to its own day is a year away unless it is today.
@Test(arguments: [("5 to laptime", "5"), ("now to laptime", "3:30 PM"), ("5% to laptime", "5%"), ("1709573400 to timespan", "1.7095734G"),
                  ("March 3 to 3", "1 year"), ("March 18 to 18", "0 months"), ("March 3 2026 to 3", "0 months")])
func keepsValuesThroughLaptimeAndCountsAYearToTheSameDay(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// `oct` is October unless a bracket follows; a timespan total stops at the laptime bound.
@Test(arguments: [("oct 8", "October 8"), ("5 oct", "October 5"), ("oct(8)", "0o10"), ("255 to oct", "0o377"),
                  ("1 day 2 hours * 10^16", "26.3333M weeks 1 day 8 hours 30 min"), ("now + (1 day 2 hours * 10^12)", "February 7, 506713 at 12:00 AM")])
func readsOctAsOctoberAndCapsHugeTimespans(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

private func value(_ expression: String, machine: String, calendar zone: String, locale: String? = nil) -> String {
    var customization = customization(machine: machine, zone: zone)
    customization.machineLocaleOverride = locale.map(Locale.init(identifier:))
    return Calculator(customization: customization).calculate(expression).stringValue
}

/// A day of the month counts its days in the calendar and adds them to the machine's day start; a day range starts on the machine day
/// holding the calendar day's noon.
@Test(arguments: [
    ("March 4 2024 -4", "America/Los_Angeles", "Asia/Tokyo", "0 months"), ("Jan 31 2024 - 30", "America/Los_Angeles", "Asia/Tokyo", "January 1, 2024"),
    ("March 4 2024 -31", "America/Los_Angeles", "Asia/Tokyo", "3 weeks 6 days"), ("today to 20", "America/Los_Angeles", "Asia/Tokyo", "1 day"),
    ("March to 18", "America/Los_Angeles", "Asia/Tokyo", "2 weeks 3 days"), ("Feb 29 2024 - 29", "Pacific/Kiritimati", "Pacific/Pago_Pago", "January 31, 2024"),
    ("March 31 2024 -30", "Pacific/Kiritimati", "Pacific/Pago_Pago", "1 month"), ("tomorrow to 25", "Pacific/Kiritimati", "Pacific/Pago_Pago", "6 days"),
])
func countsDaysOfTheMonthInTheCalendarFromTheMachineDay(_ expression: String, _ machine: String, _ zone: String, _ expected: String) {
    #expect(value(expression, machine: machine, calendar: zone) == expected)
}

/// A duration converts to a laptime through a timespan: weeks drop out, a whole amount is uncapped, and the seconds split on the
/// binary value; laptime arithmetic keeps the weeks and stops at the bound.
@Test(arguments: [
    ("2^64 hours to laptime", "00:00:00"), ("4423994433 hours to laptime", "4423994433:00:00"), ("1/3 hours to laptime", "00:20:00"),
    ("200.5 hours to laptime", "32:30:00"), ("2 weeks to laptime", "00:00:00"), ("1000000 seconds to laptime", "277:46:40"),
    ("59.9996 seconds to laptime", "00:00:60"), ("0:00:00 + 1 week 2 hours", "170:00:00"), ("1/3 hours + 0:00:00", "00:20:00"),
    ("2^64 hours + 1:00:00", "4423994432:30:00"), ("2^62 seconds to laptime", "4423994432:30:00"),
])
func convertsDurationsToLaptimesThroughATimespan(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// The machine locale sets the weekday window's first day and the calendar that days of the month step in.
@Test(arguments: [
    ("Sunday 5pm", "UTC", "en_GB", "Sunday 5:00 PM"), ("Sunday 5pm", "UTC", "en_US", "March 22, 2026 at 5:00 PM"),
    ("March 3 to 3", "Asia/Kuwait", "en_US@calendar=islamic", "1 year"), ("today to 20", "Asia/Kuwait", "en_US@calendar=islamic", "2 days"),
    ("March to 1", "Asia/Kuwait", "en_US@calendar=islamic", "1 year"),
])
func followsTheMachineLocale(_ expression: String, _ machine: String, _ locale: String, _ expected: String) {
    #expect(value(expression, machine: machine, calendar: "UTC", locale: locale) == expected)
}

/// A month with a year, a relative month or year, and a weekday without its own zone show in the machine zone.
@Test(arguments: [
    ("March 2024", "America/Los_Angeles", "Asia/Tokyo", "February 2024"), ("this year", "America/Los_Angeles", "Asia/Tokyo", "2025"),
    ("next month", "UTC", "Asia/Kuwait", "March"), ("Monday", "America/Los_Angeles", "Asia/Tokyo", "Sunday"),
    ("Monday March 4 2024", "Pacific/Kiritimati", "Pacific/Pago_Pago", "Tuesday, March 5, 2024"), ("March 4 2024", "America/Los_Angeles", "Asia/Tokyo", "March 4, 2024"),
])
func showsMonthsYearsAndWeekdaysInTheMachineZone(_ expression: String, _ machine: String, _ zone: String, _ expected: String) {
    #expect(value(expression, machine: machine, calendar: zone) == expected)
}

/// Period functions take the year or month number on the machine and count whole days between machine day starts; an
/// inflation prediction reads its year on the machine.
@Test(arguments: [
    ("days left in 2026", "UTC", "Asia/Kuwait", "0 days"), ("days left in 2027", "UTC", "Asia/Kuwait", "288 days"),
    ("days left in 2026", "Pacific/Kiritimati", "Pacific/Pago_Pago", "288 days"), ("hours left in March", "America/Los_Angeles", "Asia/Tokyo", ""),
    ("days until Q1 2027", "UTC", "Asia/Kuwait", "288 days"), ("days since Q1 2024", "Asia/Kuwait", "UTC", "807 days"),
    ("2024 foo", "UTC", "Asia/Kuwait", "2,024"), ("what will $100 be worth in 2030 with 3% inflation", "UTC", "Asia/Kuwait", "$91.51"),
])
func readsPeriodNumbersOnTheMachine(_ expression: String, _ machine: String, _ zone: String, _ expected: String) {
    #expect(value(expression, machine: machine, calendar: zone) == expected)
}

/// Quarters side by side are the year's first day; a quarter after a relative day, weekday or week away is a word in it.
@Test(arguments: [
    ("Q1 Q2", "January 1"), ("Q2 Q1", "January 1"), ("Q1 2024 Q2", "January 1, 2024"), ("Q1 Q2 2024", "January 1, 2024"),
    ("Q1 2024 Q2 2025", "Apr 1\u{2009}–\u{2009}Jun 30, 2025"), ("Q1 Q2 + 1 day", "January 2"), ("Q1 Q2 today", "March 18"),
    ("today Q1", "March 18"), ("Monday Q1", "Monday"), ("now Q1", "March 18, 2026 at 3:30:00 PM"), ("next week Q1", "March 25"),
    ("today Q1 Q2", "January 1"), ("March Q1", "Jan 1\u{2009}–\u{2009}Mar 31, 2026"),
])
func mergesQuartersWithTheDateBesideThem(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// Seconds split through dates from now: milliseconds round on the clock, and a long total stops at the last or first date.
@Test(arguments: [
    ("0.0005 seconds to laptime", 1_773_847_800.0, "00:00:00"), ("0.0005 seconds to laptime", 978_307_200, "00:00:00.001"),
    ("1:30:00 * 10^60", 1_773_847_800, "4423994432:30:00"), ("1:30:00 * 10^60", 978_307_200, "4424215416:00:00"),
    ("1 day + 0.0035 seconds", 1_773_847_800, "1 day 0.003 s"), ("1 day + 0.0035 seconds", 978_307_200, "1 day 0.004 s"),
    ("1e20 seconds to timespan", 1_773_847_800, "26.3333M weeks 1 day 8 hours 30 min"),
    ("-(1 day 2 hours * 10^16)", 1_773_847_800, "-351.588k weeks 2 days 3 hours 30 min"),
])
func splitsSecondsThroughDatesFromNow(_ expression: String, _ now: Double, _ expected: String) {
    var customization = customization()
    customization.clock = { Date(timeIntervalSince1970: now) }
    #expect(Calculator(customization: customization).calculate(expression).stringValue == expected)
}

/// A weekday right after a date with a month word is the date; after a numeric or zoned date it stays a word.
@Test(arguments: [
    ("March 4 Monday", "Monday"), ("4 March Monday", "Monday"), ("March 2024 Monday", "Monday"),
    ("2024-03-04 Monday", "March 4, 2024"), ("March 4, Monday", "March 4"), ("2024 Monday", "2,024"),
])
func takesAWeekdayAfterADate(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A negative laptime keeps its seconds down to the first date, and an overflow is that floor.
@Test(arguments: [
    ("(-1:00:00 * 10^10) * -1", "59066835:30:00"), ("-1:00:00 * 1e400", "59066835:30:00"),
    ("(-1:00:00 * 10^10) to seconds", "-212.6406078G s"), ("-1:00:00 * -2", "02:00:00"),
])
func floorsNegativeLaptimesAtTheFirstDate(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A date with a clock time as a timespan is its time of day in whole seconds; a date without one has none.
@Test(arguments: [
    ("today + 1.0004 seconds to timespan", "12 hours 1 s"), ("5pm EST to timespan", "17 hours"),
    ("now to timespan", "15 hours 30 min"), ("today to timespan", ""),
])
func readsAClockDateAsItsTimeOfDay(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A date written as ISO without seconds is the date, `T` a word and the time a timespan of hours and minutes.
@Test(arguments: [
    ("2025-03-03T10:00", "10 hours"), ("2025-03-03T09:30+02:00", "11 hours 30 min"), ("2025-03-03T10", "March 3, 2025"),
    ("2025-03-03T10:00 USD", "2,019"), ("2025-03-03T10:00:00", "2025-03-03T10:00:00Z"),
])
func splitsAnISODateBeforeAMinuteTime(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// After a `T` word an hours-and-minutes time is a timespan and the date before it stays apart.
@Test(arguments: [
    ("2025-03-03T10:00 + 1", "11 hours"), ("2025-03-03 T 10:00", "10 hours"), ("T 10:00", "10 hours"),
    ("2025-03-03 T 5pm", "5:00 PM"), ("2025-03-03 T 10:00:00", "10:00:00"), ("2025-03-03 10:00", "March 3, 2025 at 10:00 AM"),
])
func readsATimeAfterTAsATimespan(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A conversion keeps a millisecond rounded up to a second, a sum carries it, and a total too small for a millisecond is empty.
@Test(arguments: [
    ("59.9995 s to timespan", "60 s"), ("3599.9996 s to timespan", "59 min 60 s"), ("1 day 2 hours + -0.5 ms", "1 day 2 hours"),
    ("1 day / 1e10", ""), ("3 days / 1e16", ""), ("1 hour / 86400000", ""),
    ("1 day 2 hours - 1 day 2 hours", "0 days"), ("1 day 2 hours / 1e400", "0 days"), ("2 hours 30 min / 1e400", "0 hours"),
])
func roundsMilliseconds(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// An ISO minute time needs minutes under 60 and a year from 1900 to 3000, as a slash date does; other years are arithmetic.
@Test(arguments: [
    ("2025-03-03T10:60", "2,019"), ("2025-03-03T99:99 * 2", "198"), ("2025-03-03T10:00+02:60", "12 hours"),
    ("0001-01-01T10", "-1 t"), ("0001-01-01T10:00 + 1 hour", "11 hours"), ("1500/01/01", "1,500"), ("01/01/3001", "0.0003332223"),
    ("1500-01-01 + 1 day", "January 2, 1500"), ("1900-01-01", "January 1, 1900"),
])
func boundsISOMinutesAndYears(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A date plus an amount the calendar cannot take stays where it is; seconds added to a date show them.
@Test(arguments: [
    ("today + 9223372036854775807 seconds", "March 18"), ("today + 9223372036854775807 hours", "March 18"), ("now + 1e400 days", "3:30 PM"),
    ("today + 1e400 hours", "12:00 PM"), ("today + 1e400 seconds", "March 18, 2026 at 12:00:00 PM"), ("1e20 hours 1 minute", "1 min"),
    ("today + 1e20 hours 1 minute", "12:01 PM"), ("today + 60 seconds", "March 18, 2026 at 12:01:00 PM"), ("0001-01-01T10 + 1", "11"),
    ("today - 9223372036854775807 hours", "March 18"), ("today + -9223372036854775807 seconds", ""), ("0001-01-01T10 USD", "-1 t"),
])
func keepsADatePastTheCalendar(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A compound part past Decimal (a NaN amount) counts 0 and spreads nothing; a compound keeps no zero weeks.
@Test(arguments: [
    ("1e1631 hour 30 minutes", DateComponents(hour: 0, minute: 30)), ("123456789.123456789e1631 hour 30 minutes", DateComponents(hour: 0, minute: 30)),
    ("1e128 hours 30 minutes", DateComponents(hour: 0, minute: 30)), ("1 hour 1e1631 minutes 30 seconds", DateComponents(hour: 1, minute: 0, second: 30)),
    ("1.5 hours 1e1631 minutes 2 seconds", DateComponents(hour: 1, minute: 30, second: 2)), ("1e1631 years 1e1631 months 2 days", DateComponents(year: 0, month: 0, day: 2)),
    ("1e1631 weeks 2 days", DateComponents(day: 2)), ("0 weeks 2 days", DateComponents(day: 2)), ("1 year 0 weeks 2 days", DateComponents(year: 1, day: 2)),
])
func zeroesCompoundPartsPastDecimal(_ expression: String, _ expected: DateComponents) {
    guard case .timespan(let span) = Calculator(customization: customization()).calculate(expression).evaluationResult else {
        Issue.record("not a timespan")
        return
    }
    #expect(span.dateComponents == expected)
}

/// A last part past Decimal leaves the amounts apart: `1 hour 1e1631 minutes` adds them, a NaN sum being 0.
@Test(arguments: [("1 hour 1e1631 minutes", "0 hours"), ("1 hour 30 minutes 1e1631 seconds", "0 hours"), ("0 weeks 0 days", "0 days")])
func endsNoCompoundOnAPartPastDecimal(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A currency before `YYYY-MM-DDThh:mm` gives way to the date; a day the calendar lacks or a far year reads `DDT` as tonnes.
@Test(arguments: [
    ("EUR 2025-03-03T10:00 + 1", "11 hours"), ("2025-02-30T10:00 + 1", "11 hours"), ("2025-02-30T10:00", "1,993 t"),
    ("EUR 1500-03-03T10:00", "Error: incompatible units"), ("EUR 2025-02-30T10:00 + 1", "11 hours"),
])
func readsAnISODateBeforeATime(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A numeric date beside a plain number keeps its token but answers its arithmetic, across words before a signed number too;
/// a laptime, frame time or boolean is no such partner.
@Test(arguments: [
    ("2025-03-03T10:00 USD", "2,019"), ("2025-03-03 T 10:60", "2,019"), ("2025-03-03 foo + 1", "2,020"), ("2025-03-03 foo -1", "2,018"),
    ("2025-03-03 true", "true"), ("2025-03-03 T 1:30:00:12", "01:30:00:12"), ("2027 abc - 5", "2,022"),
])
func answersANumericDateAsItsArithmetic(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// Today or now until a bare year counts whole years, as minus does; a later year or another start counts every component.
@Test(arguments: [
    ("today until 2025", "1 year"), ("now till 1999", "27 years"), ("today to 2026", ""), ("today until 2027", "9 months 2 weeks"),
    ("tomorrow until 2025", "1 year 2 months 2 weeks 4 days"), ("today until 2025 in days", "441 days"),
])
func countsWholeYearsFromTodayUntilABareYear(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A clock on a bare month takes the quarter after it, a quarter's year after a comma dates the day, and a bare month before
/// another month word is a word.
@Test(arguments: [
    ("3pm April Q1", "April 18, 2026 at 3:00 PM"), ("3pm March Q2 2024", "March 18, 2024 at 3:00 PM"), ("Monday 3pm March Q1", "3:00 PM"),
    ("March 4 3pm March Q1", "3:00 PM"), ("March 4 Q1, 2025", "March 4, 2025"), ("March March Q1", "Jan 1\u{2009}–\u{2009}Mar 31, 2026"),
    ("3000 March Q2 2024", "3,000"),
])
func joinsQuartersToClocksOnMonths(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// `A through B` counts from a start that `A to B` moves back as well as to an end it moves forward.
@Test(arguments: [
    ("3pm through March 3 3pm", "50 weeks 1 day"), ("March 18 through March 3 3pm", "50 weeks 1 day"),
    ("today through March 3 3pm", "-14 days"), ("today through March 3", "50 weeks 1 day"), ("March 3 through March 2", "0 days"),
])
func countsThroughFromAMovedStart(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A bare month after a zoned clock is a word; a day or year after the month still joins.
@Test(arguments: [
    ("5pm PST April", "5:00 PM"), ("3pm EST March", "3:00 PM"), ("3pm EST April + 1 day", "Tomorrow at 3:00 PM"), ("3pm EST April - 1", "-1"),
    ("5pm PST April 5", "April 5, 2026 at 5:00 PM"), ("3pm PST April 2027", "April 18, 2027 at 3:00 PM"), ("April 5pm PST", "April 18, 2026 at 5:00 PM"),
])
func readsAMonthAfterAZonedClockAsAWord(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A clock between two dates joined by `on` goes with the date after `on`, unless that date is `now`.
@Test(arguments: [
    ("March 3 3pm on Monday", "March 23, 2026 at 3:00 PM"), ("March 3 3pm on today", "3:00 PM"), ("today on 3pm March 3", "March 3, 2026 at 3:00 PM"),
    ("3pm on March 3 3pm", "March 3, 2026 at 3:00 PM"), ("March 3 3pm on now", "March 3, 2026 at 3:00 PM"), ("3pm on Monday", "March 23, 2026 at 3:00 PM"),
    ("today on 3pm", "3:00 PM"),
])
func givesAClockBeforeOnToTheDateAfter(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A date raised to a power or taken a modulus of fails like a scaled one; beside a duration it has no value.
@Test(arguments: [
    ("5pm ^ 2", EvaluationResult.error(.SilentError)), ("today mod 2", .error(.SilentError)), ("today mod 2%", .error(.SilentError)),
    ("today ^ $5", .error(.SilentError)), ("today ^ 2 days", .none), ("today * 2 days", .none),
])
func failsToRaiseADate(_ expression: String, _ expected: EvaluationResult) {
    #expect(Calculator(customization: customization()).calculate(expression).evaluationResult == expected)
}

/// An ordinal day a date cannot take fails both: before a relative day, past the month's end on either side of a month, past
/// 31 after a quarter. The other orders keep the date.
@Test(arguments: [
    ("1st today", EvaluationResult.none), ("32nd tomorrow", .none), ("32nd March", .none), ("March 32nd", .none),
    ("Feb 29th", .none), ("Q1 32nd", .none),
])
func failsOrdinalDaysADateCannotTake(_ expression: String, _ expected: EvaluationResult) {
    #expect(Calculator(customization: customization()).calculate(expression).evaluationResult == expected)
}

@Test(arguments: [
    ("today 32nd", "March 18"), ("32nd Q1", "Jan 1\u{2009}–\u{2009}Mar 31, 2026"), ("Q2 31st", "Apr 1\u{2009}–\u{2009}Jun 30, 2026"),
    ("29th Feb 2025", ""), ("32nd March 2024 + 1", "2,025"),
])
func keepsDatesBesideOrdinalsTheyDoNotTake(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A month outside the current year shows its year.
@Test(arguments: [
    ("Jan - 1 day", "December 2025"), ("Dec + 1 month", "January 2027"), ("Dec + 1 day", "December"),
    ("this month + 1 year", "March 2027"), ("Q1 5th Jan - 1 day", "December 2025"),
])
func showsTheYearOfAMonthOutsideIt(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A boolean, lap time or frame time leaves the dates beside it in the running: the later value or the higher rank answers,
/// and in the background two values leave none.
@Test(arguments: [
    ("true today", "March 18", ""), ("today true", "true", ""), ("true 5pm", "5:00 PM", ""),
    ("2025-03-03 T 10:00:00", "10:00:00", ""), ("2025-03-03 foo 1:30:00:12", "01:30:00:12", ""),
])
func keepsDatesBesideBooleansAndLapTimes(_ expression: String, _ expected: String, _ background: String) async {
    let calculator = Calculator(customization: customization())
    #expect(calculator.calculate(expression).stringValue == expected)
    #expect(await calculator.calculateInBackground(expression).stringValue == background)
}

/// `h:mm:ss` before a unit is a lap time and the unit a word; `h:mm` before one stays the amount.
@Test(arguments: [("10:00:00 USD", "10:00:00"), ("1:30:00 km + 1", "01:30:00"), ("10:00 USD", "$0.00"), ("2025-03-03 10:00:00 USD", "March 3, 2025 at 10:00:00 AM")])
func readsLapTimesBeforeUnits(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A numeric date beside a duration stays a date, so the duration answers (`500 2025-06-01 3 hours` = 3 hours).
@Test(arguments: [("500 2025-06-01 3 hours", "3 hours"), ("500 2025-06-01T10:00", "10 hours"), ("$5 2025-06-01T10:00", "$5.00"), ("500 2025-06-01", "2,018")])
func keepsNumericDatesBesideDurations(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// Preserved or with cadences, a relative day after a failed ordinal stays a date; preserved, so does a quarter before one.
@Test func keepsRelativeDaysAfterOrdinalsInOtherViews() {
    var cadences = customization()
    cadences.featureFlags.cadenceParsing = true
    var preserved = customization()
    preserved.featureFlags.preserveAllParsedTokenTypes = true
    #expect(Calculator(customization: cadences).calculate("2nd today").stringValue == "March 18")
    #expect(Calculator(customization: cadences).calculate("Q1 32nd").evaluationResult == .none)
    #expect(Calculator(customization: preserved).calculate("1st tomorrow").stringValue == "March 19")
    #expect(Calculator(customization: preserved).calculate("Q1 32nd").stringValue == "Jan 1\u{2009}–\u{2009}Mar 31, 2026")
    #expect(Calculator(customization: preserved).calculate("32nd March").evaluationResult == .none)
}

/// A glued amount after a month gives the date its day, and the unit is a word.
@Test(arguments: [("Mar 3'", "March 3"), ("Mar 3kg", "March 3"), ("Mar 3' 2024", "2,024"), ("Mar 32kg", "32 kg"), ("foo 3kg", "3 kg")])
func takesGluedAmountsAfterMonths(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// An hour in `h` with two glued minute digits is a clock; after a scaled hour one digit is enough.
@Test(arguments: [("5h30", "5:30 AM"), ("23h59", "11:59 PM"), ("5kh1#", "5:01 AM"), ("5h1", "5 hours"), ("24h00", "24 hours"), ("5.5h30", "5.5 hours")])
func readsHourHClocks(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test func typedFormatsKeepTheFormatterCacheBounded() {
    guard case .date(let date) = Calculator(customization: customization()).calculate("March 4 2024").evaluationResult else {
        Issue.record("not a date")
        return
    }
    let formatting = DateFormatting(customization: customization())
    let text = { (n: Int) in
        var stamp = date
        stamp.dateFormatTemplate = "'\(n)' yyyy"
        return formatting.stampText(stamp)
    }
    let first = text(0)
    for n in 1...(DateFormatting.cacheLimit + 88) { _ = text(n) }
    #expect(DateFormatting.cachedFormatterCount <= DateFormatting.cacheLimit)
    #expect(text(0) == first)
    #expect(first == "0 2024")
}

/// An amount past Decimal (NaN) counts as no amount, where `intValue` gave a different Int on each run.
@Test(arguments: [
    ("1e1631 frames at 24 fps", "00:00:00:00"), ("Q1 * 1e1631%", "0 s"), ("(today to christmas) + 1e1631%", "0 s"), ("Q1 / 1e-1631", "Error: divide by zero"),
    ("1e1631 hours ago", "3:30 PM"), ("1e1631 days from now", "3:30 PM"), ("1e1631 business days ago", "March 18"), ("0 hours ago", "3:30 PM"),
])
func countsNoAmountPastDecimal(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// An amount past Int is 0 of its unit, none, or stops at the last date, never a wrapped Int.
@Test(arguments: [
    ("1e19 frames at 24 fps", "00:00:00:00"), ("-1e40 frames at 24 fps", "00:00:00:00"), ("Q1 * 1e40%", "0 s"), ("1e40 hours ago", "3:30 PM"),
    ("1e40 days from now", "3:30 PM"), ("2 hours 30 minutes / 1e-20", "0 hours"), ("Q1 / 1e-20", "0 days"),
    ("1 s 1e40 ms", "26.3333M weeks 1 day 8 hours 30 min 1 s"), ("1 hour 30 minutes + 1e40 seconds", "1 hour 30 min"),
    ("1e40 days + 1 hour 30 minutes", "1 hour 30 min"), ("1 hour 30 minutes 1e1631 seconds", "0 hours"),
    ("1 hour 30 minutes + 9223372036854775806 seconds", "26.3333M weeks 1 day 8 hours 30 min"), ("18446744073709551617th of march", ""),
    ("Q1 18446744073709551617th", ""), ("today - 9223372036854775808 workdays", "March 18"), ("today - 9223372036854775808 days", "March 18"), ("today + -9223372036854775808 days", ""),
])
func readsAmountsPastInt(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// Whole seconds of milliseconds in a compound spread from weeks; Int.max of a unit is no component.
@Test(arguments: [
    ("1 s 60000 ms", DateComponents(minute: 1, second: 1)), ("1 s 1000 ms", DateComponents(second: 2)),
    ("9223372036854775807 hours 30 minutes", DateComponents(minute: 30)),
])
func spreadsCompoundMillisecondsFromWeeks(_ expression: String, _ expected: DateComponents) {
    guard case .timespan(let span) = Calculator(customization: customization()).calculate(expression).evaluationResult else {
        Issue.record("not a timespan")
        return
    }
    #expect(span.dateComponents == expected)
}

/// A compound part whose sum overflows its unit adds nothing.
@Test(arguments: [
    ("1 year 1.5 months 9223372036854775806 weeks", "1 year 6 weeks 3 days 15 hours 43 min 39 s"), ("1.5 weeks 9223372036854775806 days", "1 week 3 days 12 hours"),
])
func compoundPartsThatOverflowAddNothingInsteadOfATrap(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// An offset past Int seconds is no zone, so the clock stays.
@Test(arguments: ["3pm utc+1e40", "3pm utc+1e1631", "3pm gmt-1e20"])
func offsetZonePastIntIsNoZoneInsteadOfATrap(_ expression: String) {
    #expect(value(expression) == "3:00 PM")
}

private func stepwiseBusinessDays(_ count: Int, from date: Date, _ environment: CalendarEnvironment, _ calendar: Calendar) -> Date {
    var date = date
    if count >= 0 {
        for _ in 0..<count {
            date = calendar.date(byAdding: .day, value: 1, to: date)!
            while !BusinessDays.isWorkday(date, environment, calendar) { date = calendar.date(byAdding: .day, value: 1, to: date)! }
        }
        return date
    }
    var remaining = -count
    while remaining > 0 {
        date = calendar.date(byAdding: .day, value: -1, to: date)!
        if BusinessDays.isWorkday(date, environment, calendar) { remaining -= 1 }
    }
    return date
}

private func businessDayEnvironment(_ calendar: Calendar, holidays: [DateComponents]) -> CalendarEnvironment {
    CalendarEnvironment(calendar: calendar, hoursPerWorkday: 8, holidays: [], holidayLookup: HolidayLookup(holidays: Set(holidays)),
                        now: testNow, dateParsingOptions: customization().featureFlags.dateParsingOptions, machineCalendar: calendar)
}

/// Jumping whole weeks lands where one-day steps land, holidays (a weekend one, a BC match) and both signs included.
@Test(arguments: ["GMT", "America/New_York"], [2.5, 12.5, 23.75])
func businessDaysJumpLikeSingleSteps(_ zone: String, _ hour: Double) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    let holidays = [DateComponents(year: 2026, month: 3, day: 20), DateComponents(year: 2026, month: 3, day: 21),
                    DateComponents(year: 2140, month: 7, day: 4), DateComponents(year: 1700, month: 1, day: 4),
                    DateComponents(year: 1750, month: 6, day: 6), DateComponents(year: 2026, month: 2, day: 30)]
    let environment = businessDayEnvironment(calendar, holidays: holidays)
    let start = calendar.startOfDay(for: testNow).addingTimeInterval(hour * 3600)
    for count in [0, 1, 4, 5, 6, 7, 11, 499, 5_000, 31_337, 90_001] {
        for signed in [count, -count] {
            #expect(BusinessDays.adding(signed, to: start, environment: environment, calendar: calendar)
                    == stepwiseBusinessDays(signed, from: start, environment, calendar), "\(zone) \(hour) \(signed)")
        }
    }
}

/// Zones that moved, dropped or adopted daylight saving, and one that skipped a day: a jump never crosses a gap holding the
/// walk's clock time, so a clock in the gap moves where day steps move it (`November 20 2021 12:30am - 1076
/// workdays` in São Paulo = October 6, 2017 at 1:30 AM). Each walk records the single-step answer for every count on the way.
@Test(arguments: ["America/Sao_Paulo", "America/Mexico_City", "Africa/Cairo", "Europe/Istanbul", "Asia/Tehran", "Asia/Amman",
                  "Asia/Damascus", "Pacific/Apia", "Pacific/Fiji", "America/New_York", "Australia/Lord_Howe", "Pacific/Kiritimati"])
func businessDaysJumpLikeSingleStepsAcrossOffsetChanges(_ zone: String) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    let holidays = [DateComponents(year: 2016, month: 1, day: 7), DateComponents(year: 2019, month: 11, day: 15), DateComponents(year: 2022, month: 3, day: 21)]
    let environment = businessDayEnvironment(calendar, holidays: holidays)
    let counts = [1, 6, 300, 801, 1076, 1950, 2100]
    for start in [DateComponents(year: 1993, month: 6, day: 1), DateComponents(year: 2010, month: 1, day: 1), DateComponents(year: 2016, month: 1, day: 1),
                  DateComponents(year: 2021, month: 11, day: 20)] {
        for clock in [0.0, 0.5, 1.5, 2.5, 12.0, 23.5] {
            let begin = calendar.date(from: start)!.addingTimeInterval(clock * 3600)
            for direction in [1, -1] {
                let stepwise = stepwiseWalk(from: begin, direction: direction, through: counts.last!, environment, calendar)
                for count in counts {
                    #expect(BusinessDays.adding(direction * count, to: begin, environment: environment, calendar: calendar) == stepwise[count],
                            "\(zone) \(start) \(clock) \(direction * count)")
                }
            }
            let finish = begin.addingTimeInterval(3000 * 86400)
            var expected = 0
            var day = begin
            while day < finish {
                if BusinessDays.isWorkday(day, environment, calendar) { expected += 1 }
                day = calendar.date(byAdding: .day, value: 1, to: day)!
            }
            #expect(BusinessDays.count(from: begin, before: finish, environment: environment, calendar: calendar) == expected, "\(zone) \(start) \(clock)")
        }
    }
}

/// Day steps from `begin`: the date each count of workdays lands on, up to `last`.
private func stepwiseWalk(from begin: Date, direction: Int, through last: Int, _ environment: CalendarEnvironment, _ calendar: Calendar) -> [Int: Date] {
    var stepwise: [Int: Date] = [:]
    var day = calendar.date(byAdding: .day, value: direction, to: begin)!
    var found = 0
    while found < last {
        if BusinessDays.isWorkday(day, environment, calendar) {
            found += 1
            stepwise[found] = day
        }
        day = calendar.date(byAdding: .day, value: direction, to: day)!
    }
    return stepwise
}

/// Zones that skipped a Saturday (Kiritimati and Kanton 1994, Kwajalein 1993) or a Friday (Apia and Fakaofo 2011), or
/// repeated a day (Kwajalein 1969, Sitka and Anchorage 1867, Apia and Pago Pago 1892, Rarotonga 1899): walks from five weeks
/// before to five weeks after land where day steps land, both ways.
@Test(arguments: [("Pacific/Kiritimati", 1995, 1, 1), ("Pacific/Kanton", 1995, 1, 1), ("Pacific/Kwajalein", 1993, 8, 22),
                  ("Pacific/Kwajalein", 1969, 9, 30), ("Pacific/Apia", 2011, 12, 31), ("Pacific/Fakaofo", 2011, 12, 31),
                  ("America/Sitka", 1867, 10, 18), ("America/Anchorage", 1867, 10, 18), ("Pacific/Apia", 1892, 7, 4),
                  ("Pacific/Pago_Pago", 1892, 7, 4), ("Pacific/Rarotonga", 1899, 12, 25)])
func businessDaysJumpLikeSingleStepsAcrossSkippedDays(_ zone: String, _ year: Int, _ month: Int, _ day: Int) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    let environment = businessDayEnvironment(calendar, holidays: [])
    let counts = [1, 6, 10, 33, 60, 400, 2500]
    let transition = calendar.date(from: DateComponents(year: year, month: month, day: day))!
    for offset in -35...35 {
        for clock in [0.0, 0.5, 9.0, 12.0, 23.5] {
            let begin = calendar.date(byAdding: .day, value: offset, to: transition)!.addingTimeInterval(clock * 3600)
            for direction in [1, -1] {
                let stepwise = stepwiseWalk(from: begin, direction: direction, through: counts.last!, environment, calendar)
                for count in counts {
                    #expect(BusinessDays.adding(direction * count, to: begin, environment: environment, calendar: calendar) == stepwise[count],
                            "\(zone) \(offset) \(clock) \(direction * count)")
                }
            }
        }
    }
}

/// Walks back over a skipped Saturday, which holds no workday.
@Test(arguments: [
    ("Pacific/Kiritimati", DateComponents(year: 1995, month: 1, day: 5, hour: 9), -33, DateComponents(year: 1994, month: 11, day: 21, hour: 9)),
    ("Pacific/Kiritimati", DateComponents(year: 1995, month: 1, day: 2, hour: 9), -10, DateComponents(year: 1994, month: 12, day: 19, hour: 9)),
    ("Pacific/Kiritimati", DateComponents(year: 2003, month: 3, day: 19, hour: 12), -3000, DateComponents(year: 1991, month: 9, day: 18, hour: 12)),
    ("Pacific/Kanton", DateComponents(year: 1995, month: 1, day: 1, hour: 9), -400, DateComponents(year: 1993, month: 6, day: 21, hour: 9)),
    ("Pacific/Kwajalein", DateComponents(year: 1993, month: 8, day: 22, hour: 9), -60, DateComponents(year: 1993, month: 5, day: 31, hour: 9)),
])
func businessDaysWalkBackOverASkippedSaturday(_ zone: String, _ start: DateComponents, _ count: Int, _ expected: DateComponents) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    let environment = businessDayEnvironment(calendar, holidays: [])
    #expect(BusinessDays.adding(count, to: calendar.date(from: start)!, environment: environment, calendar: calendar) == calendar.date(from: expected)!)
}

/// Walks across a repeated day, which day steps visit twice.
@Test(arguments: [
    ("America/Sitka", DateComponents(year: 1867, month: 10, day: 22, hour: 12), -2500, DateComponents(year: 1858, month: 3, day: 23, hour: 12)),
    ("America/Sitka", DateComponents(year: 1867, month: 10, day: 19, hour: 23, minute: 59), -150, DateComponents(year: 1867, month: 3, day: 26, hour: 23, minute: 59)),
    ("America/Sitka", DateComponents(year: 1867, month: 11, day: 23, hour: 15, minute: 45), -31, DateComponents(year: 1867, month: 10, day: 14, hour: 15, minute: 45)),
    ("America/Sitka", DateComponents(year: 1867, month: 9, day: 11, hour: 6, minute: 15), 31, DateComponents(year: 1867, month: 10, day: 24, hour: 6, minute: 15)),
    ("Pacific/Rarotonga", DateComponents(year: 1899, month: 12, day: 29, hour: 12), -150, DateComponents(year: 1899, month: 6, day: 5, hour: 12)),
    ("Pacific/Rarotonga", DateComponents(year: 1899, month: 11, day: 18, minute: 30), 55, DateComponents(year: 1900, month: 2, day: 1, minute: 30)),
])
func businessDaysWalkAcrossARepeatedDay(_ zone: String, _ start: DateComponents, _ count: Int, _ expected: DateComponents) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    let environment = businessDayEnvironment(calendar, holidays: [])
    #expect(BusinessDays.adding(count, to: calendar.date(from: start)!, environment: environment, calendar: calendar) == calendar.date(from: expected)!)
}

/// `standardWith` in another calendar: the calendar in `zone`, on a machine in `zone`, with holidays.
private func calendarCustomization(_ identifier: Calendar.Identifier, _ zone: String, firstWeekday: Int? = nil, holidays: [Holiday] = []) -> EngineCustomization {
    var calendar = Calendar(identifier: identifier)
    calendar.timeZone = TimeZone(identifier: zone)!
    calendar.locale = Locale(identifier: "en_US")
    if let firstWeekday { calendar.firstWeekday = firstWeekday }
    var customization = EngineCustomization.standardWith(locale: Locale(identifier: "en_US"), calendar: calendar)
    customization.clock = { testNow }
    customization.machineTimeZoneOverride = TimeZone(identifier: zone)!
    customization.machineLocaleOverride = Locale(identifier: "en_US")
    customization.holidays = holidays
    return customization
}

private func instant(_ expression: String, _ customization: EngineCustomization) -> Date? {
    guard case .date(let stamp) = Calculator(customization: customization).calculate(expression).evaluationResult else { return nil }
    return stamp.date
}

/// A holiday is the calendar's year, month and day in any era, as a single step reads it: a typed 2026 is Reiwa 2026 in the
/// Japanese calendar, and Buddhist, Islamic and Hebrew dates read back the same in era 0 and era 1.
@Test(arguments: [Calendar.Identifier.gregorian, .buddhist, .japanese, .islamicUmmAlQura, .hebrew])
func businessDaysJumpLikeSingleStepsInOtherCalendars(_ identifier: Calendar.Identifier) {
    var calendar = Calendar(identifier: identifier)
    calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    let today = calendar.component(.year, from: testNow)
    let holidays: [DateComponents] = [2026, today].flatMap { year in [2, 5].flatMap { month in (1...28).map { DateComponents(year: year, month: month, day: $0) } } }
    let environment = businessDayEnvironment(calendar, holidays: holidays)
    for begin in [calendar.date(from: DateComponents(year: 2026, month: 1, day: 3, hour: 12))!, testNow] {
        for direction in [1, -1] {
            let stepwise = stepwiseWalk(from: begin, direction: direction, through: 400, environment, calendar)
            for count in [1, 6, 30, 45, 120, 400] {
                #expect(BusinessDays.adding(direction * count, to: begin, environment: environment, calendar: calendar) == stepwise[count],
                        "\(identifier) \(begin) \(direction * count)")
            }
        }
        let finish = begin.addingTimeInterval(400 * 86400)
        var expected = 0
        var day = begin
        while day < finish {
            if BusinessDays.isWorkday(day, environment, calendar) { expected += 1 }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        #expect(BusinessDays.count(from: begin, before: finish, environment: environment, calendar: calendar) == expected, "\(identifier) \(begin)")
    }
}

/// Holidays in other calendars.
@Test func holidaysInOtherCalendars() {
    let us = ["2026-01-01", "2026-01-19", "2026-02-16", "2026-05-25", "2026-07-03", "2026-07-04", "2026-09-07", "2026-11-26",
              "2026-11-27", "2026-12-25", "2026-12-26", "2027-01-01", "2027-01-18", "2027-05-31", "2027-12-24", "2027-12-25"]
        .map { text in let part = text.split(separator: "-").map { Int($0)! }; return Holiday(day: part[2], month: part[1], year: part[0]) }
    let japanese = calendarCustomization(.japanese, "Asia/Tokyo", holidays: us)
    #expect(Calculator(customization: japanese).calculate("workdays between January 1 2026 and January 31 2026").stringValue == "19 workdays")
    let buddhist = calendarCustomization(.buddhist, "Asia/Bangkok", holidays: [Holiday(day: 25, month: 12, year: 2026)])
    #expect(instant("December 21 2026 + 6 workdays", buddhist) == utc(1483, 12, 30, 5, 17, 56))
}

/// An instant as text: the Gregorian calendar in UTC, Julian before 1582.
private func utc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
}

/// With every day from December 21 2026 to January 8 2027 a holiday, a jump over the block counts each holiday once: the old count read
/// Buddhist, Islamic and Hebrew holidays twice and trapped.
@Test func holidayBlocksInOtherCalendarsAnswer() {
    let block = (0..<19).map { offset in
        let day = utc(2026, 12, 21 + offset)
        let parts = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "UTC")!, from: day)
        return Holiday(day: parts.day!, month: parts.month!, year: parts.year!)
    }
    let buddhist = calendarCustomization(.buddhist, "Asia/Bangkok", holidays: block)
    #expect(instant("December 18 2026 + 6 workdays", buddhist) == utc(1484, 1, 15, 5, 17, 56))
    #expect(instant("December 18 2026 + 6 workdays", calendarCustomization(.islamicUmmAlQura, "Asia/Riyadh", firstWeekday: 7, holidays: block)) != nil)
    #expect(instant("December 18 2026 + 6 workdays", calendarCustomization(.hebrew, "Asia/Jerusalem", holidays: block)) != nil)
}

/// A long add that lands beside an offset change can move the clock, which day steps never do: Tehran 1978.
@Test(arguments: [(23, 30), (23, 45), (23, 59)])
func businessDaysKeepTheClockWhereALongAddMovesIt(_ hour: Int, _ minute: Int) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Tehran")!
    let environment = businessDayEnvironment(calendar, holidays: [])
    let begin = calendar.date(from: DateComponents(year: 2016, month: 11, day: 25, hour: hour, minute: minute))!
    let expected = calendar.date(from: DateComponents(year: 1978, month: 7, day: 28, hour: hour, minute: minute))!
    #expect(BusinessDays.adding(-10000, to: begin, environment: environment, calendar: calendar) == expected)
    #expect(BusinessDays.adding(-10000, to: begin, environment: environment, calendar: calendar)
            == stepwiseWalk(from: begin, direction: -1, through: 10000, environment, calendar)[10000])
}

/// Dates counted from today have no year limit, so in the Hebrew calendar (5786) they are dates; a month and day without a year keep the
/// limit.
@Test(arguments: [
    ("today", utc(2026, 3, 18, 10)), ("tomorrow", utc(2026, 3, 19, 10)), ("yesterday", utc(2026, 3, 17, 10)), ("monday", utc(2026, 3, 23, 10)),
    ("next week", utc(2026, 3, 24, 22)), ("this month", utc(2026, 2, 17, 22)), ("this year", utc(2025, 9, 22, 21)),
    ("next year", utc(2026, 9, 11, 21)), ("christmas", utc(2026, 8, 8, 9)), ("noon", utc(2026, 3, 18, 10)), ("3pm", utc(2026, 3, 18, 13)),
    ("tomorrow at 3pm", utc(2026, 3, 19, 13)), ("today + 3 workdays", utc(2026, 3, 23, 10)),
])
func hebrewDatesFromTodayAnswer(_ expression: String, _ expected: Date) {
    #expect(instant(expression, calendarCustomization(.hebrew, "Asia/Jerusalem")) == expected)
}

/// Month words are the customization calendar's, in its locale; an English calendar locale adds no Gregorian names, so under a Hebrew or
/// Islamic calendar `March 3` and `Sept 1` are numbers, and a month and day without a year fall in today's year without the year limit.
@Test(arguments: [
    ("March 3", Calendar.Identifier.hebrew, "Asia/Jerusalem", "3"), ("March 18 2026", .hebrew, "Asia/Jerusalem", "2,026"),
    ("Nisan 1", .hebrew, "Asia/Jerusalem", "March 19"), ("Sept 1", .hebrew, "Asia/Jerusalem", "1"),
    ("Aug 30 to Sept 1", .hebrew, "Asia/Jerusalem", "1"), ("Sept 1", .gregorian, "Asia/Jerusalem", "September 1"),
    ("Ramadan 1 1447", .islamicUmmAlQura, "Asia/Riyadh", "February 18"), ("ramadan", .islamicUmmAlQura, "Asia/Riyadh", ""),
    ("ramadan 2026", .islamicUmmAlQura, "Asia/Riyadh", "November 2587"), ("Muharram 3", .islamicUmmAlQura, "Asia/Riyadh", "June 28, 2025"),
    ("March 3", .islamicUmmAlQura, "Asia/Riyadh", "3"),
])
func monthWordsComeFromTheCalendar(_ expression: String, _ identifier: Calendar.Identifier, _ zone: String, _ expected: String) {
    #expect(calendarValue(expression, identifier, zone) == expected)
}

/// Counts at Int scale reach the ends of the calendar at once in zones with yearly daylight saving, a clock in the gap included.
@Test(arguments: ["America/New_York", "America/Sao_Paulo", "Australia/Lord_Howe"])
func businessDaysPastTheEndsStayFastWithDaylightSaving(_ zone: String) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    let environment = businessDayEnvironment(calendar, holidays: [])
    let begin = calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 2, minute: 30))!
    var ends: [Date] = []
    let elapsed = threadCPUTime {
        ends = [Int.max - 1, -(Int.max - 1)].map { BusinessDays.adding($0, to: begin, environment: environment, calendar: calendar) }
    }
    #expect(ends[0] > Timespans.lastDate.addingTimeInterval(-86400 * 7) && ends[1] < Timespans.firstDate.addingTimeInterval(86400 * 7))
    #expect(elapsed < .seconds(10))
}

/// A count that reaches the first or last date stops there at once. `today + 140000000 workdays` = February 8, 506713.
@Test(arguments: [
    ("today + 9223372036854775806 workdays", "February 8, 506713"), ("today - 9223372036854775806 workdays", "December 31, 4714"),
    ("9223372036854775806 workdays from now", "February 8, 506713 at 12:00 AM"), ("9223372036854775806 business days ago", "December 31, 4714"),
    ("today + 140000000 workdays", "February 8, 506713"), ("today - 2000000 workdays", "December 31, 4714"),
    ("9223372036854775806 workdays 30 seconds ago", "December 31, 4714 at 12:00:00 PM"),
    ("9 workdays 30 seconds ago", "March 5, 2026 at 3:30:00 PM"), ("2 weeks 9 workdays ago", "March 5"),
])
func businessDaysPastTheLastDateStopThere(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A span counted in seconds less an amount is seconds; a larger largest unit keeps the other rules.
@Test(arguments: [
    ("(today - yesterday) - 100 minutes", "22 hours 20 min"), ("(today - yesterday) - 2 days", "-1 day"), ("1 s 500 ms - 1 hour", "-3,598.5 s"),
    ("(now - yesterday) - 1 hour", "1 day 14 hours 30 min"), ("(today - tomorrow) - 1 hour", "23 hours"),
])
func secondsSpanLessAnAmountIsSeconds(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// Years and months: a zero or whole scaled count is that unit alone, a difference counts in the left side's largest unit.
@Test(arguments: [
    ("1 year 2 months * 0%", "0 years"), ("2 months 3 days - 100%", "0 months"), ("1 week 2 days - 100%", ""), ("1 year 2 months * 1e40%", "0 years"),
    ("1 year 6 months * 200%", "3 years"), ("1 year 2 months * 600%", "365 weeks 1 day 16 hours 44 min 24 s"), ("1 hour 20 minutes * 1800%", "1 day"),
    ("1 year 6 months - 2 years 6 months", "-1 year"), ("1 year 2 months - 1 year 2 months", "0 years"), ("3 months - 1 year 3 months", "-12 months"),
    ("1 year 2 months - 1 year 1 month", "4 weeks 2 days 10 hours 29 min 6 s"), ("1 hour 30 minutes - 1 years", "-52 weeks 1 day 4 hours 19 min 12 s"),
])
func calendarUnitsScaleAndSubtractInTheirOwnUnit(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// `ago at <clock>` keeps the seconds format when a seconds part is written, zero included; milliseconds alone do not count.
@Test(arguments: [
    ("9 workdays 30 seconds ago at 5pm", "March 5, 2026 at 5:00:00 PM"), ("30 seconds ago at 5pm", "March 18, 2026 at 5:00:00 PM"),
    ("0 seconds ago at 5pm", "March 18, 2026 at 5:00:00 PM"), ("1.5 seconds ago at 5pm", "March 18, 2026 at 5:00:00 PM"),
    ("500 ms ago at 5pm", "5:00 PM"), ("1 minute ago at 5pm", "5:00 PM"), ("9 workdays ago at 5pm", "March 5, 2026 at 5:00 PM"),
])
func agoAtClockKeepsWrittenSeconds(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// Counting workdays between two dates jumps weeks with the same count; a finish past the last date counts up to it.
@Test(arguments: [2.5, 12.5])
func workdaysBetweenCountLikeSingleSteps(_ hour: Double) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    let environment = businessDayEnvironment(calendar, holidays: [DateComponents(year: 2026, month: 3, day: 20), DateComponents(year: 2300, month: 1, day: 2)])
    let begin = calendar.startOfDay(for: testNow).addingTimeInterval(hour * 3600)
    for days in [0, 1, 6, 7, 8, 100, 4_000, 45_678] {
        let finish = begin.addingTimeInterval(Double(days) * 86400 - 1)
        var stepwise = 0
        var day = begin
        while day < finish {
            if BusinessDays.isWorkday(day, environment, calendar) { stepwise += 1 }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        #expect(BusinessDays.count(from: begin, before: finish, environment: environment, calendar: calendar) == stepwise, "\(hour) \(days)")
    }
    let last = Date(timeIntervalSinceReferenceDate: 15_927_175_584_000)
    #expect(BusinessDays.count(from: begin, before: .distantFuture.addingTimeInterval(1e15), environment: environment, calendar: calendar)
            == BusinessDays.count(from: begin, before: last.addingTimeInterval(1), environment: environment, calendar: calendar))
}

/// Int.min of a duration unit, and hours to laptime near Int, have an answer.
@Test(arguments: [
    ("-9223372036854775808 hours ago", ""), ("-9223372036854775808 months ago", ""), ("today - -9223372036854775808 days", ""),
    ("today - -9223372036854775808 years", ""), ("-9223372036854775808 hours / 1", "-9.2233720369e18 hours"),
    ("-9223372036854775808 weeks / 1", "-9.2233720369e18 weeks"), ("-9223372036854775808 hours 30 minutes", "-9.2233720369e18 hours 30 min"),
    ("-9223372036854775808 days 30 seconds", "-9.2233720369e18 days 30 s"), ("9223372036854775806 hours to laptime", "9223372036854775806:00:00"),
    ("9223372036854774784 hours to laptime", "9223372036854774784:00:00"), ("-9223372036854775807 hours to laptime", "00:00:00"),
    ("-9223372036854775808 minutes to laptime", "00:00:00"), ("-9223372036854775808 hours 30 seconds ago", ""),
])
func extremeDurationsAnswerInsteadOfATrap(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A span that ends before it starts reads as empty at now; with a percentage or added to a span it has an answer.
@Test(arguments: [
    ("Q1 - 1 year 2 months", "3:30\u{202F}PM ()"), ("Q1 - 100 days 1 hour", "3:30\u{202F}PM ()"), ("(Q1 - 91 days) in days", "0 days"),
    ("(Q1 - 91 days) + 50%", "-129.6k s"), ("(Q1 - 1 year 2 months) + 100%", "-57.7152M s"), ("Q1 + (Q1 - 91 days)", "12 weeks 5 days"),
])
func reversedSpansAnswerInsteadOfATrap(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A frametime past the last date stops there with its frame kept; a negative one is 00:00:00:00; hours print past Int32.
@Test(arguments: [
    ("1e15 frames at 24 fps", "4423994432:30:00:16"), ("1e18 frames at 0.01 fps", "4423994432:30:00:00"),
    ("3.8e14 frames at 24 fps", "4398148148:08:53:08"), ("-25 frames at 24 fps", "00:00:00:00"),
    ("00:00:01:05 - 00:00:02:00", "00:00:00:00"), ("1e15 frames at 24 fps - 00:00:00:20", "4423994432:29:59:20"),
])
func frametimesStopAtTheLastDate(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A timespan scaled by a percentage is a whole amount of its largest unit, 0 past Int, or spreads from weeks.
@Test(arguments: [
    ("(5pm - 3) + 1e15%", DateComponents(hour: 100_000_000_000_010)), ("1 hour 30 minutes + 1e40%", DateComponents(hour: 0)),
    ("1 hour 30 minutes * 2000%", DateComponents(hour: 30)), ("1 hour 30 minutes + 2000%", DateComponents(day: 1, hour: 7, minute: 30)),
    ("1 hour 30 minutes * 10%", DateComponents(minute: 9)), ("(5pm - 3) / 50%", DateComponents(hour: 20)),
    ("1 week 2 days * 1e40%", DateComponents()), ("2 days 3 hours + 2000%", DateComponents(day: 2, hour: 15, weekOfYear: 6)),
])
func scalesTimespansByPercentagesInTheLargestUnit(_ expression: String, _ expected: DateComponents) {
    guard case .timespan(let span) = Calculator(customization: customization()).calculate(expression).evaluationResult else {
        Issue.record("not a timespan")
        return
    }
    #expect(span.dateComponents == expected)
}

/// A clock less a number past Int, NaN included, is the span to hour 0; Int.max as an ordinal day is no day.
@Test(arguments: [
    ("5pm - 1e40", "7 hours"), ("5pm - 1e1631", "7 hours"), ("5pm - 9223372036854775808", "7 hours"), ("5pm - 9223372036854775807", "5:00 PM"),
    ("March 4 2024 - 1e40", "March 4, 2024"), ("march 9223372036854775807th", ""), ("9223372036854775807th march", ""),
])
func readsNumbersPastIntBesideDates(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A timespan with a duration is whole in its largest unit, uncapped, or spreads from weeks.
@Test(arguments: [
    ("1 hour 30 minutes + 100000 seconds", DateComponents(day: 1, hour: 5, minute: 16, second: 40)),
    ("1 hour 30 minutes - 100000 seconds", DateComponents(day: -1, hour: -2, minute: -16, second: -40)),
    ("1 hour 30 minutes + 9e18 seconds", DateComponents(day: 1, hour: 8, minute: 30, weekOfYear: 26_333_300)),
    ("1 day 2 hours + 22 hours", DateComponents(day: 2)), ("1 week - 7 days", DateComponents()),
    ("2 hours + 3.6e16 seconds", DateComponents(hour: 10_000_000_000_002)),
])
func sumsTimespansWholeInTheLargestUnitOrFromWeeks(_ expression: String, _ expected: DateComponents) {
    guard case .timespan(let span) = Calculator(customization: customization()).calculate(expression).evaluationResult else {
        Issue.record("not a timespan")
        return
    }
    #expect(span.dateComponents == expected)
}

/// A difference of spans counts each side as a unit amount added up from the smallest component, so a repeating fraction
/// decides between the left side's unit and a spread from weeks.
@Test(arguments: [
    ("1 day 1 hour - 9 days 1 hour", "-1 week 1 day"), ("2 days 1 hour - 11 days 1 hour", "-9 days"),
    ("1 hour 30 minutes - 6 days 1 hour 30 minutes", "-144 hours"), ("3 hours 20 minutes - 1 day 3 hours 20 minutes", "-1 day"),
    ("45 minutes - 1 day 45 minutes", "-1,440 min"), ("1 day 12 hours - 1.5 weeks", "-9 days"), ("(5pm - 3) - 1.5 days", "-26 hours"),
    ("1 hour 30 minutes - 1 week 30 minutes", "-6 days 23 hours"), ("(5pm - 3) - 86400 years", "-757.366838M hours"),
    ("1 day 12 hours - 100000 months", "-3.043686M days"),
])
func spanDifferenceCountsInUnitAmounts(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// Workhours move whole calendar days, then the rest in elapsed hours, across daylight saving and Kwajalein's repeated September 30 1969,
/// as.
@Test(arguments: [
    ("America/New_York", "March 7 2026 9:00am + 30 workhours", "March 8, 2026 at 3:00 PM"),
    ("America/New_York", "November 1 2026 1:30am + 24 workhours", "November 2, 2026 at 1:30 AM"),
    ("America/New_York", "March 9 2026 9:00am - 54 workhours", "March 7, 2026 at 3:00 AM"),
    ("Pacific/Kwajalein", "September 30 1969 12:01am + 100 workhours", "October 4, 1969 at 4:01 AM"),
    ("Pacific/Kwajalein", "October 3 1969 2:00pm - 1000 workhours", "August 22, 1969 at 10:00 PM"),
    // Weeks first, then days: a week that lands in a skipped hour keeps the later clock time.
    ("Europe/London", "April 2 2017 1:30am - 240 workhours", "March 23, 2017 at 2:30 AM"),
    ("Europe/London", "October 30 2016 1:00am + 12345 workhours", "March 28, 2018 at 11:00 AM"),
    ("America/New_York", "March 20 2016 2:30am - 240 workhours", "March 10, 2016 at 3:30 AM"),
    ("Australia/Lord_Howe", "April 10 2016 2:15am + 4272 workhours", "October 5, 2016 at 2:45 AM"),
    ("America/Sao_Paulo", "April 13 2008 12:00am + 4656 workhours", "October 24, 2008 at 1:00 AM"),
    ("Asia/Tehran", "April 18 2008 12:45am - 749 workhours", "March 17, 2008 at 8:45 PM"),
    ("Europe/London", "March 27 2016 4:59pm - 2147483648 workhours", "June 17, 242964 at 8:59 AM"),
])
func workhoursMoveWholeDaysThenHours(_ zone: String, _ expression: String, _ expected: String) {
    #expect(Calculator(customization: customization(machine: zone, zone: zone)).calculate(expression).stringValue == expected)
}

/// `at <clock>` after a span from now takes the clock's hour and minute at second 0, through `Calendar.date(from:)` on a
/// daylight-saving day; `ago` formats in the machine zone when no zone is named.
@Test(arguments: [
    ("GMT", "GMT", 1_773_847_845, "30 seconds ago at 5:30:15pm", "March 18, 2026 at 5:30:00 PM", "2026-03-18 17:30:00"),
    ("GMT", "GMT", 1_773_847_845, "30 seconds from now at 5:30:15pm", "5:30 PM", "2026-03-18 17:30:00"),
    ("America/New_York", "GMT", 1_773_847_845, "30 seconds ago at 5:30:15pm", "March 18, 2026 at 1:30:00 PM", "2026-03-18 17:30:00"),
    ("America/New_York", "GMT", 1_773_847_845, "30 seconds ago", "March 18, 2026 at 11:30:15 AM", "2026-03-18 15:30:15"),
    ("America/New_York", "America/New_York", 1_773_090_045, "1 day ago at 2:30:15am", "Yesterday at 3:30 AM", "2026-03-08 07:30:00"),
    ("America/New_York", "America/New_York", 1_793_598_645, "1 day ago at 3:00:01am", "Yesterday at 3:00 AM", "2026-11-01 08:00:00"),
])
func setsTheClockAfterASpanFromNow(_ machine: String, _ zone: String, _ now: TimeInterval, _ expression: String, _ expected: String, _ instant: String) {
    let result = Calculator(customization: customization(machine: machine, zone: zone, now: now)).calculate(expression)
    #expect(result.stringValue == expected)
    #expect(String(reflecting: result.evaluationResult).contains("date: \(instant) +0000"))
}

/// A date in its own zone moves in the engine calendar, not that zone and not the machine's: across New York's March change
/// a week after 5:30:15 PM EST is 6:30:15 PM in a UTC calendar and 5:30:15 PM in a New York one.
@Test(arguments: [
    ("America/New_York", "GMT", "March 3 2026 at 5:30:15pm EST + 1 week", "March 10, 2026 at 6:30:15 PM"),
    ("GMT", "America/New_York", "March 3 2026 at 5:30:15pm EST + 1 week", "March 10, 2026 at 5:30:15 PM"),
    ("GMT", "GMT", "4 workdays after June 9 2025 at 9:05:59pm PST", "June 15, 2025 at 9:05:59 PM"),
    ("GMT", "GMT", "March 7 2026 9am EST + 1.5 days", "March 8, 2026 at 10:00 PM"),
])
func movesZonedDatesInTheEngineCalendar(_ machine: String, _ zone: String, _ expression: String, _ expected: String) {
    #expect(Calculator(customization: customization(machine: machine, zone: zone)).calculate(expression).stringValue == expected)
}

/// Workhours past the last date are the span from now to it, added with the date's own clock, as.
@Test(arguments: [
    ("America/New_York", "today + 1e40 workhours", "February 6, 506713 at 8:30 PM"),
    ("America/New_York", "July 4 2026 9am + 1e40 workhours", "May 25, 506713 at 5:30 PM"),
    ("Asia/Kuwait", "today + 1e40 workhours", "February 6, 506713 at 8:30 PM"),
])
func workhoursPastTheEndsAreTheSpanThere(_ zone: String, _ expression: String, _ expected: String) {
    #expect(Calculator(customization: customization(machine: zone, zone: zone)).calculate(expression).stringValue == expected)
}

private func calendarValue(_ expression: String, _ identifier: Calendar.Identifier, _ zone: String) -> String {
    Calculator(customization: calendarCustomization(identifier, zone)).calculate(expression).stringValue
}

/// Dates print in the locale's calendar (Gregorian for en_US) and only a Unix timestamp's text uses the customization calendar.
@Test(arguments: [
    ("today", Calendar.Identifier.hebrew, "Asia/Jerusalem", "March 18"), ("this year", .hebrew, "Asia/Jerusalem", "2025"),
    ("today - 100 days", .hebrew, "Asia/Jerusalem", "December 8, 2025"), ("today + 300 days", .hebrew, "Asia/Jerusalem", "January 12, 2027"),
    ("next month", .hebrew, "Asia/Jerusalem", "March"), ("tomorrow 3pm", .hebrew, "Asia/Jerusalem", "Tomorrow at 3:00 PM"),
    ("1709573400 to date", .hebrew, "Asia/Jerusalem", "24 Adar I 5784 at 7:30:00 PM GMT+2"),
    ("12/13/2026", .buddhist, "Asia/Bangkok", "December 13, 1483"), ("12/13/2569", .buddhist, "Asia/Bangkok", "December 13"),
    ("this year", .buddhist, "Asia/Bangkok", "2026"), ("March 2569", .buddhist, "Asia/Bangkok", "March 2026"),
    ("1709573400 to date", .japanese, "Asia/Tokyo", "March 5, Reiwa 6 at 2:30:00 AM GMT+9"),
    ("3pm GMT", .iso8601, "Europe/Berlin", "3:00 PM"), ("March 4 2026 at 3pm", .iso8601, "Europe/Berlin", "March 4, 2026 at 3:00 PM"),
])
func datesPrintInTheLocalesCalendar(_ expression: String, _ identifier: Calendar.Identifier, _ zone: String, _ expected: String) {
    #expect(calendarValue(expression, identifier, zone) == expected)
}

/// A locale with its own calendar prints in it, a year with the era where the locale's pattern has one.
@Test(arguments: [
    ("en_US@calendar=hebrew", Calendar.Identifier.hebrew, "Asia/Tehran", "this year", "5786 AM"),
    ("en_US@calendar=hebrew", .hebrew, "Asia/Tehran", "January 31 2026 + 1 day", "2026 AM"),
    ("en_US@calendar=iso8601", .iso8601, "Asia/Tokyo", "1709573400 to date", "2024 March 5 at 2:30:00 AM GMT+9"),
])
func localeCalendarsPrintTheirOwnDates(_ identifier: String, _ calendarIdentifier: Calendar.Identifier, _ zone: String, _ expression: String, _ expected: String) {
    var calendar = Calendar(identifier: calendarIdentifier)
    calendar.timeZone = TimeZone(identifier: zone)!
    calendar.locale = Locale(identifier: identifier)
    var customization = EngineCustomization.standardWith(locale: Locale(identifier: identifier), calendar: calendar)
    customization.clock = { testNow }
    customization.machineTimeZoneOverride = TimeZone(identifier: zone)!
    customization.machineLocaleOverride = Locale(identifier: identifier)
    #expect(Calculator(customization: customization).calculate(expression).stringValue == expected)
}

/// A date shows its year when it has left the year it was written with, or when the machine calendar puts it in another year
/// than today: on a Hebrew machine (today in 5786) `December 13 2025` is this year and `October 4, 2026` is not.
@Test(arguments: [
    ("today + 200 days", "October 4, 2026"), ("December 13 2025", "December 13"), ("December 13 2025 + 1 day", "December 14"),
    ("March 4 2025 + 1 year", "March 4, 2026"), ("Jan - 1 day", "December"), ("Sep + 1 month", "October 2026"),
    ("Sept 15", "September 15, 2026"),
])
func yearsShowByTheMachineCalendar(_ expression: String, _ expected: String) {
    var customization = calendarCustomization(.gregorian, "Asia/Jerusalem")
    customization.machineLocaleOverride = Locale(identifier: "en_US@calendar=hebrew")
    #expect(Calculator(customization: customization).calculate(expression).stringValue == expected)
}

/// A month name beside a wide character lexes apart, and the names are the customization calendar's: under a Hebrew calendar `Tishri도`
/// splits and `March도` stays one word, under a Gregorian one the reverse.
@Test(arguments: [
    (Calendar.Identifier.hebrew, "Tishri도", ["Tishri", "도"]), (.hebrew, "March도", ["March도"]),
    (.gregorian, "Tishri도", ["Tishri도"]), (.gregorian, "March도", ["March", "도"]),
])
func monthWordsBesideWideCharactersFollowTheCalendar(_ identifier: Calendar.Identifier, _ expression: String, _ words: [String]) {
    let tokens = Calculator(customization: calendarCustomization(identifier, "Asia/Jerusalem")).calculate(expression).parsedExpression?.tokens ?? []
    #expect(tokens.filter { !$0.isWhitespace }.map(\.stringValue) == words)
}

/// Year-only, month-and-year, weekday and seconds forms write the year with four digits; the plain date form does not.
@Test(arguments: [
    ("this year - 1800 years", "0226"), ("this year - 2100 years", "0075"), ("March 2026 - 1800 years", "March 0226"),
    ("monday - 1800 years", "Thursday, March 23, 0226"), ("today - 1800 years + 1 second", "March 18, 0226 at 12:00:01 PM"),
    ("March 4 2026 - 1800 years", "March 4, 226"), ("January 31 2026 - 1 month", "December 31, 2025"),
])
func yearsBeforeOneThousandKeepFourDigits(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A quarter in another calendar runs from its first month to the next quarter's, today's year without the year limit: Hebrew 5786 has no
/// leap month, so Q2 is Tevet and Shevat and Q4 ends on 1 Tishri.
@Test(arguments: [
    ("Q1", Calendar.Identifier.hebrew, "Asia/Jerusalem", "Sep 23\u{2009}–\u{2009}Dec 20, 2025"),
    ("Q2", .hebrew, "Asia/Jerusalem", "Dec 21, 2025\u{2009}–\u{2009}Feb 17, 2026"), ("Q3", .hebrew, "Asia/Jerusalem", "Feb 18\u{2009}–\u{2009}May 16, 2026"),
    ("Q4", .hebrew, "Asia/Jerusalem", "May 17\u{2009}–\u{2009}Sep 11, 2026"), ("next quarter", .hebrew, "Asia/Jerusalem", "May 17\u{2009}–\u{2009}Sep 11, 2026"),
    ("last quarter", .hebrew, "Asia/Jerusalem", "Dec 21, 2025\u{2009}–\u{2009}Feb 17, 2026"), ("days in Q2", .hebrew, "Asia/Jerusalem", "59 days"),
    ("Q1 - 1 day", .hebrew, "Asia/Jerusalem", "Sep 23\u{2009}–\u{2009}Dec 20 (88 days)"), ("Q1 2027", .hebrew, "Asia/Jerusalem", "Sep 19\u{2009}–\u{2009}Dec 16, 1735"),
    ("Q1", .islamicUmmAlQura, "Asia/Riyadh", "Jun 26\u{2009}–\u{2009}Sep 22, 2025"), ("Q3", .islamicUmmAlQura, "Asia/Riyadh", "Dec 21, 2025\u{2009}–\u{2009}Mar 19, 2026"),
])
func quartersInOtherCalendars(_ expression: String, _ identifier: Calendar.Identifier, _ zone: String, _ expected: String) {
    #expect(calendarValue(expression, identifier, zone) == expected)
}

/// A span with a day count shows its year when its ends fall in two years of the locale's calendar, the one that prints it:
/// Hebrew `Q4 + 1 week` ends in 5787 but in Gregorian 2026, so no year shows.
@Test func spanYearsFollowThePrintingCalendar() {
    #expect(calendarValue("Q4 + 1 week", .hebrew, "Asia/Jerusalem") == "May 17\u{2009}–\u{2009}Sep 19 (125 days)")
    #expect(calendarValue("Q2 - 1 day", .hebrew, "Asia/Jerusalem") == "Dec 21, 2025\u{2009}–\u{2009}Feb 17, 2026 (58 days)")
}

/// Workdays step in the customization calendar's zone, not the stamp's: a Friday 6:30 PM in New York is Saturday in Kuwait, so one workday
/// on lands on Sunday there and on Monday on a UTC calendar.
@Test(arguments: [
    ("November 25 2016 11:30pm Tehran - 10000 workdays", "UTC", "July 29, 1978 at 1:00 AM"),
    ("November 27 2026 6:30pm EST + 1 workday", "UTC", "November 30, 2026 at 6:30 PM"),
    ("November 27 2026 6:30pm EST + 1 workday", "Asia/Kuwait", "November 29, 2026 at 6:30 PM"),
])
func workdaysStepInTheCalendarsZone(_ expression: String, _ zone: String, _ expected: String) {
    #expect(calendarValue(expression, .gregorian, zone) == expected)
}

/// A date or a date with a clock time prints in the fixed offset its zone has at the date, without the offset's seconds: Bangkok's local
/// mean time (+6:42:04) shows 3 PM as 2:59 PM and a local midnight as the day before; month, year, weekday and seconds forms, user formats
/// and ISO text keep the zone itself. A span with a day count prints both ends in the start's offset (New York `Q1 + 1 day`), a calendar
/// period in the zone.
@Test(arguments: [
    ("January 1 1900 3pm", "Asia/Bangkok", "January 1, 1900 at 2:59 PM"), ("January 1 1900 3:00:15pm", "Asia/Bangkok", "January 1, 1900 at 3:00:15 PM"),
    ("January 1 1900 3pm to HH:mm", "Asia/Bangkok", "15:00"), ("January 1 1900 3pm to iso8601", "Asia/Bangkok", "1900-01-01T15:00:00+06:42:04"),
    ("Q1 + 1 day", "America/New_York", "Jan 1\u{2009}–\u{2009}Apr 1 (91 days)"), ("Q1 - 1 day", "America/New_York", "Jan 1\u{2009}–\u{2009}Mar 30 (89 days)"),
    ("Q4", "America/New_York", "Oct 1\u{2009}–\u{2009}Dec 31, 2026"), ("midpoint between March 4 1900 and March 5 1900", "Asia/Bangkok", "March 4, 1900"),
    ("Q1 Q2 1900", "Asia/Bangkok", "December 31, 1899"), ("January 1900", "Asia/Bangkok", "January 1900"),
    ("day of week on March 1900", "Asia/Bangkok", "Thursday"),
])
func stampsPrintInTheirFixedOffset(_ expression: String, _ zone: String, _ expected: String) {
    #expect(calendarValue(expression, .gregorian, zone) == expected)
}

/// ISO text signs a year before 1 (Hebrew `Nisan 1 2027` is 1734 BCE).
@Test func isoTextSignsEarlyYears() {
    #expect(calendarValue("Nisan 1 2027 to iso8601", .hebrew, "Asia/Jerusalem") == "-1733-03-15T12:00:00+02:20:54")
}

/// A day or longer counts whole calendar days, then the rest in elapsed time, an hour or shorter elapsed time; a period's length counts so
/// for a date and for a day or longer in a span. A day or longer added in part moves whole calendar days, then the rest in seconds.
@Test(arguments: [
    ("days until March 30 2026", "Europe/Berlin", "12 days"), ("weeks until April 2 2026", "Europe/Berlin", "2.1428571429 weeks"),
    ("months until April 2 2026", "Europe/Berlin", "0.4928232613 months"), ("hours until March 30 2026", "Europe/Berlin", "270.5 hours"),
    ("days until March 30 2026 3pm", "Europe/Berlin", "11.9375 days"), ("days in March 2026", "Europe/Berlin", "31 days"),
    ("hours in March 2026", "Europe/Berlin", "744 hours"), ("hours in Q1", "Europe/Berlin", "2,159 hours"),
    ("hours until March 18 2026", "Europe/Berlin", "-16.5 hours"), ("hours until today", "Europe/Berlin", ""),
    ("hours until March 18", "Europe/Berlin", ""), ("hours until March 18 2026", "UTC", "-15.5 hours"),
    ("now - 1.5 months", "America/New_York", "January 31, 2026 at 7:46 PM"), ("today - 0.1 years", "America/New_York", "February 9, 2026 at 11:25:04 PM"),
    ("today - 10.5 days", "America/New_York", "March 7, 2026 at 11:00 PM"), ("March 9 2026 9am - 2.5 days", "America/New_York", "March 6, 2026 at 9:00 PM"),
    ("March 9 2026 9am - 60 hours", "America/New_York", "March 6, 2026 at 8:00 PM"), ("hours until this week", "UTC", ""),
    ("April 5 2026 2:15am + 0.5 years", "Australia/Lord_Howe", "October 4, 2026 at 5:39 PM"),
    ("days until April 5 2026 2:15am", "Australia/Lord_Howe", "17.0104166667 days"),
])
func daysCountByTheWallClock(_ expression: String, _ zone: String, _ expected: String) {
    #expect(calendarValue(expression, .gregorian, zone) == expected)
}

/// A weekday at a clock is the first such weekday and clock at or after the machine's tomorrow, a day added to its start of
/// today: São Paulo's November 4 2018 starts at 1:00 AM, so its tomorrow does too, and a New York machine reads its own today
/// under a UTC calendar.
@Test(arguments: [
    ("America/Sao_Paulo", "America/Sao_Paulo", 1_541_326_269, "next monday at midnight", "2018-11-12 02:00:00"),
    ("America/Sao_Paulo", "America/Sao_Paulo", 1_541_326_269, "next monday at 1am", "2018-11-05 03:00:00"),
    ("America/New_York", "GMT", 1_773_847_800, "next thursday at 0:30am", "2026-03-26 00:30:00"),
    ("America/New_York", "GMT", 1_773_847_800, "next thursday at 8pm", "2026-03-19 20:00:00"),
    ("GMT", "America/New_York", 1_773_847_800, "next thursday at 1am Berlin", "2026-03-19 00:00:00"),
])
func matchesAWeekdayClockFromTheMachinesTomorrow(_ machine: String, _ zone: String, _ now: TimeInterval, _ expression: String, _ instant: String) {
    let result = Calculator(customization: customization(machine: machine, zone: zone, now: now)).calculate(expression)
    #expect(String(reflecting: result.evaluationResult).contains("date: \(instant) +0000"))
}

/// After a vocabulary word a minus stays on the value and a quarter-type span before it drops; after an unknown word the minus of a number
/// or a spaced percentage splits off and subtracts. A glued `%` keeps its minus. A day range is a timespan and subtracts.
@Test(arguments: [
    ("Q1 in -4 %", "-4%"), ("next quarter with -4 %", "-4%"), ("Q4 or -4 percent + 1", "96%"), ("Q1 the -4 percent", "-4%"),
    ("Q1 in -4", "-4"), ("Q1 2025 of - 4", "-4"), ("Q1 in -4%", "-4%"), ("Q1 foo -4%", "-4%"),
    ("Q1 foo -4 %", "12 weeks 2 days 9 hours 36 min"), ("Q1 is -4 percent", "12 weeks 2 days 9 hours 36 min"), ("Q1 foo -4", "86 days"),
    ("Q1 in +4 %", "13 weeks 2 days 14 hours 24 min"), ("March 12-14 in -4 %", "1 day 22 hours 4 min 48 s"), ("this week foo -4 %", "-0.04"),
])
func minusAfterAWordFollowingASpan(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// With units off a qualified period is no date; a weekday of next week still is.
@Test(arguments: [("this week", ""), ("next year", ""), ("this week foo -4 %", "-4%"), ("days until next year", ""), ("Monday next week", "March 23")])
func qualifiedPeriodsNeedUnits(_ expression: String, _ expected: String) {
    var unitsOff = customization()
    unitsOff.featureFlags.units = false
    #expect(Calculator(customization: unitsOff).calculate(expression).stringValue == expected)
}

/// A negated 0 starts an hour range as 0 does; another negated hour starts none.
@Test(arguments: [
    ("-0 - 5pm Tokyo", "-8 hours"), ("-00 - 5pm Tokyo", "-8 hours"), ("- 0 - 5pm Tokyo", "-8 hours"), ("-0 - 5pm", "-5 hours"),
    ("foo -0 - 5pm Tokyo + 1", "-7 hours"), ("(-0-5pm in London)", "-5 hours"), ("-0 to 5am", "0"), ("-2 - 5pm Tokyo", "-2"),
])
func aNegatedZeroStartsAnHourRange(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A conversion of an operation a written date ends, the date only dropping out, voids the line; a zone conversion, a boolean on the left,
/// a bracketed date and a later operation do not.
@Test(arguments: [
    ("5 + 5pm in kg", ""), ("$5 + 5pm in EUR", ""), ("5 + 1 + 5pm in kg", ""), ("(5 + 5pm in kg) + 1", ""), ("5 + 5pm to hex", ""),
    ("- -2-5pm in kg", ""), ("-3 - 5pm in hours", ""), ("5 + 5pm in Tokyo", "10:00 PM"), ("true + 5pm in kg", "true"), ("5 * (5pm) in kg", "5 kg"),
    ("5 + 5pm + 1 in kg", ""), ("3 - 5pm in hours", "2 hours"),
])
func aConversionOfADroppedDateVoidsTheLine(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// An ISO offset of either width whose minutes a unit took is no part of the date, and a time with seconds that makes no ISO date is a lap
/// time after the date and `T`.
@Test(arguments: [
    ("2026-03-01T10:00:00+05:30 kg", ""), ("2026-03-01T10:00:00+5:30 kg", ""), ("2026-03-01T10:00:00+05:30 $", ""),
    ("2026-03-01T10:00:00+05:30 hours", "2026-03-01T15:30:00Z"), ("2026-03-01T10:00:00+5:30 hours", "2026-03-01T15:30:00Z"),
    ("2026-03-01T10:00:00+05:30 kg + 1", "31 kg"), ("2026-03-01T10:00:00Z kg", "2026-03-01T10:00:00Z"),
    ("2026-03-01T5:60:59+5:30 - 2026-03-01T00:00:00Z", ""), ("2026-03-01T5:60:59+05:30 - 2026-03-01T00:00:00Z", ""),
    ("2026-03-01T10:60:0+0:00", "11:00:00"), ("2026-03-01T05:59:60+05:30", "11:30:00"), ("2026-03-01T25:00:00", "25:00:00"),
    ("2026-03-01T1:60:0+1:30 + 1 day", "27:30:00"), ("5:30 - 2026-03-01T00:00:00Z", "2026-03-01T00:00:00Z"),
    ("2026-03-01T10:00:00Zfoo", "2026-03-01T10:00:00Z"), ("2026-03-01T1:0:0Zfoo", "2026-03-01T01:00:00Z"),
    ("2026-03-01T10:00:00Zfoo + 1 day", "2026-03-02T10:00:00Z"), ("2026-03-01T10:00:00Zfoo -3", ""),
])
func isoOffsetsFollowOneGrammar(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A reversed span prints as its empty interval at now in the offset now has, not the span start's.
@Test(arguments: [
    ("Q1 - 1 year", "America/New_York", "11:30\u{202F}AM ()"), ("Q1 - 1 year 2 months", "America/St_Johns", "1:00\u{202F}PM ()"),
    ("Q3 - 1 year", "Australia/Sydney", "2:30\u{202F}AM ()"), ("Q3 - 1 year", "Europe/London", "3:30\u{202F}PM ()"), ("Q1 - 1 year", "GMT", "3:30\u{202F}PM ()"),
])
func aReversedSpanPrintsNowInNowsOffset(_ expression: String, _ zone: String, _ expected: String) {
    #expect(value(expression, machine: zone, calendar: zone) == expected)
}

/// Each once settled something anew from the rest of the line at every token (`Q1 ` x13,000 took 95 s in release).
@Test(.serialized, arguments: [("Q1 ", 250), ("Q1 foo ", 250), ("g ", 2000)])
func repeatedQuartersAndUnitsCalculateInLinearTime(_ word: String, _ count: Int) {
    func duration(_ count: Int) -> Duration {
        let expression = String(repeating: word, count: count)
        return (0..<3).map { _ in calculationCPUTime(expression) }.min()!
    }
    let short = duration(count), long = duration(count * 8)
    // 8x the length: linear is 8x the time, quadratic 64x.
    #expect(long < short * 16)
}

/// Workdays taken from a date land on a workday and never count the start day.
@Test(arguments: [
    ("March 5 2024 - 2 workdays", "March 1, 2024"), ("March 4 2024 - 1 workday", "March 1, 2024"), ("March 3 2024 - 1 workday", "March 1, 2024"),
    ("March 9 2024 - 1 workday", "March 8, 2024"), ("March 11 2024 - 6 workdays", "March 1, 2024"), ("2 workdays before March 5 2024", "March 1, 2024"),
    ("3 workdays ago", "March 13"), ("March 5 2024 - 1 week 2 workdays", "March 1, 2024"),
    ("March 6 2024 - 1 workday", "March 5, 2024"), ("March 6 2024 - 0 workdays", "March 6, 2024"), ("March 1 2024 + 1 workday", "March 4, 2024"),
    ("March 6 2024 - 1.5 workdays", "March 4, 2024 at 9:36 AM"), ("today - 1 workday", "March 17"),
])
func workdaysTakenFromADateLandOnWorkdays(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// The time in one zone less the time in another is the first offset less the second; `to` still counts from the first.
@Test(arguments: [
    ("time in Tokyo - time in London", "9 hours"), ("time in London - time in Tokyo", "-9 hours"), ("New York time - London time", "-4 hours"),
    ("time in Paris - time in Paris", "0 hours"), ("time in Tokyo to time in London", "-9 hours"), ("time difference between Tokyo and London", "-9 hours"),
])
func zoneTimesSubtractInWrittenOrder(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// Yesterday starts at midnight as every other day does.
@Test(arguments: [
    ("yesterday to today", "1 day"), ("yesterday to tomorrow", "2 days"), ("today - yesterday", "1 day"), ("yesterday - today", "1 day"),
    ("yesterday to 5pm", "1 day 17 hours"), ("yesterday until today", "1 day"), ("yesterday to now", "1 day 15 hours 30 min"),
    ("yesterday to March 20", "3 days"), ("March 1 to yesterday", "2 weeks 2 days"), ("days between March 1 and yesterday", "16 days"),
    ("tomorrow to yesterday", "2 days"),
    ("yesterday to yesterday", "0 days"), ("yesterday through today", "2 days"), ("days since yesterday", "1 day"), ("yesterday to 23", "6 days"),
    ("5pm - yesterday", "1 day 5 hours"), ("today to tomorrow", "1 day"),
])
func yesterdayCountsFromItsStart(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// `to` between quarters runs from start to start, as `-` does.
@Test(arguments: [
    ("Q1 2024 to Q3 2024", "6 months"), ("Q1 2024 to Q2 2024", "3 months"), ("Q3 2024 to Q1 2024", "6 months"), ("Q4 2024 to Q1 2025", "3 months"),
    ("Q1 to Q3", "6 months"), ("Q1 2024 until Q3 2024", "6 months"), ("Q1 2024 to Q3 2024 in days", "182 days"), ("Q1 2024 to Q1 2024", "0 months"),
    ("Q1 2024 - Q3 2024", "6 months"), ("Q1 2024 + Q1 2024", "26 weeks"), ("March 4 2024 to Q3 2024", "March 4, 2024"),
])
func quartersCountFromStartToStart(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A number moves a date by days and a clock by hours, whole or not, on either side of a plus.
@Test(arguments: [
    ("March 4 2024 + 2.5", "March 7, 2024 at 12:00 AM"), ("today + 2.5", "March 21, 2026 at 12:00 AM"), ("today - 2.5", "March 16, 2026 at 12:00 AM"),
    ("5pm + 2.5", "7:30 PM"), ("2025-03-03 + 2.5", "March 6, 2025 at 12:00 AM"), ("1 + March 4 2024", "March 5, 2024"), ("1 + today", "March 19"),
    ("3 + 5pm", "8:00 PM"), ("2.5 + March 4 2024", "March 7, 2024 at 12:00 AM"), ("1/2 + 5pm", "5:30 PM"), ("1 + 2 + today", "March 21"),
    ("1 + (today in UTC)", "March 19"),
    ("March 4 2024 + 1", "March 5, 2024"), ("5pm - 2.5", "10 hours"), ("today - -2.5", ""), ("1 - today", "1"), ("2 * today", "2"), ("10% + today", "10%"),
    ("$5 + today", "$5.00"), ("1 + March", "1"), ("5 + 2025-03-03", "2,024"), ("2025-03-03 * 2", "2,016"), ("2 days + today", "March 20"),
])
func numbersMoveDatesOnEitherSideOfAPlus(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A clock an amount moved is the instant it holds to a difference.
@Test(arguments: [
    ("5pm + 10 hours - 4pm", "11 hours"), ("5pm + 1 hour - monday", "4 days 18 hours"), ("today - (5pm - 20 hours)", "15 hours"),
    ("5pm - monday", "4 days 7 hours"), ("10 + 5pm - 5pm", "10 hours"), ("10 + 5pm - 5pm - 2", "8"),
])
func movedClocksSubtractAsStored(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// Two dates or times of day have no sum; a time written `H:MM` still adds as a length of time.
@Test(arguments: [
    ("5pm + 1am", ""), ("March 4 2024 + March 5 2024", ""), ("today + tomorrow", ""), ("today + 5pm", ""), ("(5pm + 1am) + 3", ""),
    ("5pm + 3pm + 1 hour", ""), ("time in Tokyo + 5pm", ""),
    ("4:30 + 5pm", "9:30 PM"), ("5pm + 4:30", "9:30 PM"), ("4:30 + 0:45", "5 hours 15 min"), ("4:30 + 0:45 + 1 hour", "6 hours 15 min"),
    ("5pm + 1 hour", "6:00 PM"), ("5pm + 1:30:00", "6:30 PM"), ("today + 2 days", "March 20"), ("5pm - 1am", "16 hours"), ("5pm 3pm", "3:00 PM"),
])
func datesHaveNoSum(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A date with a year steps back by a number after a spaced minus.
@Test(arguments: [
    ("March 4 2024 - 1", "March 3, 2024"), ("March 4 2024 - 4", "February 29, 2024"), ("March 4 2024 - 10", "February 23, 2024"),
    ("March 4 2024 - 1.5", "March 3, 2024 at 12:00 AM"), ("4 March 2024 - 1", "March 3, 2024"), ("March 4, 2024 - 1", "March 3, 2024"),
    ("12/25/2024 - 1", "December 24, 2024"), ("2024-03-04 - 1", "March 3, 2024"), ("March 4 2024 5pm - 1", "March 3, 2024 at 5:00 PM"),
    ("Monday March 4 2024 - 1", "Sunday, March 3, 2024"), ("March 4 2024 - 10 - 1", "February 22, 2024"), ("March 4 2024 - 1 + 1", "March 4, 2024"),
    ("March 4 2024 - 40", "January 24, 2024"), ("March 4 2024-10", "6 days"), ("March 4 2024 -10", "6 days"), ("March 4-10", "6 days"),
    ("March 4 - 10", "6 days"), ("March 4 - 1", "4 weeks"), ("4 - 10 March 2024", "6 days"), ("March 4 2024 to 10", "6 days"),
    ("March 3 2023 - 4, 2024", "1 day"), ("today - 1", "March 17"), ("today 5pm - 10", "3 weeks 2 days"), ("March 4 2024 - March 1 2024", "3 days"),
])
func datesWithAYearStepBackByANumber(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// `YYYY-MM-DD` is a date in any year a date can have.
@Test(arguments: [
    ("1500-03-03", "March 3, 1500"), ("1899-12-31", "December 31, 1899"), ("0999-12-10", "December 10, 999"), ("3001-01-01", "January 1, 3001"),
    ("5000-01-01", "January 1, 5000"), ("1500-03-03 5pm", "March 3, 1500 at 5:00 PM"), ("1899-12-31 + 1", "January 1, 1900"),
    ("1899-12-31 - 1 day", "December 30, 1899"), ("1899-12-01 to 1899-12-31", "4 weeks 2 days"), ("foo 1500-03-03", "March 3, 1500"),
    ("x = 1500-03-03", "March 3, 1500"),
    ("5001-01-01", "4,999"), ("9999-12-31", "9,956"), ("1500-3-3", "1,494"), ("1500/03/03", "166.6666666667"), ("01-01-1500", "-1,500"),
    ("5 + 1500-03-03", "1,499"), ("1500-03-03 * 2", "1,491"), ("1500-03-03 5", "1,494"), ("$1500-03-03", "$1,494.00"), ("1500-03-03-4", "1,490"),
    ("4-1500-03-03", "-1,502"), ("1500 - 03 - 03", "1,494"), ("1500-10", "1,490"), ("555-1234-5678", "-6,357"), ("2025-02-10-3", "2,010"),
])
func dashedDatesReadInAnyYear(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// A date with a four-digit year whose month lacks its day has no answer. One that is numbers beside a value as a real date is, or whose
/// month or day is no month or day, still does.
@Test(arguments: [
    ("2025-02-30", ""), ("2024-02-30", ""), ("1500-02-30", ""), ("2025/02/30", ""), ("02/30/2024", ""), ("30/02/2024", ""), ("02-30-2024", ""),
    ("Feb 30 2024", ""), ("February 30, 2024", ""), ("30 Feb 2024", ""), ("30th of February 2024", ""), ("2024 Feb 30", ""), ("Feb 29 2025", ""),
    ("April 31 2024", ""), ("Feb 30 2024 5pm", ""), ("5pm Feb 30 2024", ""), ("5pm on Feb 30 2024", ""), ("Feb 30 2024 + 1", ""),
    ("Feb 30 2024 + 1 day", ""), ("2025-02-30 + 1 day", ""), ("(2025-02-30) + 1 day", ""), ("Feb 30 2024 * 2", ""), ("3 days after Feb 30 2024", ""),
    ("days until 2025-02-30", ""), ("March 1 2024 to 2025-02-30", ""), ("foo 2025-02-30", ""), ("x = 2025-02-30", ""),
    ("paid $5 on Feb 30 2024", "$5.00"), ("Feb 30 2024 5 kg", "5 kg"), ("Feb 30 2024 3 days", "3 days"), ("5 + 2025-02-30", "1,998"),
    ("2025-02-30 * 2", "1,963"), ("2025-02-30 5", "1,993"), ("2025-02-30-1", "1,992"), ("2024-13-45", "1,966"), ("2025-02-32", "1,991"),
    ("2025-00-10", "2,015"), ("2025-2-30", "1,993"), ("02/30/24", "0.0027777778"), ("Feb 30", "30"), ("Feb 30 24", "24"), ("Feb 32 2024", "2,024"),
    ("Feb 29 2024", "February 29, 2024"), ("2/30 + 2 days", "March 4"), ("9999-02-30", "9,967"), ("5pm PST Feb 30 2024", ""),
])
func datesTheirMonthLacksHaveNoAnswer(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// `M/D/YYYY` is a date with a year from 1900 to 2100 however its month and day are padded, and arithmetic wherever `MM/DD/YYYY` is, before
/// a unit and in a chain.
@Test(arguments: [
    ("1/1/2024", "January 1, 2024"), ("3/4/2024", "March 4, 2024"), ("12/1/2024", "December 1, 2024"), ("9/09/2024", "September 9, 2024"),
    ("13/1/2024", "January 13, 2024"), ("1/13/2024", "January 13, 2024"), ("10/5/2000", "October 5, 2000"), ("1/1/1900", "January 1, 1900"),
    ("1/1/2100", "January 1, 2100"), ("1/1/2024 + 1", "January 2, 2024"), ("1/1/2024 - 1", "December 31, 2023"),
    ("1/1/2024 5pm", "January 1, 2024 at 5:00 PM"), ("1/1/2024 to 3/1/2024", "2 months"), ("(1/1/2024)", "January 1, 2024"),
    ("foo 1/1/2024", "January 1, 2024"), ("2/30/2024", ""), ("9/31/2026 to timestamp", ""),
    ("1/1/1899", "0.0005265929"), ("1/1/2101", "0.0004759638"), ("1/1/24", "0.0416666667"), ("10/5/2", "1"), ("100/5/2000", "0.01"),
    ("13/13/2024", "0.0004940711"), ("32/1/2024", "0.0158102767"), ("1 / 1 / 2024", "0.0004940711"), ("1/1/2024/2", "0.0002470356"),
    ("2/1/1/2024", "0.0009881423"), ("1/1/2024 kg", "2,024/kg"), ("1/1/2024%", "0.0494071146"), ("$1/1/2024", "$0.0004940711"),
    ("5 + 1/1/2024", "5.0004940711"), ("10/5/2000 * 5", "0.005"), ("5 / 1/1/2024", "0.0024703557"), ("1/1/2024 5", "0.0004940711"),
    ("1-1-2024", "-2,024"), ("2024/1/1", "2,024"), ("555/123/4567", "0.0009879998"),
])
func slashDatesNeedNoPadding(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

/// Day and month in the locale's order, as `03/04/2024` reads them.
@Test(arguments: [("en_US", "March 4, 2024", "January 13, 2024"), ("en_GB", "3 April 2024", "0.0000380055"), ("en_IN", "3 April 2024", "0.0000380055")])
func unpaddedSlashDatesFollowTheLocale(_ identifier: String, _ either: String, _ monthFirst: String) {
    let calculator = Calculator(customization: customization().convertTo(locale: Locale(identifier: identifier)))
    #expect(["3/4/2024", "03/04/2024"].map { calculator.calculate($0).stringValue } == [either, either])
    #expect(["1/13/2024", "01/13/2024"].map { calculator.calculate($0).stringValue } == [monthFirst, monthFirst])
}

@Test(arguments: [
    ("2 h 30 min + 0:45", "3 hours 15 min"), ("2 h 30 min - 1:30", "1 hour"), ("1 hour 20 minutes - 1:30", "-10 min"), ("1:30 + 1:30 + 1:30", "4 hours 30 min"),
    ("1:30 + 1:30 + 1:30 + 1:30", "6 hours"), ("3 days + 90 min + 0:45", "3 days 2 hours 15 min"), ("(9am to 5pm) - 0:30", "7 hours 30 min"), ("2 h 30 min + 1:30 + 3 days", "3 days 4 hours"), ("3h11m - 3:11", "0 hours"), ("1h30m - 1:30", "0 hours"),
    ("2 hours + 0:45", "2:45 AM"), ("90 min + 90 min + 0:45", "3:45 AM"), ("0:45 + 2 h 30 min", "3:15 AM"), ("1:30 - 0:45 - 0:15", "1:00 AM"),
    ("5pm + 1am", ""), ("1:30 + 1:30 + 5pm", "8:00 PM"), ("2 h 30 min + noon", "2:30 PM"), ("1h30m + 9:30am", "11:00 AM"), ("1:30 + noon", "1:30 PM"), ("1 week 2 days + March 3", "March 12"), ("2 h 30 min - noon", ""),
])
func readsHoursAndMinutesAfterATimespanAsALength(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("2:15:30 / 90 min", "1.5055555556"), ("90 min / 2:15:30", "0.6642066421"), ("2:15:30 / 2 h 30 min", "0.9033333333"), ("2:15:30 / 90 min * 2", "3.0111111111"),
    ("1 hour 20 minutes / 1h30m", "0.8888888889"), ("(9am to 5pm) / 1h30m", "5.3333333333"), ("2 days 3 hours per 1h30m", "34"), ("2:15:30 / 1:30", ""),
])
func dividesDurationsIntoANumber(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("2 1/2 + 2 weeks", "4.5 weeks"), ("2 1/2 minus 3 days", "-0.5 days"), ("10 1/2 + 2 weeks", "12.5 weeks"),
    ("1/2 + 3 days", "January 5"), ("lunch 1/2 + 3 days", "January 5"), ("3 days + 1/2 + 3 days", "January 8"), ("5, 1/2 + 3 days", "January 5"),
])
func keepsAFractionAfterANumberFromBeingADate(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}

@Test(arguments: [
    ("March 4 to 25 December", "9 months 3 weeks"), ("4 March - 12 April", "1 month 1 week 1 day"), ("March 4-12 April", "1 month 1 week 1 day"), ("March 4 2026 to 25 Dec 2026", "9 months 3 weeks"),
    ("March 4 to 12/25/2024", "1 year 2 months 1 week"), ("March 4 2024 to 12/25/2024", "9 months 3 weeks"), ("days from March 4 to 25 December", "296 days"), ("5pm - 2 1/2", "2:30 PM"),
    ("March 4 - 2 1/2", "March 2, 2026 at 12:00 AM"), ("noon to 23 1/2", "23.5"),
    ("March 4 to 10", "6 days"), ("March 4 to 10 March", "6 days"), ("March 4 - 10", "6 days"), ("March 3-4, 2024", "1 day"), ("March 4 to 12 / 2", "4 days"), ("5pm - 1/2", "4 hours"),
])
func endsADayRangeAtTheNextDate(_ expression: String, _ expected: String) {
    #expect(value(expression) == expected)
}
