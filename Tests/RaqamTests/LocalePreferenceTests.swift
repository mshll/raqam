import Foundation
import Testing
@testable import Raqam

/// A locale whose identifier is the plain one's while some values differ, as `Locale.current` has after the user changes
/// a number or currency format in System Settings. It bridges only the overridden keys: `currency` and the formatters
/// still follow the identifier.
private final class PreferencesLocale: NSLocale, @unchecked Sendable {
    private let base: NSLocale
    private let overrides: [NSLocale.Key: String]

    init(_ identifier: String, _ overrides: [NSLocale.Key: String]) {
        base = NSLocale(localeIdentifier: identifier)
        self.overrides = overrides
        super.init(localeIdentifier: identifier)
    }

    required init?(coder: NSCoder) { nil }

    override var localeIdentifier: String { base.localeIdentifier }

    override func object(forKey key: NSLocale.Key) -> Any? { overrides[key] ?? base.object(forKey: key) }

    override func displayName(forKey key: NSLocale.Key, value: Any) -> String? { base.displayName(forKey: key, value: value) }
}

private func preferences(_ identifier: String, _ overrides: [NSLocale.Key: String]) -> Locale {
    PreferencesLocale(identifier, overrides) as Locale
}

private func value(_ expression: String, _ locale: Locale, symbols: [UnitSymbolReplacement]? = nil) -> String {
    var customization = EngineCustomization.standardWith(locale: locale)
    if let symbols { customization.currencySymbolSettings = .manualWith(symbols: symbols) }
    return Calculator(customization: customization).calculate(expression).stringValue
}

@Test func theSeamKeepsTheIdentifierAndChangesTheValues() {
    let locale = preferences("en_US", [.decimalSeparator: ",", .currencySymbol: "€"])
    #expect(locale.identifier == "en_US")
    #expect(locale.decimalSeparator == ",")
    #expect(locale.currencySymbol == "€")
}

/// es_CU `$` is CUP, which has no unit, so `5 dollars` = 5; with another symbol `dollar` is USD. One symbol table for both
/// isolates the catalogue's own read of the locale.
@Test func dollarFollowsTheLocaleCurrencySymbolAcrossCalculations() {
    let table = UnitSymbolReplacement.standardCustomSymbolsFor(locale: Locale(identifier: "en_US"))
    let plain = Locale(identifier: "es_CU"), renamed = preferences("es_CU", [.currencySymbol: "CUP"])
    #expect(value("5 dollars", plain, symbols: table) == "5")
    #expect(value("5 dollars", renamed, symbols: table) == "$5.00")
    #expect(value("5 dollars", plain, symbols: table) == "5")
}

/// A locale currency symbol of `€` takes `€` from EUR in the automatic table.
@Test func theAutomaticSymbolTableFollowsTheLocaleCurrencySymbolAcrossCalculations() {
    let plain = Locale(identifier: "en_US"), euroSymbol = preferences("en_US", [.currencySymbol: "€"])
    let first = UnitSymbolReplacement.standardCustomSymbolsFor(locale: plain)
    let renamed = UnitSymbolReplacement.standardCustomSymbolsFor(locale: euroSymbol)
    #expect(first.contains { $0.originalSymbol == "EUR" && $0.replacementSymbol == "€" })
    #expect(!renamed.contains { $0.originalSymbol == "EUR" && $0.replacementSymbol == "€" })
    #expect(UnitSymbolReplacement.standardCustomSymbolsFor(locale: plain) == first)
    #expect(value("€5", plain) == "€5.00")
    #expect(value("€5", euroSymbol) == "5.00 EUR")
    #expect(value("€5", plain) == "€5.00")
}

/// Converter prototypes lex with the locale's number syntax, so separators key the list.
@Test func converterListsFollowTheLocaleSeparators() {
    func context(_ locale: Locale) -> ParseContext {
        let customization = EngineCustomization.standardWith(locale: locale)
        return ParseContext(source: Source(""), customization: customization, variables: VariableList(), commenting: .none, vocabulary: .current(locale: locale))
    }
    let plain = ConverterList.current(context(Locale(identifier: "en_US")))
    let swapped = ConverterList.current(context(preferences("en_US", [.decimalSeparator: ",", .groupingSeparator: "."])))
    #expect(plain !== swapped)
    #expect(ConverterList.current(context(Locale(identifier: "en_US"))) === plain)
}
