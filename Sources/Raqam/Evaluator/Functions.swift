import Foundation

extension Evaluator {
    func functionCall(_ token: Token) -> EvaluationResult {
        guard let name = token.children.first(where: { $0.type == .functionName }),
              let function = MathFunction.named(name.stringValue[...]) ?? MathFunction.postfix(name.stringValue),
              let argument = token.children.last(where: { $0.type == .subexpression }) else { return .none }
        let value = expression(argument.children, nested: true)
        // A `/` argument without brackets is a SilentError (`sin /`); in brackets it divides nothing (`sin (/)`).
        if value == .error(.BadDivision), argument.children.first?.is(.operator, .divisionOperator) == true { return .error(.SilentError) }
        if function == .fromunix, let seconds = Self.unixSeconds(value) { return unixDate(seconds) }
        return Self.apply(function, value)
    }

    /// `fromunix` reads seconds since 1970, also from an amount's number (`fromunix(0)` = January 1, 1970 at 12:00:00 AM GMT,
    /// `fromunix(5 kg)` = 12:00:05 AM, `fromunix(true)` = 12:00:01 AM).
    private static func unixSeconds(_ value: EvaluationResult) -> Decimal? {
        switch value {
        case .variable(let variable): variable.definition.flatMap(unixSeconds)
        case .unitExpression(let expression): expression.value
        case .boolean(let truth): truth ? 1 : 0
        case .decimal, .hex, .octal, .binary, .scientificNotation, .percentage, .fraction: value.decimalValue.flatMap { $0.isNaN ? nil : $0 }
        default: nil
        }
    }

    private func unixDate(_ seconds: Decimal) -> EvaluationResult {
        let environment = DateEnvironment(customization: customization, now: customization.clock())
        return .date(environment.stamp(Date(timeIntervalSince1970: NSDecimalNumber(decimal: seconds).doubleValue), .unixTimestamp))
    }

    static func apply(_ function: MathFunction, _ argument: EvaluationResult) -> EvaluationResult {
        if let result = UnitFunctions.apply(function, argument) { return result }
        var degreeInput = false
        let x: Decimal
        switch argument {
        case .variable(let variable): return apply(function, variable.definition ?? .none)
        case .error(.Infinity): return overflowed(function) ?? argument
        case .none, .error, .pending, .failed: return argument
        case _ where function == .assert: return argument.booleanValue.map(EvaluationResult.boolean) ?? .error(.Other)
        case .boolean(let value): x = value ? 1 : 0
        case .decimal, .percentage, .hex, .octal, .binary, .fraction, .scientificNotation: x = argument.decimalValue ?? 0
        case .unitExpression(let expression) where function == .unitStrip: return .decimal(expression.value)
        case .unitExpression(let expression) where expression.unit.identifier == .degrees:
            x = expression.value
            degreeInput = true
        case .unitExpression(let expression) where expression.unit.identifier == .radians: x = expression.value
        default: return FunctionArgumentHandler.registry.firstMap { $0.apply(function, argument) } ?? .error(.UnitMismatch)
        }
        switch function {
        case .hex: return Radix.converted(.hex, x)
        case .bin: return Radix.converted(.binary, x)
        case .oct: return Radix.converted(.octal, x)
        default: break
        }
        if let error = function.domainError(x) { return .error(error) }
        guard let value = function.evaluate(x, degreeInput: degreeInput) else { return .error(.Other) }
        if function.returnsRadians { return .unitExpression(UnitExpression(value: value, unit: .angle(.radians))) }
        if function.returnsDegrees { return .unitExpression(UnitExpression(value: value, unit: .angle(.degrees))) }
        return Arithmetic.result(value)
    }
}

extension Evaluator {
    /// An overflow argument (a Decimal NaN): a radix wraps it to 0, a factorial gives 1 and the Double functions void (`sin(10^400)`,
    /// `1 + acos(10^400)` are none); the rest keep the overflow (`abs(10^400)`, `sqrt(10^400)` = Error: ∞).
    private static func overflowed(_ function: MathFunction) -> EvaluationResult? {
        switch function {
        case .hex, .bin, .oct: apply(function, .decimal(.nan))
        case .fact: .decimal(1)
        case .unitStrip, .fromunix, .squareRoot, .squareRootSymbol, .cubedRoot, .ceil, .floor, .round, .int, .bankersRound, .abs, .exp, .log, .log10, .log2, .ln,
             .multiplyByOneThousand, .multiplyByOneMillion, .multiplyByOneBillion, .multiplyByOneTrillion, .multiplyByOneQuadrillion: nil
        default: .error(.Other)
        }
    }
}

/// Applies a classic function to a typed argument the core does not handle (`sqrt(16 m²)` = 4 m, `round(5.5 kg)` =
/// 6 kg, `floor($5.5)` = $5.00). The first non-nil result wins; with none the call is UnitMismatch.
struct FunctionArgumentHandler: Sendable {
    let apply: @Sendable (MathFunction, EvaluationResult) -> EvaluationResult?

    static let registry: [FunctionArgumentHandler] = currency + units + datetime
}
