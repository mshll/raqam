import Foundation

/// Unit words for one vocabulary language and customization: every `units.json` symbol and name, English underneath, plus
/// custom unit names. A query matches as written, then lowercased (keys are not lowercased). A key several units share goes to the
/// `clashDefaults` unit; `unitSystem` remaps volume and fuel names. A unit shows the symbol of the language whose word matched (ru
/// `2 rad` = 2 rad, `2 рад` = 2 рад). The resource words are shared by every customization with the same language, unit system and date
/// seeking; a list adds its own custom units and its font-size and workday units on top.
final class UnitList: Sendable {
    private let base: Base
    /// Custom units, then em, rem and workday units built for this customization; these win over the shared words.
    private let own: [String: RaqamUnit]
    private let ownPrefixes: Set<String>
    /// First words of multi-lexeme unit names (`BaseLexemes.firstWords`).
    let firstWords: Set<String>

    var symbols: [UnitIdentifier: String] { base.symbols }

    /// The resource words of one language, unit system and date seeking.
    private final class Base: Sendable {
        let units: [String: RaqamUnit]
        let symbols: [UnitIdentifier: String]
        /// Every prefix of every key, so a phrase scan stops as soon as no key can follow.
        let prefixes: Set<String>
        let firstWords: Set<String>
        /// Keys whose unit scales with the base font size (em, rem) or the hours per workday.
        let scaled: [(key: String, identifier: UnitIdentifier, symbol: String)]

        init(_ key: BaseKey) {
            var identifiers: [String: (UnitIdentifier, Int)] = [:]
            var tables: [[UnitIdentifier: String]] = []
            for localization in StaticResources.layers(key.language) {
                let descriptions = StaticResources.decode([Description].self, "units", in: localization)
                identifiers.reserveCapacity(identifiers.count + descriptions.reduce(0) { $0 + 1 + $1.names.count })
                var table: [UnitIdentifier: String] = [:]
                for description in descriptions {
                    guard let identifier = UnitIdentifier(rawValue: description.unit) else { continue }
                    table[identifier] = description.symbol
                    // A phrase with a period never matches (ru `ч. ложка`, `л. с.`); `a.l.` does.
                    for key in [description.symbol] + description.names where !(key.contains(" ") && key.contains(".")) {
                        identifiers[key] = (UnitList.clashDefaults[key] ?? identifier, tables.count)
                    }
                }
                tables.append(table)
            }
            identifiers["\""] = (.inches, 0)
            if key.seeksDate {
                for (key, identifier) in UnitList.dateSeekingAliases { identifiers[key] = (identifier, 0) }
            }
            let symbols = tables.reduce(into: [UnitIdentifier: String]()) { $0.merge($1) { _, localized in localized } }
            var units: [String: RaqamUnit] = Dictionary(minimumCapacity: identifiers.count)
            var scaled: [(key: String, identifier: UnitIdentifier, symbol: String)] = []
            for (name, (identifier, table)) in identifiers {
                let target = UnitList.remapped(identifier, key.unitSystem)
                let symbol = tables[table][target] ?? symbols[target] ?? target.unit.symbol
                if UnitList.isScaled(target) {
                    scaled.append((name, target, symbol))
                } else {
                    units[name] = UnitList.unit(target, symbol: symbol, baseFontSize: 0, hoursPerWorkday: 0)
                }
            }
            self.units = units
            self.symbols = symbols
            self.scaled = scaled
            prefixes = UnitList.prefixes(identifiers.keys)
            firstWords = BaseLexemes.firstWords(identifiers.keys)
        }
    }

    private struct Description: Decodable {
        let unit: String
        let symbol: String
        let names: [String]
    }

    private static let clashDefaults: [String: UnitIdentifier] = [
        "pt": .point, "qt": .quarts, "gal": .gallons, "tbsp": .tablespoons, "tsp": .teaspoons, "fl oz": .fluidOunces,
    ]

    private init(_ base: Base, customization: EngineCustomization) {
        self.base = base
        var own: [String: RaqamUnit] = [:]
        for (key, identifier, symbol) in base.scaled {
            own[key] = Self.unit(identifier, symbol: symbol, baseFontSize: customization.baseFontSize, hoursPerWorkday: customization.hoursPerWorkday)
        }
        let custom = customization.customUnits.map(\.name)
        for custom in customization.customUnits {
            own[custom.name] = Self.customUnit(custom)
        }
        self.own = own
        ownPrefixes = Self.prefixes(custom)
        let firstWords = BaseLexemes.firstWords(custom)
        self.firstWords = firstWords.isSubset(of: base.firstWords) ? base.firstWords : base.firstWords.union(firstWords)
    }

    private static func prefixes(_ keys: some Sequence<String>) -> Set<String> {
        var prefixes: Set<String> = []
        for key in keys {
            // The shorter prefixes of a prefix in the set are in it too.
            var prefix = key[...]
            while !prefix.isEmpty, prefixes.insert(String(prefix)).inserted { prefix.removeLast() }
        }
        return prefixes
    }

    func unit(_ text: String) -> RaqamUnit? {
        if let unit = own[text] ?? base.units[text] { return unit }
        let lowercased = text.lowercased()
        guard lowercased != text else { return nil }
        return own[lowercased] ?? base.units[lowercased]
    }

    /// A unit no word named, with the symbol of the line's language (ru `60 км/ч * 3 ч` = 180 км).
    func localized(_ unit: RaqamUnit) -> RaqamUnit {
        guard unit === unit.identifier.unit, let symbol = symbols[unit.identifier], symbol != unit.symbol, !Self.isScaled(unit.identifier) else { return unit }
        return Self.unit(unit.identifier, symbol: symbol, baseFontSize: 0, hoursPerWorkday: 0)
    }

    func isPrefix(_ text: String) -> Bool {
        if base.prefixes.contains(text) || ownPrefixes.contains(text) { return true }
        let lowercased = text.lowercased()
        return lowercased != text && (base.prefixes.contains(lowercased) || ownPrefixes.contains(lowercased))
    }

    private static func isScaled(_ identifier: UnitIdentifier) -> Bool {
        identifier == .em || identifier == .rem || identifier == .weekdays
    }

    /// `baseFontSize` and `hoursPerWorkday` are read only for em, rem and workday units.
    static func unit(_ identifier: UnitIdentifier, symbol: String, baseFontSize: Decimal, hoursPerWorkday: Decimal) -> RaqamUnit {
        let definition = UnitDefinition.byIdentifier[identifier]
        var coefficient = definition?.coefficient ?? identifier.unit.converter.coefficient
        if identifier == .em || identifier == .rem {
            coefficient = baseFontSize * UnitIdentifier.pixel.unit.converter.coefficient
        }
        let description = UnitDescription(symbol: symbol, aliases: [], associatedUnitIdentifier: identifier, equivalence: 0, representsCustomUnit: false)
        let unit = RaqamUnit(identifier: identifier, symbol: symbol, unitDescription: description,
                          converter: RaqamUnitConverterLinear(coefficient: coefficient, constant: definition?.constant ?? 0))
        return identifier == .weekdays ? WorkdayUnit(unit, hoursPerWorkday: hoursPerWorkday) : unit
    }

    /// `base` is the equivalent unit as parsed, so money carries its rate.
    static func customUnit(_ custom: CustomUnit, base: RaqamUnit? = nil) -> RaqamUnit {
        let equivalent = (base ?? custom.equivalentUnit.unit).converter
        let description = UnitDescription(symbol: custom.name, aliases: [], associatedUnitIdentifier: custom.equivalentUnit, equivalence: custom.definition, representsCustomUnit: true)
        return RaqamUnit(identifier: custom.equivalentUnit, symbol: custom.name, unitDescription: description,
                      converter: RaqamUnitConverterLinear(coefficient: custom.definition * equivalent.coefficient, constant: equivalent.constant))
    }

    private static func remapped(_ identifier: UnitIdentifier, _ system: UnitMeasurementSystem) -> UnitIdentifier {
        switch (system, identifier) {
        case (.imperial, .gallons): .imperialGallons
        case (.imperial, .quarts): .imperialQuarts
        case (.imperial, .pints): .imperialPints
        case (.imperial, .tablespoons): .imperialTablespoons
        case (.imperial, .teaspoons): .imperialTeaspoons
        case (.imperial, .fluidOunces): .imperialFluidOunces
        case (.imperial, .milesPerGallon): .milesPerImperialGallon
        case (.metric, .tablespoons): .metricTablespoons
        case (.metric, .teaspoons): .metricTeaspoons
        case (.metric, .cups): .metricCups
        default: identifier
        }
    }

    private struct BaseKey: Hashable {
        let language: String
        let unitSystem: UnitMeasurementSystem
        let seeksDate: Bool
    }

    private struct Key: Hashable {
        let base: BaseKey
        let baseFontSize: Decimal
        let customUnits: [CustomUnit]
        let hoursPerWorkday: Decimal
    }

    /// At most 9 languages, 3 unit systems and 2 date-seeking settings.
    private static let bases = Mutex([BaseKey: Base]())
    private static let cache = Mutex(LastHitCache<Key, UnitList>(capacity: FunctionList.compileCacheCapacity))

    static func current(_ customization: EngineCustomization) -> UnitList {
        let baseKey = BaseKey(language: StaticResources.vocabularyLanguage, unitSystem: customization.unitSystem,
                              seeksDate: customization.featureFlags.dateParsingOptions.seeksDate)
        let key = Key(base: baseKey, baseFontSize: customization.baseFontSize, customUnits: customization.customUnits, hoursPerWorkday: customization.hoursPerWorkday)
        if let list = cache.withLock({ $0[key] }) { return list }
        let base = bases.withLock { $0[baseKey] } ?? {
            let base = Base(baseKey)
            return bases.withLock { bases in
                if let stored = bases[baseKey] { return stored }
                bases[baseKey] = base
                return base
            }
        }()
        let list = UnitList(base, customization: customization)
        return cache.withLock { $0.insert(list, for: key) }
    }
}
