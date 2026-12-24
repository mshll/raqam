import Foundation

final class RaqamUnitConverterLinear: @unchecked Sendable {
    var coefficient: Decimal
    var constant: Decimal

    init(coefficient: Decimal, constant: Decimal = 0) {
        self.coefficient = coefficient
        self.constant = constant
    }
}

struct UnitDescription: Hashable, Sendable {
    let symbol: String
    let aliases: [String]
    let associatedUnitIdentifier: UnitIdentifier
    let equivalence: Decimal
    var representsCustomUnit: Bool
}

public class RaqamUnit: Hashable, @unchecked Sendable, CustomDebugStringConvertible {
    public final let identifier: UnitIdentifier
    public final let symbol: String
    let unitDescription: UnitDescription?
    let converter: RaqamUnitConverterLinear

    init(identifier: UnitIdentifier, symbol: String, unitDescription: UnitDescription? = nil, converter: RaqamUnitConverterLinear) {
        self.identifier = identifier
        self.symbol = symbol
        self.unitDescription = unitDescription
        self.converter = converter
    }

    public static func == (lhs: RaqamUnit, rhs: RaqamUnit) -> Bool {
        lhs === rhs || lhs.symbol == rhs.symbol && lhs.converter.coefficient == rhs.converter.coefficient && lhs.converter.constant == rhs.converter.constant
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(symbol)
        hasher.combine(converter.coefficient)
        hasher.combine(converter.constant)
    }

    public var debugDescription: String {
        "\(identifier)"
    }
}

public struct UnitExpression: Hashable, Sendable, CustomDebugStringConvertible {
    public let value: Decimal
    public let unit: RaqamUnit
    var prefersCompoundUnitFormatting: Bool
    var label: String?

    init(value: Decimal, unit: RaqamUnit, prefersCompoundUnitFormatting: Bool = false, label: String? = nil) {
        self.value = value
        self.unit = unit
        self.prefersCompoundUnitFormatting = prefersCompoundUnitFormatting
        self.label = label
    }

    public var debugDescription: String {
        "\(value.significantDescription) \(unit.symbol)"
    }
}

public struct UnitRate: Hashable, Sendable, CustomDebugStringConvertible {
    public let value: Decimal
    public let ofUnit: RaqamUnit?
    public let perUnit: RaqamUnit
    var prefersCompoundUnitFormatting: Bool
    var resistsUnitCancellation: Bool

    init(value: Decimal, ofUnit: RaqamUnit?, perUnit: RaqamUnit, prefersCompoundUnitFormatting: Bool = false, resistsUnitCancellation: Bool = false) {
        self.value = value
        self.ofUnit = ofUnit
        self.perUnit = perUnit
        self.prefersCompoundUnitFormatting = prefersCompoundUnitFormatting
        self.resistsUnitCancellation = resistsUnitCancellation
    }

    public var debugDescription: String {
        value.significantDescription + (ofUnit.map { " " + $0.symbol } ?? "") + "/" + perUnit.symbol
    }
}

public struct UnitRange: Hashable, Sendable {
    public let lowerBound: Decimal
    public let upperBound: Decimal
    public let unit: RaqamUnit
}

public struct Pace: Hashable, Sendable {
    public let laptime: Laptime
    public let distanceUnit: RaqamUnit
}

public struct Substance: Hashable, Sendable {
    public let name: String
    public let value: Decimal
}

public typealias PitchNotation = String

public struct Pitch: Hashable, Sendable {
    enum NoteName: Hashable, Sendable {
        case C, D, E, F, G, A, B
    }

    enum NoteModifier: Hashable, Sendable {
        case sharp
        case flat
    }

    let note: NoteName
    let modifier: NoteModifier?
    let octave: Int
}

public struct GPSCoordinates: Hashable, Sendable {
    let lat: Decimal
    let long: Decimal

    public var latitude: Double { NSDecimalNumber(decimal: lat).doubleValue }
    public var longitude: Double { NSDecimalNumber(decimal: long).doubleValue }
}

public struct DegreesMinutesSeconds: Hashable, Sendable {
    public enum CardinalDirection: String, CaseIterable, Hashable, Sendable {
        case north
        case south
        case east
        case west
    }

    public enum Representation: Hashable, Sendable {
        case degrees
        case hours
    }

    public let degrees: Decimal
    public let minutes: Decimal
    public let seconds: Decimal
    public let cardinalDirection: CardinalDirection?
    public let representation: Representation
}

public struct CustomUnit: Hashable, Codable, Sendable {
    public let name: String
    public let definition: Decimal
    public let equivalentUnit: UnitIdentifier
    public var perUnit: UnitIdentifier
    public let legacyDefinition: String?

    public init(name: String, definition: Decimal, equivalentUnit: UnitIdentifier) {
        self.name = name
        self.definition = definition
        self.equivalentUnit = equivalentUnit
        perUnit = .undefined
        legacyDefinition = nil
    }
}

public enum UnitMeasurementSystem: String, CaseIterable, Hashable, Sendable {
    case customaryUS
    case imperial
    case metric
}
