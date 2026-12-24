import Foundation

// Currency entries of the evaluator seams.

extension OperandSubstitution {
    static var currency: [OperandSubstitution] {
        [OperandSubstitution { CurrencyArithmetic.nanOperand($0, beside: $1) }]
    }
}

extension ConversionOverride {
    static var currency: [ConversionOverride] {
        [ConversionOverride { CurrencyArithmetic.nanConversion($0, $1) }]
    }
}

extension JoinAcrossWords {
    static var currency: [JoinAcrossWords] {
        [JoinAcrossWords { CurrencyArithmetic.joinsAcrossWords($0, $1) }]
    }
}

extension PrecedenceRule {
    static var currency: [PrecedenceRule] {
        [
            // Not after a power, which keeps its operand (`2 ^ 3 USD / 1 AED` = (2^3 USD) / 1 AED = 29.38).
            PrecedenceRule { $0.pending != .powerOperator && CurrencyArithmetic.bindsDivision($0.operation, $0.next) ? 0 : nil },
            // After an amount times an amount, a division by an amount binds tighter: `$10 * €3 / $2` = $10 × (€3 / $2) =
            // $16.67, while `$10 * 3 / $2` = 15, `$10 / $2 * €3` = €15 and `5.5% * ¥1000 / €50 ^ -20%` = ¥55 go left to right.
            PrecedenceRule { context in
                guard context.operation == .divisionOperator, context.pending == .multiplicationOperator,
                      let left = context.left, OperandKind(left) == .currency, let factor = context.pendingLeft, OperandKind(factor) == .currency,
                      case .operand(let divisor)? = context.next else { return nil }
                return OperandKind(divisor.result) == .currency ? 0 : nil
            },
        ]
    }
}

extension OperationOverride {
    static var currency: [OperationOverride] {
        // A signed amount after `/` is divided like a number-first one (`7 / + $3` = $2.33, `7 / $3` is a rate), both only where
        // the divisor binds (`sqrt(16) / +2 USD` = 2/$).
        [OperationOverride { context in
            guard context.operation == .divisionOperator, context.rhsBindsDivision, OperandKind(context.rhs) == .currency else { return nil }
            return CurrencyArithmetic.boundDivision(context.lhs, context.rhs)
        }]
    }
}

extension UnitVariableAmount {
    static var currency: [UnitVariableAmount] {
        [UnitVariableAmount { unit, value, _ in unit.isCurrency ? .unitExpression(UnitExpression(value: value, unit: unit)) : nil }]
    }
}
