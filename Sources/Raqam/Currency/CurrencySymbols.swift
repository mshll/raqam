import Foundation

extension UnitSymbolReplacement.UnitSymbolReplacementPosition {
    public var description: String {
        switch self {
        case .before: "Before"
        case .beforeWithSpace: "Before (with space)"
        case .after: "After"
        case .afterWithSpace: "After (with space)"
        }
    }
}

extension UnitSymbolReplacement {
    private static let entries: [(String, String, UnitSymbolReplacementPosition)] = [
        ("AED", "AED", .beforeWithSpace), ("AUD", "A$", .before), ("BGN", "лв", .afterWithSpace), ("BRL", "R$", .before),
        ("BTC", "₿", .before), ("CAD", "C$", .before), ("CHF", "CHF", .beforeWithSpace), ("CZK", "Kč", .afterWithSpace),
        ("DKK", "kr", .afterWithSpace), ("EUR", "€", .before), ("GBP", "£", .before), ("HKD", "HK$", .before),
        ("HRK", "kn", .afterWithSpace), ("HUF", "Ft", .afterWithSpace), ("IDR", "Rp", .beforeWithSpace), ("ILS", "₪", .before),
        ("INR", "₹", .beforeWithSpace), ("JPY", "¥", .before), ("KRW", "₩", .before), ("KZT", "₸", .before),
        ("MYR", "RM", .before), ("NGN", "₦", .before), ("NZD", "NZ$", .before), ("PHP", "₱", .before),
        ("PKR", "Rs", .before), ("PLN", "zł", .afterWithSpace), ("QAR", "﷼", .afterWithSpace), ("RON", "lei", .afterWithSpace),
        ("RUB", "₽", .before), ("SAR", "﷼", .after), ("SGD", "S$", .before), ("Satoshi", "丰", .before),
        ("THB", "฿", .before), ("TRY", "₺", .before), ("TWD", "NT$", .before), ("TZS", "TSh", .afterWithSpace),
        ("UAH", "₴", .before), ("USD", "$", .before), ("VND", "₫", .before),
    ]

    private static let base = entries.map { UnitSymbolReplacement(original: $0.0, replacement: $0.1, position: $0.2) }

    private static let cache = Mutex(LastHitCache<CurrencyLocale, [UnitSymbolReplacement]>(capacity: FunctionList.compileCacheCapacity))

    /// The automatic symbol table for a locale: the base table adjusted to the locale's currency.
    public static func standardCustomSymbolsFor(locale: Locale) -> [UnitSymbolReplacement] {
        standardCustomSymbols(locale, CurrencyLocale(locale))
    }

    static func standardCustomSymbols(_ locale: Locale, _ currency: CurrencyLocale) -> [UnitSymbolReplacement] {
        if let table = cache.withLock({ $0[currency] }) { return table }
        let table = symbols(for: locale, currency)
        return cache.withLock { $0.insert(table, for: currency) }
    }

    private static func symbols(for locale: Locale, _ currency: CurrencyLocale) -> [UnitSymbolReplacement] {
        guard let code = currency.code, let symbol = currency.symbol, symbol != code else { return base }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .currency
        let sample = formatter.string(from: 10) ?? ""
        let before = !(sample.first.map { $0.isASCII && $0.isNumber } ?? false)
        let spaced = sample.contains { $0.isWhitespace }
        let position: UnitSymbolReplacementPosition = before ? (spaced ? .beforeWithSpace : .before) : (spaced ? .afterWithSpace : .after)
        var table = base
        if symbol == "$" {
            table.removeAll { $0.originalSymbol == code }
            if code != "USD", let index = table.firstIndex(where: { $0.originalSymbol == "USD" && $0.replacementSymbol == "$" }) {
                table[index] = UnitSymbolReplacement(original: "USD", replacement: "US$", position: .before)
            }
            table.append(UnitSymbolReplacement(original: code, replacement: "$", position: position))
        } else {
            table.removeAll { $0.replacementSymbol == symbol && $0.originalSymbol != code }
            table = table.map { $0.originalSymbol == code ? UnitSymbolReplacement(original: code, replacement: $0.replacementSymbol, position: position) : $0 }
            if !table.contains(where: { $0.originalSymbol == code && $0.replacementSymbol == symbol }) {
                table.append(UnitSymbolReplacement(original: code, replacement: symbol, position: position))
            }
        }
        return stableSorted(table)
    }

    private static func stableSorted(_ table: [UnitSymbolReplacement]) -> [UnitSymbolReplacement] {
        table.enumerated().sorted { lhs, rhs in
            let a = Array(lhs.element.originalSymbol.utf8), b = Array(rhs.element.originalSymbol.utf8)
            return a == b ? lhs.offset < rhs.offset : a.lexicographicallyPrecedes(b)
        }.map(\.element)
    }
}

/// What the currency caches read from a locale. The user's currency format preference changes the symbol of
/// `Locale.current` and keeps its identifier.
struct CurrencyLocale: Hashable {
    let identifier: String
    let symbol: String?
    let code: String?

    init(_ locale: Locale) {
        identifier = locale.identifier
        symbol = locale.currencySymbol
        code = locale.currency?.identifier
    }
}
