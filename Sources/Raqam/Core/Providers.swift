import Foundation

public typealias CurrencyCode = String

public protocol CurrencyRateProvider: AnyObject {
    func rateFor(request: CurrencyRateRequest) -> Decimal?
    func fetchRateInBackgroundFor(request: CurrencyRateRequest) async -> Decimal?
}

extension CurrencyRateProvider {
    public func fetchRateInBackgroundFor(request: CurrencyRateRequest) async -> Decimal? {
        nil
    }
}

public struct CurrencyRateRequest: Sendable {
    public let fromCurrency: CurrencyCode
    public let toCurrency: CurrencyCode
    public let quantity: Decimal
    public let date: Date?
    public let fromCurrencyUnit: UnitIdentifier
    public let toCurrencyUnit: UnitIdentifier
}

extension CurrencyRateRequest {
    public var unitIdentifier: UnitIdentifier { toCurrencyUnit }
    public var baseCurrencyQuantity: Double { NSDecimalNumber(decimal: quantity).doubleValue }
    public var currencyCode: CurrencyCode { toCurrency }
    public var baseCurrencyCode: CurrencyCode { fromCurrency }
}

public protocol InflationDataProvider: AnyObject {
    func cpiFor(request: InflationDataRequest) -> Decimal?
}

public struct InflationDataRequest: Sendable {
    public let currencyCode: CurrencyCode
    public let year: Int
    public let month: Int?

    public init(currencyCode: CurrencyCode, year: Int, month: Int?) {
        self.currencyCode = currencyCode
        self.year = year
        self.month = month
    }
}

public struct WeatherDataRequest {
    public let function: FunctionIdentifier
    public let location: Place
    public let datestamp: Datestamp?

    public var date: Date? { datestamp?.date }
}

public protocol WeatherDataProvider: AnyObject {
    func dataFor(request: WeatherDataRequest) async throws -> EvaluationResult?
}

public struct PlaceData: Codable, Hashable, Sendable {
    public struct Coordinates: Codable, Hashable, Sendable {
        public let latitude: Double
        public let longitude: Double

        public init(latitude: Double, longitude: Double) {
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    public let name: String
    public let timeZone: TimeZone
    public let coordinates: Coordinates?

    public init(name: String, timeZone: TimeZone, coordinates: Coordinates? = nil) {
        self.name = name
        self.timeZone = timeZone
        self.coordinates = coordinates
    }
}

public protocol PlaceDataProvider: AnyObject {
    func placeDataFor(request: String) async throws -> PlaceData?
    func distanceBetween(location1: PlaceData.Coordinates, location2: PlaceData.Coordinates) -> UnitExpression?
}

public typealias PrototypeExpression = String
public typealias CustomFunctionHandler = (_ parameters: [EvaluationResult]) -> EvaluationResult
public typealias BackgroundCustomFunctionHandler = (_ parameters: [EvaluationResult]) async throws -> EvaluationResult

public struct CustomFunction: Hashable, @unchecked Sendable {
    public let prototypeExpression: PrototypeExpression
    let handler: CustomFunctionHandler
    public var backgroundHandler: BackgroundCustomFunctionHandler?
    public var customTypes: [CustomType]?
    public var aliases: [PrototypeExpression]?
    public var prerequisiteTypes: TokenTypeSet?
    public var identifier: String?

    public init(prototypeExpression: PrototypeExpression, handler: @escaping CustomFunctionHandler) {
        self.prototypeExpression = prototypeExpression
        self.handler = handler
    }

    public static func == (lhs: CustomFunction, rhs: CustomFunction) -> Bool {
        lhs.prototypeExpression == rhs.prototypeExpression && lhs.aliases == rhs.aliases && lhs.identifier == rhs.identifier
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(prototypeExpression)
        hasher.combine(aliases)
        hasher.combine(identifier)
    }
}
