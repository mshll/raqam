import Foundation

// What currency, units and dates add to the evaluator. In each list the first answer that is not nil (or is true) wins.

/// Replaces an operand before `OperandPair` sees it: an overflow beside an amount is a NaN amount (`2^1000 + $5`).
struct OperandSubstitution: Sendable {
    let substitute: @Sendable (_ operand: EvaluationResult, _ other: EvaluationResult) -> EvaluationResult?

    static let all = currency + units

    static func first(_ operand: EvaluationResult, beside other: EvaluationResult) -> EvaluationResult? {
        all.firstMap { $0.substitute(operand, other) }
    }
}

/// Converts a value before the core's error handling and the `ConverterHandler`s: an overflow to a currency.
struct ConversionOverride: Sendable {
    let convert: @Sendable (EvaluationResult, Token) -> EvaluationResult?

    static let all = currency + units

    static func first(_ value: EvaluationResult, _ token: Token) -> EvaluationResult? {
        all.firstMap { $0.convert(value, token) }
    }
}

/// Whether two operands with words between them still join: amounts do (`rent $3 food €2` = €4.70).
struct JoinAcrossWords: Sendable {
    let joins: @Sendable (_ left: Operand, _ right: Operand) -> Bool

    static let all = currency + units

    static func any(_ left: Operand, _ right: Operand) -> Bool {
        all.contains { $0.joins(left, right) }
    }
}

/// A binding level other than the operator's own, decided when the operator is pushed: `10 / 2 USD` = $5 and
/// `$10 * €3 / $2` = $16.67 bind the division first (level 0 binds tightest).
struct PrecedenceRule: Sendable {
    struct Context {
        let operation: TokenSubType
        /// The operator on top of the stack when it is binary.
        let pending: TokenSubType?
        /// The value the operator follows.
        let left: EvaluationResult?
        /// The value before `pending`, its left operand.
        let pendingLeft: EvaluationResult?
        let next: Item?
    }

    let level: @Sendable (Context) -> Int?

    static let all = currency + units

    static func level(_ context: Context) -> Int? {
        all.firstMap { $0.level(context) }
    }
}

/// Decides a binary operation from its operands' tokens before `Operation.binary`: a number-first or signed amount
/// after `/` and a number, bracket or variable divides as a bound division (`7 / + $3` = $2.33).
struct OperationOverride: Sendable {
    struct Context {
        let operation: TokenSubType
        let lhs: EvaluationResult
        let rhs: EvaluationResult
        let lhsOperand: Operand?
        let rhsOperand: Operand?
        /// A `/` before the right side binds tighter (Operand.bindsDivision), also through a prefix sign.
        let rhsBindsDivision: Bool
        let customization: EngineCustomization
    }

    let apply: @Sendable (Context) -> EvaluationResult?

    static let all = currency + units

    static func first(_ context: Context) -> EvaluationResult? {
        all.firstMap { $0.apply(context) }
    }
}

/// The amount a variable holding a unit makes with a plain number before or after it: a currency on either side
/// (`x = EUR`: `5 x` = `x 5` = €5), a unit only after the number (`x = km`: `5 x` = 5 km, `x 5` = 5). With no entry the
/// variable is nothing.
struct UnitVariableAmount: Sendable {
    enum Side: Sendable {
        case before, after
    }

    let amount: @Sendable (_ unit: RaqamUnit, _ value: Decimal, _ number: Side) -> EvaluationResult?

    static let all = currency + units

    static func first(_ unit: RaqamUnit, _ value: Decimal, number side: Side) -> EvaluationResult? {
        all.firstMap { $0.amount(unit, value, side) }
    }
}
