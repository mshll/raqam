import Foundation
import Testing
@testable import Raqam

private final class FixedRates: CurrencyRateProvider {
    func rateFor(request: CurrencyRateRequest) -> Decimal? { ["USD": 1, "EUR": Decimal(string: "0.9")!, "GBP": Decimal(string: "0.8")!, "JPY": 150, "CNY": Decimal(string: "7.2")!][request.toCurrency] }
}

private func answer(_ line: String, _ language: String) -> String {
    let locale = Locale(identifier: locales[language]!)
    var calendar = locale.calendar
    calendar.timeZone = TimeZone(identifier: "GMT")!
    var customization = EngineCustomization.standardWith(locale: locale, calendar: calendar)
    customization.currencyRateProvider = FixedRates()
    customization.clock = { Date(timeIntervalSince1970: 1_773_847_800) }
    customization.machineTimeZoneOverride = calendar.timeZone
    return StaticResources.$taskLanguage.withValue(language) { Calculator(customization: customization).calculate(line).stringValue }
}

private let locales = ["en": "en_US", "de": "de_DE", "fr": "fr_FR", "es": "es_ES", "it": "it_IT", "ru": "ru_RU", "ja": "ja_JP", "ko": "ko_KR", "zh-Hans": "zh_Hans_CN"]

@Test(arguments: [
    ("de", "ein Drittel von 90", "30"), ("de", "eine halbe Stunde in Minuten", "30 min"), ("de", "zweieinhalb Stunden in Minuten", "150 min"),
    ("de", "5 zum Quadrat", "25"), ("fr", "deux tiers de 90", "60"), ("fr", "2 heures et demie en minutes", "150 min"),
    ("fr", "un quart d'heure en minutes", "15 min"), ("fr", "5 au carré", "25"), ("es", "dos tercios de 90", "60"),
    ("es", "media hora en minutos", "30 min"), ("es", "una hora y media en minutos", "90 min"), ("es", "media de 3, 5 y 10", "6"),
    ("it", "un terzo di 90", "30"), ("it", "mezz'ora in minuti", "30 min"), ("it", "il doppio di 45", "90"), ("ru", "две трети от 90", "60"),
    ("ru", "полчаса в минутах", "30 мин"), ("ru", "2 с половиной часа в минутах", "150 мин"), ("ja", "90の3分の1", "30"), ("ja", "5の2乗", "25"),
    ("ja", "3時間半", "3.5 時間"), ("ja", "1000円の3割引", "¥700"), ("zh-Hans", "50的百分之20", "10"), ("zh-Hans", "100元打8折", "¥80.00"), ("zh-Hans", "5加3", "8"),
    ("zh-Hans", "3个半小时", "3.5 小时"), ("ko", "90의 3분의 1", "30"), ("ko", "3시간 반을 분으로", "210 분"),
])
func spokenFractionsHalvesAndPowers(_ language: String, _ line: String, _ expected: String) {
    #expect(answer(line, language) == expected)
}

@Test(arguments: [
    ("ja", "クリスマスまで何日", "282 日"), ("ja", "100ユーロは何円", "¥16,667"), ("ja", "日本時間", "0:30"), ("ja", "三日後", "3月21日"), ("ja", "日本の人口", ""),
    ("zh-Hans", "100美元多少人民币", "¥720.00"), ("zh-Hans", "成都的时间", "23:30"), ("zh-Hans", "一百美元等于多少人民币", "¥720.00"), ("zh-Hans", "加拿大时间", "11:30"),
    ("ko", "서울시간", "오전 12:30"),
])
func gluedWordsAreCutWhereAllOfThemAreKnown(_ language: String, _ line: String, _ expected: String) {
    #expect(answer(line, language) == expected)
}

@Test(arguments: [
    ("ja", "3週間後", "4月8日"), ("ja", "3週間前", "2月25日"), ("ja", "2026-03-14の3週間後", "4月4日"), ("zh-Hans", "3周前", "2月25日"), ("zh-Hans", "3天后", "3月21日"),
    ("ko", "3주 전", "2월 25일"), ("ko", "2026-03-14의 3주 후", "4월 4일"),
])
func aSpanBeforeNowOrFromNow(_ language: String, _ line: String, _ expected: String) {
    #expect(answer(line, language) == expected)
}

@Test(arguments: [
    ("en", "days left in the month", "13 days"), ("en", "days left in this week", "3 days"), ("en", "workdays left in the quarter", "10 workdays"),
    ("en", "end of the month", "March 31"), ("en", "start of next year", "January 1, 2027"), ("en", "days until the end of the month", "13 days"),
    ("en", "days in next month", "30 days"), ("en", "last day of february 2028", "February 29, 2028"), ("en", "end of the line", ""),
])
func periodsThatHoldNow(_ language: String, _ line: String, _ expected: String) {
    #expect(answer(line, language) == expected)
}

@Test(arguments: [
    ("en", "5 km -> m", "5,000 m"), ("en", "$5 -> eur", "€4.50"), ("en", "5 -> 3", "false"), ("en", "$20 an hour for 8 hours", "$160.00"),
    ("en", "$5 an ounce", "$5.00/oz"), ("en", "add up 10, 20, 60", "90"), ("en", "time in Tokyo in 3 hours", "3:30 AM"),
    ("en", "UK tax on £50000", "£7,486.00"),
])
func arrowsRatesAndLists(_ language: String, _ line: String, _ expected: String) {
    #expect(answer(line, language) == expected)
}

@Test(arguments: [
    ("en", "the day after tomorrow", "March 20"), ("en", "day before yesterday", "March 16"), ("en", "days until the day after tomorrow", "2 days"),
    ("en", "next week friday", "March 27"), ("en", "friday of next week", "March 27"), ("en", "days until the next friday", "2 days"),
    ("de", "übermorgen", "20. März"), ("de", "nächste Woche", "25. März"), ("de", "Freitag nächster Woche", "27. März"), ("de", "letzter Monat", "Februar"),
    ("es", "pasado mañana", "20 de marzo"), ("es", "viernes próximo", "20 de marzo"), ("es", "el viernes que viene", "20 de marzo"), ("es", "el mes que viene", "abril"),
    ("es", "el viernes de la próxima semana", "27 de marzo"), ("fr", "après-demain", "20 mars"), ("fr", "vendredi dernier", "13 mars"),
    ("fr", "la semaine prochaine", "25 mars"), ("fr", "l'année dernière", "2025"), ("it", "dopodomani", "20 marzo"), ("it", "venerdì scorso", "13 marzo"),
    ("it", "l'anno prossimo", "2027"), ("ru", "послезавтра", "20 марта"), ("ru", "в следующую пятницу", "20 марта"), ("ru", "в прошлом месяце", "февраль"),
    ("ja", "明後日", "3月20日"), ("ja", "来週の金曜日", "3月27日"), ("ja", "来週の金曜日まで何日", "9 日"), ("ko", "모레", "3월 20일"), ("ko", "다음 주 금요일", "3월 27일"),
    ("zh-Hans", "后天", "3月20日"), ("zh-Hans", "上周五", "3月13日"), ("zh-Hans", "下周五", "3月27日"), ("zh-Hans", "下周日", "3月29日"), ("zh-Hans", "离下周五还有几天", "9 天"),
])
func daysWeeksAndMonthsBesideNow(_ language: String, _ line: String, _ expected: String) {
    #expect(answer(line, language) == expected)
}

@Test(arguments: [("9:00 Uhr + 8 Stunden", "17:00"), ("9:30 Uhr", "09:30"), ("9 Uhr 30", "09:30")])
func aColonTimeBeforeUhrIsAClock(_ line: String, _ expected: String) {
    #expect(answer(line, "de") == expected)
}

@Test(arguments: [
    ("en", "$500 at 7% per year for 10 years", "$983.58"), ("en", "$500 at 7% a year for 10 years", "$983.58"),
    ("en", "$500 at 7% p.a. for 10 years", "$983.58"), ("en", "$500 growing 7% annually for 10 years", "$983.58"),
    ("en", "$500 at 1% per month for 2 years", "$634.87"), ("en", "$1000 decreasing by 5% per year for 3 years", "$857.38"),
    ("en", "500 increasing by 2% a year for 5 years", "552.0404016"), ("en", "monthly payment on $200000 at 6% per year for 30 years", "$1,199.10"),
    ("en", "interest on $500 at 7% a year for 10 years", "$483.58"), ("en", "$500 at 7% per year", "$35.00/year"),
    ("en", "7% per year for 10 years", "70%"), ("en", "$1000 + 5% a year for 3 years", "$1,150.00"),
    ("de", "500 € zu 7 % pro Jahr für 10 Jahre", "983,58 €"), ("de", "500 € zu 7 % p. a. für 10 Jahre", "983,58 €"),
    ("de", "monatliche Rate auf 200.000 € mit 6 % pro Jahr über 30 Jahre", "1.199,10 €"), ("fr", "1000 € à 7 % par an pendant 10 ans", "1 967,15 €"),
    ("fr", "mensualité pour 200000 € à 6% par an sur 30 ans", "1 199,10 €"), ("fr", "5 once en g", "141,747615625 g"),
    ("es", "1000 € al 7% por año durante 10 años", "1967,15 €"), ("es", "3 metros por 2 metros", "6 m²"), ("es", "(2+3) por 4", "20"),
    ("es", "120 km por hora", "120 km/hora"), ("it", "rata mensile su 200000 € al 6% annuo in 30 anni", "1199,10 €"), ("it", "3 m per 2 m", "6 m²"),
    ("ru", "2 м * 3 м", "6 м²"),
    ("en", "download 500 MB at 1 MB/s", "8 min 20 s"), ("fr", "télécharger 4 Go à 100 Mbit/s", "5 min 20 s"),
])
func ratesOverTimeAndWordsBetweenNumbers(_ language: String, _ line: String, _ expected: String) {
    #expect(answer(line, language).replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{A0}", with: " ") == expected)
}

@Test(arguments: [
    ("en", "end of 2027", "December 31, 2027"), ("en", "start of 2027", "January 1, 2027"), ("en", "end of april 2027", "April 30, 2027"),
    ("en", "end of month", "March 31"), ("en", "days until end of 2027", "653 days"), ("de", "Ende April", "30. April"),
    ("de", "Ende des Monats", "31. März"), ("de", "Monatsende", "31. März"), ("de", "Ende 2027", "31. Dezember 2027"),
    ("de", "Ende nächsten Monats", "30. April"), ("de", "runde 7,6", "8"), ("fr", "fin avril", "30 avril"), ("fr", "fin du mois", "31 mars"),
    ("fr", "fin de l'année", "31 décembre"), ("fr", "arrondir 7,6", "8"), ("es", "fin de mes", "31 de marzo"),
    ("es", "principios de mayo", "1 de mayo"), ("es", "final del año", "31 de diciembre"), ("es", "redondear 7,6", "8"),
    ("it", "fine mese", "31 marzo"), ("it", "fine dell'anno", "31 dicembre"), ("it", "arrotonda 7,6", "8"),
    ("it", "30 € per settimana", "30,00 €/settimana"), ("ru", "конец месяца", "31 марта"), ("ru", "начало мая", "1 мая"),
    ("ru", "конец года", "31 декабря"), ("ru", "округлить 7,6", "8"), ("ja", "月末", "3月31日"), ("ja", "来月末", "4月30日"), ("ja", "4月末", "4月30日"),
    ("ja", "年末", "12月31日"), ("ja", "100円、200円の平均", "¥150"), ("ko", "월말", "3월 31일"), ("ko", "4월 말", "4월 30일"), ("ko", "다음 달 말", "4월 30일"),
    ("zh-Hans", "月底", "3月31日"), ("zh-Hans", "下月底", "4月30日"), ("zh-Hans", "4月底", "4月30日"), ("zh-Hans", "2027年底", "2027年12月31日"),
    ("en", "end of 5", "5"), ("de", "am Ende bleiben 20 €", "20,00 €"), ("es", "fin de semana 200 €", "200,00 €"), ("ko", "올해 몇 번째 날", "77"),
])
func startsAndEndsOfPeriods(_ language: String, _ line: String, _ expected: String) {
    #expect(answer(line, language).replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{A0}", with: " ") == expected)
}

@Test(arguments: [
    ("de", "erstes Quartal 2024", "Q1 2024"), ("de", "2. Quartal 2024", "Q2 2024"), ("fr", "deuxième trimestre 2024", "Q2 2024"), ("fr", "1er trimestre 2024", "Q1 2024"),
    ("es", "segundo trimestre de 2024", "Q2 2024"), ("it", "quarto trimestre 2024", "Q4 2024"), ("ru", "1 квартал 2024 года", "Q1 2024"), ("ru", "3-й квартал 2024", "Q3 2024"),
    ("ru", "5 марта 2024 года", "5 марта 2024"), ("ru", "март 2024 г.", "март 2024"), ("ja", "2024年第1四半期", "Q1 2024"), ("ja", "第2四半期", "Q2"),
    ("ko", "2024년 3분기", "Q3 2024"), ("ko", "1분기", "Q1"), ("zh-Hans", "2024年第一季度", "Q1 2024"), ("zh-Hans", "三季度", "Q3"),
])
func quartersAndYearsInWords(_ language: String, _ line: String, _ written: String) {
    #expect(answer(line, language) == answer(written, language))
    #expect(!answer(line, language).isEmpty)
}

@Test(arguments: [("ja", "2四半期", "2"), ("ru", "2024 года", "2 024 года")])
func countsOfQuartersAndYears(_ language: String, _ line: String, _ expected: String) {
    #expect(answer(line, language).replacing("\u{A0}", with: " ") == expected)
}

@Test(arguments: [
    ("de", "von 120 auf 150 prozentuale Veränderung", "25 %"), ("es", "de 120 a 150 variación porcentual", "25 %"), ("fr", "de 120 à 150 variation en pourcentage", "25 %"),
    ("it", "da 120 a 150 variazione percentuale", "25%"), ("ru", "с 120 до 150 изменение в процентах", "25 %"), ("ja", "120から150 増加率", "25%"),
    ("ko", "120에서 150으로 퍼센트 변화", "25%"), ("zh-Hans", "从120到150百分比变化", "25%"),
])
func changesNamedAfterTheirAmounts(_ language: String, _ line: String, _ expected: String) {
    #expect(answer(line, language).replacing("\u{A0}", with: " ") == expected)
}
