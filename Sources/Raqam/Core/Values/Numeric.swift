import Foundation

public struct Percentage: Hashable, Sendable {
    public let decimalValue: Decimal

    public init(value: Decimal) {
        decimalValue = value
    }

    init(decimalValue: Decimal) {
        self.decimalValue = decimalValue
    }
}

public struct Fraction: Hashable, Sendable {
    public enum Style: Hashable, Sendable {
        case literalRatio
        case derived
    }

    public let decimalValue: Decimal
    public let unitValue: RaqamUnit?
    public let preferredDenominator: Int?
    public let style: Style

    public init(decimalValue: Decimal, unitValue: RaqamUnit? = nil, preferredDenominator: Int? = nil, style: Style = .derived) {
        self.decimalValue = decimalValue
        self.unitValue = unitValue
        self.preferredDenominator = preferredDenominator
        self.style = style
    }
}

public struct Multiplier: Hashable, Sendable {
    public let decimalValue: Decimal
}

public struct DecimalRate: Hashable, Sendable {
    let value: Decimal
    let perUnit: RaqamUnit
}

public struct PercentageRate: Hashable, Sendable {
    let percentage: Percentage
    let perUnit: RaqamUnit
}

public struct SalesTax: Hashable, Sendable {
    public let decimalValue: Decimal

    public init(decimalValue: Decimal) {
        self.decimalValue = decimalValue
    }
}

public struct Resolution: Hashable, Sendable {
    public let width: Decimal
    public let height: Decimal
}

public struct List: Hashable, Sendable {
    public let members: [EvaluationResult]
}

public enum StatisticType: Int, CaseIterable, Hashable, Codable, Sendable {
    case total
    case average
    case count
    case median
    case lesser
    case greater
    case lcm
    case gcd
    case standardDeviation
    case reduction
}

public typealias PrototypePlaceholder = String

public struct CustomType: Hashable, @unchecked Sendable {
    public let prototypePlaceholder: PrototypePlaceholder
    public let symbols: [String]
    public let associatedObject: Any?

    public init(prototypePlaceholder: PrototypePlaceholder, symbols: [String], associatedObject: Any?) {
        self.prototypePlaceholder = prototypePlaceholder
        self.symbols = symbols
        self.associatedObject = associatedObject
    }

    public static func == (lhs: CustomType, rhs: CustomType) -> Bool {
        lhs.prototypePlaceholder == rhs.prototypePlaceholder && lhs.symbols == rhs.symbols
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(prototypePlaceholder)
        hasher.combine(symbols)
    }
}
