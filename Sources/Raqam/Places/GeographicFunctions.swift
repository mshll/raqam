import Foundation

/// Coordinates of cities and airports, and the distance between two; countries and states have none.
extension WordFunctionHandler {
    static var places: [WordFunctionHandler] {
        [
            WordFunctionHandler([.gpsCoordinatesOfPlace]) { call in
                coordinates(call).map(EvaluationResult.gpsCoordinates) ?? .none
            },
            WordFunctionHandler([.longitudeOfPlace, .latitudeOfPlace]) { call in
                guard let coordinates = coordinates(call) else { return .none }
                let value = call.identifier == .longitudeOfPlace ? coordinates.long : coordinates.lat
                return .unitExpression(UnitExpression(value: value, unit: UnitIdentifier.degrees.unit))
            },
            WordFunctionHandler([.distanceBetweenPlaces]) { call in
                let ends = call.arguments.compactMap(coordinates)
                guard ends.count == 2 else { return .none }
                return .unitExpression(UnitExpression(value: distance(ends[0], ends[1]), unit: UnitIdentifier.kilometers.unit))
            },
        ]
    }

    /// Whole kilometres along the great circle of a sphere with the earth's mean radius.
    private static func distance(_ from: GPSCoordinates, _ to: GPSCoordinates) -> Decimal {
        let radians = { (degrees: Decimal) in degrees.parsedDouble * .pi / 180 }
        let (a, b) = (radians(from.lat), radians(to.lat))
        let halves = (sin((b - a) / 2), sin(radians(to.long - from.long) / 2))
        return Decimal((12742.0176 * asin(min(1, (halves.0 * halves.0 + cos(a) * cos(b) * halves.1 * halves.1).squareRoot()))).rounded())
    }

    private static func coordinates(_ call: WordFunctionCall) -> GPSCoordinates? {
        call.arguments.firstMap(coordinates)
    }

    private static func coordinates(_ argument: WordFunctionArgument) -> GPSCoordinates? {
        switch argument.functionArgument {
        case .gpsCoordinates(let coordinates): coordinates
        case .place(let place): place.gpsCoordinates
        default: argument.matchedToken.place?.gpsCoordinates
        }
    }
}

extension ParseContext {
    /// `in miles` after a distance converts it: the units stage makes a unit after places alone a word, as in `time in Paris in m`.
    func convertingDistances(_ tokens: [Token]) -> [Token] {
        guard let function = tokens.firstIndex(where: { $0.functionIdentifier == .distanceBetweenPlaces }) else { return tokens }
        let words = tokens.indices.filter { $0 > function && !tokens[$0].isWhitespace }.prefix(2)
        guard words.count == 2, let symbol = words.first, let target = words.last, tokens[symbol].type != .converter,
              let fixture = vocabulary.fixture(Substring(tokens[symbol].stringValue)), fixture.type == .converterSymbol,
              let unit = UnitList.current(customization).unit(tokens[target].stringValue), unit.unitType == .length else { return tokens }
        var parts = Array(tokens[symbol...target])
        parts[0] = parts[0].retyped(fixture.type, fixture.subType)
        parts[parts.count - 1] = source.token(.unit, spanning: [tokens[target]], keepChildren: false, metadata: TokenMetadata(value: .unit(unit)))
        return tokens[..<symbol] + [source.token(.converter, spanning: parts, metadata: TokenMetadata(converterIdentifier: .toUnit))] + tokens[(target + 1)...]
    }
}

extension TokenEvaluator {
    static var places: [TokenEvaluator] { [] }
}

extension ResultFormatter {
    /// `48.85341°, 2.3488°`.
    func gpsText(_ coordinates: GPSCoordinates) -> String {
        [coordinates.lat, coordinates.long].map { (decimalText($0) ?? Self.infinityText) + "°" }.joined(separator: ", ")
    }
}
