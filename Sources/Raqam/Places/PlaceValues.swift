import Foundation

extension Place {
    public var city: String? {
        switch type {
        case .city(let city): city.name
        case .country(let country): country.capital
        case .airport(let airport): airport.associatedCityName
        default: nil
        }
    }

    public var country: String? {
        switch type {
        case .country(let country): country.name
        case .city(let city): city.country
        case .airport(let airport): airport.associatedCountryName
        default: nil
        }
    }

    public var countryCode: String? {
        switch type {
        case .country(let country): country.code
        case .city(let city): city.countryCode
        case .airport(let airport): airport.associatedCountryCode
        default: nil
        }
    }

    public var currencyCode: String? { homeCountry?.currencyCode }

    public var currencySymbol: String? { homeCountry?.currencySymbol }

    public var gpsCoordinates: GPSCoordinates? {
        switch type {
        case .city(let city):
            guard let latitude = city.latitude.flatMap(Self.decimal), let longitude = city.longitude.flatMap(Self.decimal) else { return nil }
            return GPSCoordinates(lat: latitude, long: longitude)
        case .airport(let airport):
            let parts = airport.coordinates.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, let longitude = Self.decimal(parts[0]), let latitude = Self.decimal(parts[1]) else { return nil }
            return GPSCoordinates(lat: latitude, long: longitude)
        case .custom(let place): return place.gpsCoordinates
        default: return nil
        }
    }

    var isAirport: Bool {
        if case .airport = type { return true }
        return false
    }

    private var homeCountry: Country? {
        if case .country(let country) = type { return country }
        guard let code = countryCode else { return nil }
        return PlaceCatalogue.current.countries.first { $0.code == code }
    }

    private static func decimal(_ text: String) -> Decimal? {
        Decimal(string: text, locale: NumberSyntax.posix)
    }
}

extension Token {
    /// The place a token names: a place token, or a variable set to one (`x = Paris`: `time in x`, `5pm x`).
    var place: Place? {
        if let place = value?.placeValue { return place }
        guard type == .variable, case .place(let place)? = metadata?.variable?.definition?.resolved else { return nil }
        return place
    }
}

extension EngineCustomization {
    public var cities: [City] { PlaceCatalogue.current.cities }

    public var countries: [Country] { PlaceCatalogue.current.countries }

    public var airports: [Airport] { PlaceCatalogue.current.airports }

    public func airportsFor(city: City) -> [Airport] {
        PlaceCatalogue.current.airports.filter { $0.cityIdentifier == city.identifier }
    }

    /// Case-insensitive, trimmed: names and aliases of cities, states, countries, airports and custom places, not time-zone codes.
    public func isRecognizedPlace(_ fragment: String) -> Bool {
        let key = fragment.trimmingCharacters(in: .whitespaces).lowercased()
        return customPlaces.contains { ([$0.name] + ($0.aliases ?? [])).contains { $0.lowercased() == key } } || PlaceCatalogue.current.isRecognized(key)
    }

    /// The place a name or alias stands for, custom places first.
    func place(named text: String) -> Place? {
        let lower = text.lowercased()
        if let custom = customPlaces.first(where: { $0.name.lowercased() == lower || $0.aliases?.contains { $0.lowercased() == lower } == true }) {
            return custom
        }
        return PlaceCatalogue.current.place(named: text)
    }
}
