import Foundation

public struct Airport: Hashable, Codable, Sendable {
    public let name: String
    public let iata_code: String
    let aliases: [String]?
    let elevation: Double
    let coordinates: String
    let cityIdentifier: String
    var associatedCityName: String?
    var associatedCountryName: String?
    var associatedCountryCode: String?
}

public struct CustomPlace: Hashable, Sendable {
    public let name: String
    public let timeZone: TimeZone
    public let gpsCoordinates: GPSCoordinates?
}

public struct Country: Hashable, Codable, Sendable {
    public var name: String
    var aliases: [String]?
    public let capital: String
    public let code: String?
    public let capitalCityTimezoneID: String?
    public let currencyCode: String?
    public let currencySymbol: String?

    public var timeZone: TimeZone? {
        capitalCityTimezoneID.flatMap(TimeZone.init(identifier:))
    }

    struct CurrencyEntry: Codable {
        let code: String?
        let name: String?
        let symbol: String?
    }

    enum CodingKeys: String, CodingKey {
        case name, aliases, capital, code, capitalCityTimezoneID, currency
    }

    init(name: String, aliases: [String]?, capital: String, code: String?, capitalCityTimezoneID: String?, currencyCode: String?, currencySymbol: String?) {
        self.name = name
        self.aliases = aliases
        self.capital = capital
        self.code = code
        self.capitalCityTimezoneID = capitalCityTimezoneID
        self.currencyCode = currencyCode
        self.currencySymbol = currencySymbol
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let currency = try container.decodeIfPresent(CurrencyEntry.self, forKey: .currency)
        self.init(
            name: try container.decode(String.self, forKey: .name), aliases: try container.decodeIfPresent([String].self, forKey: .aliases),
            capital: try container.decode(String.self, forKey: .capital), code: try container.decodeIfPresent(String.self, forKey: .code),
            capitalCityTimezoneID: try container.decodeIfPresent(String.self, forKey: .capitalCityTimezoneID),
            currencyCode: currency?.code, currencySymbol: currency?.symbol)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(aliases, forKey: .aliases)
        try container.encode(capital, forKey: .capital)
        try container.encodeIfPresent(code, forKey: .code)
        try container.encodeIfPresent(capitalCityTimezoneID, forKey: .capitalCityTimezoneID)
        if currencyCode != nil || currencySymbol != nil {
            try container.encode(CurrencyEntry(code: currencyCode, name: nil, symbol: currencySymbol), forKey: .currency)
        }
    }
}

public struct City: Hashable, Codable, Sendable {
    public let identifier: String
    public var name: String!
    var aliases: [String]?
    public var country: String?
    public let countryCode: String
    public let longitude: String?
    public let latitude: String?
    public let timezone_id: String
    public var airportCodes: [String]!

    public var timeZone: TimeZone? {
        TimeZone(identifier: timezone_id)
    }
}

public struct Place: Hashable, Sendable {
    public enum PlaceType: Hashable, Sendable {
        case country(country: Country)
        case city(city: City)
        case airport(airport: Airport)
        case timeZoneAbbreviation
        case custom(customPlace: CustomPlace)
        case unspecified
    }

    public let name: String
    public let aliases: [String]?
    public let timeZone: TimeZone
    public let type: PlaceType

    public init(name: String, aliases: [String]?, timeZone: TimeZone, type: PlaceType = .unspecified) {
        self.name = name
        self.aliases = aliases
        self.timeZone = timeZone
        self.type = type
    }
}
