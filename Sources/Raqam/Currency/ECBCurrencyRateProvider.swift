import Foundation

/// Rates from the European Central Bank's daily reference XML. Starts empty, so only USD is recognised until `updateRates()` succeeds; a
/// failed update empties the table. Rates are stored per US dollar and lookups ignore the request's base currency and date.
public class ECBCurrencyRateProvider: CurrencyRateProvider, @unchecked Sendable {
    static let url = URL(string: "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml")!

    private let rates = Mutex<[String: Decimal]>([:])

    public init() {}

    public func updateRates() async -> Bool {
        let rates = await Task.detached(priority: .userInitiated) { Self.rates(XMLParser(contentsOf: Self.url)) }.value
        return store(rates)
    }

    func store(_ rates: [String: Decimal]) -> Bool {
        self.rates.withLock { $0 = rates }
        return !rates.isEmpty
    }

    /// Euro rates divided by the dollar rate, with EUR as one over it; empty when parsing fails or USD is missing.
    static func rates(_ parser: XMLParser?) -> [String: Decimal] {
        guard let parser else { return [:] }
        let delegate = ECBXMLParser()
        parser.delegate = delegate
        guard parser.parse(), let usd = delegate.euroRates["USD"] else { return [:] }
        var rates = ["EUR": CurrencyArithmetic.ratio(1, usd)]
        for (code, rate) in delegate.euroRates where code != "USD" {
            rates[code] = CurrencyArithmetic.ratio(rate, usd)
        }
        return rates
    }

    public func rateFor(request: CurrencyRateRequest) -> Decimal? {
        rates.withLock { $0[request.toCurrency] }
    }
}

private final class ECBXMLParser: NSObject, XMLParserDelegate {
    var euroRates: [String: Decimal] = [:]

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        guard let currency = attributes["currency"], let rate = attributes["rate"] else { return }
        euroRates[currency] = Decimal(string: rate) ?? 0
    }
}
