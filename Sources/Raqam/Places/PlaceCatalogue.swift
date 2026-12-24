import Foundation

/// The static places: cities, regions, countries and airports, with the names of the vocabulary language layered over
/// English. Keys are names and aliases, matched case-insensitively.
final class PlaceCatalogue: Sendable {
    struct Name: Sendable {
        let pieces: [String]
        fileprivate let shared: SharedPlace

        var place: Place { shared.place }

        /// Airport names come after every other name, however long (`New York LaGuardia` is New York, then a word).
        fileprivate var order: Int {
            if case .airport = place.type { return 0 }
            return 1
        }
    }

    let cities: [City]
    let countries: [Country]
    let airports: [Airport]
    /// Every lowercased name but those of airports without a zone.
    private let names: [String: SharedPlace]
    private let phrases: [String: [Name]]

    private init(language: String) {
        let records = StaticResources.load([CityRecord].self, "cities")
        /// Per layer: a city's name, then its other names.
        var cityNames: [String: [[String]]] = [:]
        var countryNames: [String: [String]] = [:]
        for layer in StaticResources.layers(language) {
            for (city, names) in StaticResources.load([String: [String]].self, "cities", in: layer) {
                cityNames[city, default: []].append(names)
            }
            for (code, name) in StaticResources.load([String: String].self, "countries", in: layer) {
                countryNames[code, default: []].append(name)
            }
        }
        let regions = Locale(identifier: language)
        let baseCountries = StaticResources.load([CountryRecord].self, "countries").map(\.country)
        let countryByCode = Dictionary(baseCountries.map { ($0.code ?? "", $0) }, uniquingKeysWith: { first, _ in first })
        let airportRecords = StaticResources.load([AirportRecord].self, "airports").map(\.airport)
        let airportCodes = Dictionary(grouping: airportRecords, by: \.cityIdentifier).mapValues { $0.map(\.iata_code) }

        cities = records.map { record in
            let names = cityNames[record.id, default: []].joined()
            return City(identifier: record.id, name: names.first, aliases: Array(names.dropFirst()),
                        country: regions.localizedString(forRegionCode: record.country) ?? countryByCode[record.country]?.name, countryCode: record.country,
                        longitude: record.longitude, latitude: record.latitude, timezone_id: record.zone, airportCodes: airportCodes[record.id] ?? [])
        }
        countries = baseCountries.map { country in
            var localized = country
            localized.aliases = (country.aliases ?? []) + (country.code.flatMap { countryNames[$0] } ?? [])
            return localized
        }
        let cityByIdentifier = Dictionary(cities.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
        airports = airportRecords
        let enriched = airportRecords.map { airport in
            var airport = airport
            let city = cityByIdentifier[airport.cityIdentifier]
            airport.associatedCityName = city?.name
            airport.associatedCountryName = city?.country
            airport.associatedCountryCode = city?.countryCode
            return airport
        }

        var entries: [Entry] = []
        for airport in enriched {
            guard let zone = cityByIdentifier[airport.cityIdentifier]?.timeZone else { continue }
            let place = SharedPlace(Place(name: airport.name, aliases: [airport.iata_code], timeZone: zone, type: .airport(airport: airport)))
            entries.append(Entry(key: airport.iata_code, place: place, kind: .airport, isAlias: false))
            entries += (airport.aliases ?? []).map { Entry(key: $0, place: SharedPlace(Place(name: $0, aliases: nil, timeZone: zone, type: place.place.type)), kind: .airport, isAlias: true) }
        }
        for country in countries {
            guard let zone = country.timeZone else { continue }
            let place = SharedPlace(Place(name: country.name, aliases: country.aliases, timeZone: zone, type: .country(country: country)))
            entries.append(Entry(key: country.name, place: place, kind: .country, isAlias: false))
            entries += (country.aliases ?? []).map { Entry(key: $0, place: place, kind: .country, isAlias: true) }
        }
        for state in StaticResources.load([RegionRecord].self, "regions") {
            let country = Country(name: state.name, aliases: state.names, capital: state.capital, code: nil, capitalCityTimezoneID: state.zone, currencyCode: nil, currencySymbol: nil)
            guard let zone = country.timeZone else { continue }
            let place = SharedPlace(Place(name: state.name, aliases: state.names, timeZone: zone, type: .country(country: country)))
            entries.append(Entry(key: state.name, place: place, kind: .state, isAlias: false))
            entries += state.names.map { Entry(key: $0, place: place, kind: .state, isAlias: true) }
        }
        for city in cities {
            guard let zone = city.timeZone, let name = city.name else { continue }
            let place = SharedPlace(Place(name: name, aliases: city.aliases, timeZone: zone, type: .city(city: city)))
            for names in cityNames[city.identifier] ?? [] {
                entries += names.enumerated().map { Entry(key: $1, place: place, kind: .city, isAlias: $0 > 0) }
            }
        }

        var resolved: [String: Entry] = Dictionary(minimumCapacity: entries.count)
        for entry in entries {
            let key = entry.key.lowercased()
            guard let existing = resolved[key] else {
                resolved[key] = entry
                continue
            }
            let isPhrase = Self.pieces(key).count > 1
            if entry.kind.rank(isPhrase) > existing.kind.rank(isPhrase) || entry.kind == existing.kind && entry.isAlias && existing.isAlias {
                resolved[key] = entry
            }
        }
        var phrases: [String: [Name]] = [:]
        for (key, entry) in resolved {
            let pieces = Self.pieces(key)
            if pieces.count > 1 { phrases[pieces[0], default: []].append(Name(pieces: pieces, shared: entry.place)) }
        }
        names = resolved.mapValues(\.place)
        self.phrases = phrases.mapValues { names in
            names.sorted { ($0.order, $0.pieces.count) > ($1.order, $1.pieces.count) || ($0.order, $0.pieces.count) == ($1.order, $1.pieces.count) && $0.pieces.lexicographicallyPrecedes($1.pieces) }
        }
    }

    func place(word: String) -> Place? {
        let word = word.lowercased()
        guard let shared = names[word], Self.pieces(word).count == 1 else { return nil }
        return shared.place
    }

    func place(named text: String) -> Place? {
        let pieces = Self.pieces(text.lowercased())
        guard let first = pieces.first else { return nil }
        if pieces.count == 1 { return names[first]?.place }
        return phrases[first]?.first { $0.pieces == pieces }?.place
    }

    func names(startingWith piece: String) -> [Name] {
        phrases[piece.lowercased()] ?? []
    }

    /// Exact keys; airports count without a zone (`TSE`), though no zone-less airport becomes a place.
    func isRecognized(_ text: String) -> Bool {
        let key = text.trimmingCharacters(in: .whitespaces).lowercased()
        return names[key] != nil || airports.contains { ([$0.iata_code] + ($0.aliases ?? [])).contains { $0.lowercased() == key } }
    }

    func isWord(_ word: String) -> Bool {
        place(word: word) != nil
    }

    /// A place word, or the first piece of a longer name the text after it completes (`5New York`, not `5New Yorkers`).
    /// It reads no more of the text after the word than the longest such name needs, in pieces and in characters, so a
    /// long line of claims lexes in linear time (`1st 1st …`, `5New 5New …`, `5New aaaa…`).
    func startsName(_ word: Substring) -> Bool {
        if isWord(String(word)) { return true }
        guard let names = phrases[word.lowercased()] else { return false }
        let limit = names.map(\.pieces.count).max()!, length = names.map { $0.pieces.reduce(0) { $0 + $1.count } }.max()!
        let following = Self.pieces(word.base[word.endIndex...], limit: limit, length: length).map { $0.lowercased() }
        return names.contains { name in
            let rest = name.pieces.dropFirst()
            return following.count >= rest.count && zip(rest, following).allSatisfy { $0 == $1 }
        }
    }

    /// A name cut where the lexer cuts it: whitespace separates, and each symbol but an apostrophe is a piece of its own.
    /// With a `length`, a piece longer than it ends the reading, and the part of it cut short is left out: no name of
    /// `length` characters can reach past the cut.
    static func pieces(_ text: some StringProtocol, limit: Int = .max, length: Int = .max) -> [String] {
        if limit == .max, length == .max, let plain = plainPieces(text) { return plain }
        var pieces: [String] = []
        var current = ""
        var cut = false
        for character in text {
            if pieces.count >= limit { break }
            let isSymbol = character.unicodeScalars.first!.characterClass == .symbol && character != "'"
            if !character.isWhitespace && !isSymbol {
                current.append(character)
                if current.count > length { cut = true; break }
                continue
            }
            if !current.isEmpty { pieces.append(current) }
            current = ""
            if isSymbol { pieces.append(String(character)) }
        }
        if !current.isEmpty { pieces.append(current) }
        let split = pieces.count > 1 ? pieces.flatMap(splitAtWidth) : pieces
        return cut ? Array(split.dropLast()) : split
    }

    /// The pieces of a text of letters of one width, spaces and apostrophes, which most names are.
    private static func plainPieces(_ text: some StringProtocol) -> [String]? {
        var hasNarrow = false, hasWide = false
        for scalar in text.unicodeScalars where scalar != " " {
            guard scalar == "'" || scalar.isCommonLetter && (scalar.value < 0x4E00 || scalar.characterClass != .symbol) else { return nil }
            if scalar.value >= 0x3000 { hasWide = true } else { hasNarrow = true }
        }
        return hasNarrow && hasWide ? nil : text.utf8.split(separator: UInt8(ascii: " ")).map { String(decoding: $0, as: UTF8.self) }
    }

    /// In a name of several pieces, wide and narrow characters part (`シリア عرب共和国` never matches; `ita玉` alone does).
    private static func splitAtWidth(_ piece: String) -> [String] {
        var parts: [String] = []
        for character in piece {
            let wide = character.unicodeScalars.first!.value >= 0x3000
            if let last = parts.last?.last, (last.unicodeScalars.first!.value >= 0x3000) == wide {
                parts[parts.count - 1].append(character)
            } else {
                parts.append(String(character))
            }
        }
        return parts
    }

    private enum Kind {
        case airport, country, state, city

        /// Cities win one-word clashes (`Liberia`, `Victoria`), countries win longer ones (`Hong Kong`).
        func rank(_ isPhrase: Bool) -> Int {
            switch self {
            case .airport: 0
            case .country: isPhrase ? 3 : 1
            case .state: isPhrase ? 1 : 2
            case .city: isPhrase ? 2 : 3
            }
        }
    }

    /// A place held once for all its names.
    fileprivate final class SharedPlace: Sendable {
        let place: Place

        init(_ place: Place) {
            self.place = place
        }
    }

    private struct Entry {
        let key: String
        let place: SharedPlace
        let kind: Kind
        let isAlias: Bool
    }

    private struct CityRecord: Decodable {
        let id: String
        let country: String
        let latitude: String?
        let longitude: String?
        let zone: String
    }

    private struct CountryRecord: Decodable {
        let code: String?
        let name: String
        let names: [String]?
        let capital: String
        let zone: String?
        let currency: String?
        let symbol: String?

        var country: Country {
            Country(name: name, aliases: names, capital: capital, code: code, capitalCityTimezoneID: zone, currencyCode: currency, currencySymbol: symbol)
        }
    }

    private struct AirportRecord: Decodable {
        let code: String
        let name: String
        let names: [String]?
        let city: String
        let elevation: Double
        let longitude: String
        let latitude: String

        var airport: Airport {
            Airport(name: name, iata_code: code, aliases: names, elevation: elevation, coordinates: "\(longitude), \(latitude)", cityIdentifier: city)
        }
    }

    private struct RegionRecord: Decodable {
        let name: String
        let names: [String]
        let capital: String
        let zone: String?
    }

    private static let cache = Mutex(LastHitCache<String, PlaceCatalogue>())

    static var current: PlaceCatalogue {
        let language = StaticResources.vocabularyLanguage
        if let catalogue = cache.withLock({ $0[language] }) { return catalogue }
        let catalogue = PlaceCatalogue(language: language)
        return cache.withLock { $0.insert(catalogue, for: language) }
    }
}
