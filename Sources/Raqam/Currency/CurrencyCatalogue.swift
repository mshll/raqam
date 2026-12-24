import Foundation

/// A currency counted in hundredths or smaller parts of another.
struct FractionalCurrency: Sendable {
    let identifier: UnitIdentifier
    let mother: UnitIdentifier
    let fraction: Decimal
    let symbol: String

    static let all = [
        FractionalCurrency(identifier: .currencyDollarCents, mother: .currencyUSD, fraction: Decimal(sign: .plus, exponent: -2, significand: 1), symbol: "cents"),
        FractionalCurrency(identifier: .currencyEuroCents, mother: .currencyEUR, fraction: Decimal(sign: .plus, exponent: -2, significand: 1), symbol: "euro cents"),
        FractionalCurrency(identifier: .currencyBritishPence, mother: .currencyGBP, fraction: Decimal(sign: .plus, exponent: -2, significand: 1), symbol: "pence"),
        FractionalCurrency(identifier: .currencySatoshi, mother: .currencyBTC, fraction: Decimal(sign: .plus, exponent: -8, significand: 1), symbol: "Satoshi"),
        FractionalCurrency(identifier: .currencyGwei, mother: .currencyETH, fraction: Decimal(sign: .plus, exponent: -9, significand: 1), symbol: "GWEI"),
        FractionalCurrency(identifier: .currencyWei, mother: .currencyETH, fraction: Decimal(sign: .plus, exponent: -18, significand: 1), symbol: "WEI"),
    ]

    static let byIdentifier = Dictionary(uniqueKeysWithValues: all.map { ($0.identifier, $0) })

    /// The code sent to a rate provider when the mother currency has no rate (`BritishPence`, `Satoshi`).
    var requestCode: String { String(identifier.rawValue.dropFirst("currency".count)) }
}

extension UnitIdentifier {
    var isCurrency: Bool { rawValue.hasPrefix("currency") }

    /// The code in `currencies.json` and `rates.json` (`USD`, `Satoshi`).
    var currencyKey: String { String(rawValue.dropFirst("currency".count)) }

    /// The symbol a currency unit carries in `debug` (`USD`, `cents`, `GWEI`).
    var currencySymbol: String { FractionalCurrency.byIdentifier[self]?.symbol ?? currencyKey }
}

extension EngineCustomization {
    public static var realWorldCurrencies: Set<UnitIdentifier> {
        Set(UnitIdentifier.allCases.filter { $0.isCurrency && FractionalCurrency.byIdentifier[$0] == nil && !CurrencyPrecision.cryptoCodes.contains($0.currencyKey) })
    }

    public static var cryptoCurrencies: Set<UnitIdentifier> {
        Set(CurrencyPrecision.cryptoCodes.compactMap { UnitIdentifier(rawValue: "currency" + $0) })
    }

    @available(*, deprecated, message: "Use `EngineCustomization/currencySymbolSettings` instead.")
    public var customSymbols: [UnitSymbolReplacement] {
        get { currencySymbols(CurrencyLocale(locale)) }
        set { currencySymbolSettings = .manualWith(symbols: newValue) }
    }

    func currencySymbols(_ currency: CurrencyLocale) -> [UnitSymbolReplacement] {
        switch currencySymbolSettings {
        case .automatic: UnitSymbolReplacement.standardCustomSymbols(locale, currency)
        case .manualWith(let symbols): symbols
        }
    }
}

extension RaqamUnit {
    public var isCryptoCurrency: Bool { CurrencyPrecision.cryptoCodes.contains(identifier.currencyKey) && identifier.isCurrency }
}

/// Currency words and symbols for one vocabulary language, locale, symbol table and currency set. Words (codes, aliases, `dollar(s)`,
/// `gwei`, `wei`) match as written, then lowercased; symbols match only as written.
struct CurrencyCatalogue: Sendable {
    let words: [String: UnitIdentifier]
    let symbols: [String: UnitIdentifier]
    /// The table entry that formats each currency: the first one in table order.
    let display: [UnitIdentifier: UnitSymbolReplacement]
    /// UTF-16 length of the longest word or symbol without spaces: bounds the glued runs tried.
    let longestGlued: Int
    /// First words of multi-lexeme currency words (`BaseLexemes.firstWords`); table symbols (`HK$`) are not in it.
    let firstWords: Set<String>

    private struct Description: Decodable {
        let symbol: String
        let names: [String]
    }

    private init(language: String, locale: CurrencyLocale, table: [UnitSymbolReplacement], set: EngineCustomization.CurrencySet) {
        var words: [String: UnitIdentifier] = [:]
        if set == .none {
            for identifier in Self.basicCurrencies {
                words[identifier.currencyKey] = identifier
                words[identifier.currencyKey.lowercased()] = identifier
            }
            words["euro"] = .currencyEUR
            words["euros"] = .currencyEUR
        } else {
            for key in StaticResources.decode([String: Description].self, "currencies", in: "en").keys {
                words[key] = Self.identifier(key)
                words[key.lowercased()] = Self.identifier(key)
            }
            // A word two currencies share (`zambian kwacha`: ZMK and ZMW) goes to the first code in sorted order, so the answer does not
            // depend on hash order. A code with no unit (`BYR`) still claims its words, which then match nothing.
            var described: [String: UnitIdentifier?] = [:]
            for (key, description) in StaticResources.decode([String: Description].self, "currencies", in: language).sorted(by: { $0.key < $1.key }) {
                let identifier = Self.identifier(key)
                for word in [key, key.lowercased(), description.symbol] + description.names where described.index(forKey: word) == nil {
                    described[word] = .some(identifier)
                }
            }
            for (word, identifier) in described { words[word] = identifier }
            words["gwei"] = .currencyGwei
            words["wei"] = .currencyWei
            // `dollar(s)` is the locale's `$` currency, even one without a unit (es_CU: CUP, so `5 dollars` = 5).
            if let dollar = locale.symbol == "$" ? locale.code.flatMap(Self.identifier) : .currencyUSD {
                words["dollar"] = dollar
                words["dollars"] = dollar
            }
        }
        var symbols: [String: UnitIdentifier] = [:]
        var display: [UnitIdentifier: UnitSymbolReplacement] = [:]
        for entry in table {
            guard let identifier = Self.identifier(entry.originalSymbol) else { continue }
            if set != .none || Self.basicCurrencies.contains(identifier) { symbols[entry.replacementSymbol] = identifier }
            if display[identifier] == nil { display[identifier] = entry }
        }
        self.words = words
        self.symbols = symbols
        self.display = display
        longestGlued = (Array(words.keys) + symbols.keys).filter { !$0.contains(" ") }.map(\.utf16.count).max() ?? 1
        firstWords = BaseLexemes.firstWords(words.keys)
    }

    /// The currencies of the `.none` set (`EngineCustomization(locale:)`, `Calculator.basic`): codes, `euro(s)` and symbols only.
    static let basicCurrencies: Set<UnitIdentifier> = [.currencyUSD, .currencyEUR, .currencyGBP, .currencyAUD]

    static func identifier(_ key: String) -> UnitIdentifier? {
        switch key {
        case "cents": .currencyDollarCents
        case "euro cents": .currencyEuroCents
        case "pence": .currencyBritishPence
        default: UnitIdentifier(rawValue: "currency" + key).flatMap { $0.isCurrency ? $0 : nil }
        }
    }

    enum Form {
        case word
        case symbol
    }

    func match(_ text: String) -> (identifier: UnitIdentifier, form: Form)? {
        if let identifier = words[text] { return (identifier, .word) }
        if let identifier = symbols[text] { return (identifier, .symbol) }
        if let identifier = words[text.lowercased()] { return (identifier, .word) }
        return nil
    }

    private struct Key: Hashable {
        let language: String
        let locale: CurrencyLocale
        let table: [UnitSymbolReplacement]
        let set: EngineCustomization.CurrencySet
    }

    private static let cache = Mutex(LastHitCache<Key, CurrencyCatalogue>(capacity: FunctionList.compileCacheCapacity))

    static func current(_ customization: EngineCustomization) -> CurrencyCatalogue {
        let locale = CurrencyLocale(customization.locale)
        let key = Key(language: StaticResources.vocabularyLanguage, locale: locale, table: customization.currencySymbols(locale), set: customization.currencySet)
        if let catalogue = cache.withLock({ $0[key] }) { return catalogue }
        let catalogue = CurrencyCatalogue(language: key.language, locale: locale, table: key.table, set: key.set)
        return cache.withLock { $0.insert(catalogue, for: key) }
    }
}
