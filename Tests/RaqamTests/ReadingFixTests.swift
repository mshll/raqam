import Foundation
import Testing
@testable import Raqam

/// Readings worked out by hand.
private func expect(_ answers: KeyValuePairs<String, String>, sourceLocation: SourceLocation = #_sourceLocation) {
    var customization = EngineCustomization.notepad
    customization.clock = { Date(timeIntervalSince1970: 1_773_847_800) }
    let calculator = Calculator(customization: customization)
    for (expression, expected) in answers { #expect(calculator.calculate(expression).stringValue == expected, "\(expression)", sourceLocation: sourceLocation) }
}

@Test func aRepeatedScaleWordMultiplies() {
    expect([
        "3 million million": "3T", "3 thousand thousand": "3M", "3 million million million": "3e18", "million million million": "1e18",
        "1.5 million million": "1.5T", "3 hundred hundred": "30,000", "three thousand thousand": "3M", "ten thousand thousand": "10M", "one hundred thousand thousand": "100M", "3 million million + 1 million": "3.000001T",
        "$3 million million": "$3T", "3 thousand thousand kg": "3M kg", "-3 million million": "-3T",
        "2 thousand million": "2G", "one thousand thousand": "1M", "one hundred hundred": "10,000", "two hundred thousand": "200k",
        "one million two thousand": "1.002M", "3 million 2 million": "5M",
        "3 thousand and thousand": "4,000", "3 five five": "20", "3 twenty twenty": "80", "3 million one million": "4M",
    ])
}

@Test func aScaleWordTakesEveryWordBelowIt() {
    expect([
        "one million two hundred thousand": "1.2M", "two million five hundred thousand": "2.5M", "one hundred twenty three thousand": "123k",
        "five million three hundred thousand and twenty": "5.30002M", "one hundred and twenty three thousand": "123k", "twenty three thousand": "23,000",
        "two hundred and three thousand": "203k", "one hundred three thousand": "103k", "twenty five hundred": "2,500", "one thousand twenty three": "1,023",
        "nine hundred ninety nine thousand nine hundred ninety nine": "999.999k", "one million two hundred thousand three hundred forty five": "1.200345M",
        "one hundred twenty three million four hundred fifty six thousand seven hundred eighty nine": "123.456789M", "2 million 3 hundred thousand": "2.3M",
        "twelve hundred thousand": "1.2M", "1250 thousand": "1.25M", "3 million thousand": "3G", "three hundred hundred thousand": "30M", "3 thousand hundred": "300k",
        "$3 million two hundred thousand": "$3.2M", "3 million two hundred thousand kg": "3.2M kg", "-3 million two hundred thousand": "-3.2M",
        "one million two hundred thousand + 1": "1.200001M", "10 - twenty three thousand": "-22,990",
    ])
}

@Test func otherNumberWordsKeepTheirAnswers() {
    expect([
        "two hundred thousand": "200k", "three thousand five hundred": "3,500", "1 million 200 thousand": "1.2M", "2 thousand million": "2G",
        "one thousand two million": "1.002G", "one hundred twenty three": "123", "nineteen hundred eighty four": "1,984", "two thousand and twenty four": "2,024",
        "twenty five": "25", "five twenty": "100", "one two three": "6", "nineteen eighty four": "1,524", "twenty twenty": "400", "five and twenty": "25", "5 five": "25",
        "5 three thousand": "15,000", "one hundred one hundred": "10,000", "one thousand two thousand": "2M", "two hundred fifty hundred": "350", "twenty and three thousand": "3,020",
        "one million and thousand": "1.001M", "-20 five": "-100", "pi five": "15.7079632679", "zero thousand": "0", "twenty-three thousand": "23,000",
    ])
}

@Test func numberWordsOfOtherLanguagesBuildOneNumber() {
    for (locale, answers) in [
        "fr_FR": ["quatre cent vingt cinq mille": 425_000, "vingt trois mille": 23_000, "mille cent": 1_100, "deux mille cent": 2_100, "un million cent mille": 1_100_000, "deux cent mille": 200_000],
        "es_ES": ["un millón doscientos mil": 1_200_000, "mil cien": 1_100, "mil doscientos": 1_200, "dos mil cien": 2_100, "doscientos mil": 200_000],
        "it_IT": ["mille cento": 1_100, "un milione mille": 1_001_000],
        "de_DE": ["eine million zweihundert": 1_000_200, "tausend hundert": 1_100, "one million two hundred thousand": 1_200_000],
        "ru_RU": ["сто двадцать три тысячи": 123_000, "тысяча сто": 1_100],
    ] as KeyValuePairs<String, KeyValuePairs<String, Decimal>> {
        let calculator = Calculator(customization: .notepad.convertTo(locale: Locale(identifier: locale)))
        for (line, expected) in answers { #expect(calculator.calculate(line).evaluationResult.decimalValue == expected, "\(line)") }
    }
}

@Test func powersGroupToTheRight() {
    expect([
        "2 ^ -1 ^ 2": "0.5", "10 ^ -2 ^ 2": "0.0001", "2 ^ -1 ^ 2 ^ 2": "0.5", "2 ^ -1 ^ (2)": "0.5", "2 ^ -1 ^ -2": "0.5", "2 ^ -3²": "0.001953125",
        "2 ** -1 ** 2": "0.5", "2^-1^2": "0.5", "2 ^ -(1) ^ 2": "0.5", "2 ^ -sqrt(4) ^ 2": "0.0625", "-2 ^ -2 ^ 2": "-0.0625", "-2 ^ 2 ^ 3": "-256",
        "2 ^ --1 ^ 2": "2", "2 ^ - - 3": "8", "2 ^ +3": "8", "2 ^ +1 ^ 2": "2", "2 ^ -(1)": "0.5", "-(2) ^ +3": "-8", "4 m ^ -(1)": "0.25/m",
        "2 ^ -1 ^ 2 * 3": "1.5", "3 * 2 ^ -1 ^ 2": "1.5", "1 + 2 ^ -1 ^ 2": "1.5", "2 ^ -1 ^ 2 + 1": "1.5", "6 / 2 ^ -1 ^ 2": "12", "10 - 2 ^ -(1)": "9.5",
        "2 ^ (1+1) ^ 3": "256", "2 ^ (2) ^ 3": "256", "(2) ^ (2) ^ (3)": "256", "2 ^ (-1) ^ 2": "2", "2 ^ sqrt(4) ^ 3": "256", "2 ^ 2 ^ sqrt(9)": "256",
        "2 ^ half of 6 ^ 2": "512", "2 ^ (3) ^ 2 ^ 1": "512",
    ])
}

@Test func otherPowersKeepTheirAnswers() {
    expect([
        "2 ^ 2 ^ 3": "256", "-2 ^ 2": "-4", "-2 ^ (2)": "4", "2 ^ -1": "0.5", "2 ^ - 1": "0.5", "2 ^ -1 * 3": "1.5", "2 ^ -1 3": "1.5", "2 ^ 2 ^ -1": "1.4142135624",
        "-(2) ^ -3": "-0.125", "2² ^ 3": "256", "6 / -2 ^ 2": "-10", "2 ^ - * 3": "-3", "2 ^ * 3": "3", "2 ^ 50% ^ 2": "2",
        "2 ^ 3 km ^ 2": "64 km²", "2 ^ -2 km": "0.25 km", "10 / 2 km ^ 2": "25 km²", "0b10 ^ 0b11 ^ 0b1": "0b0",
    ])
}

@Test func aNegativeRateCountsItsSignOnce() {
    expect([
        "time from 30 to 20 at -10% every year": "3.8483591844 years", "time from 30 to 20 at -10% decay every year": "3.8483591844 years",
        "time from $30 to $20 at -10%/month": "3.8483591844 months", "time from -30 to -20 at -10% every year": "3.8483591844 years",
        "time from 30 to 20 at 10% every year": "3.8483591844 years", "time from 20 to 30 at 10% every year": "4.2541637099 years",
        "time from 20 to 20 at -10% every year": "0 years", "time from 20 to 30 at -10% every year": "",
    ])
}

@Test func anOperatorAfterARadixConverterGoesOnWithTheLine() {
    expect([
        "255 as hex + 1": "0x100", "3 in bin + 1": "0b100", "255 in hex + 1": "0x100", "255 to hex + 1": "0x100",
        "255 as hex - 1": "0xFE", "255 as hex -1": "0xFE", "3 in bin * 2": "0b110", "255 as hex > 3": "0x1", "1 + 255 as hex + 1": "0x101",
        "(255 as hex + 1)": "0x100", "255 as hex + 1 as bin": "0b100000000", "255 in hex - 5 kg": "250 kg", "255 in hex -5 kg": "250 kg", "255 in hex -5%": "242.25", "0x1F in hex - 1 day": "30 days", "255 in hex 5 kg": "0x5", "3 to bin + 1": "0b100", "255 as hex +": "0xFF", "255 into hex + 1": "0x100",
        "255 in hexadecimal + 1": "0x100", "9 in oct + 1": "0o12", "hex(255) + 1": "0x100", "hex 255 + 1": "0x100", "hex 255": "0xFF", "hex + 1": "1", "hex -1": "-1",
        "255 as hex": "0xFF", "255 as hex (3)": "0x3", "255 as hex 3": "0x3", "255 in hex, 1": "0xFF",
    ])
}

@Test func aNegativeNumberInABaseStaysDecimal() {
    expect([
        "-255 as hex": "-255", "-5 as binary": "-5", "-9 as octal": "-9", "-5 in base 16": "-5", "-5 in base 2": "-5", "-0xff as hex": "-255", "3 - 10 as hex": "-7",
        "-255 as hex + 1": "-254", "hex(-255)": "-255", "bin(-5)": "-5", "-255.7 as hex": "-256", "-5 kg as hex": "-5",
        "-0.4 as hex": "0x0", "0 as hex": "0x0", "255 as hex": "0xFF", "255.5 as hex": "0x100", "1e30 as hex": "0x0", "0xff - 0x100": "-1", "-5 in base 10": "-5", "7 ^ 0xff in hex": "0x0", "2^10000 in base 8": "0o0",
    ])
}

@Test func anExclamationMarkGluedToANumberIsAFactorial() {
    expect([
        "5!": "120", "0!": "1", "5! + 3": "123", "3 + 4!": "27", "3+4!": "27", "(2+1)!": "6", "(5)!": "120", "(5!)": "120", "((3)!)!": "720", "2 * 3!": "12",
        "5!/3!": "20", "5!/(3!*2!)": "10", "4!-3!": "18", "3! ^ 2": "36", "2 ^ 3!": "64", "2 ^ -3!": "0.015625", "-3!": "-6", "10 - 3!": "4",
        "sqrt(9)!": "6", "sqrt(4!+1)": "5", "2.5!": "3.3233509704", "5! > 100": "true", "5! == 120": "true", "5! as hex": "0x78", "x = 5!": "120",
        "200!": "Error: ∞", "(-3)!": "Error: ∞",
    ])
}

@Test func otherExclamationMarksKeepTheirAnswers() {
    expect([
        "I paid 5!": "5", "wow 5!": "5", "5 apples!": "5", "total 5!": "5", "half of 10!": "5", "5! apples": "5", "note: 5!": "5", "3!!": "", "5 !": "5", "5!3": "3",
        "5!=5": "false", "5!=4": "true", "5 != 4": "true", "!true": "false", "!(true)": "false", "5!(3)": "", "5!true": "", "5%!": "5%", "5 kg!": "5", "$5!": "$5.00", "5k!": "5,000",
        "5! = 120": "120",
    ])
}

@Test func aMinusInANumberSlotIsASign() {
    expect([
        "37 rounded to nearest -10": "40", "round 37 to nearest -10": "40", "37 to nearest -10": "40", "37 rounded to the nearest -10": "40", "37 rounded to nearest - 10": "40",
        "round 32 up to nearest -5": "35", "round 37 down to nearest -5": "35", "round 17 to nearest (-5)": "15", "5% to nearest -1": "0%", "6/0 to nearest -1": "0", "6/0 to nearest 1": "0",
        "remainder of 17 divided by -5": "-3", "21 divided by -7": "-3", "21 multiplied by -7": "-147", "5 power -2": "0.04",
        "5 choose -1": "0", "5 permutation -1": "0", "log 8 base -2": "Error: ∞", "10 + 21 divided by -7": "7", "21 divided by -7 + 2": "-1",
    ])
}

@Test func otherMinusesAfterWordsSubtract() {
    expect([
        "5 choose 3 - 1": "9", "5 choose 3 -1": "9", "37 rounded to nearest 10 - 5": "35", "37 rounded to nearest 10 -5": "35", "remainder of 17 divided by 5 - 1": "1",
        "21 divided by 7 - 2": "1", "21 divided by (-7)": "-3", "5 km next - 3": "2 km", "5 apples - 3": "2", "5 apples -3": "2", "divided by - 3": "-3", "nearest - 3": "-3",
        "5 base - 3": "2", "round 37 to nearest 10": "40", "37 rounded to nearest 0": "Error: ∞",
    ])
}

@Test func aBaseBelowZeroTurnsDecimal() {
    expect([
        "0x10 - 20": "-4", "0xff - 256": "-1", "0b101 - 7": "-2", "0o10 - 9": "-1", "0x10 * -1": "-16", "0x4 / -2": "-2", "0x4 divided by -2": "-2", "0x4 / (-2)": "-2",
        "0x10 + -20": "-4", "0x5 + -2": "0x3", "5 - 0x10": "-11", "-2 * 0x10": "-32", "-6 / 0x2": "-3", "-20 + 0x10": "-4", "0b11 * -2": "-6", "0x10 - -4": "0x14", "0x10 mod -3": "-2",
        "0x10 - 20 + 30": "26", "0x0 > -5": "0x1", "0x0 == -5": "0x0",
    ])
}

@Test func otherBaseArithmeticKeepsItsAnswers() {
    expect([
        "0x10 - 4": "0xC", "0x10 - 16": "0x0", "0x10 - 0.6": "0xF", "0xff - 0x100": "-1", "0b101 - 5": "0b0", "0x4 / 0": "Error: divide by zero", "0x4 / -0.4": "Error: divide by zero",
        "0x10 / 2": "0x8", "0x7 / 2": "0x4", "0x10 mod 0": "0x0", "0xff & -1": "0x0", "0x10 * 2": "0x20", "12 * 0x2": "24", "0b101 ^ 2": "0b111", "0x2 ^ 3": "0x8",
        "0x10 + 1e30": "0x10", "1e30 - 0x10": "0x0", "1e30 + 0x10": "0x10", "18446744073709551615 - 0x1": "0xFFFFFFFFFFFFFFFE", "-0x10": "-16", "0x1F + 1": "0x20",
    ])
}

private func sheet(_ text: String) -> LineCollection {
    let collection = LineCollection(multiLineText: text, customization: .notepad)
    collection.evaluateAll()
    return collection
}

@Test(arguments: [
    ("8h 15m\n7h 45m", "16 hours", "8 hours"), ("1h30m\n2 hours", "3 hours 30 min", "1 hour 45 min"), ("2 hours\n1h30m", "3 hours 30 min", "1 hour 45 min"),
    ("0:45:10\n1:15:20", "02:00:30", "01:00:15"), ("9am to 5pm\n10am to 2pm", "12 hours", "6 hours"), ("mon = 8:15\ntue = 7:45", "16 hours", "8 hours"), ("8:15\n2 hours", "10 hours 15 min", "5 hours 7 min 30 s"),
])
func aTotalAndAnAverageCountDurations(_ lines: String, _ total: String, _ average: String) {
    #expect(sheet(lines).quickSum?.stringValue == total)
    #expect(sheet(lines).quickAverage?.stringValue == average)
}

@Test func aTotalLeavesDatesOut() {
    #expect(sheet("today\n1h30m\n5pm").quickSum?.stringValue == "1 hour 30 min")
}

@Test func lengthsOfTimeWithSecondsAddToThoseWithout() {
    expect(["1:30 + 0:45 + 2:15:30": "04:30:30", "1:30 + 0:45 - 0:15:30": "01:59:30", "2:15:30 - 1:30": "00:45:30", "2:15:30 + 1:30 - 0:45": "03:00:30"])
}

@Test func anAmountAloneInBracketsIsAValue() {
    #expect(sheet("(6'2\")")[0].result?.stringValue == "6 feet 2 inches")
    #expect(sheet("(20 MB/s)")[0].result?.stringValue == "20 MB/s")
    #expect(sheet("wall = (5 ft 6 in)\nwall * 2")[1].result?.stringValue == "11 feet")
    #expect(sheet("x = (5 kg) + 2 kg")[0].result?.stringValue == "7 kg")
    #expect(sheet("x = (2 hours) + 30 min")[0].result?.stringValue == "2 hours 30 min")
    #expect(sheet("x = (9am) + 2 hours")[0].result?.stringValue == "11:00 AM")
    #expect(sheet("price 5 (3 kg)")[0].result?.stringValue == "5")
    #expect(sheet("(5 abc)")[0].result?.isEmptyResult == true)
}

@Test func aWholeCompoundAmountHasNoZeroPartInArabicDigits() {
    let calculator = Calculator(customization: .notepad.convertTo(locale: Locale(identifier: "ar_KW")))
    #expect(calculator.calculate("5 ft 6 in * 2").stringValue == "١١ قدم")
}

@Test func aDinarTotalKeepsItsThirdDecimal() {
    #expect(sheet("1.001 KWD\n2.002 KWD").quickSum?.stringValue == "3.003 KWD")
    #expect(sheet("1.001 KWD\n2.002 KWD").quickAverage?.stringValue == "1.502 KWD")
    expect(["10 KWD / 4": "2.500 KWD", "1.2345 OMR": "1.235 OMR", "10 USD / 3": "$3.33"])
}

@Test(arguments: [("today\n10\n20", "15"), ("10\ntrue\n20", "15"), ("10\n5pm\n20 KWD", "15.000 KWD"), ("5 kg\n3 m\n5 m", "4 m"), ("today\n9am", nil), ("10\n20", "15")])
func anAverageDividesByWhatItsTotalCounts(_ lines: String, _ average: String?) {
    #expect(sheet(lines).quickAverage?.stringValue == average)
}

@Test func aTimeWithSecondsKeepsTheWeeksItIsAddedTo() {
    #expect(sheet("1 week 2 hours\n0:30:00").quickSum?.stringValue == "170:30:00")
    expect(["1 week 2 hours + 0:30:00": "170:30:00", "200.5 hours + 0:00:00": "200:30:00", "2 weeks - 1:00:00": "335:00:00", "1 week / 1:00:00": "168", "2 h 30 min / 1:15:00": "2"])
}

/// The clock went forward at 2 AM on 8 March 2026 in New York and back on 1 November.
@Test(arguments: ["2026-03-08T16:00:00Z", "2026-11-01T17:00:00Z"])
func aLengthOfTimeDoesNotFollowTheClockChange(_ now: String) throws {
    let date = try Date(now, strategy: .iso8601)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
    var customization = EngineCustomization.standardWith(locale: Locale(identifier: "en_US"), calendar: calendar)
    customization.clock = { date }
    customization.machineTimeZoneOverride = calendar.timeZone
    let collection = LineCollection(multiLineText: "8:15\n7:45", customization: customization)
    collection.evaluateAll()
    #expect(collection.quickSum?.stringValue == "16 hours")
    let calculator = Calculator(customization: customization)
    for (line, answer) in ["8:15 + 7:45": "16 hours", "8:15 * 2": "16 hours 30 min", "2:15:30 - 1:30": "00:45:30", "1:30:00 + 5pm": "18:30:00", "3pm in hours and minutes": "15 hours", "-200 days in weeks and days": "-28 weeks 4 days"] {
        #expect(calculator.calculate(line).stringValue == answer, "\(line)")
    }
}

/// New York's clock goes from 2 AM to 3 AM on 8 March 2026.
@Test func aLengthOfTimeTheClockSkipsIsAsWritten() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
    let date = try Date("2026-03-08T16:00:00Z", strategy: .iso8601)
    var customization = EngineCustomization.standardWith(locale: Locale(identifier: "en_US"), calendar: calendar)
    customization.clock = { date }
    customization.machineTimeZoneOverride = calendar.timeZone
    let collection = LineCollection(multiLineText: "2:30\n1:00", customization: customization)
    collection.evaluateAll()
    #expect(collection.quickSum?.stringValue == "3 hours 30 min")
    let calculator = Calculator(customization: customization)
    for (line, answer) in [
        "2:30 * 2": "5 hours", "2:30 / 2": "1 hour 15 min", "2:30 + 1:00": "3 hours 30 min", "2:30 in hours": "2.5 hours", "2:30 in hours and minutes": "2 hours 30 min",
        "2:30 as timespan": "2 hours 30 min", "3:15:00 - 2:30": "00:45:00", "2:30": "3:30 AM", "(2:30 + 2 hours) in hours": "5.5 hours",
    ] {
        #expect(calculator.calculate(line).stringValue == answer, "\(line)")
    }
}

/// Beirut's clock goes from midnight to 1 AM on 29 March 2026.
@Test func aTimeOnADayWithoutMidnightIsAsTheClockShowsIt() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Asia/Beirut"))
    let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 8, minute: 15)))
    #expect(calendar.timeOfDay(day) == 29_700)
}

@Test func aNumberNearTheIntegerLimitGetsAnAnswer() {
    expect([
        "2:200000000000000000:30": "4423994432:30:00", "2:15:9223372036854775807": "4423994432:30:00", "18:14:9223372036854775807 today": "March 18",
        "2:15:9223372036854775807 pm": "9.2233720369e18", "2:200000000000000000:30:00 * 2": "00:00:00:00", "2:200000000000000000:30:00 as laptime": "4423994432:30:00",
        "9223372036854775807:30 per km * 2": "4423994432:30:00/km", "9223372036854775806 hours 150 minutes to laptime": "00:00:00",
        "today - -9223372036854775808 workdays 3 days": "December 31, 4714", "0.9999999999999999999 to nearest 9223372036854775807th": "1",
        "2 to nearest 9223372036854775808th": "", "2:20:30:9223372036854775807 * 2": "00:00:00:00",
        "gcd of 340282366920938463463374607431768211455 and 1e127": "Error: ∞", "gcd of 1e127 and 3": "1", "lcm of 1e40 and 7": "7e40",
        "0:45 minus 1e9999999999999": "", "5pm - -9223372036854775807": "", "20% to 9223372036854775807 dp": "20%", "1/3 to -9223372036854775808 dp": "0",
    ])
    #expect(!Calculator(customization: .notepad).calculate("0:45 + 200000000000000000.5 hours + 0:45").isEmptyResult)
}

/// In a process of its own, where no earlier line has loaded a function.
@Test func aCallIsReadTheSameOnTheFirstLine() async {
    await #expect(processExitsWith: .success) {
        let calculator = Calculator(customization: .notepad)
        for (line, answer) in [
            "max(1 m, 2 ft)": "1 m", "max(3, 9)": "9", "min($5, $7, $9)": "$5.00", "sum(3, 9)": "12", "average(10 kg, 20 kg)": "15 kg", "median(1, 2, 9)": "2",
        ] as KeyValuePairs {
            precondition(calculator.calculate(line).stringValue == answer)
        }
    }
}
