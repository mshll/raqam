import Foundation
import Testing
@testable import Raqam

/// Word function answers worked out by hand.
private final class FixedRates: CurrencyRateProvider {
    func rateFor(request: CurrencyRateRequest) -> Decimal? {
        ["USD": 1, "EUR": Decimal(string: "0.9")!, "GBP": Decimal(string: "0.8")!, "JPY": 150][request.toCurrency]
    }
}

private func answer(_ expression: String) -> String {
    var customization = EngineCustomization.notepad
    customization.currencyRateProvider = FixedRates()
    customization.clock = { Date(timeIntervalSince1970: 1_773_847_800) }
    return Calculator(customization: customization).calculate(expression).stringValue
}

private func expect(_ answers: KeyValuePairs<String, String>, sourceLocation: SourceLocation = #_sourceLocation) {
    for (expression, expected) in answers { #expect(answer(expression) == expected, "\(expression)", sourceLocation: sourceLocation) }
}

@Test func anOrdinalIsTheDegreeOfARoot() {
    expect([
        "5th root of 32": "2", "3rd root of 27": "3", "fifth root of 32": "2", "third root of 27": "3", "4th root of 81": "3", "10 + 5th root of 32": "12",
        "5th root of -32": "-2", "4th root of -16": "Error: imaginary number", "3rd root of 27 m3": "3 m", "1st root of 7": "7",
        "5 root of 32": "2", "root 5th of 32": "32", "5th of 32": "32",
    ])
}

@Test func clampReadsItsBoundsInTheUnitOfTheValue() {
    expect([
        "clamp 5 km between 1 m and 10 m": "0.01 km", "clamp 5 m between 1 km and 10 km": "1,000 m", "clamp 500 g between 1 kg and 2 kg": "1,000 g",
        "clamp 3 kg between 500 g and 2000 g": "2 kg", "clamp 1.5 kg between 500 g and 2000 g": "1.5 kg", "clamp $20 between 5 EUR and 10 EUR": "$11.11",
        "clamp 20 C between 32 F and 50 F": "10 °C", "clamp 5 km between 10 m and 8": "5 km", "clamp 5 km from 1 m to 10 m": "0.01 km",
        "clamp 2 hours between 1 hour and 90 min": "1 hour 30 min", "clamp 1 hour between 1 min and 10 min": "10 min",
        "clamp 20 kg between 5 kg and 10 kg": "10 kg", "clamp 20 kg between 5 and 10": "10 kg", "clamp 7 between 5 kg and 10 kg": "7",
        "clamp 5 km between 1 kg and 10 kg": "5 km", "clamp 5 km between 10 m and 8 kg": "8 km", "clamp 2 hours between 1 and 5": "2 s",
        "clamp 50% between 10% and 20%": "20%", "clamp 30 between 25 and 5": "5",
    ])
}

@Test func linearGrowthConvertsItsRate() {
    expect([
        "download 500 MB at 1 MB/s": "8 min 20 s", "time from 20 g to 30 g at 2 g/day": "5 days", "time from 20 lb to 30 lb at 2 lb/day": "5 days",
        "time from 20 km to 30 km at 2 km/day": "5 days", "upload 500 kB at 1 kB/s": "8 min 20 s", "time from 20 g to 30 g at 2 g every day": "5 days",
        "time from 20 C to 30 C at 2 C/day": "5 days", "time from 20 F to 30 F at 2 F/day": "5 days", "time from 30 g to 20 g at 2 g/day": "-5 days",
        "time from €20 to €30 at €2/day": "5 days",
        "time from 20 kg to 30 kg at 2 kg/day": "5 days", "time from 1 kg to 2 kg at 500 g/day": "2 days", "download 500 MB at 8 Mb/s": "8 min 20 s",
        "time from 20 to 30 at 2/day": "5 days", "time from 20 to 30 at 2 every day": "5 days",
    ])
}

@Test func anAmountOfAThousandAfterToIsNoYearInALinearChange() {
    expect([
        "time from 2 kg to 1000 kg at 1 kg/day": "142 weeks 4 days", "time from 1000 g to 2000 g at 0.5 kg/day": "2 days",
        "time from 1 kg to 1500 g at 1 kg/day": "12 hours", "time from 2 kg to 1000kg at 1 kg/day": "142 weeks 4 days",
        "2 kg to 1000 kg": "2 kg", "time from 2 kg to 1000 kg": "2 kg",
    ])
}

@Test func anAmountOfAThousandAfterToIsAYearElsewhere() {
    // The hours depend on the machine's zone.
    #expect(answer("hours to 3000 kg") == answer("hours to 3000"))
}

@Test func aLoanWithoutInterestIsPaidBackInEqualShares() {
    expect([
        "monthly repayment on $10000 over 4 years at 0%": "$208.33", "annual repayment on $10000 over 4 years at 0%": "$2,500.00",
        "total repayment on $10000 over 3 years at 0%": "$10,000.00", "total repayment on $10000 over 7 years at 0%": "$10,000.00",
        "total interest on $10000 over 3 years at 0%": "$0.00", "total interest on $10000 over 7 years at 0%": "$0.00",
        "monthly interest on $10000 over 7 years at 0%": "$0.00", "monthly repayment on $10000 over 0 years at 0%": "Error: ∞",
        "monthly repayment on $1000 for 2 years at 12%": "$47.07", "interest on $10000 for 4 years at 0%": "$0.00",
    ])
}

@Test func periodicInterestIsTheAverageOverTheWholeTerm() {
    expect([
        "monthly interest on $1000 at 12% for 2 years": "$10.60", "annual interest on $1000 at 12% for 2 years": "$127.20",
        "quarterly interest on 1000 at 12% for 2 years": "31.8", "monthly interest on 1000 at 12% for 1 year": "10",
        "interest on $1000 at 12% for 2 years": "$254.40", "interest on 1000 for 2 years at 12% compounding monthly": "269.7346485319",
        "monthly interest on $1000 for 2 years at 12%": "$10.60", "monthly interest on $1000 at 12% for 0 years": "$0.00",
    ])
}

@Test func returnsConvertToTheCurrencyInvested() {
    expect([
        "$100 invested 90 EUR returned": "0x", "$100 invested 180 EUR returned": "1x", "€90 invested $200 returned": "1x",
        "$500 invested $1000 returned": "1x", "$100 invested 150 returned": "0.5x", "100 invested €150 returned": "0.5x",
    ])
}

@Test func incomeTaxKnowsTheCountriesOfTheUnitedKingdom() {
    expect([
        "income tax on 60000 in England": "11,432", "income tax on £60000 in Wales": "£11,432.00", "income tax on 60000 in Northern Ireland": "11,432",
        "60000 after tax in England": "48,568", "effective tax rate on 100 in Wales": "0%",
        "income tax on 60000 in Scotland": "", "$60000 after tax in Scotland": "", "effective tax rate on 60000 in Scotland": "",
        "income tax on $100k in California": "", "income tax on 60000 in Kuwait": "",
        "income tax on 60000 in UK": "11,432", "income tax on 60000 in Edinburgh": "11,432", "income tax on 60000 in Narnia": "60,000",
    ])
}

@Test func aTargetTheChangeNeverReachesHasNoTime() {
    expect([
        "time from 20 to 30 at 10% decay every year": "", "time from 30 to 20 at 10% growth every year": "", "time from 20 to 30 at -10% every year": "",
        "time from 20 to 0 at 10% decay every year": "", "time from 20 to -5 at 10% every year": "", "time from 0 to 20 at 10% growth every year": "",
        "time from 20 to 30 at 10% growth every year": "4.2541637099 years", "time from 30 to 20 at 10% decay every year": "3.8483591844 years",
        "time from 20 to 30 at 10% every year": "4.2541637099 years", "time from 30 to 20 at 10% every year": "3.8483591844 years",
        "time from 20 to 20 at 10% decay every year": "0 years", "time from 20 to 30 at 0% every year": "",
    ])
}

@Test func aRootOfAnAmountFailsUnlessTheUnitHasASide() {
    let failure = "Error: unsupported multiplicative unit"
    expect([
        "square root of 16 kg": failure, "square root of $100": failure, "cube root of 27 kg": failure, "4 root of 16 kg": failure, "4 root of 16 m2": failure,
        "square root of 16 m3": failure, "square root of 16 hours": failure, "square root of 90°": failure, "5th root of $32": failure,
        "square root of -16 kg": "Error: imaginary number",
        "square root of 16 m2": "4 m", "cube root of 27 m3": "3 m", "cube root of 27 in3": "3 inches", "square root of 16%": "0.4", "square root of 16/hour": "4",
        "square root of 100": "10",
    ])
}

@Test func framesAtAUnitRateAreAFrametime() {
    expect([
        "100 frames at 24 frames/s": "00:00:04:04", "100 frames at 30 frames/s": "00:00:03:10", "1 frame at 24 frames/s": "00:00:00:01",
        "100 frames at 24 frames/min": "00:00:04:04", "100 frames @ 24 frames per second": "00:00:04:04", "100 frames at 0 frames/s": "00:00:00:00",
        "1:30:05 at 24 frames/s": "01:30:05:00", "100 frames at 24 fps": "00:00:04:04", "100 frames at 24 frames/s in seconds": "4.1666666667 s",
        "100 frames at 24 frames/s for 5": "5", "100 frames at 24 frames/s for 3 days": "3 days", 
        "frames at 30 fps": "00:00:00:00", "5 seconds at 24 frames per second": "120 frames", "100 frames / 24 frames/s": "4.1666666667 s",
    ])
}
