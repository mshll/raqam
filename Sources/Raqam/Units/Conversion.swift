import Foundation

/// `convertedTo`: base = v × c + k, then (base − k′) / c′; kelvin targets round to 34 places and the US volume singletons to 6, both half
/// away from zero.
enum UnitConversion {
    static func areConvertible(_ lhs: RaqamUnit, _ rhs: RaqamUnit) -> Bool {
        let (left, right) = (lhs.baseIdentifier, rhs.baseIdentifier)
        return left == right || left == .newtonMeters && right == .joules || left == .joules && right == .newtonMeters
    }

    static func base(_ value: Decimal, _ unit: RaqamUnit) -> Decimal {
        value * unit.converter.coefficient + unit.converter.constant
    }

    static func fromBase(_ base: Decimal, _ unit: RaqamUnit) -> Decimal {
        let value = CurrencyArithmetic.ratio(base - unit.converter.constant, unit.converter.coefficient)
        if unit.baseIdentifier == .kelvin { return value.rounded(34, .plain) }
        if roundedVolumes.contains(unit) { return value.rounded(6, .plain) }
        return value
    }

    static func value(_ value: Decimal, from: RaqamUnit, to: RaqamUnit) -> Decimal {
        fromBase(base(value, from), to)
    }

    /// Fuel economy and consumption are reciprocal, and so are frequency and duration: `30 mpg in L/100km` =
    /// 1 / (30 × 0.425143707) / 0.01, `2 Hz in s` = 0.5 s; `0 mpg` is NaN.
    static func reciprocal(_ expression: UnitExpression, to unit: RaqamUnit) -> UnitExpression? {
        let types = Set([expression.unit.unitType, unit.unitType])
        guard types == [.fuelEconomy, .fuelConsumption] || types == [.frequency, .duration] else { return nil }
        return UnitExpression(value: fromBase(CurrencyArithmetic.ratio(1, base(expression.value, expression.unit)), unit), unit: unit)
    }

    private static let roundedVolumes: [RaqamUnit] = [UnitIdentifier.pints, .cups, .quarts, .gallons, .fluidOunces, .bushels, .cubicYards].map(\.unit)
}
