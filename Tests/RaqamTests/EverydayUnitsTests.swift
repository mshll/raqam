import Foundation
import Testing
@testable import Raqam

private func answer(_ line: String) -> String {
    var customization = EngineCustomization.notepad
    customization.clock = { Date(timeIntervalSince1970: 1_773_847_800) }
    return Calculator(customization: customization).calculate(line).stringValue
}

@Test(arguments: [
    ("100 W for 3 hours", "300 Wh"), ("3 hours at 100 W", "300 Wh"), ("100 W for 3 hours in kWh", "0.3 kWh"), ("5 kW * 90 min", "7.5 kWh"), ("2 kW for 3 days", "144 kWh"),
    ("100 W * 30 s", "3,000 J"), ("5 kW * 90 s", "450 kJ"), ("500 mA * 3 hours", "1,500 mAh"), ("3000 mAh / 500 mA", "6 hours"), ("3000 mAh / 2 hours", "1,500 milliamps"),
    ("10 kWh / 500 W", "20 hours"), ("1 kWh / 30 min", "2 kW"), ("5 Ah * 12 V", "60 Wh"), ("60 Wh / 12 V", "5 Ah"), ("1000 BTU in kWh", "0.2930710702 kWh"),
])
func electricityCountsInHours(_ line: String, _ expected: String) {
    #expect(answer(line) == expected)
}

@Test(arguments: [
    ("5 A", "5 amps"), ("10 V * 3 A", "30 W"), ("12V * 2A", "24 W"), ("3 V / 2 A", "1.5 Ω"), ("5 A in mA", "5,000 milliamps"), ("5 A for 2 hours", "10 Ah"),
    ("100 A 5", "5"), ("$20 A day", "$20.00/day"),
])
func aCapitalAAfterANumberIsAmperesWhereTheAmountEnds(_ line: String, _ expected: String) {
    #expect(answer(line) == expected)
}

@Test(arguments: [
    ("60 km/h for 1:30:00", "90 km"), ("60 mph * 90 s", "1.5 mi"), ("5 km / 0:25:00", "12 km/hour"), ("20 MB / 0:05:00", "4 MB/min"), ("0:25:00 / 5 km", "05:00/km"),
    ("$20 / 1:30:00", "$13.33/hour"), ("5 min/km in km/h", "12 km/h"), ("8 min/mile in km/h", "12.07008 km/h"),
])
func writtenTimesMultiplyAndDivideAmounts(_ line: String, _ expected: String) {
    #expect(answer(line) == expected)
}

@Test(arguments: [
    ("5 mg/kg", "5 mg/kg"), ("5 mg/kg * 70 kg", "350 mg"), ("70 kg at 5 mg/kg", "350 mg"), ("70 kg * 1.6 g/kg", "112 g"), ("2 tsp/gallon * 5 gallons", "10 tsp"),
    ("5 m/km * 3 km", "15 m"), ("5 m/km in %", "0.5%"), ("1 mile/km", "1.609344"),
])
func aSmallUnitPerALargerOneOfItsKindIsADose(_ line: String, _ expected: String) {
    #expect(answer(line) == expected)
}

@Test(arguments: [
    ("11 stone 4", "11 st 4 lb"), ("11 stone 4 in kg", "71.66759446 kg"), ("72 kg in stones and pounds", "11 st 4.7328287731 lb"), ("7 lb 8", "7 lb 8 oz"), ("5 lb 20", "5 lb"),
    ("5 k * 3", "15,000"), ("5 K", "5 K"), ("75p * 3", "225 pence"), ("HKD1.5k", "HK$1,500.00"), ("ln e", "1"), ("2 L/day in oz/day", "67.628045 fl oz/day"),
])
func shortFormsReadAsWritten(_ line: String, _ expected: String) {
    #expect(answer(line) == expected)
}

@Test(arguments: [
    ("distance between London and Paris", 344, "km"), ("distance from New York to Los Angeles in miles", 2446, "mi"), ("how far is Dubai from Riyadh", 867, "km"),
])
func distancesFollowTheGreatCircle(_ line: String, _ expected: Double, _ symbol: String) throws {
    let amount = try #require(Calculator(customization: .notepad).calculate(line).evaluationResult.unitExpressionValue)
    #expect(abs(amount.value.parsedDouble - expected) < 5 && amount.unit.symbol == symbol)
}

@Test(arguments: [("is 2028 a leap year", "true"), ("is 2100 a leap year", "false"), ("2000 leap year", "true")])
func leapYears(_ line: String, _ expected: String) {
    #expect(answer(line) == expected)
}

@Test func aLineOfTwoCurrenciesIsAPrice() {
    #expect(answer("EUR/USD") == answer("1 EUR in USD"))
    #expect(answer("EUR/USD") != "")
}
