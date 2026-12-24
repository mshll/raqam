import Foundation

/// Products and quotients of two unit amounts. The relation table names the result unit per unit pair; its value is the product or quotient
/// of the base values, scaled by the relation's factor. Without a relation a rate unit splits into its parts (`2 km * 3 m/s` = 6,000 m²/s),
/// a reciprocal unit makes a rate (`2 kg * 3 Hz` = 6 kg/s), and a quotient is a rate of the two units.
enum UnitRelations {
    enum Operation: Sendable { case product, quotient }

    struct Key: Hashable, Sendable {
        let operation: Operation
        let lhs: UnitType
        let rhs: UnitType
    }

    struct Pair: Hashable, Sendable {
        let lhs: UnitIdentifier
        let rhs: UnitIdentifier
    }

    struct Relation: Sendable {
        let key: Key
        let result: UnitIdentifier
        let factor: Decimal
        let lhs: [UnitIdentifier: UnitIdentifier]
        let rhs: [UnitIdentifier: UnitIdentifier]
        let pairs: [Pair: UnitIdentifier]

        init(_ operation: Operation, _ lhsType: UnitType, _ rhsType: UnitType, _ result: UnitIdentifier, factor: String = "1", per: Bool = false,
             lhs: [UnitIdentifier: UnitIdentifier] = [:], rhs: [UnitIdentifier: UnitIdentifier] = [:], pairs: [(UnitIdentifier, UnitIdentifier, UnitIdentifier)] = []) {
            key = Key(operation: operation, lhs: lhsType, rhs: rhsType)
            self.result = result
            let value = Decimal(string: factor, locale: NumberSyntax.posix)!
            self.factor = per ? Arithmetic.quotient(1, value) : value
            self.lhs = lhs
            self.rhs = rhs
            self.pairs = Dictionary(uniqueKeysWithValues: pairs.map { (Pair(lhs: $0.0, rhs: $0.1), $0.2) })
        }

        /// The pair's unit, else a side's, else the relation's (its type's base unit for `per` rates: `2 mph per week` in m/s²).
        func unit(_ lhsUnit: UnitIdentifier, _ rhsUnit: UnitIdentifier, base: Bool = false) -> UnitIdentifier? {
            let unit = pairs[Pair(lhs: lhsUnit, rhs: rhsUnit)] ?? lhs[lhsUnit] ?? rhs[rhsUnit] ?? (base && result != .undefined ? result.unit.baseIdentifier : result)
            return unit == .undefined ? nil : unit
        }
    }

    static let relations = Dictionary(uniqueKeysWithValues: table.map { ($0.key, $0) })

    /// A declared unit multiplies by its worth into the base unit (`1 crate = 60 km/h`: `2 hours * 1 crate` = 120k m).
    static func product(_ lhs: UnitExpression, _ rhs: UnitExpression) -> EvaluationResult? {
        let (a, b) = (lhs.unit.unitType, rhs.unit.unitType)
        if a == .duration, b == .duration {
            guard lhs.unit != rhs.unit else { return .error(.UnsupportedUnitMultiplication) }
            let unit = lhs.unit.baseUnitValue < rhs.unit.baseUnitValue ? lhs.unit : rhs.unit
            return UnitArithmetic.amount(Arithmetic.result(lhs.value * rhs.value), unit)
        }
        let isDeclared = [lhs.unit, rhs.unit].contains { $0.unitDescription?.representsCustomUnit == true }
        if let result = related(.product, lhs, rhs) {
            guard case .unitExpression(let product) = result, !isDeclared else { return result }
            return exact(lhs, rhs, product.unit.identifier) ?? result
        }
        if let result = reciprocalDecimal(lhs, rhs) { return result }
        if reciprocalTypes[a] != nil, reciprocalTypes[b] != nil { return .error(.UnsupportedUnitMultiplication) }
        if let parts = decompositions[rhs.unit.identifier] ?? decompositions[lhs.unit.identifier] {
            let (rate, other) = decompositions[rhs.unit.identifier] != nil ? (rhs, lhs) : (lhs, rhs)
            if reciprocalTypes[lhs.unit.unitType] != nil, other.unit == lhs.unit { return .error(.UnsupportedUnitMultiplication) }
            return split(rate, parts, other) ?? .error(.UnsupportedUnitMultiplication)
        }
        if let result = reciprocal(lhs, rhs) { return result }
        return .error(.UnsupportedUnitMultiplication)
    }

    /// Same kinds give a ratio, except a pair with a unit of its own (`5 px / 1 inch` = 5 PPI); a pixel rate per another
    /// length stays a rate (`5 px per cm` = 5px/cm, rate tokens).
    static func quotient(_ lhs: UnitExpression, _ rhs: UnitExpression, base: Bool = false) -> EvaluationResult? {
        let isPair = relations[Key(operation: .quotient, lhs: lhs.unit.unitType, rhs: rhs.unit.unitType)]?.pairs[Pair(lhs: lhs.unit.identifier, rhs: rhs.unit.identifier)] != nil
        if !isPair, UnitConversion.areConvertible(lhs.unit, rhs.unit) {
            return Numeric.checked(UnitArithmetic.base(lhs), UnitArithmetic.base(rhs)) { a, b throws(EvaluationError) in
                if b == 0 { throw .Infinity }
                return Arithmetic.quotient(a, b)
            }
        }
        if let result = related(.quotient, lhs, rhs, base: base) {
            guard case .unitExpression(let quotient) = result else { return result }
            return exactQuotient(lhs, rhs, quotient.unit.identifier) ?? result
        }
        if let result = cancelled(lhs, rhs) { return result }
        return .unitRate(UnitRate(value: CurrencyArithmetic.ratio(lhs.value, rhs.value), ofUnit: lhs.unit, perUnit: rhs.unit))
    }

    /// Whole powers multiply (`2 m ^ 3` = 8 m³), a broken one of a length, square or cube gives the length, square or cube it leads to (`4
    /// m² ^ 1.5` = 8 m³, `8 m³ ^ (2/3)` = 4 m²), and a negative power is its reciprocal (`5 s ^ -1` = 0.2 Hz, `2 kHz ^ -1` = 0.0005 s, `2
    /// ohm ^ -1` = 0.5 siemens, `71 farad ^ -1` = 0.014084507 V/coulombs, `5 m ^ -2` = 0.04/m²). A power that leads to no unit is an error
    /// (`2 kg ^ 2`, `2 m ^ 1.5`, `2 m ^ 4`).
    static func power(_ expression: UnitExpression, _ exponent: Decimal) -> EvaluationResult? {
        if exponent == 0 { return .decimal(1) }
        guard !exponent.isNaN, abs(exponent) <= Decimal(Int.max) else { return .error(.UnsupportedUnitMultiplication) }
        if exponent < 0 { return power(expression, -exponent).map(reciprocal) }
        guard exponent.isInteger else { return brokenPower(expression, exponent) }
        var result = expression
        for _ in 1..<NSDecimalNumber(decimal: exponent).intValue {
            guard case .unitExpression(let next)? = product(result, expression) else { return .error(.UnsupportedUnitMultiplication) }
            result = next
        }
        return .unitExpression(result)
    }

    private static func reciprocal(_ power: EvaluationResult) -> EvaluationResult {
        guard case .unitExpression(let amount) = power else { return power }
        let value = CurrencyArithmetic.ratio(1, amount.value)
        if let unit = amount.unit.unitType == .duration ? .hertz : reciprocalTypes[amount.unit.unitType] {
            return .unitExpression(UnitExpression(value: CurrencyArithmetic.ratio(1, UnitConversion.base(amount.value, amount.unit)), unit: unit.unit))
        }
        if let (numerator, per) = parts(amount.unit.identifier) { return .unitRate(UnitRate(value: value, ofUnit: per.unit, perUnit: numerator.unit)) }
        return .unitRate(UnitRate(value: value, ofUnit: nil, perUnit: amount.unit))
    }

    /// A half and a third are the side of a square and a cube; the others take the unit whose dimension the power gives.
    private static func brokenPower(_ expression: UnitExpression, _ exponent: Decimal) -> EvaluationResult? {
        if exponent == Decimal(string: "0.5") { return UnitFunctions.side(expression, squares: true) }
        let isWhole = { (value: Decimal) in abs(value - value.rounded(0, .plain)) < Decimal(sign: .plus, exponent: -20, significand: 1) }
        if isWhole(exponent * 3), exponent * 3 < 1.5 { return UnitFunctions.side(expression, squares: false) }
        for (side, square, cube) in powers {
            let family = [side, square, cube]
            guard let dimension = family.firstIndex(of: expression.unit.identifier), case let power = Decimal(dimension + 1) * exponent, isWhole(power),
                  case let index = NSDecimalNumber(decimal: power.rounded(0, .plain)).intValue - 1, family.indices.contains(index) else { continue }
            return Numeric.arithmetic(.powerOperator, expression.value, exponent).flatMap { UnitArithmetic.amount($0, family[index].unit) }
        }
        return .error(exponent > 1 ? .UnsupportedUnitMultiplication : .UnsupportedExponentOperation)
    }

    private static func related(_ operation: Operation, _ lhs: UnitExpression, _ rhs: UnitExpression, base: Bool = false) -> EvaluationResult? {
        let identifier = { (unit: RaqamUnit) in operation == .product && unit.unitDescription?.representsCustomUnit == true ? UnitIdentifier.undefined : unit.identifier }
        guard let relation = relations[Key(operation: operation, lhs: lhs.unit.unitType, rhs: rhs.unit.unitType)],
              let unit = hourly(operation, identifier(lhs.unit), identifier(rhs.unit)) ?? relation.unit(identifier(lhs.unit), identifier(rhs.unit), base: base) else { return nil }
        let (a, b) = (UnitArithmetic.base(lhs), UnitArithmetic.base(rhs))
        let base = operation == .product ? a * b : CurrencyArithmetic.ratio(a, b)
        let factor = unit.unit.baseIdentifier == relation.result.unit.baseIdentifier || relation.result == .undefined ? relation.factor : baseFactors[unit] ?? relation.factor
        return UnitArithmetic.inUnit(Arithmetic.result(base * factor), unit.unit)
    }

    /// A product written with its operands' own units multiplies their values: `2 lbf * 3 ft` = 6 lbf⋅ft, `5 mpg * 7 gallons`
    /// = 35 mi, `2 psi * 3 ft²` = 2 × 432 lbf (the other side converted into the rate's denominator, volumes rounded).
    private static func exact(_ lhs: UnitExpression, _ rhs: UnitExpression, _ unit: UnitIdentifier) -> EvaluationResult? {
        if let parts = composites[unit], parts == (lhs.unit.identifier, rhs.unit.identifier) || parts == (rhs.unit.identifier, lhs.unit.identifier) {
            return UnitArithmetic.amount(Arithmetic.result(lhs.value * rhs.value), unit.unit)
        }
        for (rate, other) in [(lhs, rhs), (rhs, lhs)] {
            guard let (numerator, denominator) = decompositions[rate.unit.identifier], numerator == unit, UnitConversion.areConvertible(other.unit, denominator.unit) else { continue }
            return UnitArithmetic.amount(Arithmetic.result(rate.value * UnitConversion.value(other.value, from: other.unit, to: denominator.unit)), unit.unit)
        }
        return nil
    }

    /// A quotient that takes a part off its operand divides values: `100 lbf / 12 psi` = 8.3333333333 in², `10 km / 5 km/h`
    /// = 2 hours, `6 lbf⋅ft / 2 lbf` = 3 ft; so does one written in its result's own parts (`5 lbf per square inch` = 5 psi).
    private static func exactQuotient(_ lhs: UnitExpression, _ rhs: UnitExpression, _ unit: UnitIdentifier) -> EvaluationResult? {
        if let (numerator, denominator) = decompositions[rhs.unit.identifier], denominator == unit, UnitConversion.areConvertible(lhs.unit, numerator.unit) {
            return UnitArithmetic.amount(.decimal(CurrencyArithmetic.ratio(UnitConversion.value(lhs.value, from: lhs.unit, to: numerator.unit), rhs.value)), unit.unit)
        }
        if let parts = composites[lhs.unit.identifier], parts == (rhs.unit.identifier, unit) || parts == (unit, rhs.unit.identifier) {
            return UnitArithmetic.amount(.decimal(CurrencyArithmetic.ratio(lhs.value, rhs.value)), unit.unit)
        }
        if let parts = decompositions[unit], parts == (lhs.unit.identifier, rhs.unit.identifier) {
            return UnitArithmetic.amount(.decimal(CurrencyArithmetic.ratio(lhs.value, rhs.value)), unit.unit)
        }
        return nil
    }

    /// A pair whose result has another base than the relation's: `6 L / 2 km` = 3 L/km, not m².
    private static let baseFactors: [UnitIdentifier: Decimal] = [.litersPerKilometer: 1_000_000]

    /// `2 km * 3 Pa` = 6,000 N/m: a length cancels one side of a squared denominator. Otherwise the numerator relates to
    /// the other amount and the result is a rate per the denominator (`2 N * 3 mph` = 9,656.064 N⋅m/hour).
    private static func split(_ rate: UnitExpression, _ parts: (UnitIdentifier, UnitIdentifier), _ other: UnitExpression) -> EvaluationResult? {
        let numerator = UnitExpression(value: rate.value, unit: parts.0.unit)
        if let side = squareSides[parts.1], other.unit.unitType == .length {
            let length = UnitConversion.value(other.value, from: other.unit, to: side.unit)
            return .unitRate(UnitRate(value: rate.value * length, ofUnit: numerator.unit, perUnit: side.unit))
        }
        guard case .unitExpression(let result)? = related(.product, numerator, other) else { return nil }
        return .unitRate(UnitRate(value: result.value, ofUnit: result.unit, perUnit: parts.1.unit))
    }

    /// `2 s * 3 Hz` = 6, `2 Hz * 3 Hz` = 6, `2 Ω * 3 S` = 6: the reciprocal units cancel.
    private static func reciprocalDecimal(_ lhs: UnitExpression, _ rhs: UnitExpression) -> EvaluationResult? {
        let (a, b) = (lhs.unit.unitType, rhs.unit.unitType)
        let types: Set = [a, b]
        guard types == [.frequency] || types == [.frequency, .duration] || a == .electricResistance && b == .electricConductance
            || a == .electricConductance && b == .electricResistance && lhs.unit.identifier != .siemens else { return nil }
        return Arithmetic.result(UnitArithmetic.base(lhs) * UnitArithmetic.base(rhs))
    }

    /// Hertz, ohms and kilosiemens multiply as reciprocals: `2 kg * 3 kHz` = 6,000 kg/s; never with a duration.
    private static func reciprocal(_ lhs: UnitExpression, _ rhs: UnitExpression) -> EvaluationResult? {
        let (recip, other) = reciprocalTypes[rhs.unit.unitType] != nil ? (rhs, lhs) : (lhs, rhs)
        guard let per = reciprocalTypes[recip.unit.unitType], other.unit.unitType != .duration else { return nil }
        return .unitRate(UnitRate(value: other.value * UnitArithmetic.base(recip), ofUnit: other.unit, perUnit: per.unit))
    }

    /// A unit over a product unit with a matching part leaves a rate of the other part: `6 s / 2 J` = 3/W,
    /// `6 km / 2 km²` = 3/km, `6 N / 2 lbf⋅ft` = 0.6744258087/foot. Joules take only watts on the power side.
    private static func cancelled(_ lhs: UnitExpression, _ rhs: UnitExpression) -> EvaluationResult? {
        guard let (first, second) = composites[rhs.unit.identifier] else { return nil }
        let type = lhs.unit.unitType
        let per: UnitIdentifier
        if type == first.unitType, rhs.unit.identifier != .joules || lhs.unit.identifier == .watts {
            per = second
        } else if type == second.unitType {
            per = first
        } else {
            return nil
        }
        let value = CurrencyArithmetic.ratio(UnitArithmetic.base(lhs), UnitArithmetic.base(rhs)) * per.unit.converter.coefficient
        return .unitRate(UnitRate(value: value, ofUnit: nil, perUnit: per.unit))
    }

    private static let composites: [UnitIdentifier: (UnitIdentifier, UnitIdentifier)] = {
        var parts: [UnitIdentifier: (UnitIdentifier, UnitIdentifier)] = [
            .joules: (.watts, .seconds), .kilojoules: (.kilowatts, .seconds), .wattMinutes: (.watts, .minutes), .wattHours: (.watts, .hours),
            .kilowattHours: (.kilowatts, .hours), .newtonMeters: (.newtons, .meters), .poundFeet: (.poundsOfForce, .feet), .poundInches: (.poundsOfForce, .inches),
        ]
        for (side, square, cube) in powers {
            parts[square] = (side, side)
            parts[cube] = (square, side)
        }
        return parts
    }()

    private static let powers: [(UnitIdentifier, UnitIdentifier, UnitIdentifier)] = [
        (.kilometers, .squareKilometers, .cubicKilometers), (.meters, .squareMeters, .cubicMeters), (.decimeters, .squareDecimeters, .cubicDecimeters),
        (.centimeters, .squareCentimeters, .cubicCentimeters), (.millimeters, .squareMillimeters, .cubicMillimeters), (.micrometers, .squareMicrometers, .cubicMicrometers),
        (.nanometers, .squareNanometers, .cubicNanometers), (.inches, .squareInches, .cubicInches), (.feet, .squareFeet, .cubicFeet), (.miles, .squareMiles, .cubicMiles),
    ]

    private static let reciprocalTypes: [UnitType: UnitIdentifier] = [.frequency: .seconds, .electricResistance: .siemens, .electricConductance: .ohms]

    private static let squareSides: [UnitIdentifier: UnitIdentifier] = [.squareMeters: .meters, .squareInches: .inches]

    /// What is left of a product unit when `unit` cancels one of its parts (`kW` in kWh leaves hours, `ft` in m² metres).
    static func remainder(of product: RaqamUnit, over unit: RaqamUnit) -> RaqamUnit? {
        guard let (first, second) = composites[product.identifier] else { return nil }
        if UnitConversion.areConvertible(unit, first.unit) { return second.unit }
        return UnitConversion.areConvertible(unit, second.unit) ? first.unit : nil
    }

    /// The units a rate unit is written with: km/h is kilometers per hour.
    static func parts(_ identifier: UnitIdentifier) -> (UnitIdentifier, UnitIdentifier)? {
        decompositions[identifier]
    }

    /// The unit made of exactly these parts (`MB` per `s`: MBps, `mi` per `h`: mph).
    static func composed(_ numerator: UnitIdentifier, _ per: UnitIdentifier) -> UnitIdentifier? {
        compositions[Pair(lhs: numerator, rhs: per)]
    }

    private static let compositions: [Pair: UnitIdentifier] = {
        var result: [Pair: UnitIdentifier] = [:]
        for identifier in UnitIdentifier.allCases {
            guard let (numerator, per) = decompositions[identifier], result[Pair(lhs: numerator, rhs: per)] == nil else { continue }
            result[Pair(lhs: numerator, rhs: per)] = identifier
        }
        return result
    }()

    /// Whether `unit` over `divisor` is exact: one over one is one of the related unit (`W` by `V`: amps), or, with no
    /// relation, one of some unit times one `divisor` is one `unit` (`km` by `hours`: km/h; `N⋅m` by `km` is not).
    static func divides(_ unit: RaqamUnit, _ divisor: RaqamUnit) -> Bool {
        let one = UnitExpression(value: 1, unit: divisor)
        if let quotient = related(.quotient, UnitExpression(value: 1, unit: unit), one) {
            guard case .unitExpression(let result) = quotient else { return false }
            return abs(result.value - 1) < Decimal(sign: .plus, exponent: -20, significand: 1)
        }
        return factorTypes(unit.unitType, divisor.unitType).contains { type in
            (identifiersByUnitType[type] ?? []).contains { identifier in
                let other = UnitExpression(value: 1, unit: identifier.unit)
                return [related(.product, other, one), related(.product, one, other)].contains { result in
                    guard case .unitExpression(let product)? = result else { return false }
                    return product.unit == unit && abs(product.value - 1) < Decimal(sign: .plus, exponent: -20, significand: 1)
                }
            }
        }
    }

    private static let identifiersByUnitType = Dictionary(grouping: UnitIdentifier.allCases.filter { $0.unitType != .currency }) { $0.unit.unitType }

    /// The types a product relation multiplies with `divisor` to give `result`.
    private static func factorTypes(_ result: UnitType, _ divisor: UnitType) -> [UnitType] {
        table.compactMap { relation in
            guard relation.key.operation == .product, relation.result == .undefined || relation.result.unit.unitType == result else { return nil }
            if relation.key.rhs == divisor { return relation.key.lhs }
            if relation.key.lhs == divisor { return relation.key.rhs }
            return nil
        }
    }

    /// Whether a rate unit is written with these parts (km per hour is km/h).
    static func isNamed(_ of: UnitIdentifier, _ per: UnitIdentifier) -> Bool {
        named.contains(Pair(lhs: of, rhs: per))
    }

    private static let named = Set(decompositions.values.map { Pair(lhs: $0.0, rhs: $0.1) })

    private static let decompositions: [UnitIdentifier: (UnitIdentifier, UnitIdentifier)] = {
        var parts: [UnitIdentifier: (UnitIdentifier, UnitIdentifier)] = [
            .metersPerSecond: (.meters, .seconds), .kilometersPerHour: (.kilometers, .hours), .milesPerHour: (.miles, .hours), .feetPerSecond: (.feet, .seconds),
            .knots: (.nauticalMiles, .hours), .framesPerSecond: (.frames, .seconds), .radiansPerSecond: (.radians, .seconds), .revolutionsPerSecond: (.revolutions, .seconds),
            .revolutionsPerMinute: (.revolutions, .minutes), .milesPerGallon: (.miles, .gallons), .kilometersPerLiter: (.kilometers, .liters),
            .litersPerKilometer: (.liters, .kilometers), .litersPer100Kilometers: (.liters, .hectokilometers), .molar: (.moles, .liters),
            .pascals: (.newtons, .squareMeters), .poundsForcePerSquareInch: (.poundsOfForce, .squareInches), .teslas: (.webers, .squareMeters), .farads: (.coulombs, .volts),
            .siemens: (.amperes, .volts),
        ]
        for identifier in UnitIdentifier.allCases where identifier.unitType == .dataTransfer {
            if let storage = UnitIdentifier(rawValue: String(identifier.rawValue.dropLast("PerSecond".count))) { parts[identifier] = (storage, .seconds) }
        }
        return parts
    }()
}
