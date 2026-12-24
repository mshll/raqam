import Foundation

/// One non-currency `UnitIdentifier` as stored: the symbol, the linear converter into its base unit, `UnitIdentifier.unitType` and the
/// `RaqamUnit.unitType` of its class where they differ.
struct UnitDefinition: Sendable {
    let identifier: UnitIdentifier
    let symbol: String
    let coefficient: Decimal
    let constant: Decimal
    let base: UnitIdentifier
    let type: UnitType
    let unitType: UnitType
    let mother: UnitIdentifier
    let longFormName: String?

    init(_ identifier: UnitIdentifier, _ symbol: String, _ coefficient: String, constant: String = "0", base: UnitIdentifier, type: UnitType,
         unitType: UnitType? = nil, mother: UnitIdentifier? = nil, longFormName: String? = nil) {
        self.identifier = identifier
        self.symbol = symbol
        self.coefficient = Decimal(string: coefficient, locale: NumberSyntax.posix)!
        self.constant = Decimal(string: constant, locale: NumberSyntax.posix)!
        self.base = base
        self.type = type
        self.unitType = unitType ?? type
        self.mother = mother ?? identifier
        self.longFormName = longFormName
    }

    static let byIdentifier = Dictionary(uniqueKeysWithValues: table.map { ($0.identifier, $0) })

    static let singletons: [UnitIdentifier: RaqamUnit] = Dictionary(uniqueKeysWithValues: UnitIdentifier.allCases.map { identifier in
        if let definition = byIdentifier[identifier] {
            return (identifier, RaqamUnit(identifier: identifier, symbol: definition.symbol, converter: RaqamUnitConverterLinear(coefficient: definition.coefficient, constant: definition.constant)))
        }
        let coefficient: Decimal = identifier.isCurrency ? 1 : 0
        return (identifier, RaqamUnit(identifier: identifier, symbol: identifier.isCurrency ? identifier.currencySymbol : "", converter: RaqamUnitConverterLinear(coefficient: coefficient)))
    })
}

extension UnitIdentifier {
    public var unit: RaqamUnit { UnitDefinition.singletons[self]! }

    public var unitType: UnitType {
        if isCurrency { return .currency }
        return UnitDefinition.byIdentifier[self]?.type ?? .other
    }

    public var motherUnitIdentifier: UnitIdentifier {
        UnitDefinition.byIdentifier[self]?.mother ?? self
    }
}

extension RaqamUnit {
    public var baseUnitValue: Decimal { converter.coefficient + converter.constant }

    public var baseUnit: RaqamUnit {
        guard let base = UnitDefinition.byIdentifier[identifier]?.base else { return UnitIdentifier.currencyUSD.unit }
        return base.unit
    }

    public var unitType: UnitType {
        if identifier.isCurrency { return .currency }
        return UnitDefinition.byIdentifier[identifier]?.unitType ?? .other
    }

    /// The base unit identifier that decides convertibility (RaqamUnit `baseUnit`, compared by identity).
    var baseIdentifier: UnitIdentifier {
        if identifier.isCurrency { return .currencyUSD }
        return UnitDefinition.byIdentifier[identifier]?.base ?? .undefined
    }
}

extension UnitExpression {
    public static func with(unit: UnitIdentifier, and value: Decimal) -> UnitExpression {
        UnitExpression(value: value, unit: unit.unit)
    }

    public func convertedTo(unit identifier: UnitIdentifier) -> UnitExpression? {
        let target = identifier.unit
        guard UnitConversion.areConvertible(unit, target) else { return nil }
        return UnitExpression(value: UnitConversion.value(value, from: unit, to: target), unit: target)
    }
}

extension EngineCustomization {
    public func longFormNameFor(unitIdentifier: UnitIdentifier) -> String? {
        UnitDefinition.byIdentifier[unitIdentifier]?.longFormName
    }

    public func symbolFor(unitIdentifier: UnitIdentifier) -> String? {
        UnitList.current(self).symbols[unitIdentifier]
    }
}
