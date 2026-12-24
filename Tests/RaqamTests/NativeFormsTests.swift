import Foundation
import Testing
@testable import Raqam

@Suite struct NativeFormsTests {
    /// The answer at March 18, 2026 3:30 PM GMT, with plain spaces.
    private func value(_ line: String, _ locale: String) -> String {
        var calendar = Locale(identifier: locale).calendar
        calendar.timeZone = TimeZone(identifier: "GMT")!
        var customization = EngineCustomization.standardWith(locale: Locale(identifier: locale), calendar: calendar)
        customization.featureFlags.variableDeclarations = true
        customization.machineTimeZoneOverride = TimeZone(identifier: "GMT")!
        customization.clock = { Date(timeIntervalSince1970: 1_773_847_800) }
        let language = StaticResources.language(of: customization.locale)
        return StaticResources.$taskLanguage.withValue(language) {
            Calculator(customization: customization).calculate(line).stringValue.replacing(/[\u{A0}\u{202F}]/, with: " ")
        }
    }

    @Test(arguments: [
        ("ja_JP", "5万円", "¥50,000"), ("ja_JP", "3億5000万", "350M"), ("ja_JP", "2千5百万", "25M"), ("ja_JP", "1万円 + 500円", "¥10,500"),
        ("ko_KR", "1만 5천", "15,000"), ("ko_KR", "3만 500원", "₩30,500"), ("ko_KR", "3조각", "3"),
        ("zh_Hans_CN", "5万元", "¥50,000.00"), ("zh_Hans_CN", "3亿5000万", "350百万"),
    ])
    func eastAsianScales(locale: String, line: String, expected: String) {
        #expect(value(line, locale) == expected)
    }

    @Test(arguments: [
        ("en_US", "5 grand", "5,000"), ("en_US", "five hundred grand", "500k"), ("en_US", "$5 mil", "$5M"), ("en_US", "grand total: 5", "5"),
        ("de_DE", "5 Mio. Euro", "5M €"), ("de_DE", "20 k€", "20.000,00 €"), ("fr_FR", "5 Md€", "5B €"), ("it_IT", "5mila", "5000"),
        ("ru_RU", "5 тыс. рублей", "5 000,00 ₽"),
    ])
    func scaleWords(locale: String, line: String, expected: String) {
        #expect(value(line, locale) == expected)
    }

    @Test(arguments: [
        ("ja_JP", "2024年3月3日", "2024年3月3日"), ("ja_JP", "3月3日 + 7日", "3月10日"), ("ja_JP", "3時間", "3 時間"),
        ("ko_KR", "2024년 3월 3일", "2024년 3월 3일"), ("zh_Hans_CN", "2024年3月", "2024年3月"),
        ("de_DE", "3. März 2024", "3. März 2024"), ("it_IT", "1° marzo 2024", "1 marzo 2024"), ("ru_RU", "в феврале 2024", "февраль 2024 г."),
    ])
    func dates(locale: String, line: String, expected: String) {
        #expect(value(line, locale) == expected)
    }

    @Test(arguments: [
        ("ja_JP", "15時30分", "15:30"), ("ja_JP", "午前3時", "3:00"), ("ja_JP", "明日午後3時", "明日 15:00"), ("ko_KR", "오후 3시 반", "오후 3:30"),
        ("zh_Hans_CN", "下午3点半", "15:30"), ("de_DE", "15 Uhr", "15:00"), ("de_DE", "15 Uhr 30", "15:30"), ("de_DE", "15.30 Uhr", "15:30"),
    ])
    func clockTimes(locale: String, line: String, expected: String) {
        #expect(value(line, locale) == expected)
    }
}
