import Foundation

extension TokenEvaluator {
    static var currency: [TokenEvaluator] {
        [TokenEvaluator(type: .unitExpression) { token, _ in token.value }, TokenEvaluator(type: .unit) { token, _ in token.value }]
    }
}

extension UnitExpression {
    var baseValue: Decimal { value * unit.converter.coefficient }

    func converted(to unit: RaqamUnit) -> UnitExpression {
        UnitExpression(value: CurrencyArithmetic.ratio(baseValue, unit.converter.coefficient), unit: unit)
    }
}

/// Currency arithmetic: `+` answers in the right unit, `-` in the left, `*` keeps raw values in the right unit, `/` between currencies is a
/// plain number, a number over a currency is a rate.
enum CurrencyArithmetic {
    /// A quotient without the Double fallback of plain numbers, so an overflow is NaN (`1e127 USD in JPY` = `Error: ∞`). A zero divisor is
    /// NaN too (Foundation crashes dividing a long mantissa by zero).
    static func ratio(_ lhs: Decimal, _ rhs: Decimal) -> Decimal {
        rhs == 0 ? .nan : lhs.dividing(by: rhs).value
    }

    /// A NaN number (`10 ^ 400`, `5 mod 0`) next to an amount or converted to a currency stays a number, so the amount keeps its unit and
    /// shows `Error: ∞` (`$5 + 10 ^ 400`, `$1 / €0 in CAD`).
    static func nanOperand(_ result: EvaluationResult, beside other: EvaluationResult) -> EvaluationResult? {
        guard case .error(.Infinity) = result, OperandKind(other) == .currency else { return nil }
        return .decimal(.nan)
    }

    static func nanConversion(_ value: EvaluationResult, _ token: Token) -> EvaluationResult? {
        guard case .error(.Infinity) = value, let identifier = token.converterIdentifier, [.toUnit, .castToUnit].contains(identifier),
              let unit = token.children.firstMap({ $0.type == .unit ? $0.value?.unitValue : nil }), unit.isCurrency else { return nil }
        return .unitExpression(UnitExpression(value: .nan, unit: unit))
    }

    static func isNumber(_ result: EvaluationResult) -> Bool {
        [.decimal, .fraction, .multiplier, .binary, .octal, .hex].contains(OperandKind(result))
    }

    /// Amounts use plain Decimal operations: no imprecision check (`$1e39 + $1` = $1e39, `$1e38 mod 3` = $1).
    private static func arithmetic(_ operation: TokenSubType, _ a: Decimal, _ b: Decimal) -> EvaluationResult? {
        switch operation {
        case .additionOperator: Arithmetic.result(a + b)
        case .subtractionOperator: Arithmetic.result(a - b)
        case .reverseSubtractionOperator: Arithmetic.result(b - a)
        case .modOperator: b == 0 || a.isNaN || b.isNaN ? .error(.Infinity) : Arithmetic.result(Arithmetic.floorModulo(a, b))
        default: Numeric.arithmetic(operation, a, b)
        }
    }

    /// An overflow keeps the unit (`$10 mod 0`, `2 ^ $100000` show `Error: ∞` as a unit expression).
    static func currency(_ result: EvaluationResult?, _ unit: RaqamUnit) -> EvaluationResult? {
        switch result {
        case .decimal(let value): .unitExpression(UnitExpression(value: value, unit: unit))
        case .error(.Infinity): .unitExpression(UnitExpression(value: .nan, unit: unit))
        default: result
        }
    }

    /// Powers of an amount: integer exponents 1 to 3 and non-integer exponents outside (0, 1) keep the unit (`$10 ^ 2.5` = $316.23); larger
    /// integers multiply units that cannot be shown; roots are unsupported. An integer exponent outside Int64 is 1, as 0 is (`$5 ^ 10^30` =
    /// 1, `$5 ^ 9223372036854775808` = 1).
    private static func power(_ expression: UnitExpression, _ exponent: Decimal) -> EvaluationResult? {
        if exponent == 0 { return .decimal(1) }
        if exponent.isInteger {
            if exponent > Decimal(Int64.max) || exponent < Decimal(Int64.min) { return .decimal(1) }
            if exponent > 3 || exponent < -3 { return .error(.UnsupportedUnitMultiplication) }
            if exponent < 0 { return nil }
        } else if 0 < exponent && exponent < 1 {
            return .error(.UnsupportedExponentOperation)
        }
        return currency(Arithmetic.result(Arithmetic.power(expression.value, exponent)), expression.unit)
    }

    private static func inBase(_ result: EvaluationResult?, _ unit: RaqamUnit) -> EvaluationResult? {
        guard case .decimal(let base) = result else { return currency(result, unit) }
        return .unitExpression(UnitExpression(value: ratio(base, unit.converter.coefficient), unit: unit))
    }

    static func withNumber(_ operation: TokenSubType, _ expression: UnitExpression, _ number: Decimal, currencyFirst: Bool) -> EvaluationResult? {
        let (a, b) = currencyFirst ? (expression.value, number) : (number, expression.value)
        if Numeric.comparisons.contains(operation) { return .boolean(Numeric.compare(operation, a, b)) }
        if currencyFirst, operation == .powerOperator { return power(expression, number) }
        if !currencyFirst, operation == .divisionOperator {
            let rate = Numeric.checked(a, b, Arithmetic.divide)
            if case .error(.Infinity) = rate { return .decimalRate(DecimalRate(value: .nan, perUnit: expression.unit)) }
            return rate.decimalValue.map { .decimalRate(DecimalRate(value: $0, perUnit: expression.unit)) } ?? rate
        }
        return currency(arithmetic(operation, a, b), expression.unit)
    }

    /// Cents beside an amount of a currency that has cents are its own, and a sum of a currency and its parts is in the currency
    /// (`$5 + 50 cents` = $5.50, `€5 + 50 cents` = €5.50).
    private static func wholeAndParts(_ operation: TokenSubType, _ lhs: UnitExpression, _ rhs: UnitExpression) -> EvaluationResult? {
        guard [.additionOperator, .subtractionOperator].contains(operation) else { return nil }
        guard let left = parts(lhs, of: rhs.unit) ?? parts(rhs, of: lhs.unit).map({ _ in lhs.value }),
              let right = parts(rhs, of: lhs.unit) ?? parts(lhs, of: rhs.unit).map({ _ in rhs.value }) else { return nil }
        return currency(arithmetic(operation, left, right), FractionalCurrency.byIdentifier[lhs.unit.identifier] == nil ? lhs.unit : rhs.unit)
    }

    /// The amount in `whole`, when it counts parts of it.
    private static func parts(_ amount: UnitExpression, of whole: RaqamUnit) -> Decimal? {
        guard let parts = FractionalCurrency.byIdentifier[amount.unit.identifier] else { return nil }
        guard parts.mother == whole.identifier || parts.identifier == .currencyDollarCents && centCurrencies.contains(whole.identifier) else { return nil }
        return amount.value * parts.fraction
    }

    private static let centCurrencies: Set<UnitIdentifier> = [.currencyEUR, .currencyAUD, .currencyCAD, .currencyNZD, .currencySGD, .currencyHKD, .currencyZAR]

    static func withCurrency(_ operation: TokenSubType, _ lhs: UnitExpression, _ rhs: UnitExpression) -> EvaluationResult? {
        if let sum = wholeAndParts(operation, lhs, rhs) { return sum }
        if lhs.unit.identifier == rhs.unit.identifier, [.additionOperator, .subtractionOperator, .reverseSubtractionOperator].contains(operation) {
            return currency(arithmetic(operation, lhs.value, rhs.value), lhs.unit)
        }
        switch operation {
        case .additionOperator, .reverseSubtractionOperator: return inBase(arithmetic(operation, lhs.baseValue, rhs.baseValue), rhs.unit)
        case .subtractionOperator: return inBase(arithmetic(operation, lhs.baseValue, rhs.baseValue), lhs.unit)
        case .multiplicationOperator: return currency(arithmetic(operation, lhs.value, rhs.value), rhs.unit)
        case .divisionOperator: return Arithmetic.result(ratio(lhs.baseValue, rhs.baseValue))
        case .modOperator: return lhs.unit.identifier == rhs.unit.identifier ? currency(arithmetic(operation, lhs.value, rhs.value), lhs.unit) : EvaluationResult.none
        case _ where Numeric.comparisons.contains(operation): return .boolean(Numeric.compare(operation, lhs.baseValue, rhs.baseValue))
        default: return EvaluationResult.none
        }
    }

    static func withPercentage(_ operation: TokenSubType, _ expression: UnitExpression, _ percentage: Decimal, currencyFirst: Bool) -> EvaluationResult? {
        let value = expression.value
        switch operation {
        case .additionOperator: return currency(Arithmetic.result(value * (1 + percentage)), expression.unit)
        case .subtractionOperator: return currency(Arithmetic.result(value * (1 - percentage)), expression.unit)
        case .multiplicationOperator: return currency(Arithmetic.result(value * percentage), expression.unit)
        case .divisionOperator where currencyFirst: return currency(Numeric.checked(value, percentage, Arithmetic.divide), expression.unit)
        case .divisionOperator:
            let rate = Numeric.checked(percentage, value, Arithmetic.divide)
            return rate.decimalValue.map { .percentageRate(PercentageRate(percentage: Percentage(decimalValue: $0), perUnit: expression.unit)) } ?? rate
        default: return EvaluationResult.none
        }
    }

    /// A bare unit multiplies into an amount (`5 * EUR` = €5, `$5 * EUR` = €5) and divides into a rate (`5 / EUR` = 5/€).
    /// Next to any other operator the units stage has already made it a word.
    static func withUnit(_ operation: TokenSubType, _ unit: RaqamUnit, _ other: EvaluationResult, unitFirst: Bool) -> EvaluationResult? {
        switch operation {
        case .multiplicationOperator:
            if case .unitExpression(let expression) = other, expression.unit.isCurrency { return .unitExpression(UnitExpression(value: expression.value, unit: unit)) }
            return !unitFirst && isNumber(other) ? other.decimalValue.map { .unitExpression(UnitExpression(value: $0, unit: unit)) } : EvaluationResult.none
        case .divisionOperator where !unitFirst && isNumber(other):
            return other.decimalValue.map { .decimalRate(DecimalRate(value: $0, perUnit: unit)) }
        default: return EvaluationResult.none
        }
    }

    /// `10 / 2 USD` is (10/2) USD: a division binds tighter before a number-first currency amount (`1/2/2 USD` = 1/$), on the
    /// rule of Operand.bindsDivision (`$5/GBP / 2 GBP` = 2/£).
    static func bindsDivision(_ operation: TokenSubType, _ next: Item?) -> Bool {
        guard operation == .divisionOperator, case .operand(let operand) = next else { return false }
        return operand.bindsDivision && OperandKind(operand.result) == .currency
    }

    /// Amounts separated by words still add (`rent $3 food €2` = €4.70); a number between them does not (`$3 abc 2 abc €2`).
    static func joinsAcrossWords(_ left: Operand, _ right: Operand) -> Bool {
        [left, right].allSatisfy { $0.type == .unitExpression && OperandKind($0.result) == .currency }
    }

    static func boundDivision(_ lhs: EvaluationResult, _ rhs: EvaluationResult) -> EvaluationResult? {
        guard isNumber(lhs), let a = lhs.decimalValue, case .unitExpression(let expression) = rhs else { return nil }
        return currency(Numeric.checked(a, expression.value, Arithmetic.divide), expression.unit)
    }
}

extension OperandPair {
    static var currency: [OperandPair] {
        [
            OperandPair(lhs: .currency, rhs: .currency) { operation, a, b, customization in
                guard case .unitExpression(let lhs) = a, case .unitExpression(let rhs) = b else { return nil }
                return CurrencyArithmetic.withCurrency(operation, lhs, rhs)
            },
            OperandPair(lhs: .currency, rhs: nil) { operation, a, b, customization in
                guard case .unitExpression(let expression) = a else { return nil }
                if case .unit(let unit) = b { return CurrencyArithmetic.withUnit(operation, unit, a, unitFirst: false) }
                if case .boolean = b { return .error(.Other) }
                if case .percentage(let percentage) = b { return CurrencyArithmetic.withPercentage(operation, expression, percentage.decimalValue, currencyFirst: true) }
                guard CurrencyArithmetic.isNumber(b), let number = b.decimalValue else { return nil }
                return CurrencyArithmetic.withNumber(operation, expression, number, currencyFirst: true)
            },
            OperandPair(lhs: nil, rhs: .currency) { operation, a, b, customization in
                guard case .unitExpression(let expression) = b else { return nil }
                if case .unit(let unit) = a { return CurrencyArithmetic.withUnit(operation, unit, b, unitFirst: true) }
                if case .boolean = a { return .error(.Other) }
                if case .percentage(let percentage) = a { return CurrencyArithmetic.withPercentage(operation, expression, percentage.decimalValue, currencyFirst: false) }
                guard CurrencyArithmetic.isNumber(a), let number = a.decimalValue else { return nil }
                return CurrencyArithmetic.withNumber(operation, expression, number, currencyFirst: false)
            },
            OperandPair(lhs: .other, rhs: nil) { operation, a, b, customization in a.unitValue.flatMap { CurrencyArithmetic.withUnit(operation, $0, b, unitFirst: true) } },
            OperandPair(lhs: nil, rhs: .other) { operation, a, b, customization in b.unitValue.flatMap { CurrencyArithmetic.withUnit(operation, $0, a, unitFirst: false) } },
        ]
    }
}

extension Juxtaposition {
    /// Adjacent amounts add (`$3 €2` = €4.70); a call before an amount multiplies (`sqrt(121) $23` = $253).
    static var currency: [Juxtaposition] {
        [
            Juxtaposition { left, right in
                guard right.type == .unitExpression, OperandKind(right.result) == .currency else { return nil }
                if left.type == .unitExpression, OperandKind(left.result) == .currency { return (.additionOperator, 3) }
                if left.type == .functionExpression || left.isPlainPowerExponent { return (.multiplicationOperator, 2) }
                return nil
            },
        ]
    }
}

extension ConverterTarget {
    static var currency: [ConverterTarget] {
        [
            ConverterTarget(identifier: .toUnit) { $0.type == .unit && $0.value?.unitValue?.isCurrency == true },
            ConverterTarget(identifier: .toUnitExpression) { $0.type == .unitExpression && $0.value?.unitExpressionValue?.unit.isCurrency == true },
        ]
    }
}

extension ConverterPrototype {
    /// `in EUR at 0.85`, `in EUR @ 0.85 EUR`, `in EUR at 0.85 EUR per USD`, `in EUR at 0.85 EUR/USD`. The rate is one `rate` token; until
    /// the units stage makes one, its parts match too.
    static let explicitRates = ["at", "@"].flatMap { word in
        [ConverterPrototype(elements: [.type(.converterSymbol), .type(.unit), .literal(word), .type(.rate)], identifier: .toCurrencyWithExplicitRate)]
            + [TokenType.number, .unitExpression].flatMap { rate in
                [[], [Element.literal("per"), .type(.unit)], [.literal("/"), .type(.unit)]].map { per in
                    ConverterPrototype(elements: [.type(.converterSymbol), .type(.unit), .literal(word), .type(rate)] + per, identifier: .toCurrencyWithExplicitRate)
                }
            }
    }
}

extension ConverterHandler {
    /// A quoted rate multiplies when it reads target per source (`$100 in EUR at 0.85 EUR per USD` = €85, `at 0.85 EUR`)
    /// and divides when it reads source per target (`at 1.25 USD per EUR` = €80, `at 0.85 USD` = €117.65); any other
    /// unit, or none before `per`, is unsupported (`at 0.85 GBP`, `at 0.85 per USD`). Amounts of one kind take a rate too
    /// (`5 km in m at 2` = 10 m, `1 inch in px at 326` = 326px).
    /// The rate after `at`: a number, an amount, a `rate` token, or an amount or number then `per` or `/` and a unit.
    private static func quotedRate(_ parts: ArraySlice<Token>) -> (rate: Decimal, quoted: RaqamUnit?, per: RaqamUnit?)? {
        let per = parts.count == 3 ? parts.last?.value?.unitValue : nil
        switch parts.first?.value {
        case .unitRate(let rate)?: return (rate.value, rate.ofUnit, rate.perUnit)
        case .decimalRate(let rate)?: return (rate.value, nil, rate.perUnit)
        case .unitExpression(let amount)?: return (amount.value, amount.unit, per)
        case let value?: return value.decimalValue.map { ($0, nil, per) }
        case nil: return nil
        }
    }

    private static func explicitRate(_ amount: UnitExpression, into unit: RaqamUnit, rate: Decimal, quoted: RaqamUnit?, per: RaqamUnit?) -> EvaluationResult {
        let target = unit.identifier, source = amount.unit.identifier
        let multiplies: Bool
        switch (quoted?.identifier, per?.identifier) {
        case (nil, nil): multiplies = true
        case (target?, nil), (target?, source?): multiplies = true
        case (source?, nil), (source?, target?): multiplies = false
        default: return .error(.UnsupportedRate)
        }
        return .unitExpression(UnitExpression(value: multiplies ? amount.value * rate : amount.value / rate, unit: unit))
    }

    /// A fraction made by a converter stays one (`1.5 in fraction in USD` = 1 ½, `$1 in fraction in USD` = 1); a written
    /// ratio converts (`3/2 in USD` = $1.50).
    private static func isDerivedFraction(_ value: EvaluationResult) -> Bool {
        if case .fraction(let fraction) = value { return fraction.style == .derived }
        return false
    }

    private static func target(_ token: Token) -> RaqamUnit? {
        token.children.firstMap { $0.type == .unit ? $0.value?.unitValue : nil }
    }

    private static func amount(_ value: EvaluationResult) -> UnitExpression? {
        switch value {
        case .unitExpression(let expression) where expression.unit.isCurrency: expression
        case .unit(let unit) where unit.isCurrency: UnitExpression(value: 1, unit: unit)
        default: nil
        }
    }

    /// Number forms read the amount (`$50 as %` = 5,000%, `$50.5 as fraction` = 50 ½ USD); scientific notation, multipliers
    /// and fraction rounding keep it (`$50 to sci` = $50.00).
    private static var currencyNumberForms: [ConverterHandler] {
        let numbers: [ConverterIdentifier] = [.toPercentage, .toHexadecimal, .toBinary, .toOctal, .toBaseX, .toDecimal]
        let kept: [ConverterIdentifier] = [.toScientificNotation, .toMultiplier, .roundedToNearestFraction]
        return numbers.map { identifier in
            ConverterHandler(identifier: identifier) { value, token, customization in
                guard case .unitExpression(let expression) = value, expression.unit.isCurrency else { return nil }
                return convert(.decimal(expression.value), token, in: customization)
            }
        } + kept.map { identifier in
            ConverterHandler(identifier: identifier) { value, _, customization in value.unitExpressionValue?.unit.isCurrency == true ? value : nil }
        } + [
            ConverterHandler(identifier: .toFraction) { value, _, customization in
                guard case .unitExpression(let expression) = value, expression.unit.isCurrency else { return nil }
                return .fraction(Fraction(decimalValue: expression.value, unitValue: expression.unit))
            },
        ]
    }

    static var currency: [ConverterHandler] {
        currencyNumberForms + [
            ConverterHandler(identifier: .toUnit) { value, token, customization in
                guard let unit = target(token), unit.isCurrency else { return nil }
                if isDerivedFraction(value) { return value }
                if let amount = amount(value) { return .unitExpression(amount.converted(to: unit)) }
                if CurrencyArithmetic.isNumber(value), let number = value.decimalValue { return .unitExpression(UnitExpression(value: number, unit: unit)) }
                if case .percentage = value { return value }
                if case .boolean = value { return value }
                return nil
            },
            ConverterHandler(identifier: .toUnitExpression) { value, token, customization in
                guard let quantity = token.children.firstMap({ $0.type == .unitExpression ? $0.value?.unitExpressionValue : nil }) else { return nil }
                let given = EvaluationResult.unitExpression(UnitExpression(value: quantity.value, unit: quantity.unit))
                guard let amount = amount(value) else {
                    // A plain number gives way to the quantity, other number forms stay (`1 in hex $1 in USD 2` = $2.00,
                    // `1 in % $1 in USD 2` = 100%).
                    switch OperandKind(value) {
                    case .decimal, .scientificNotation, .binary, .octal, .hex: return quantity.unit.isCurrency ? given : nil
                    case .percentage, .fraction, .multiplier: return quantity.unit.isCurrency ? value : nil
                    default: return nil
                    }
                }
                guard quantity.unit.isCurrency else { return .error(.UnitMismatch) }
                // Already in the target currency, the amount gives way to the quantity (`€6 in EUR 7` = €7.00, `€6 in EUR 0` = €0.00).
                if amount.unit.identifier == quantity.unit.identifier { return given }
                let converted = amount.converted(to: quantity.unit)
                return .unitExpression(UnitExpression(value: CurrencyArithmetic.ratio(converted.value, quantity.value), unit: quantity.unit))
            },
            ConverterHandler(identifier: .toCurrencyWithExplicitRate) { value, token, customization in
                let parts = token.children.filter { !$0.isWhitespace }
                guard parts.count >= 4, let unit = parts[1].value?.unitValue, let quote = quotedRate(parts[3...]) else { return nil }
                guard case .unitExpression(let expression) = value else { return nil }
                guard expression.unit.isCurrency == unit.isCurrency, expression.unit.unitType == unit.unitType else { return .error(.UnitMismatch) }
                return explicitRate(expression, into: unit, rate: quote.rate, quoted: quote.quoted, per: quote.per)
            },
            ConverterHandler(identifier: .castToUnit) { value, token, customization in
                guard let unit = target(token), unit.isCurrency else { return nil }
                if isDerivedFraction(value) { return value }
                if case .unitExpression(let expression) = value { return .unitExpression(UnitExpression(value: expression.value, unit: unit)) }
                return CurrencyArithmetic.isNumber(value) ? value.decimalValue.map { .unitExpression(UnitExpression(value: $0, unit: unit)) } : nil
            },
        ]
    }
}

extension FunctionArgumentHandler {
    /// Classic functions on an amount: rounding keeps the currency (`floor($5.5)` = $5.00, `round(5.5 cents)` = 6 cents), roots are
    /// unsupported (`sqrt($16)`; a negative square root is imaginary first), and every other function reads the plain value (`abs(-$5.5)` =
    /// 5.5, `int(₿0.5)` = 0, `hex($5.5)` = 0x6).
    static var currency: [FunctionArgumentHandler] {
        [FunctionArgumentHandler { function, argument in
            guard case .unitExpression(let amount) = argument, amount.unit.isCurrency else { return nil }
            switch function {
            case .floor, .ceil, .round, .bankersRound:
                let result = Evaluator.apply(function, .decimal(amount.value))
                return result.decimalValue.map { .unitExpression(UnitExpression(value: $0, unit: amount.unit)) } ?? result
            case .squareRoot, .squareRootSymbol: return .error(function.domainError(amount.value) ?? .UnsupportedUnitMultiplication)
            case .cubedRoot: return .error(.UnsupportedUnitMultiplication)
            default: return Evaluator.apply(function, .decimal(amount.value))
            }
        }]
    }
}
