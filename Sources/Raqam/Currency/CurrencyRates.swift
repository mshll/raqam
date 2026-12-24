import Foundation

/// Units of each currency that one US dollar buys, from the bundled `rates.json`. Values keep their literal
/// digits (`3.6730420000000001`), so they are read from the text rather than through a JSON number.
final class StaticCurrencyRateProvider: CurrencyRateProvider, @unchecked Sendable {
    let defaultCurrencyRates: [String: Decimal]

    static let shared = StaticCurrencyRateProvider()

    private init() {
        let text = (try? String(contentsOf: StaticResources.url("rates"), encoding: .utf8)) ?? ""
        var rates: [String: Decimal] = [:]
        let pattern = try! NSRegularExpression(pattern: #""([^"]+)"\s*:\s*([-0-9.eE+]+)"#)
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let code = Range(match.range(at: 1), in: text), let number = Range(match.range(at: 2), in: text),
                  let value = Decimal(string: String(text[number]), locale: NumberSyntax.posix) else { continue }
            rates[String(text[code])] = value
        }
        defaultCurrencyRates = rates
    }

    func rateFor(request: CurrencyRateRequest) -> Decimal? {
        defaultCurrencyRates[request.toCurrency]
    }
}

extension CurrencyRateRequest {
    init(to identifier: UnitIdentifier, code: String, from base: UnitIdentifier = .currencyUSD, date: Date? = nil) {
        fromCurrency = base.currencyKey
        toCurrency = code
        quantity = 1
        self.date = date
        fromCurrencyUnit = base
        toCurrencyUnit = identifier
    }
}

/// Rate lookups made while a line is parsed: one lookup per currency token, USD and cents without a request, a nil answer retried once for
/// words and codes, sub-units through their mother currency.
struct CurrencyRates {
    let customization: EngineCustomization

    /// US dollars per unit of the currency, or nil when it has no rate and is not a unit in this parse.
    func factor(_ identifier: UnitIdentifier, form: CurrencyCatalogue.Form) -> Decimal? {
        if identifier == .currencyUSD { return 1 }
        guard let fractional = FractionalCurrency.byIdentifier[identifier] else {
            return attempts(form).firstMap { _ in rate(identifier, code: identifier.currencyKey) }.map(Self.reciprocal)
        }
        if fractional.mother == .currencyUSD { return fractional.fraction }
        return attempts(form).firstMap { _ in
            rate(fractional.mother, code: fractional.mother.currencyKey).map { fractional.fraction * Self.reciprocal($0) }
                ?? rate(identifier, code: fractional.requestCode).map(Self.reciprocal)
        }
    }

    private func attempts(_ form: CurrencyCatalogue.Form) -> Range<Int> {
        form == .word && customization.currencyRateProvider != nil && !customization.featureFlags.useDefaultRatesForUnhandledCurrencies ? 0..<2 : 0..<1
    }

    private func rate(_ identifier: UnitIdentifier, code: String) -> Decimal? {
        let request = CurrencyRateRequest(to: identifier, code: code)
        guard let provider = customization.currencyRateProvider else { return StaticCurrencyRateProvider.shared.rateFor(request: request) }
        HostCalls.note()
        if let rate = provider.rateFor(request: request) { return rate }
        return customization.featureFlags.useDefaultRatesForUnhandledCurrencies ? StaticCurrencyRateProvider.shared.rateFor(request: request) : nil
    }

    private static func reciprocal(_ rate: Decimal) -> Decimal {
        CurrencyArithmetic.ratio(1, rate)
    }
}
