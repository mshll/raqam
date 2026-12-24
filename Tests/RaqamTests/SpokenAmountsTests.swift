import Foundation
import Testing
@testable import Raqam

@Suite struct SpokenAmountsTests {
    private let calculator = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        var customization = EngineCustomization.standardWith(locale: Locale(identifier: "en_US"), calendar: calendar)
        customization.featureFlags.variableDeclarations = true
        customization.machineTimeZoneOverride = .gmt
        customization.clock = { Date(timeIntervalSince1970: 1_773_847_800) }
        return Calculator(customization: customization)
    }()

    private func value(_ line: String) -> String {
        calculator.calculate(line).stringValue
    }

    @Test(arguments: [
        ("a third of 90", "30"), ("two thirds of 90", "60"), ("2 and a half hours", "2.5 hours"), ("an hour and a half", "1.5 hours"),
        ("half an hour", "0.5 hours"), ("three quarters of an hour", "0.75 hours"), ("half a million", "500k"), ("a dozen", "12"),
        ("10 times a dozen", "120"), ("a hundred", "100"), ("three point five", "3.5"), ("greater of 20 and half of 30", "20"),
    ])
    func amounts(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test(arguments: [
        ("5 times 3", "15"), ("3 times a day", "3"), ("twice 45", "90"), ("double 5 + 1", "11"), ("10% of twice 45", "9"), ("half of 3/4 cup", "0.375 cups"), ("10% of 3/4 cup", "0.075 cups"), ("half of 3/4", "⅜"),
        ("3 squared + 4 squared", "25"), ("(1 + 2) cubed", "27"), ("max(3, 9, 4) * 2", "18"), ("min(3, 9, 4)", "3"), ("min(1 m, 2 ft)", "2 feet"),
        ("2 * e", "5.4365636569"),
    ])
    func operations(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test(arguments: [
        ("add 5 to 10", "15"), ("add $5 to $10", "$15.00"), ("add 5, 6 and 7", "18"), ("add 5% to 10", "10.5"), ("subtract 5 from 20", "15"),
        ("take $5 from $20", "$15.00"), ("subtract 2 weeks from today", "March 4"), ("add 3 days to March 5", "March 8"), ("6 divided by two", "3"),
        ("10 divided by 1/2", "20"), ("third of 90", "30"),
    ])
    func spokenSums(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test(arguments: [
        ("sum of 1,2,3", "6"), ("average of 1,2", "1.5"), ("max(100,200)", "200"), ("total of 1,200", "1,200"), ("average of 1,200 and 1,400", "1,300"),
    ])
    func listsWithoutSpaces(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test(arguments: [
        ("5 in", "5 inches"), ("4 in x 6 in", "24 in²"), ("10 in - 2 in", "8 inches"), ("1 1/2 in", "1.5 inches"), ("3/4 in to mm", "19.05 mm"),
        ("$5 in", "$5.00"), ("5 in x", "5x"), ("5 in 3", "3"),
    ])
    func inches(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test(arguments: [
        ("first monday of march 2026", "March 2"), ("second tuesday of may", "May 12"), ("last day of february 2028", "February 29, 2028"),
        ("4th thursday of november 2025", "November 27, 2025"), ("fifth monday of february 2026", "February 2026"), ("first of march", "March 1"),
        ("3. March 2024", "March 3, 2024"),
    ])
    func namedDays(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test(arguments: [
        ("3 tickets at $25", "$75.00"), ("2 coffees at $4.50 + 3 teas at $3", "$18.00"), ("iPhone 15 at $999", "$999.00"),
        ("$100 each for 4 people", "$400.00"), ("$5 + 50 cents", "$5.50"), ("€5 + 50 cents", "€5.50"), ("$5 + 50¢", "$5.50"),
        ("£5 + 50p", "£5.50"), ("50 cents + $5", "$5.50"), ("50 cents + 75 cents", "125 cents"), ("$1.2m", "$1.2M"),
    ])
    func money(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test(arguments: [
        ("1/2 of $80", "$40.00"), ("½ of 90", "45"), ("0.25 of 200", "50"), ("5 of 20", "25%"), ("1/2 of 50%", "¼"),
    ])
    func shares(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test(arguments: [
        ("1:30 * 2", "3 hours"), ("7:45 * $20/hour", "$155.00"), ("$20/hour * 1:30", "$30.00"), ("42 km / 3h30m", "12 km/hour"), ("a gallon in liters", "3.785411784 L"), ("3 + 5 =", "8"), ("1h30m / 2", "45 min"), ("5pm + 1:30", "6:30 PM"), ("5 ft 6 in / 6 in", "11"),
    ])
    func clockLengthsAndRatios(line: String, expected: String) {
        #expect(value(line).replacing("\u{202F}", with: " ") == expected)
    }

    @Test(arguments: [
        ("16:9", "1.7777777778"), ("1920 / 16:9", "1,080"), ("1080 * 16:9", "1,920"), ("(3:2) * 10", "15"), ("aspect ratio 2.39:1", "2.39"),
        ("16:10", "4:10 PM"), ("5:3 two", "5"), ("1: 5", "5"), ("Week 1:5", "5"), ("1:5 kg", "5 kg"),
    ])
    func ratios(line: String, expected: String) {
        #expect(value(line).replacing("\u{202F}", with: " ") == expected)
    }

    @Test(arguments: [
        ("120 to 150 percent change", "25%"), ("from 80 to 60 percent decrease", "-25%"), ("from 120 to 150 % increase", "25%"), ("5 to 10 percent increase", "10%"),
        ("1000 people growing 3% a year for 10 years", "1,343.9163793441"), ("200 employees shrinking 5% a year for 2 years", "180.5"),
    ])
    func changes(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test(arguments: [
        ("first quarter of 2024", "Q1 2024"), ("2nd quarter 2024", "Q2 2024"), ("second quarter", "Q2"), ("2024 Q1", "Q1 2024"), ("days in 2024 Q3", "days in Q3 2024"), ("Q3 2024 - 2024 Q1", "Q3 2024 - Q1 2024"), ("days in the third quarter of 2024", "days in Q3 2024"), ("days in fourth quarter of 2024", "days in Q4 2024"),
    ])
    func quarters(line: String, written: String) {
        #expect(value(line) == value(written))
        #expect(!value(line).isEmpty)
    }

    @Test(arguments: [("a quarter of 90", "22.5"), ("three quarters of 80", "60"), ("first quarter mile", ""), ("first quarter of an hour", "")])
    func quartersOfOtherThings(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test(arguments: [
        ("12 x 14 ft in sq ft", "168 ft²"), ("6x8 ft in square feet", "48 ft²"), ("3 x 4 x 5 m in litres", "60,000 L"), ("room 3 x 4 m in m2", "12 m²"),
        ("2 x 3 m", "6 m"), ("2 x 3 m in cm", "600 cm"), ("5 + 3 x 4 m in m2", "Error: incompatible units"),
    ])
    func sidesWithOneUnit(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test(arguments: [
        ("$1.2bn in millions", "$1,200M"), ("1.2 billion in millions", "1,200M"), ("$450k in millions", "$0.45M"), ("1.5 million in thousands", "1,500k"), ("500 in thousands", "0.5k"),
        ("5 millions", "5M"), ("5 km in thousands", "5 km"), ("$1.2bn", "$1.2B"),
    ])
    func namedScales(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test func aNamedScaleKeepsTheAmount() {
        #expect(calculator.calculate("$1.2bn in millions").evaluationResult.unitExpressionValue?.value == 1_200_000_000)
    }

    @Test(arguments: [
        ("$500 a month for 10 years at 7%", "$86,542.40"), ("interest on $500 a month for 10 years at 7%", "$26,542.40"), ("$500 a month for 10 years at 0%", "$60,000.00"),
        ("$20 a month for 1 year at 20% discount", "$192.00"), ("12 cans at 3 for $5", "$20.00"), ("12 cans at $5 for 3 days", "$60.00"), ("3 for $5", "$5.00"),
        ("12 ft by 14 ft", "168 ft²"), ("10 by 12 by 8 ft", "960 ft³"), ("increase 5 ft by 3 ft", "8 feet"), ("reduce 12 ft by 2 ft", "10 feet"), ("reduce $500 by 10%", "$450.00"),
    ])
    func amountsWithAPlan(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test(arguments: [
        ("monthly repayment on a $10000 loan at 5% for 2 years", "$438.71"), ("total repayment on a $10000 loan at 5% for 2 years", "$10,529.13"),
        ("interest repayment on a $10000 loan for 2 years at 5%", "$529.13"), ("total payment on $10000 for 2 years at 5%", "$10,529.13"),
        ("monthly interest on $1000 at 12% for 2 years", "$10.60"), ("12 cans if 3 cost $5", "$20.00"),
    ])
    func loansStayLoans(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test(arguments: [
        ("$10000 plus $500 a month for 10 years at 7%", "$106.639K"), ("start with $10000 and save $500 a month for 10 years at 7%", "$106.639K"),
        ("$10000 at 7% for 10 years plus $500 a month", "$106.639K"), ("$10000 plus $500 monthly for 10 years at 7%", "$106.639K"),
        ("$10000 + $500 a month for 10 years at 7%", "$96,542.40"), ("$10000 plus $500 for 10 years at 7%", "$10,983.58"), ("$10000 for 10 years at 7% plus $500", "$20,171.51"),
        ("2 * $10000 plus $500 a month for 10 years at 7%", "$106.542K"),
    ])
    func savingsWithAStartingAmount(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test(arguments: [
        ("$200000 loan at 5% for 30 years a month", "$1,073.64"), ("$10000 loan per month for 2 years at 5%", "$438.71"), ("mortgage $200000 at 5% for 30 years per month", "$1,073.64"),
        ("30 years a month", "30 years/month"),
    ])
    func loansAskedByTheMonth(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test(arguments: [
        ("2 quarters in months", "6 months"), ("today + 2 quarters", "September 18"), ("2 quarters + 1 month", "7 months"), ("2 decades in years", "20 years"),
        ("2 fortnights in days", "28 days"), ("3 quarters of 80", "60"), ("3 quarters", "3"), ("last quarter", "Oct 1 – Dec 31, 2025"),
    ])
    func longSpans(line: String, expected: String) {
        #expect(value(line).replacingOccurrences(of: "\u{2009}", with: " ") == expected)
    }

    @Test(arguments: [
        ("2h 30", "2 hours 30 min"), ("1h 5 + 2h 30", "3 hours 35 min"), ("2h 30 in minutes", "150 min"), ("8h 30 * $20", "$170.00"), ("1h 90", "1 hour"), ("3 hours 500", "3 hours"),
        ("2h 30 + 1h 15 =", "3 hours 45 min"), ("2h 30?", "2 hours 30 min"), ("2h 30.", "2 hours 30 min"), ("1h 15 = 5", "5"), ("1h 15 =", ""), ("5 hours 20 people", "5 hours"),
    ])
    func minutesAfterHours(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test(arguments: [
        ("|-5|", "5"), ("2 * |3-7|", "8"), ("|-5| + |3 - 10|", "12"), ("abs(|-3|)", "3"), ("5|3", "7"), ("5 | 3", "7"), ("| 5 | 3 |", ""), ("|-5", ""),
        ("5C2", "10"), ("10P3", "720"), ("5C2 * 2", "20"), ("5 C", "5 °C"), ("2C5", "2"),
    ])
    func barsAndSelections(line: String, expected: String) {
        #expect(value(line) == expected)
    }

    @Test(arguments: ["5p ", "|5| ", "|5|+", "5C2 ", "2h 30 ", "2 quarters ", "٣ "])
    func longLinesStayLinear(_ part: String) {
        #expect(calculationCPUTime(String(repeating: part, count: 4_000)) < .seconds(5))
    }
}
