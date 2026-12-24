import Foundation

enum OperandKind: Hashable, Sendable {
    case decimal, percentage, fraction, scientificNotation, binary, octal, hex, multiplier, boolean
    case unitExpression, currency, decimalRate, unitRate, percentageRate, unitRange
    case date, datespan, timestamp, timespan, laptime, pace, frametime
    case rawString, list, other

    init(_ result: EvaluationResult) {
        self = switch result {
        case .decimal: .decimal
        case .percentage: .percentage
        case .fraction: .fraction
        case .scientificNotation: .scientificNotation
        case .binary: .binary
        case .octal: .octal
        case .hex: .hex
        case .multiplier: .multiplier
        case .boolean: .boolean
        case .unitExpression(let expression): expression.unit.identifier.rawValue.hasPrefix("currency") ? .currency : .unitExpression
        case .decimalRate: .decimalRate
        case .unitRate: .unitRate
        case .percentageRate: .percentageRate
        case .unitRange: .unitRange
        case .date, .iso8601: .date
        case .datespan: .datespan
        case .timestamp: .timestamp
        case .timespan: .timespan
        case .laptime: .laptime
        case .pace: .pace
        case .frametime: .frametime
        case .rawString: .rawString
        case .list: .list
        default: .other
        }
    }
}

/// How an operator combines two operand kinds. `nil` kinds match any kind.
/// `apply` returns nil when the pair does not handle the operator, so the lookup continues with wider pairs. A pair
/// that rejects an operator returns `.none`, which the next operation skips (`3 + (true + true)` = 3); kinds without
/// a pair give the void `.error(.Other)`, which voids the line (`3 + (true + 50%)` is none).
struct OperandPair: Sendable {
    let lhs: OperandKind?
    let rhs: OperandKind?
    /// The customization is the evaluation's: it carries now and the machine calendar.
    let apply: @Sendable (TokenSubType, EvaluationResult, EvaluationResult, EngineCustomization) -> EvaluationResult?

    private struct Key: Hashable {
        let lhs: OperandKind?
        let rhs: OperandKind?
    }

    private static let registry: [Key: [OperandPair]] = Dictionary(grouping: numeric + radix + currency + units + datetime + spanAmounts) { Key(lhs: $0.lhs, rhs: $0.rhs) }

    static func apply(_ operation: TokenSubType, _ lhs: EvaluationResult, _ rhs: EvaluationResult, in customization: EngineCustomization) -> EvaluationResult {
        if operation == .reverseDivisionOperator { return apply(.divisionOperator, rhs, lhs, in: customization) }
        let left = OperandKind(lhs), right = OperandKind(rhs)
        for key in [Key(lhs: left, rhs: right), Key(lhs: left, rhs: nil), Key(lhs: nil, rhs: right), Key(lhs: nil, rhs: nil)] {
            for pair in registry[key] ?? [] {
                if let result = pair.apply(operation, lhs, rhs, customization) { return result }
            }
        }
        return .error(.Other)
    }
}

enum Operation {
    /// An overflow is a Decimal NaN until it is shown, so comparisons, logic and bitwise operators still read it, as the smallest value (`1
    /// > 8^413` = true, `8^413 == 8^413` = true, `10^200 & 1` = 0), a radix operand wraps it to 0 (`16 ** 67M + 0b11` = 0b0), and a
    /// percentage, multiplier or fraction keeps its kind (`5% + 2^10000` is a NaN percentage, shown as none; `8x * 2^10000` = Error: ∞x),
    /// and a pace reads it as a number (`5:30 per km * 10^400`).
    static func binary(_ operation: TokenSubType, _ lhs: EvaluationResult, _ rhs: EvaluationResult, in customization: EngineCustomization) -> EvaluationResult {
        if case .variable(let variable) = lhs { return binary(operation, variable.definition ?? .none, rhs, in: customization) }
        if case .variable(let variable) = rhs { return binary(operation, lhs, variable.definition ?? .none, in: customization) }
        if let substitute = OperandSubstitution.first(lhs, beside: rhs) { return OperandPair.apply(operation, substitute, rhs, in: customization) }
        if let substitute = OperandSubstitution.first(rhs, beside: lhs) { return OperandPair.apply(operation, lhs, substitute, in: customization) }
        let isRadix = { (side: EvaluationResult) in [.hex, .binary, .octal, .percentage, .multiplier, .fraction, .pace].contains(OperandKind(side)) }
        if lhs == .error(.Infinity) || rhs == .error(.Infinity), Numeric.truth(operation, 0, 0) != nil || Numeric.bitwise.contains(operation) || isRadix(lhs) || isRadix(rhs) {
            let nan = { (side: EvaluationResult) in side == .error(.Infinity) ? EvaluationResult.decimal(.nan) : side }
            return binary(operation, nan(lhs), nan(rhs), in: customization)
        }
        // A NaN divided by zero is still a division by zero (`10^1000 / 0`, `9^999 / false`; `9^999 mod 0` = Error: ∞).
        if lhs == .error(.Infinity), operation == .divisionOperator, rhs.decimalValue == 0 || rhs == .boolean(false) {
            return .error(.DivideByZero)
        }
        switch (lhs, rhs) {
        // An overflow is a value, so a void beside it wins (`2 ^ 59M ^ %` is none).
        case (.error(.Infinity), .error(.Other)): return rhs
        case (.error, _), (.pending, _), (.failed, _): return lhs
        case (_, .error), (_, .pending), (_, .failed): return rhs
        case (.none, _): return rhs
        case (_, .none): return lhs
        case _ where operation == .logicalNotOperator: return logicalNot(lhs, rhs)
        default: return OperandPair.apply(operation, lhs, rhs, in: customization)
        }
    }

    /// `a ! b` (a `!` after an operand) is 0 in a radix or fraction pair, in the kind the pair returns (`2 !(0xff)` = 0,
    /// `0xff !(2)` = 0x0, `0xff !(0b11)` = 0b0, `2 !(3/4 as fraction)` = 0 as a fraction), and none otherwise.
    private static func logicalNot(_ lhs: EvaluationResult, _ rhs: EvaluationResult) -> EvaluationResult {
        let (left, right) = (OperandKind(lhs), OperandKind(rhs))
        switch (Radix.Base(left), Radix.Base(right)) {
        case (_, _?) where left == .decimal: return .decimal(0)
        case (_?, let base?): return base.wrap(0)
        case (let base?, nil) where right == .decimal: return base.wrap(0)
        default: break
        }
        let isFractionPair = left == .fraction && right == .decimal || left == .decimal && right == .fraction
        return isFractionPair ? .fraction(Fraction(decimalValue: 0)) : .none
    }

    static func prefix(_ operation: TokenSubType, _ operand: EvaluationResult, in customization: EngineCustomization) -> EvaluationResult {
        switch operand {
        case .variable(let variable): return prefix(operation, variable.definition ?? .none, in: customization)
        case .error, .pending, .failed, .none: return operand
        default: break
        }
        switch operation {
        case .additionOperator: return operand
        case .subtractionOperator:
            switch operand {
            case .fraction, .percentage, .scientificNotation: return binary(.multiplicationOperator, operand, .decimal(-1), in: customization)
            default: return negate(operand, in: customization)
            }
        case .logicalNotOperator: return operand.booleanValue.map { .boolean(!$0) } ?? operand.decimalValue.map { .boolean($0 == 0) } ?? .none
        case .bitwiseNotOperator: return operand.decimalValue.map { .decimal(Decimal(~Radix.integer($0))) } ?? .none
        case .squareRootSymbol: return Evaluator.apply(.squareRootSymbol, operand)
        default: return operand
        }
    }

    static func negate(_ operand: EvaluationResult, in customization: EngineCustomization) -> EvaluationResult {
        switch operand {
        case .decimal(let value): .decimal(-value)
        case .percentage(let percentage): .percentage(Percentage(decimalValue: -percentage.decimalValue))
        case .scientificNotation(let value): .scientificNotation(-value)
        case .multiplier(let multiplier): .multiplier(Multiplier(decimalValue: -multiplier.decimalValue))
        case .fraction(let fraction): .fraction(Fraction(decimalValue: -fraction.decimalValue, unitValue: fraction.unitValue, preferredDenominator: fraction.preferredDenominator, style: fraction.style))
        case .boolean(let value): .decimal(value ? -1 : 0)
        case .date: .none
        case .unitExpression(let expression): .unitExpression(UnitExpression(value: -expression.value, unit: expression.unit, prefersCompoundUnitFormatting: expression.prefersCompoundUnitFormatting, label: expression.label))
        case .none: .none
        default: binary(.multiplicationOperator, operand, .decimal(-1), in: customization)
        }
    }
}
