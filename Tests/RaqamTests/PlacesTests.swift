import Foundation
import Testing
@testable import Raqam

private let frozen: EngineCustomization = {
    var calendar = Locale.current.calendar
    calendar.timeZone = TimeZone(identifier: "GMT")!
    var customization = EngineCustomization.standardWith(locale: .current, calendar: calendar)
    customization.featureFlags.variableDeclarations = true
    customization.clock = { Date(timeIntervalSince1970: 1_773_847_800) }
    customization.machineTimeZoneOverride = TimeZone(identifier: "GMT")!
    return customization
}()

private func zone(_ expression: String, _ customization: EngineCustomization = frozen) -> String? {
    guard case .date(let stamp) = Calculator(customization: customization).calculate(expression).evaluationResult else { return nil }
    return stamp.timezone?.identifier
}

@Test(arguments: [
    ("time in Paris", "Europe/Paris"), ("time in PARIS", "Europe/Paris"), ("time in New  York", "America/New_York"),
    ("time in Port - au - Prince", "America/Port-au-Prince"), ("time in the UK", "Europe/London"), ("time in US", "America/New_York"),
    ("time in Victoria", "America/Vancouver"), ("time in Georgia", "America/New_York"), ("time in TAS", "Australia/Hobart"),
    ("time in IST", "Asia/Kolkata"), ("time in South Dakota", "America/Chicago"), ("time in sd", "America/Chicago"),
    ("time in Central African Republic", "Africa/Bangui"), ("time in Guinea-Bissau", "Africa/Bissau"),
])
func resolvesPlaceNamesInPriorityOrder(_ expression: String, _ expected: String) {
    #expect(zone(expression) == expected)
}

@Test(arguments: ["time in lasvegas", "time in male", "time in Republic of the Congo", "time in PER", "time in nd"])
func leavesNonPlacesAlone(_ expression: String) {
    #expect(zone(expression) == nil)
}

@Test func placeTokensCarryThePlace() throws {
    let tokens = Calculator(customization: frozen).calculate("tax on 50000 in Germany").parsedExpression?.tokens
    let place = try #require(tokens?.first?.children.last)
    #expect(place.type == .timezone)
    #expect(place.value?.placeValue?.countryCode == "DE")
}

@Test func placeWordAfterADigitStaysAWord() {
    #expect(Calculator(customization: frozen).calculate("5ks").stringValue == "5")
    #expect(Calculator(customization: frozen).calculate("5kft").stringValue == "5,000 feet")
}

@Test func coordinatesComeFromCitiesAndAirports() {
    let calculator = Calculator(customization: frozen)
    #expect(calculator.calculate("coordinates of Paris").stringValue == "48.85341°, 2.3488°")
    #expect(calculator.calculate("coordinates of JFK").stringValue == "40.639447°, -73.779317°")
    #expect(calculator.calculate("latitude of Paris").stringValue == "48.85341°")
    #expect(calculator.calculate("coordinates of France").stringValue == "")
    #expect(calculator.calculate("coordinates of Hong Kong").stringValue == "")
}

@Test func placeDataFollowsTheCountry() throws {
    let tokyo = try #require(frozen.place(named: "Tokyo"))
    #expect(tokyo.countryCode == "JP")
    #expect(tokyo.currencyCode == "JPY")
    #expect(tokyo.country == "Japan")
    let jfk = try #require(frozen.place(named: "jfk"))
    #expect(jfk.city == "New York")
    #expect(jfk.currencyCode == "USD")
    let california = try #require(frozen.place(named: "California"))
    #expect(california.countryCode == nil)
    #expect(california.currencyCode == nil)
    #expect(california.gpsCoordinates == nil)
}

@Test func recognizesCataloguePlacesAndCustomPlaces() {
    var customization = frozen
    customization.customPlaces = [Place(name: "Head Office", aliases: ["hq"], timeZone: TimeZone(identifier: "Asia/Tokyo")!)]
    #expect(customization.isRecognizedPlace("NYC"))
    #expect(customization.isRecognizedPlace("ca"))
    #expect(customization.isRecognizedPlace("hq"))
    #expect(!customization.isRecognizedPlace("EST"))
    #expect(zone("time in hq", customization) == "Asia/Tokyo")
    #expect(zone("time in head office", customization) == "Asia/Tokyo")
    #expect(customization.cities.count > 2000)
    #expect(customization.countries.count > 240)
    #expect(customization.airports.count > 800)
}

@Test(arguments: [
    ("5pm London", "5:00 PM", "Europe/London"), ("3pm Sydney to New York", "12:00 AM", "America/New_York"),
    ("3pm Paris time in Tokyo", "11:00 PM", "Asia/Tokyo"), ("5pm in New York", "5:00 PM", "America/New_York"),
])
func placeAfterAClockTimeIsItsZone(_ expression: String, _ value: String, _ expected: String) {
    #expect(Calculator(customization: frozen).calculate(expression).stringValue == value)
    #expect(zone(expression) == expected)
}

@Test func incomeTaxNeedsACountryWithATable() {
    let calculator = Calculator(customization: frozen)
    #expect(calculator.calculate("income tax on $100k in Tokyo").stringValue.hasPrefix("¥"))
    #expect(calculator.calculate("income tax on $100k in California").evaluationResult == .none)
}

@Test func gluedPlaceWordsLexInLinearTime() {
    let elapsed = calculationCPUTime(String(repeating: "5New ", count: 2000), frozen)
    #expect(elapsed < .seconds(20))
}

@Test(arguments: [("1st ", "st", 5000), ("1st", "st", 5000), ("5New ", "New", 4000)])
func placeClaimsReadNoFurtherThanTheLongestName(_ unit: String, _ word: String, _ count: Int) {
    let catalogue = PlaceCatalogue.current
    let line = String(repeating: unit, count: count) + String(repeating: "a", count: 20000)
    let elapsed = threadCPUTime {
        var index = line.startIndex
        while let range = line.range(of: word, range: index..<line.endIndex) {
            _ = catalogue.startsName(line[range])
            index = range.upperBound
        }
    }
    #expect(elapsed < .seconds(2))
}

@Test(arguments: ["上海2Paris", "東京2London"])
func wideCharactersPartGluedPlaceWords(_ expression: String) {
    let words = Calculator(customization: frozen).calculate(expression).parsedExpression!.tokens.filter { !$0.isWhitespace }
    #expect(words.contains { $0.type == .number && $0.stringValue == "2" }, "\(expression)")
}

@Test func placeClaimsStillReadTheWholeName() {
    let catalogue = PlaceCatalogue.current
    let line = "5New York", longer = "5New Yorkers", far = "5New      York"
    #expect(catalogue.startsName(line.dropFirst().prefix(3)))
    #expect(!catalogue.startsName(longer.dropFirst().prefix(3)))
    #expect(catalogue.startsName(far.dropFirst().prefix(3)))
}

@Test(arguments: ["time difference mi", "now in nm", "sunrise in pt", "x2Paris", "0x5Paris", "2x5ks", "5in Paris", "in Paris-5", "time in (Paris)"])
func unitWordsDigitRunsAndBareConvertersNameNoPlace(_ expression: String) {
    #expect(Calculator(customization: frozen).calculate(expression).stringValue == "")
}

@Test func unitWordIsAPlaceOnlyWhereATimeIsAsked() {
    #expect(zone("time in mi") == "America/Detroit")
    #expect(zone("mi local time") == "America/Detroit")
    let when = Calculator(customization: frozen).calculate("time in mi when it's 9am in London")
    #expect(when.stringValue == "9:00 AM")
    #expect(when.parsedExpression?.tokens.first?.functionIdentifier == .timeInTimezone)
    #expect(Calculator(customization: frozen).calculate("PT income tax on $100k").stringValue == "$100K")
}

@Test func unitWordPlacesFillNoTwoPlaceSlot() {
    let calculator = Calculator(customization: frozen)
    #expect(calculator.calculate("mo time").stringValue == "10:30 AM")
    #expect(calculator.calculate("time at mo").stringValue == "10:30 AM")
    #expect(calculator.calculate("time in mo when it is 3pm").parsedExpression?.tokens.first?.functionIdentifier == .timeInTimezone)
    #expect(calculator.calculate("time in TX when it is 3pm").parsedExpression?.tokens.first?.functionIdentifier == .correspondingTimeInTimezone)
    #expect(calculator.calculate("time in ct when it is 3pm").parsedExpression?.tokens.first?.functionIdentifier == .correspondingTimeInTimezone)
    #expect(calculator.calculate("time in mo in 2 hours").stringValue == "0.002737907 months")
    #expect(calculator.calculate("time difference between London and TX").stringValue == "-5 hours")
    #expect(calculator.calculate("time difference between mo and Paris").stringValue == "")
}

@Test(arguments: ["time in PST to London", "time in mi to London", "time in nm as London", "date in PST to London"])
func zoneInATimeSlotDatesTheLine(_ expression: String) {
    #expect(zone(expression) == "Europe/London")
}

@Test func unitWordConvertsOnlyToAZone() {
    let calculator = Calculator(customization: frozen)
    #expect(calculator.calculate("time in mo in 2 hours").stringValue == "0.002737907 months")
    #expect(calculator.calculate("time in mo to ct").stringValue == "")
}

@Test func codeBeforeTimeNamesTheTimeFunction() {
    let calculator = Calculator(customization: frozen)
    for expression in ["3pm London in JFK time", "3pm London in lhr time", "9am in MI time", "3pm London +1 hour in JFK time"] {
        let tokens = calculator.calculate(expression).parsedExpression!.tokens
        #expect(!tokens.contains { $0.type == .converter }, "\(expression)")
        #expect(tokens.contains { $0.functionIdentifier == .timeInTimezone }, "\(expression)")
    }
    for expression in ["3pm London in Heathrow time", "3pm London in Paris time", "3pm in JFK time", "now in JFK time", "3pm mo in mi time"] {
        let tokens = calculator.calculate(expression).parsedExpression!.tokens
        #expect(tokens.contains { $0.type == .converter || $0.children.contains { $0.type == .converter } }, "\(expression)")
    }
}

@Test func zoneBetweenClocksStaysLeftBeforeAConverter() {
    let calculator = Calculator(customization: frozen)
    for expression in ["3pm Paris 4pm in Tokyo", "3pm EST 4pm in Tokyo"] {
        let stamps = calculator.calculate(expression).parsedExpression!.tokens.filter { $0.type == .datestamp }
        #expect(stamps.count == 2, "\(expression)")
        #expect(stamps.first?.stringValue.hasPrefix("3pm ") == true, "\(expression)")
    }
    #expect(calculator.calculate("5pm Paris 3pm").parsedExpression!.tokens.contains { $0.stringValue == "Paris 3pm" })
}

@Test func repeatedUnitWordTimesStayFunctions() {
    let line = String(repeating: "time in MN ", count: 152)
    let result = Calculator(customization: frozen).calculate(line)
    #expect(result.evaluationResult != .error(.SilentError))
    #expect(!result.parsedExpression!.tokens.contains { $0.type == .converter })
}

@Test(arguments: [("time in MN kg", "America/Chicago"), ("time in mi km", "America/Detroit"), ("time in mo t", "America/Chicago")])
func unitAfterAUnitWordPlaceIsAWord(_ expression: String, _ expected: String) {
    #expect(zone(expression) == expected)
}

@Test(arguments: ["mo time kg", "kg time", "time at MW", "ha time", "time difference between ct and pt", "time in mi to km"])
func unitsFillNoZoneSlot(_ expression: String) {
    #expect(Calculator(customization: frozen).calculate(expression).stringValue == "")
}

@Test func zoneSlotsStillTakeHoursAndOneUnitZone() {
    let calculator = Calculator(customization: frozen)
    #expect(calculator.calculate("hr time").parsedExpression?.tokens.first?.functionIdentifier == .timeInTimezone)
    #expect(calculator.calculate("time difference between ct and EST").stringValue == "1 hour")
}

@Test func customUnitNamedLikeAStateIsAUnitWord() {
    var customization = frozen
    customization.customUnits = [CustomUnit(name: "TX", definition: 2, equivalentUnit: .meters)]
    let calculator = Calculator(customization: customization)
    #expect(zone("time in TX", customization) == "America/Chicago")
    #expect(zone("TX time", customization) == "America/Chicago")
    #expect(calculator.calculate("time difference between London and TX").stringValue == "")
    #expect(calculator.calculate("time in TX when it is 3pm").parsedExpression?.tokens.first?.functionIdentifier == .timeInTimezone)
    #expect(calculator.calculate("3pm TX").stringValue == "3:00 PM")
    #expect(calculator.calculate("5 TX in m").stringValue == "10 m")
}

@Test(arguments: [("today in CDG time now", "Europe/Paris"), ("3pm tomorrow in CDG time", "Europe/Paris"), ("yesterday 3pm in LHR time", "Europe/London"),
                  ("3pm as CDG time", "Europe/Paris"), ("now as CDG time", "Europe/Paris")])
func datedValuesConvertToACodeWithItsTime(_ expression: String, _ expected: String) {
    #expect(zone(expression) == expected)
}

@Test func secondClockTakesTheZoneBeforeAConverterButNotBeforeItsOwnZone() {
    let calculator = Calculator(customization: frozen)
    #expect(zone("3pm EST 4pm to JFK") == "America/New_York")
    #expect(calculator.calculate("3pm EST 4pm to JFK").stringValue == "4:00 PM")
    #expect(calculator.calculate("3pm EST 4pm as Tokyo").stringValue == "5:00 AM")
    #expect(calculator.calculate("3pm EST 4pm London").stringValue == "4:00 PM")
}

@Test(arguments: ["5 in London time now", "5 in London time"])
func valueBeforeANamedPlaceTimeStaysItself(_ expression: String) {
    #expect(Calculator(customization: frozen).calculate(expression).stringValue == "5")
}

@Test func unitZoneTargetIsAZoneOnlyAfterADateOrAZone() {
    let calculator = Calculator(customization: frozen)
    for expression in ["MO time to CT", "mi time to pt", "ct time to pt"] {
        let tokens = calculator.calculate(expression).parsedExpression!.tokens
        #expect(tokens.contains { $0.converterIdentifier == .toUnit }, "\(expression)")
        #expect(calculator.calculate(expression).stringValue == "", "\(expression)")
    }
    #expect(calculator.calculate("5 kg in pt").evaluationResult == .error(.UnitMismatch))
    #expect(zone("now to CT") == "America/Chicago")
    #expect(zone("time in TX to CT") == "America/Chicago")
    #expect(zone("London time to CT") == "America/Chicago")
    #expect(calculator.calculate("5 kg to CT 3pm").parsedExpression!.tokens.contains { $0.converterIdentifier == .toTimezone })
    #expect(calculator.calculate("what time is it in ct when it's 5pm").stringValue == "12:00 PM")
}

@Test(arguments: ["Jan time", "JAN time", "time in JAN", "today in Jan time now", "hours of daylight in JAN"])
func monthWordIsNoPlace(_ expression: String) {
    let tokens = Calculator(customization: frozen).calculate(expression).parsedExpression!.tokens
    #expect(!tokens.contains { $0.place != nil || $0.children.contains { $0.place != nil } }, "\(expression)")
}

@Test(arguments: [("3 days ago in pt time", "America/Los_Angeles"), ("5 in CT time", "America/Chicago"), ("foo in pt time", "America/Los_Angeles")])
func zoneCodeBeforeItsTimeWordStaysAZone(_ expression: String, _ expected: String) {
    #expect(zone(expression) == expected)
}

@Test(arguments: ["time mo to ct", "date in mo to pt", "time at mo to CT", "London time kg", "PST time kg"])
func unitWordsAndUnitTimesGiveNothing(_ expression: String) {
    #expect(Calculator(customization: frozen).calculate(expression).stringValue == "")
}

@Test(arguments: [("5pm in sin", "Asia/Singapore"), ("time in sin", "Asia/Singapore"),
                  ("3:30pm to West Virginia", "America/New_York"), ("3:30pm to west virginia", "Europe/Lisbon")])
func zoneCodesAndBareFunctionNamesResolve(_ expression: String, _ expected: String) {
    #expect(zone(expression) == expected)
}

@Test func unitAfterTimeInConvertsNothing() {
    let calculator = Calculator(customization: frozen)
    #expect(calculator.calculate("time in EUR in USD").stringValue == "")
    #expect(calculator.calculate("time in kg in g").stringValue == "")
    #expect(calculator.calculate("time at kg to g").stringValue == "1,000 g")
    #expect(calculator.calculate("date in kg to g").stringValue == "1,000 g")
}

@Test func unitWordBeforeAtAndAPaceIsAWord() {
    let result = Calculator(customization: frozen).calculate("mi at 4:33/km")
    #expect(result.stringValue == "04:33/km")
    #expect(!result.parsedExpression!.tokens.contains { $0.type == .timezone })
}

@Test(arguments: ["in PST now", "in London now", "foo in JFK tomorrow", "(in PST now)"])
func weakDateAfterAConverterWithNothingToConvertIsAWord(_ expression: String) {
    #expect(Calculator(customization: frozen).calculate(expression).stringValue == "")
}

@Test func placeConverterTakesADateBeforeIt() {
    let calculator = Calculator(customization: frozen)
    #expect(!calculator.calculate("$5 in Nashville").parsedExpression!.tokens.contains { $0.type == .converter })
    #expect(zone("now in Tokyo") == "Asia/Tokyo")
    #expect(calculator.calculate("9am New York in London time").stringValue == "1:00 PM")
    #expect(calculator.calculate("9am in London time").stringValue == "9:00 AM")
}

@Test func citySlotTakesAirports() {
    #expect(Calculator(customization: frozen).calculate("LHR daylight hours").stringValue != "")
}

@Test func placeVariablesNameTheirPlace() {
    let collection = LineCollection(multiLineText: "x = Paris\ntime in x\n5pm x\ncoordinates of x\nx + 1\n3pm Tokyo to x", customization: frozen)
    collection.evaluateAll()
    guard case .variable(let variable)? = collection[0].result?.evaluationResult else { Issue.record("no variable"); return }
    #expect(variable.definition?.placeValue?.name == "Paris")
    #expect(collection[1].result?.stringValue == "4:30 PM")
    #expect(collection[2].result?.stringValue == "5:00 PM")
    #expect(collection[3].result?.stringValue == "48.85341°, 2.3488°")
    #expect(collection[4].result?.stringValue == "1")
    #expect(collection[5].result?.stringValue == "7:00 AM")
}

@Test(arguments: [
    ("5pm Paris 3pm", "Europe/Paris"), ("2024 HEATHROW", "Europe/London"), ("20 LHR", "Europe/London"),
])
func clockZonesFromPlacesAroundThem(_ expression: String, _ expected: String) {
    #expect(zone(expression) == expected)
}

@Test func lowerCaseAirportAndDayNumberKeepTheirMeaning() {
    let calculator = Calculator(customization: frozen)
    #expect(calculator.calculate("2024 Heathrow").stringValue == "2,024")
    #expect(calculator.calculate("March 20 LHR").stringValue == "March 20")
    #expect(calculator.calculate("20 LHR").stringValue == "8:00 PM")
}

@Test func variableNeverMatchesALiteralPrototypeWord() {
    let collection = LineCollection(multiLineText: "income = $100k\nincome × 1", customization: frozen)
    collection.evaluateAll()
    #expect(collection[1].result?.stringValue == "$100K")
}

@Test(arguments: [
    ("3pm Paris time tomorrow", "March 19"), ("tomorrow 3pm Paris time", "Tomorrow at 3:00 PM"), ("3pm EST time", "3:00 PM"),
    ("2024 SGN", "8:24 PM"), ("2024 Paris", "2,024"), ("2024 SAT", "2,024"), ("5pm SAT", "Saturday 5:00 PM"),
])
func zoneAfterAClockTimeTakesItsTimeWord(_ expression: String, _ value: String) {
    #expect(Calculator(customization: frozen).calculate(expression).stringValue == value)
}

@Test func timeWordStaysOutAfterANamedDay() {
    let tokens = Calculator(customization: frozen).calculate("March 4 3pm Paris time").parsedExpression!.tokens.filter { !$0.isWhitespace }
    #expect(tokens.map(\.type) == [.datestamp, .wordComment])
}

@Test(arguments: [
    ("time in New York LaGuardia", "New York"), ("time in New York State", "New York"), ("time in Chicago Midway", "Chicago"),
    ("time in Sao Paulo Congonhas", "Sao Paulo"),
])
func airportNamesComeAfterOtherNames(_ expression: String, _ place: String) {
    let tokens = Calculator(customization: frozen).calculate(expression).parsedExpression!.tokens
    #expect(tokens.first!.children.last!.stringValue == place)
}

@Test func placeNameGluedAfterADigitStaysAWord() {
    let calculator = Calculator(customization: frozen)
    #expect(calculator.calculate("5New York").stringValue == "5")
    #expect(calculator.calculate("5Port-au-Prince").stringValue == "5")
    #expect(calculator.calculate("5New Yorkers").stringValue == "")
}

@Test func usZoneNamesArePlaces() {
    let calculator = Calculator(customization: frozen)
    #expect(calculator.calculate("coordinates of CLT").stringValue == "")
}

@Test func unitWordStartsNoLongerName() {
    #expect(Calculator(customization: frozen).calculate("latitude of Stone Town").stringValue == "")
    #expect(zone("time in John F Kennedy") == "America/New_York")
    #expect(zone("time in mi") == "America/Detroit")
    #expect(zone("mi time") == "America/Detroit")
}

@Test func sunriseTakesAirportCoordinates() {
    #expect(Calculator(customization: frozen).calculate("sunrise in JAI").stringValue == "6:33 AM")
}

@Test func nowTakesNoClockAndAZoneBetweenADayAndAClockIsTheClocks() {
    let calculator = Calculator(customization: frozen)
    for expression in ["now 4pm", "now EST 4pm in JFK", "now EST 4pm"] {
        guard case .date(let stamp) = calculator.calculate(expression).evaluationResult else { Issue.record("\(expression) is no date"); continue }
        #expect(stamp.type == .clockTime)
    }
    guard case .date(let today) = calculator.calculate("today EST 4pm").evaluationResult else { Issue.record("today EST 4pm is no date"); return }
    #expect(today.timezone?.identifier == "America/New_York")
    #expect(calculator.calculate("today EST 4pm in JFK").parsedExpression!.tokens.first?.type == .wordComment)
}

@Test func amountOpenedForADayKeepsItsConverterTarget() {
    let tokens = Calculator(customization: frozen).calculate("$10 in EUR 1 Jan 2020").parsedExpression!.tokens
    #expect(tokens.contains { $0.type == .converter })
    #expect(tokens.contains { $0.type == .datestamp })
}

@Test func quarterBesideAClockTimeKeepsTheClockType() {
    let calculator = Calculator(customization: frozen)
    guard case .date(let stamp) = calculator.calculate("Q1 5 3pm").evaluationResult else { Issue.record("Q1 5 3pm is no date"); return }
    #expect(stamp.type == .clockTime)
    guard case .date(let week) = calculator.calculate("Q2 next week").evaluationResult else { Issue.record("Q2 next week is no date"); return }
    #expect(week.type == .dayMonthYear)
}

@Test func quarterWithAYearLeavesThePeriodItsStamp() {
    guard case .date(let stamp) = Calculator(customization: frozen).calculate("Q1 2024 next week").evaluationResult else { Issue.record("no date"); return }
    #expect(stamp.type == .nextWeek)
}

@Test func quarterBeforeAHolidayTakesTheHolidaysDayType() {
    guard case .date(let stamp) = Calculator(customization: frozen).calculate("Q1 Christmas").evaluationResult else { Issue.record("no date"); return }
    #expect(stamp.type == .dayMonthYear)
}

@Test(arguments: [
    ("3-3 March", "1 year"), ("03-03 March", "1 year"), ("31-31 March", "1 year"), ("29-29 Feb", "0"), ("3 to 3 March", "3"),
    ("2025-03-05 March", "2,023 days"), ("2025-03-03 March", "-31.533975M s"), ("2025-03-05 friday", "March 5, 2025"), ("2025-03-05 in March", "March 5, 2025"),
    ("3-5 March 4", "8 days"), ("5 3-5 March", "10 days"), ("3pm - 5pm 4", "8 hours"), ("3-5 March 4 kg", "4 kg"), ("3-5 March foo 4", "4"),
    ("$50 in EUR 2025-03-03 March 4", "Error: incompatible units"),
])
func dayRangeLines(_ expression: String, _ expected: String) {
    #expect(Calculator(customization: frozen).calculate(expression).stringValue == expected)
}

@Test(arguments: [
    ("Q1 March + 1", "March"), ("Q1 March - 1", "February"), ("Q1 5th Jan + 1", "January"), ("th Jan + 1", ""),
    ("Q1 5th March", ""), ("Q1, 5th March", ""), ("Q1 until 5th March", ""), ("Q1 5th March 2024", "March 2024"), ("Q1 5th 3pm", "3:00 PM"),
    ("Q1 Jan 5th", "January 5"), ("Q1 Friday 5th March", "March 5"), ("Q1 5th", "Jan 1\u{2009}–\u{2009}Mar 31, 2026"),
])
func quarterBeforeAMonthOrOrdinalLines(_ expression: String, _ expected: String) {
    #expect(Calculator(customization: frozen).calculate(expression).stringValue == expected)
}

@Test func quarterTakesTheNumberOfAnOrdinalDayAndLeavesItsSuffix() {
    let tokens = Calculator(customization: frozen).calculate("Q1 5th").parsedExpression?.tokens.filter { !$0.isWhitespace } ?? []
    #expect(tokens.map(\.stringValue) == ["Q1 5", "th"])
    #expect(tokens.map(\.type) == [.datespan, .ordinalSuffix])
}

@Test(arguments: [
    ("3-3 March 2024", "0 months"), ("3-3 March 2024 + 1", "1 month"), ("3-3 March 2024 3pm", "0 months"), ("3-3 March 2024 4", "0 months"),
    ("29-29 Feb 2024", "29"), ("3-5 March 3pm", "2 days"), ("3-5 March 2024 3pm", "2 days"),
])
func datedDayRangeLines(_ expression: String, _ expected: String) {
    #expect(Calculator(customization: frozen).calculate(expression).stringValue == expected)
}

@Test func datedDayRangeToItselfIsZeroMonths() {
    guard case .unitExpression(let expression) = Calculator(customization: frozen).calculate("3-3 March 2024").evaluationResult else {
        Issue.record("no amount"); return
    }
    #expect(expression.value == 0 && expression.unit.identifier == .months)
}

@Test(arguments: [
    ("March 3-3, 2024", "0 months"), ("March 3-4, 2024", "1 day"), ("Feb 28-1, 2024", "2 days"), ("March 3 3pm - 4, 2024", "1 day"),
    ("5pm - 3, 2024", "10 hours"), ("March 3-4, 1899", "1,899"), ("March 3-4, 2101", "2,101"), ("March 3-4, 2024 * 2", "2 days"),
])
func commaYearDayRangeLines(_ expression: String, _ expected: String) {
    #expect(Calculator(customization: frozen).calculate(expression).stringValue == expected)
}

@Test func commaYearMovesACalendarDayAndDropsItsClock() {
    guard case .timespan(let timespan) = Calculator(customization: frozen).calculate("March 3 2023 3pm - 4, 2024").evaluationResult,
          let interval = timespan.representedInterval else { Issue.record("no timespan"); return }
    let start = frozen.calendar.dateComponents([.year, .month, .day, .hour], from: interval.start)
    #expect([start.year, start.month, start.day, start.hour] == [2024, 3, 3, 0])
}

/// Stray-operator demotion keeps its "only words before a converter" flag as it goes, so `mo time kg` repeated never rescans the
/// line before each converter.
@Test func unitWordLinesDemoteInLinearTime() {
    func duration(_ length: Int) -> Duration {
        let expression = String(repeating: "mo time kg ", count: length / 11)
        return (0..<3).map { _ in calculationCPUTime(expression) }.min()!
    }
    let short = duration(10_000), long = duration(40_000)
    #expect(long < short * 8)
}

/// A word that starts no special-day name skips the phrase lookups; names of several words still read.
@Test func specialDayLookupsStartOnlyAtANameWord() {
    let words = DateWords.current(EngineCustomization(locale: Locale(identifier: "en_US")))
    #expect(words.mayStartDayName("Christ") && words.mayStartDayName("new") && words.mayStartDayName("Valentine"))
    #expect(!words.mayStartDayName("kg") && !words.mayStartDayName("mo"))
    let calculator = Calculator(customization: frozen)
    #expect(["new year's eve", "Christmas Eve", "Saint Valentine's Day", "foo christmas"].map { calculator.calculate($0).stringValue }
        == ["December 31", "December 24", "February 14, 2027", "December 25"])
}
