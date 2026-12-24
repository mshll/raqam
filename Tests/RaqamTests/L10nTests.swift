import Foundation
import Testing
@testable import Raqam

/// Each check runs under a task-local vocabulary language, so these tests never touch the process-wide resource locale.
private func value(_ expression: String, in language: String, locale: String = "en_US") -> String {
    var calendar = Locale(identifier: locale).calendar
    calendar.timeZone = TimeZone(identifier: "GMT")!
    var customization = EngineCustomization.standardWith(locale: Locale(identifier: locale), calendar: calendar)
    customization.featureFlags.variableDeclarations = true
    customization.machineTimeZoneOverride = TimeZone(identifier: "GMT")!
    return StaticResources.$taskLanguage.withValue(language) { Calculator(customization: customization).calculate(expression).stringValue }
}

@Test func untilWordsSubtractLikeTo() {
    #expect(value("10 until 20", in: "en") == "10")
    #expect(value("5 km till 3 km", in: "en") == "-2 km")
    #expect(value("10 bis 20", in: "de") == "10")
    #expect(value("1:30.5 до 1:30.5", in: "ru") == "-29.5")
}

@Test func untilWordsBeforeABareYearStayWords() {
    #expect(value("zeit von (1) bis 2000 bei 5% alle year", in: "de") == "5%")
    #expect(value("10 until 2000", in: "en") == "10")
    #expect(value("10 to 2000", in: "en") == "1,990")
    #expect(value("10 до 20", in: "ru") == "10")
}

@Test func untilWordsBetweenTwoDatesKeepBothDates() {
    #expect(value("now まで 5pm", in: "ja") == "")
    #expect(value("5pm まで now", in: "ja") == "")
    #expect(value("today 直到 christmas", in: "zh-Hans") == "")
    #expect(value("now まで 5", in: "ja") == "5")
}

@Test func unitPluralsFollowTheFormattingLanguageRules() {
    #expect(value("5 hours", in: "ru", locale: "ru_RU") == "5 часов")
    #expect(value("21 hours", in: "ru", locale: "ru_RU") == "21 час")
    #expect(value("5 hours", in: "ru", locale: "pl_PL") == "5 часа")
    #expect(value("5 hours", in: "ru") == "5 часа")
    #expect(value("0 hours", in: "fr", locale: "fr_FR") == "0 heure")
    #expect(value("1,5 hours", in: "fr", locale: "fr_FR") == "1,5 heures")
    #expect(value("1 hours", in: "en", locale: "ja_JP") == "1 hours")
}

@Test func unitPhrasesWithAPeriodNeverMatch() {
    #expect(value("5 ч. ложка in teaspoons", in: "ru") == "Error: incompatible units")
    #expect(value("5 св. год in light years", in: "ru") == "")
}

@Test func aLineOfBareUnitsIsNotMatchedAgainstFunctions() {
    #expect(value("неделя года", in: "ru") == "0.019165349 года")
    #expect(value("день недели на 2025-03-03", in: "ru") == "Monday")
}

@Test func anyDivisionWordMakesARateTarget() {
    #expect(value("30 km/h as ÷ cm", in: "en") == "00:00/cm")
    #expect(value("30 km/h als pro cm", in: "de") == "00:00/cm")
    #expect(value("30 km/h to あたり cm", in: "ja") == "00:00/cm")
}

@Test func multiWordDivisionWordsMakeRateTargets() {
    #expect(value("30 km/h as divisé par cm", in: "fr") == "00:00/cm")
    #expect(value("100 km en divisé par hour", in: "fr") == "Error: incompatible units")
    #expect(value("5 to divisé par 2", in: "fr") == "2.5")
}

@Test func divisionWordBeforeANumberStillDivides() {
    #expect(value("5 to per 2", in: "en") == "2.5")
    #expect(value("10 kg to per 2 s", in: "en") == "5 kg/s")
    #expect(value("5 als pro 2", in: "de") == "2.5")
    #expect(value("10 到 每 2", in: "zh-Hans") == "5")
}

@Test func densityFunctionsNeedTheDensityLast() {
    #expect(value("cm to px bei 326 ppi", in: "de") == "128.3464566929px")
    #expect(value("1 inch in px at 326 ppi + 1", in: "en") == "327px")
}

/// Like `value`, with a fixed clock and time zone and feature flags set by `configure`.
private func flagged(_ expression: String, in language: String, _ configure: (inout EngineFeatureFlags) -> Void) -> String {
    StaticResources.$taskLanguage.withValue(language) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "GMT")!
        calendar.locale = Locale(identifier: "en_US")
        var customization = EngineCustomization.standardWith(locale: Locale(identifier: "en_US"), calendar: calendar)
        customization.clock = { Date(timeIntervalSince1970: 1_773_847_800) }
        // Ranges decide their day on the machine calendar; pin it to GMT.
        customization.machineTimeZoneOverride = TimeZone(identifier: "GMT")!
        configure(&customization.featureFlags)
        return Calculator(customization: customization).calculate(expression).stringValue
    }
}

@Test func datespanDayCountsTakeTheResourceWord() {
    #expect(flagged("today to 23", in: "es") { $0.preserveAllParsedTokenTypes = true }.hasSuffix("(5 días)"))
    #expect(flagged("today to 23", in: "ru") { $0.preserveAllParsedTokenTypes = true }.hasSuffix("(5 дня)"))
    #expect(flagged("10pm - 3", in: "fr") { $0.preserveAllParsedTokenTypes = true }.hasSuffix("(0 jours)"))
    #expect(flagged("today to 23", in: "en") { $0.preserveAllParsedTokenTypes = true }.hasSuffix("(5 days)"))
}

@Test func moIsMonthsUnderSeeksDate() {
    #expect(flagged("3 mo", in: "fr") { $0.dateParsingOptions.seeksDate = true } == "June 18")
    #expect(flagged("3 Mo", in: "fr") { $0.dateParsingOptions.seeksDate = true } == "3 Mo")
    #expect(flagged("3 mo", in: "fr") { _ in } == "3 Mo")
}

@Test func twoUnitsWithoutAConverterWordOpenForFunctions() {
    #expect(flagged("twice an hour", in: "fr") { $0.cadenceParsing = true } == "twice per hour")
}

/// In zh, ja and ko locales a sign never joins a number a `%` follows: it is an operator on the percentage.
@Test(arguments: [
    ("-2%", "ja_JP", "-0.02"), ("foo -2%", "ja_JP", "-0.02"), ("-2 %", "ja_JP", "-0.02"), ("-2% + 1", "ja_JP", "0.98"), ("+2%", "ja_JP", "2%"),
    ("kg km & -2%", "ja_JP", ""), ("-2.5%", "zh_CN", "-0.025"), ("foo -2%", "ko_KR", "-0.02"), ("-2 percent", "ja_JP", "-2%"),
    ("5 -2%", "ja_JP", "4.9"), ("foo -2%", "en_US", "-2%"), ("kg km & -2%", "en_US", "-2%"), ("km h && -2%", "ja_JP", ""),
    ("kg mo xor -2%", "ja_JP", ""), ("5 && -2%", "ja_JP", ""), ("5 || -2%", "ja_JP", ""), ("5 & -2%", "ja_JP", ""),
    ("5 > -2%", "ja_JP", ""),
])
func aSignBeforeAPercentSignIsAnOperatorInCJKLocales(_ expression: String, _ locale: String, _ expected: String) {
    #expect(value(expression, in: "en", locale: locale) == expected)
}

@Test(arguments: [("ar_KW", "20 * 3", "٦٠"), ("ar_KW", "2000 + 1", "٢٬٠٠١"), ("fa_IR", "5 + 5", "۱۰"), ("ar_AE", "20 * 3", "60"), ("ar_KW@numbers=latn", "20 * 3", "60")])
func wholeNumbersTakeTheLocalesDigits(_ identifier: String, _ line: String, _ expected: String) {
    #expect(Calculator(customization: .standardWith(locale: Locale(identifier: identifier))).calculate(line).stringValue == expected)
}
