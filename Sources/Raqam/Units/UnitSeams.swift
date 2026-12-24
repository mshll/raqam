import Foundation

// Unit entries of the evaluator seams.

extension JoinAcrossWords {
    /// Amounts of any kind join across words (`5 kg abc 3 kg` = 8 kg).
    static var units: [JoinAcrossWords] {
        [JoinAcrossWords { left, right in left.type == .unitExpression && right.type == .unitExpression }]
    }
}

extension OperandSubstitution {
    /// An overflow beside an amount or rate is a NaN number, so the amount keeps its unit (`5 km + 10^400` = Error: ∞ as a unit
    /// expression, `$10/hour / 10^400` = Error: ∞/hour).
    static var units: [OperandSubstitution] {
        [OperandSubstitution { operand, other in operand == .error(.Infinity) && [.unitExpression, .unitRate, .timespan, .laptime].contains(OperandKind(other)) ? .decimal(.nan) : nil }]
    }
}

extension PrecedenceRule {
    /// A `/` before a number-first amount binds as tightly as `^`, left to right (`10 / 2 km ^ 2` = 25 km², `2 ^ 10 / 2 km` = 512 km).
    static var units: [PrecedenceRule] {
        [PrecedenceRule { context in
            guard context.operation == .divisionOperator, case .operand(let divisor)? = context.next, divisor.bindsDivision,
                  OperandKind(divisor.result) != .currency else { return nil }
            return ClauseBuilder.level(.powerOperator)
        }]
    }
}

extension OperationOverride {
    /// That division, and one after a `+` sign, gives the amount its quotient (`10 / 2 km` = 5 km, `10 / +2 km` = 5 km).
    /// A declared unit worth money and money add in the right one's unit when both are worth one currency, else in the left
    /// one's (`1 widget = $5`: `2 widget + $1` = $11, `$1 + 2 widget` = 2.2 widget, `2 widget - €1` = 1.78 widget).
    static var units: [OperationOverride] {
        [OperationOverride { context in
            guard context.operation == .divisionOperator, context.rhsBindsDivision,
                  OperandKind(context.rhs) == .unitExpression else { return nil }
            return Operation.boundDivision(context.lhs, context.rhs)
        }, OperationOverride { context in
            guard [.additionOperator, .subtractionOperator].contains(context.operation), case .unitExpression(let lhs) = context.lhs,
                  case .unitExpression(let rhs) = context.rhs, lhs.unit.isCurrency, rhs.unit.isCurrency,
                  [lhs, rhs].contains(where: { $0.unit.unitDescription?.representsCustomUnit == true }), lhs.unit != rhs.unit else { return nil }
            let unit = lhs.unit.identifier == rhs.unit.identifier ? rhs.unit : lhs.unit
            let converted = [lhs, rhs].map { EvaluationResult.unitExpression(UnitExpression(value: UnitConversion.value($0.value, from: $0.unit, to: unit), unit: unit)) }
            return Operation.binary(context.operation, converted[0], converted[1], in: context.customization)
        }, OperationOverride { context in
            guard [.modOperator, .powerOperator].contains(context.operation), case .timespan = context.lhs, endsInM(context.lhsOperand?.token),
                  context.rhs.unitExpressionValue?.unit.identifier.unitType == .length else { return nil }
            return EvaluationResult.none
        }]
    }

    /// A span written with a last `m` (`1h30m`, `2 days 3m`) is nothing to `mod` or `^` a length after it (`1h30m mod 5 km`, `1 h 30 m
    /// ^ 5 mi`; `1 hour 30 min mod 5 km`, `5 km mod 1h30m` = Error: incompatible units).
    private static func endsInM(_ token: Token?) -> Bool {
        var part = token
        while let current = part, current.type != .unit {
            part = current.children.last { !$0.isWhitespace }
        }
        return part?.stringValue == "m"
    }
}

extension UnitVariableAmount {
    /// A unit takes only a number before the variable (`x = km`: `5 x` = 5 km, `x 5` = 5).
    static var units: [UnitVariableAmount] {
        [UnitVariableAmount { unit, value, side in side == .before ? .unitExpression(UnitExpression(value: value, unit: unit)) : nil }]
    }
}
