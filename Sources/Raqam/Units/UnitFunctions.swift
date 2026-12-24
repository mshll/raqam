import Foundation

/// Classic functions on amounts: roots of square and cubic units keep the side (`sqrt(16 m²)` = 4 m), rounding keeps the unit, also of a
/// rate or an angle (`round(5.5 kg)` = 6 kg, `round($5.5/hour)` = $6.00/hour, `round(1.5 degrees)` = 2°), a root of anything else fails
/// (`cbrt(2 rad)`), every other function reads the number (`abs(-5 kg)` = 5, `sqrt(16/hour)` = 4).
enum UnitFunctions {
    static func apply(_ function: MathFunction, _ argument: EvaluationResult) -> EvaluationResult? {
        let rounds = [.round, .floor, .ceil, .bankersRound].contains(function)
        switch argument {
        case .unitRate(let rate):
            let result = Evaluator.apply(function, .decimal(rate.value))
            guard rounds, case .decimal(let value) = result else { return result }
            return .unitRate(UnitRate(value: value, ofUnit: rate.ofUnit, perUnit: rate.perUnit, prefersCompoundUnitFormatting: rate.prefersCompoundUnitFormatting))
        case .decimalRate(let rate):
            let result = Evaluator.apply(function, .decimal(rate.value))
            guard rounds, case .decimal(let value) = result else { return result }
            return .decimalRate(DecimalRate(value: value, perUnit: rate.perUnit))
        case .percentageRate(let rate):
            let result = Evaluator.apply(function, .decimal(rate.percentage.decimalValue))
            guard rounds, case .decimal(let value) = result else { return result }
            return .percentageRate(PercentageRate(percentage: Percentage(decimalValue: value), perUnit: rate.perUnit))
        case .unitExpression(let expression):
            if rounds { return UnitArithmetic.amount(Evaluator.apply(function, .decimal(expression.value)), expression.unit) }
            let isRoot = [.squareRoot, .squareRootSymbol, .cubedRoot].contains(function)
            if function == .unitStrip || [.degrees, .radians].contains(expression.unit.identifier) && !isRoot { return nil }
            if let error = function.domainError(expression.value) { return .error(error) }
            switch function {
            case .squareRoot, .squareRootSymbol: return root(function, expression, sides: squareSides)
            case .cubedRoot: return root(function, expression, sides: cubeSides)
            default: return Evaluator.apply(function, .decimal(expression.value))
            }
        default:
            return nil
        }
    }

    /// The side of a square or cube unit as a power: `4 m² ^ 0.5` = 2 m, `200 in2 ^ 0.5` = 1 foot 2.1421356237 inches; other units fail.
    static func side(_ expression: UnitExpression, squares: Bool) -> EvaluationResult {
        guard let side = (squares ? squareSides : cubeSides)[expression.unit.identifier], let value = (squares ? MathFunction.squareRoot : .cubedRoot).evaluate(expression.value) else {
            return .error(.UnsupportedExponentOperation)
        }
        return .unitExpression(UnitExpression(value: value, unit: side.unit, prefersCompoundUnitFormatting: true))
    }

    /// A root call shows its side plainly (`sqrt(11.30 ft²)` = 3.3615472628 feet, `sqrt(200 in2)` = 14.1421356237 inches).
    private static func root(_ function: MathFunction, _ expression: UnitExpression, sides: [UnitIdentifier: UnitIdentifier]) -> EvaluationResult {
        guard let side = sides[expression.unit.identifier], let value = function.evaluate(expression.value) else { return .error(.UnsupportedUnitMultiplication) }
        return .unitExpression(UnitExpression(value: value, unit: side.unit))
    }

    private static let squareSides: [UnitIdentifier: UnitIdentifier] = [
        .squareKilometers: .kilometers, .squareMeters: .meters, .squareDecimeters: .decimeters, .squareCentimeters: .centimeters, .squareMillimeters: .millimeters,
        .squareNanometers: .nanometers, .squareInches: .inches, .squareFeet: .feet, .squareMiles: .miles,
    ]

    private static let cubeSides: [UnitIdentifier: UnitIdentifier] = [
        .cubicKilometers: .kilometers, .cubicMeters: .meters, .cubicDecimeters: .decimeters, .cubicCentimeters: .centimeters, .cubicMillimeters: .millimeters,
        .cubicNanometers: .nanometers, .cubicInches: .inches, .cubicFeet: .feet, .cubicMiles: .miles,
    ]
}
