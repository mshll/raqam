import Foundation

enum Numeric {
    static let bitwise: Set<TokenSubType> = [.bitwiseAndOperator, .bitwiseOrOperator, .bitwiseXorOperator, .bitwiseLeftShiftOperator, .bitwiseRightShiftOperator]
    static let comparisons: Set<TokenSubType> = [.lessThan, .greaterThan, .equalTo, .notEqualTo, .lessThanOrEqualTo, .greaterThanOrEqualTo]

    static func compare(_ operation: TokenSubType, _ a: Decimal, _ b: Decimal) -> Bool {
        truth(operation, a, b) ?? (a != b)
    }

    static func value(_ result: EvaluationResult) -> Decimal {
        result.booleanValue.map { $0 ? 1 : 0 } ?? result.decimalValue ?? 0
    }

    static func arithmetic(_ operation: TokenSubType, _ a: Decimal, _ b: Decimal) -> EvaluationResult? {
        switch operation {
        case .additionOperator: checked(a, b, Arithmetic.add)
        case .subtractionOperator: checked(a, b, Arithmetic.subtract)
        case .reverseSubtractionOperator: checked(b, a, Arithmetic.subtract)
        case .multiplicationOperator: Arithmetic.result(Arithmetic.multiply(a, b))
        case .divisionOperator, .rateFormingDivisionOperator: checked(a, b, Arithmetic.divide)
        case .powerOperator: Arithmetic.result(Arithmetic.power(a, b))
        case .modOperator: checked(a, b, Arithmetic.modulo)
        case .lesserOf: .decimal(min(a, b))
        case .greaterOf: .decimal(max(a, b))
        default: nil
        }
    }

    static func decimal(_ operation: TokenSubType, _ a: Decimal, _ b: Decimal) -> EvaluationResult? {
        if let truth = truth(operation, a, b) { return .boolean(truth) }
        if bitwise.contains(operation) { return Radix.bitwise(operation, Radix.integer(a), Radix.integer(b)).map { .decimal(Decimal($0)) } }
        return arithmetic(operation, a, b)
    }

    static func truth(_ operation: TokenSubType, _ a: Decimal, _ b: Decimal) -> Bool? {
        switch operation {
        case .lessThan: a < b
        case .greaterThan: a > b
        case .lessThanOrEqualTo: a <= b
        case .greaterThanOrEqualTo: a >= b
        case .equalTo: a == b
        case .notEqualTo: a != b
        case .logicalAndOperator: a != 0 && b != 0
        case .logicalOrOperator: a != 0 || b != 0
        default: nil
        }
    }

    static func checked(_ a: Decimal, _ b: Decimal, _ operation: (Decimal, Decimal) throws(EvaluationError) -> Decimal) -> EvaluationResult {
        do {
            return Arithmetic.result(try operation(a, b))
        } catch {
            return .error(error)
        }
    }

    /// A percentage result; an overflow is a NaN percentage, which shows as none (`5% + 2^10000`).
    static func percentage(_ result: EvaluationResult?) -> EvaluationResult? {
        if result == .error(.Infinity) { return .percentage(Percentage(decimalValue: .nan)) }
        return mapped(result) { .percentage(Percentage(decimalValue: $0)) }
    }

    static func mapped(_ result: EvaluationResult?, _ transform: (Decimal) -> EvaluationResult) -> EvaluationResult? {
        guard case .decimal(let value) = result else { return result }
        return transform(value)
    }
}

extension OperandPair {
    private static func plain(_ lhs: OperandKind, _ rhs: OperandKind) -> OperandPair {
        OperandPair(lhs: lhs, rhs: rhs) { operation, a, b, customization in
            Numeric.decimal(operation, Numeric.value(a), Numeric.value(b))
        }
    }

    /// Multipliers keep their kind through arithmetic and bitwise operators, overflow included (`2x ^ 1000` = Error: ∞x);
    /// comparisons stay boolean.
    private static func multiplier(_ lhs: OperandKind, _ rhs: OperandKind) -> OperandPair {
        OperandPair(lhs: lhs, rhs: rhs) { operation, a, b, customization in
            switch Numeric.decimal(operation, Numeric.value(a), Numeric.value(b)) {
            case .decimal(let value): .multiplier(Multiplier(decimalValue: value))
            case .error(.Infinity): .multiplier(Multiplier(decimalValue: .nan))
            case let result: result
            }
        }
    }

    /// A fraction with a number: products are decimal; every other result, booleans and division by zero
    /// included, becomes a fraction (`(3/4 as fraction) > 0.5` = 1, `(1/4 as fraction) / 0` = 0).
    private static func fraction(_ lhs: OperandKind, _ rhs: OperandKind) -> OperandPair {
        OperandPair(lhs: lhs, rhs: rhs) { operation, a, b, customization in
            // A power to a ratio as written is a decimal (preserve view: `2 ^ (1/2)` = 1.414…, `2 ^ (1/2 as fraction)` a fraction).
            let isLiteralExponent = if case .fraction(let fraction) = b { fraction.style == .literalRatio && operation == .powerOperator } else { false }
            let a = Numeric.value(a), b = Numeric.value(b)
            if operation == .multiplicationOperator || isLiteralExponent { return Numeric.arithmetic(operation, a, b) }
            switch Numeric.decimal(operation, a, b) {
            case .decimal(let value): return .fraction(Fraction(decimalValue: value))
            case .boolean(let value): return .fraction(Fraction(decimalValue: value ? 1 : 0))
            case .error(.DivideByZero): return .fraction(Fraction(decimalValue: 0))
            case .error(.Infinity): return .fraction(Fraction(decimalValue: .nan))
            case let result: return result
            }
        }
    }

    private static func decimalAndPercentage(_ kind: OperandKind) -> OperandPair {
        OperandPair(lhs: kind, rhs: .percentage) { operation, a, b, customization in
            guard let d = a.decimalValue, let p = b.decimalValue else { return nil }
            switch operation {
            // `d ± d·p`, not `d·(1 ± p)`: they differ in the last digit (`100 / 3 - 12.5%`).
            case .additionOperator: return Arithmetic.result(d + d * p)
            case .subtractionOperator: return Arithmetic.result(d - d * p)
            case .multiplicationOperator, .divisionOperator: return Numeric.arithmetic(operation, d, p)
            default: return EvaluationResult.none
            }
        }
    }

    private static func percentageAndDecimal(_ kind: OperandKind) -> OperandPair {
        OperandPair(lhs: .percentage, rhs: kind) { operation, a, b, customization in
            guard let p = a.decimalValue, let d = b.decimalValue else { return nil }
            switch operation {
            case .additionOperator, .subtractionOperator, .divisionOperator:
                return Numeric.percentage(Numeric.arithmetic(operation, p, d))
            // `5% to (10)` = 995%: the percentage as its decimal taken from the number.
            case .reverseSubtractionOperator: return Numeric.percentage(Numeric.arithmetic(.subtractionOperator, d, p))
            case .multiplicationOperator, .powerOperator: return Numeric.arithmetic(operation, p, d)
            default: return EvaluationResult.none
            }
        }
    }

    /// A percentage with a fraction acts as its decimal value and every result is a fraction (`50% * (3/4 as fraction)` = ⅜).
    private static func percentageAndFraction(_ lhs: OperandKind, _ rhs: OperandKind) -> OperandPair {
        OperandPair(lhs: lhs, rhs: rhs) { operation, a, b, customization in
            switch Numeric.decimal(operation, Numeric.value(a), Numeric.value(b)) {
            case .decimal(let value): .fraction(Fraction(decimalValue: value))
            case .boolean(let value): .fraction(Fraction(decimalValue: value ? 1 : 0))
            case let result: result
            }
        }
    }

    /// Radix and scientific values pair with booleans, percentages, fractions and multipliers as decimals
    /// (`0xff + true` = 256, `(1000 as scientific) + 50%` = 1,500); a multiplier pairs with a percentage as a decimal.
    private static let decimalLike: [OperandKind] = [.decimal, .hex, .octal, .binary, .scientificNotation]

    static let numeric: [OperandPair] = decimalLike.flatMap { kind in
        [
            plain(kind, .boolean), plain(.boolean, kind), multiplier(kind, .multiplier), multiplier(.multiplier, kind),
            fraction(kind, .fraction), fraction(.fraction, kind), decimalAndPercentage(kind), percentageAndDecimal(kind),
        ]
    } + [
        plain(.decimal, .decimal), decimalAndPercentage(.multiplier), percentageAndDecimal(.multiplier),
        multiplier(.multiplier, .multiplier), percentageAndFraction(.percentage, .fraction), percentageAndFraction(.fraction, .percentage),
        OperandPair(lhs: .boolean, rhs: .boolean) { operation, a, b, customization in
            guard let a = a.booleanValue, let b = b.booleanValue else { return nil }
            switch operation {
            case .equalTo: return .boolean(a == b)
            case .notEqualTo: return .boolean(a != b)
            case .logicalAndOperator: return .boolean(a && b)
            case .logicalOrOperator: return .boolean(a || b)
            default: return EvaluationResult.none
            }
        },
        OperandPair(lhs: .percentage, rhs: .percentage) { operation, a, b, customization in
            guard let p = a.decimalValue, let q = b.decimalValue else { return nil }
            switch operation {
            case .additionOperator, .subtractionOperator, .reverseSubtractionOperator, .multiplicationOperator:
                return Numeric.percentage(Numeric.arithmetic(operation, p, q))
            case .divisionOperator: return Numeric.arithmetic(operation, p, q)
            case .logicalAndOperator, .logicalOrOperator: return EvaluationResult.none
            default: return Numeric.truth(operation, p, q).map(EvaluationResult.boolean) ?? EvaluationResult.none
            }
        },
    ]
}
