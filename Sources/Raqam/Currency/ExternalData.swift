import Foundation

/// One country's income tax rules from `taxes.json`, computed in `Double`.
struct IncomeTaxRates: Decodable, Sendable {
    struct Bracket: Decodable, Sendable {
        let upTo: Double?
        let rate: Double
    }

    struct Taper: Decodable, Sendable {
        let startAt: Double
        let rate: Double
    }

    struct Levy: Decodable, Sendable {
        let rate: Double
        let threshold: Double
    }

    enum Query {
        case tax, afterTax, effectiveRate
    }

    let currency: String
    let standardDeduction: Double?
    let brackets: [Bracket]
    let personalAllowanceTaper: Taper?
    let levies: [Levy]?

    static let byCountry: [String: IncomeTaxRates] = StaticResources.decode([String: [String: IncomeTaxRates]].self, "taxes").compactMapValues { years in
        years.max { $0.key < $1.key }?.value
    }

    /// Brackets apply to the income less the standard deduction, in file order (an out-of-order bound gives a negative width). Above the
    /// taper start, with a zero-rate first bracket, the allowance shrinks: the first two bounds move down. Levies apply to the whole income
    /// strictly above their threshold.
    func tax(on income: Double) -> Double {
        var bounds = brackets.map(\.upTo)
        if let taper = personalAllowanceTaper, income > taper.startAt, let first = brackets.first, first.rate == 0, let bound = first.upTo {
            let shrink = min(bound, (income - taper.startAt) * taper.rate)
            bounds[0] = bound - shrink
            if bounds.count > 1, let second = bounds[1] { bounds[1] = second - shrink }
        }
        var tax = 0.0, previous = 0.0, rest = max(income - (standardDeduction ?? 0), 0)
        for (bracket, bound) in zip(brackets, bounds) {
            guard rest > 0 else { break }
            let width = bound.map { min(rest, $0 - previous) } ?? rest
            if let bound { previous = bound }
            tax += bracket.rate * width
            rest -= width
        }
        for levy in levies ?? [] where income > levy.threshold {
            tax += income * levy.rate
        }
        return tax
    }

    func answer(_ query: Query, income: Double) -> Double? {
        let tax = tax(on: income)
        switch query {
        case .tax: return tax
        case .afterTax: return income - tax
        case .effectiveRate: return income > 0 ? tax / income : nil
        }
    }

    /// A plain number is in the country's currency, another currency is converted to it first, any other unit is kept.
    static func evaluate(_ query: Query, amount: EvaluationResult, countryCode: String, customization: EngineCustomization) -> EvaluationResult? {
        guard let rates = byCountry[countryCode] else { return EvaluationResult.none }
        var expression = amount.unitExpressionValue
        // An amount already in the country currency is not converted, so its digits stay (`income tax on ¥1e25 in Japan`),
        // and the country currency's rate is not asked for (`income tax on €50000 in Germany` asks for EUR once).
        if let current = expression, current.unit.isCurrency, current.unit.identifier != CurrencyCatalogue.identifier(rates.currency),
           let unit = Self.currencyUnit(rates.currency, customization) {
            expression = current.converted(to: unit)
        }
        guard let income = (expression?.value ?? amount.decimalValue).map(Self.double), let result = rates.answer(query, income: income) else { return EvaluationResult.none }
        let value = Decimal(result)
        if query == .effectiveRate { return .percentage(Percentage(decimalValue: value)) }
        return expression.map { .unitExpression(UnitExpression(value: value, unit: $0.unit)) } ?? .decimal(value)
    }

    static func currencyUnit(_ code: String, _ customization: EngineCustomization) -> RaqamUnit? {
        CurrencyCatalogue.identifier(code).flatMap { identifier in CurrencyRates(customization: customization).factor(identifier, form: .symbol).map { RaqamUnit.currency(identifier, factor: $0) } }
    }

    /// Correctly rounded: `NSDecimalNumber.doubleValue` is not (1e30 gives 9.999999999999999e29).
    static func double(_ value: Decimal) -> Double {
        Double(value.description) ?? NSDecimalNumber(decimal: value).doubleValue
    }
}

/// Consumer price indexes: a host `InflationDataProvider`, else the bundled annual US table.
enum Inflation {
    static let usdTable: [Int: Double] = Dictionary(uniqueKeysWithValues: StaticResources.decode([String: Double].self, "prices").compactMap { key, value in
        Int(key).map { ($0, value) }
    })

    /// A provider answers for every currency. For USD only, a nil answer for a bare current year asks again with the current month, then
    /// any nil falls back to the table; other currencies stop at the first nil. The table has no years before 1913, and years after its
    /// last one reuse the last value up to the current year.
    static func cpi(currency: String, year: Int, month: Int?, today: (year: Int, month: Int), provider: (any InflationDataProvider)?) -> Double? {
        guard year <= today.year else { return nil }
        let retry = currency == "USD" && year == today.year && month == nil ? [today.month] : []
        for month in [month] + retry {
            if provider != nil { HostCalls.note() }
            if let cpi = provider?.cpiFor(request: InflationDataRequest(currencyCode: currency, year: year, month: month)) {
                return IncomeTaxRates.double(cpi)
            }
        }
        guard currency == "USD", let first = usdTable.keys.min(), let last = usdTable.keys.max(), year >= first else { return nil }
        return usdTable[min(year, last)]
    }

    /// In Double, with the amount's currency or the locale's for a plain number; another unit has none (`100 kg from 1990
    /// in 2020`, also with a provider).
    static func adjusted(_ amount: EvaluationResult, from: (year: Int, month: Int?), to: (year: Int, month: Int?), customization: EngineCustomization, currentYear: Int) -> EvaluationResult? {
        let expression = amount.unitExpressionValue
        if let expression, !expression.unit.isCurrency { return EvaluationResult.none }
        let currency = expression.map { $0.unit.identifier.currencyKey } ?? customization.locale.currency?.identifier ?? "USD"
        let provider = customization.inflationDataProvider
        let today = (year: currentYear, month: customization.calendar.component(.month, from: customization.clock()))
        guard let value = (expression?.value ?? amount.decimalValue).map(IncomeTaxRates.double),
              let start = cpi(currency: currency, year: from.year, month: from.month, today: today, provider: provider),
              let end = cpi(currency: currency, year: to.year, month: to.month, today: today, provider: provider) else { return EvaluationResult.none }
        return scaled(amount, decimal(value * (end / start)))
    }

    static func predictedWorth(_ amount: EvaluationResult, year: Int, rate: Decimal, currentYear: Int) -> EvaluationResult? {
        guard year >= currentYear, let value = (amount.unitExpressionValue?.value ?? amount.decimalValue).map(IncomeTaxRates.double) else { return EvaluationResult.none }
        // Times the inverse growth, not divided by it: the last digits differ (`1e30 … in 2031 with 2/3 inflation`). The
        // current year still goes through Double (`1/3 … in 2026` = 0.333333333333333248).
        return scaled(amount, decimal(value * (1 / pow(1 + IncomeTaxRates.double(rate), Double(year - currentYear)))))
    }

    /// An infinite result is NaN, shown as `Error: ∞` (`what will 100 be worth in 2030 with -100% inflation`).
    private static func decimal(_ value: Double) -> Decimal {
        value.isFinite ? Decimal(value) : .nan
    }

    private static func scaled(_ amount: EvaluationResult, _ value: Decimal) -> EvaluationResult {
        amount.unitExpressionValue.map { .unitExpression(UnitExpression(value: value, unit: $0.unit)) } ?? .decimal(value)
    }
}
