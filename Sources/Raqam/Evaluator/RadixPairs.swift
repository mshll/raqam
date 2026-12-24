import Foundation

enum Radix {
    enum Base: Sendable {
        case binary, octal, hex

        init?(_ kind: OperandKind) {
            switch kind {
            case .binary: self = .binary
            case .octal: self = .octal
            case .hex: self = .hex
            default: return nil
            }
        }

        func wrap(_ value: UInt64) -> EvaluationResult {
            switch self {
            case .binary: .binary(UInt(value))
            case .octal: .octal(UInt(value))
            case .hex: .hex(UInt(value))
            }
        }
    }

    private static let limit = Decimal(string: "18446744073709551616")!

    /// Half-up rounding, negatives clamp to 0, values that do not fit UInt64 become 0.
    static func integer(_ value: Decimal) -> UInt64 {
        let rounded = value.rounded(0, .plain)
        if rounded.isNaN || rounded.isSignMinus || rounded >= limit { return 0 }
        return UInt64(rounded.description) ?? 0
    }

    static func wrap(_ base: Base, _ value: Decimal) -> EvaluationResult {
        base.wrap(integer(value))
    }

    /// A number written in a base: a negative one, which no radix value holds, stays decimal as in `0xff - 0x100` = -1 (`-255 as hex` =
    /// -255, `0x10 - 20` = -4).
    static func converted(_ base: Base, _ value: Decimal) -> EvaluationResult {
        let rounded = value.rounded(0, .plain)
        return rounded.isNaN || rounded >= 0 ? wrap(base, value) : .decimal(rounded)
    }

    /// A decimal operand next to a hex or octal value: a whole number, half-up (`0x10 * -1` = -16).
    private static func operand(_ value: Decimal) -> Decimal {
        let rounded = value.rounded(0, .plain)
        return rounded < 0 && !rounded.isNaN ? rounded : Decimal(integer(value))
    }

    /// An overflow wraps like any value too large for 64 bits: `0o17 ^ 912` = 0o0, `0xff ^ 0xff ^ 0xff` = 0x1.
    private static func overflowing(_ result: EvaluationResult?, _ transform: (Decimal) -> EvaluationResult) -> EvaluationResult? {
        result == .error(.Infinity) ? transform(.nan) : Numeric.mapped(result, transform)
    }

    static func bitwise(_ operation: TokenSubType, _ a: UInt64, _ b: UInt64) -> UInt64? {
        switch operation {
        case .bitwiseAndOperator: a & b
        case .bitwiseOrOperator: a | b
        case .bitwiseXorOperator: a ^ b
        case .bitwiseLeftShiftOperator: a << b
        case .bitwiseRightShiftOperator: a >> b
        default: nil
        }
    }

    private static func integral(_ base: Base, _ result: EvaluationResult) -> EvaluationResult {
        guard case .decimal(let value) = result, value.isInteger, !value.isSignMinus else { return result }
        return wrap(base, value)
    }

    static func baseAndDecimal(_ base: Base, _ operation: TokenSubType, _ a: UInt64, _ d: Decimal) -> EvaluationResult? {
        let r = integer(d), number = base == .binary ? d : operand(d)
        if let bits = bitwise(operation, a, r) { return base.wrap(bits) }
        if let truth = Numeric.truth(operation, Decimal(a), number) { return base.wrap(truth ? 1 : 0) }
        if base == .binary {
            switch operation {
            case .powerOperator: return base.wrap(a ^ r)
            case .multiplicationOperator, .divisionOperator, .modOperator, .reverseSubtractionOperator:
                return integral(base, Numeric.arithmetic(operation, Decimal(a), d) ?? .none)
            default: return overflowing(Numeric.arithmetic(operation, Decimal(a), d)) { converted(base, $0) }
            }
        }
        switch operation {
        case .modOperator where number == 0: return base.wrap(0)
        case .divisionOperator where number == 0: return .error(.DivideByZero)
        default: return overflowing(Numeric.arithmetic(operation, Decimal(a), number)) { converted(base, $0) }
        }
    }

    static func decimalAndBase(_ base: Base, _ operation: TokenSubType, _ d: Decimal, _ a: UInt64) -> EvaluationResult? {
        let r = integer(d)
        let operand = base == .binary ? d : Self.operand(d)
        if let truth = Numeric.truth(operation, operand, Decimal(a)) { return .decimal(truth ? 1 : 0) }
        switch operation {
        case .additionOperator, .subtractionOperator:
            // A number too large for 64 bits counts as 0 and leaves no negative behind (`1e30 - 0x10` = 0x0).
            return overflowing(Numeric.arithmetic(operation, operand, Decimal(a))) { d >= limit ? wrap(base, $0) : converted(base, $0) }
        case .powerOperator where base == .binary: return .decimal(Decimal(r ^ a))
        // A power that overflows stays an error (`7 ^ 0xff`); a product wraps (`1e160 * 0xffffff` = 0).
        case .powerOperator: return Numeric.mapped(Numeric.arithmetic(operation, operand, Decimal(a))) { .decimal(Self.operand($0)) }
        case .multiplicationOperator where base != .binary, .modOperator where base != .binary:
            return overflowing(Numeric.arithmetic(operation, operand, Decimal(a))) { .decimal(Self.operand($0)) }
        default:
            if let bits = bitwise(operation, r, a) { return .decimal(Decimal(bits)) }
            return Numeric.arithmetic(operation, operand, Decimal(a))
        }
    }

    static func bases(_ left: Base, _ right: Base, _ operation: TokenSubType, _ a: UInt64, _ b: UInt64) -> EvaluationResult? {
        if let bits = bitwise(operation, a, b) { return right.wrap(bits) }
        if let truth = Numeric.truth(operation, Decimal(a), Decimal(b)) { return right.wrap(truth ? 1 : 0) }
        switch operation {
        case .powerOperator where left == .binary && right == .binary: return right.wrap(a ^ b)
        case .modOperator where b == 0: return right.wrap(0)
        case .divisionOperator: return integral(right, Numeric.arithmetic(operation, Decimal(a), Decimal(b)) ?? .none)
        default:
            let result = Numeric.arithmetic(operation, Decimal(a), Decimal(b))
            guard case .decimal(let value) = result, !value.isSignMinus else { return result }
            return wrap(right, value)
        }
    }
}

extension OperandPair {
    static let radix: [OperandPair] = [OperandKind.binary, .octal, .hex].flatMap { kind -> [OperandPair] in
        let base = Radix.Base(kind)!
        return [
            OperandPair(lhs: kind, rhs: .decimal) { operation, a, b, customization in
                Radix.baseAndDecimal(base, operation, Radix.integer(a.decimalValue ?? 0), b.decimalValue ?? 0)
            },
            OperandPair(lhs: .decimal, rhs: kind) { operation, a, b, customization in
                Radix.decimalAndBase(base, operation, a.decimalValue ?? 0, Radix.integer(b.decimalValue ?? 0))
            },
        ] + [OperandKind.binary, .octal, .hex].map { other in
            OperandPair(lhs: kind, rhs: other) { operation, a, b, customization in
                Radix.bases(base, Radix.Base(other)!, operation, Radix.integer(a.decimalValue ?? 0), Radix.integer(b.decimalValue ?? 0))
            }
        }
    }
}
