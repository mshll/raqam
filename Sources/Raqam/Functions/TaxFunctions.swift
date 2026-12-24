import Foundation

/// Income tax and inflation, computed in Currency/ExternalData.swift. A country or state without a table gives none (`income tax on $100k in
/// Scotland`, `… in California`).
extension WordFunctionHandler {
    static var taxAndInflation: [WordFunctionHandler] {
        [
            WordFunctionHandler([.incomeTax, .incomeAfterTax, .effectiveTaxRate]) { call in
                let query: IncomeTaxRates.Query = switch call.identifier {
                case .incomeTax: .tax
                case .incomeAfterTax: .afterTax
                default: .effectiveRate
                }
                guard let code = call.arguments.lazy.compactMap({ $0.matchedToken.place?.taxCountryCode }).first,
                      let amount = call.arguments.first(where: { $0.matchedToken.place == nil }) else { return .none }
                let value = amount.functionArgument.resolved
                return InflationTerms.kept(value, IncomeTaxRates.evaluate(query, amount: value, countryCode: code, customization: call.customization))
            },
            WordFunctionHandler([.dollarWorthAdjustedForInflation, .dollarWorthFromTodayAdjustedForInflation, .dollarWorthToTodayAdjustedForInflation]) { call in
                let customization = call.customization
                let today = InflationTerms.today(customization, customization.calendar)
                let dates = call.values.compactMap { InflationTerms.yearAndMonth($0, customization, customization.calendar) }
                guard let amount = InflationTerms.amount(call) else { return .none }
                let span: (from: (year: Int, month: Int?), to: (year: Int, month: Int?))
                switch (call.identifier, dates.count) {
                case (.dollarWorthAdjustedForInflation, 2): span = (dates[0], dates[1])
                case (.dollarWorthFromTodayAdjustedForInflation, 1): span = (today, dates[0])
                case (.dollarWorthToTodayAdjustedForInflation, 1): span = (dates[0], today)
                default: return .none
                }
                return InflationTerms.kept(amount, Inflation.adjusted(amount, from: span.from, to: span.to, customization: customization, currentYear: today.year))
            },
            WordFunctionHandler([.predictedDollarWorthGivenInflation]) { call in
                let customization = call.customization
                guard let amount = InflationTerms.amount(call),
                      let year = call.values.lazy.compactMap({ InflationTerms.yearAndMonth($0, customization, InflationTerms.gregorian, zone: customization.machineCalendar.timeZone) }).first?.year,
                      let rate = InflationTerms.slot(call, .type(.percentage)).flatMap({ Finance.rate($0) ?? $0.decimalValue }) else { return .none }
                return InflationTerms.kept(amount, Inflation.predictedWorth(amount, year: year, rate: rate, currentYear: InflationTerms.today(customization, InflationTerms.gregorian).year))
            },
        ]
    }
}

/// Reads the operands of the inflation functions: the amount, and dates as (year, month); a bare year has no month.
enum InflationTerms {
    /// The amount is the number slot, whatever it holds, a boolean as 1 or 0 (`what is 200% from March 2020 in March 2021`
    /// = 209.396%, `what is true from today in today` = 1). It must be the first slot: ja `__datestamp からの 500 は …` is none.
    static func amount(_ call: WordFunctionCall) -> EvaluationResult? {
        guard call.token.wordFunction?.prototypes.first(where: \.isArgument) == .arithmeticEntity else { return nil }
        return slot(call, .arithmeticEntity)?.counted
    }

    static func slot(_ call: WordFunctionCall, _ prototype: TokenPrototype) -> EvaluationResult? {
        let slots = call.token.wordFunction?.prototypes.filter(\.isArgument) ?? []
        guard let index = slots.firstIndex(of: prototype), index < call.arguments.count else { return nil }
        return call[index].resolved
    }

    /// A percentage amount stays a percentage (`20% after tax in US` = 20%, `income tax on 50% in Germany` = 0%).
    static func kept(_ amount: EvaluationResult, _ result: EvaluationResult?) -> EvaluationResult {
        if case .percentage = amount, case .decimal(let value)? = result { return .percentage(Percentage(decimalValue: value)) }
        return result ?? .none
    }

    /// A prediction reads Gregorian years whatever the calendar: ar_SA `what will 100 be worth in 2030 with 3% inflation` reads 2030 AH as
    /// 2591 against 2026, n = 565. The price table reads years in the calendar: buddhist `100 from 2000 is worth what today` =
    /// 186.9587688734, islamic-umalqura `100 from 1447 is worth what today` is none. A prediction reads the year in the machine zone (`in
    /// 2030` is 2029 on a UTC machine with a Kuwait calendar).
    static func yearAndMonth(_ value: EvaluationResult, _ customization: EngineCustomization, _ calendar: Calendar, zone: TimeZone? = nil) -> (year: Int, month: Int?)? {
        guard let datestamp = value.resolved.datestampValue else { return nil }
        var calendar = calendar
        calendar.timeZone = datestamp.timezone ?? zone ?? customization.timeZone
        let components = calendar.dateComponents([.year, .month], from: datestamp.date)
        guard let year = components.year else { return nil }
        return (year, datestamp.type == .nakedYear ? nil : components.month)
    }

    static func today(_ customization: EngineCustomization, _ calendar: Calendar) -> (year: Int, month: Int?) {
        var calendar = calendar
        calendar.timeZone = customization.timeZone
        let components = calendar.dateComponents([.year, .month], from: customization.clock())
        return (components.year ?? 0, components.month)
    }

    static let gregorian = Calendar(identifier: .gregorian)
}

extension Place {
    /// England, Wales and Northern Ireland pay the United Kingdom's income tax; Scotland sets its own rates.
    private static let unitedKingdomRates: Set<String> = ["England", "Wales", "Northern Ireland"]

    fileprivate var taxCountryCode: String? {
        isCountry && Self.unitedKingdomRates.contains(name) ? "GB" : countryCode
    }
}
