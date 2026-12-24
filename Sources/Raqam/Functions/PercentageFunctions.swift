import Foundation

/// Percentage word functions and ratio functions.
extension WordFunctionHandler {
    static var percentage: [WordFunctionHandler] {
        [
            WordFunctionHandler([.percentOf]) { call in let call = call.unspelled; return share(call[1], call[0], in: call.customization) },
            WordFunctionHandler([.percentOff]) { call in let call = call.unspelled; return arithmetic(.subtractionOperator, call[1], share(call[1], call[0], in: call.customization), in: call.customization) },
            WordFunctionHandler([.percentOn]) { call in let call = call.unspelled; return arithmetic(.additionOperator, share(call[1], call[0], in: call.customization), call[1], in: call.customization) },
            WordFunctionHandler([.reversedPercentOf]) { call in share(call[0], call[1], in: call.customization) },
            WordFunctionHandler([.reversedPercentOff]) { call in arithmetic(.subtractionOperator, call[0], share(call[0], call[1], in: call.customization), in: call.customization) },
            WordFunctionHandler([.reversedPercentOn]) { call in arithmetic(.additionOperator, share(call[0], call[1], in: call.customization), call[0], in: call.customization) },
            WordFunctionHandler([.isPercentOfWhat]) { call in whole(call[0], call[1], nil, in: call.customization) },
            WordFunctionHandler([.isPercentOfWhatClassic]) { call in whole(call[1], call[0], nil, in: call.customization) },
            WordFunctionHandler([.isPercentOffWhat]) { call in whole(call[0], call[1], .subtractionOperator, in: call.customization) },
            WordFunctionHandler([.isPercentOffWhatClassic]) { call in whole(call[1], call[0], .subtractionOperator, in: call.customization) },
            WordFunctionHandler([.isPercentOnWhat]) { call in let call = call.unspelled; return whole(call[0], call[1], .additionOperator, in: call.customization) },
            WordFunctionHandler([.isPercentOnWhatClassic]) { call in let call = call.unspelled; return whole(call[1], call[0], .additionOperator, in: call.customization) },
            WordFunctionHandler([.isWhatPercentOf, .xOfY, .xOutOfY]) { call in let call = call.unspelled; return percentage(quotient(call[0], call[1], in: call.customization)) },
            WordFunctionHandler([.whatPercentOfXIsY]) { call in let call = call.unspelled; return percentage(quotient(call[1], call[0], in: call.customization)) },
            WordFunctionHandler([.xOffY]) { call in
                let call = call.unspelled
                switch (call[0].resolved, call[1].resolved) {
                case (_, .fraction): return .none
                case (.decimal(let x), .decimal(let y)) where y != 0: return .percentage(Percentage(decimalValue: (x - y) / y + 1))
                case (.decimal(let x), .percentage(let q)) where q.decimalValue != 0:
                    return .percentage(Percentage(decimalValue: (x - q.decimalValue) / q.decimalValue + 1))
                case (let amount, .percentage(let q)) where amount.unitExpressionValue != nil:
                    guard q.decimalValue != 0, let x = amount.decimalValue else { return .none }
                    return .percentage(Percentage(decimalValue: (x * q.decimalValue - x) / q.decimalValue + 1))
                default:
                    let ratio = quotient(arithmetic(.subtractionOperator, call[1], call[0], in: call.customization), call[1], in: call.customization)
                    return percentage(arithmetic(.subtractionOperator, .decimal(1), ratio, in: call.customization))
                }
            },
            WordFunctionHandler([.isWhatPercentWith]) { call in
                let others = call[1].resolved.listValue?.members ?? [call[1]]
                return percentage(quotient(call[0], others.reduce(call[0]) { arithmetic(.additionOperator, $0, $1, in: call.customization) }, in: call.customization))
            },
            WordFunctionHandler([.isWhatPercentChangeAfterDelta]) { call in
                percentage(arithmetic(.subtractionOperator, quotient(call[0], arithmetic(.subtractionOperator, call[0], call[1], in: call.customization), in: call.customization), .decimal(1), in: call.customization))
            },
            WordFunctionHandler([.isWhatPercentOff]) { call in percentage(arithmetic(.subtractionOperator, .decimal(1), quotient(call[0], call[1], in: call.customization), in: call.customization)) },
            WordFunctionHandler([.isWhatPercentOn]) { call in percentage(arithmetic(.subtractionOperator, quotient(call[0], call[1], in: call.customization), .decimal(1), in: call.customization)) },
            WordFunctionHandler([.xToYIsWhatPercentage]) { call in percentage(arithmetic(.subtractionOperator, quotient(call[1], call[0], in: call.customization), .decimal(1), in: call.customization)) },
            WordFunctionHandler([.xToYIsWhatMultiplier]) { call in multiplier(ratio(call[1], call[0], in: call.customization)) },
            WordFunctionHandler([.xOnY]) { call in
                let call = call.unspelled
                switch (call[0].resolved, call[1].resolved) {
                case (_, .fraction): return .none
                case (.decimal(let x), .decimal(let y)) where y != 0: return .percentage(Percentage(decimalValue: (x + y) / y - 1))
                case (_, .percentage(let q)):
                    guard q.decimalValue != 0, let x = call[0].decimalValue else { return .none }
                    return .percentage(Percentage(decimalValue: (x * q.decimalValue + x) / q.decimalValue - 1))
                default:
                    let ratio = quotient(arithmetic(.additionOperator, call[0], call[1], in: call.customization), call[1], in: call.customization)
                    return percentage(arithmetic(.subtractionOperator, ratio, .decimal(1), in: call.customization))
                }
            },
            WordFunctionHandler([.percentageRuleOfThree]) { call in let call = call.unspelled; return ruleOfThree(call[0], call[1], call[2], in: call.customization) },
            WordFunctionHandler([.salesTaxIn]) { call in
                guard case .salesTax(let tax) = call[0].resolved else { return .none }
                return Operation.binary(.subtractionOperator, call[1], Operation.binary(.divisionOperator, call[1], .decimal(1 + tax.decimalValue), in: call.customization), in: call.customization)
            },
            WordFunctionHandler([.salesTaxOff]) { call in
                guard case .salesTax(let tax) = call[0].resolved else { return .none }
                return Operation.binary(.divisionOperator, call[1], .decimal(1 + tax.decimalValue), in: call.customization)
            },
        ]
    }

    /// The fraction a percentage slot stands for (`20%` = 0.2, `1/2` = 0.5).
    static func fraction(_ value: EvaluationResult) -> Decimal? {
        switch value.resolved {
        case .percentage(let percentage): percentage.decimalValue
        case .fraction(let fraction): fraction.decimalValue
        default: nil
        }
    }

    /// `amount * rate` through the `*` operator, so the operand kinds decide the result (`20% * 50` = 10, `50% * 10%` = 5%).
    /// A fraction of an amount or a rate is none (`1/2 of 10 kg`, `1/2 on $10`, `3 1/2 of 3 years`, `1/2 of 50 per hour`).
    private static func share(_ amount: EvaluationResult, _ rate: EvaluationResult, in customization: EngineCustomization) -> EvaluationResult {
        if rate.resolved.isFraction, amount.unitExpressionValue != nil || [.timespan, .decimalRate, .unitRate, .percentageRate].contains(OperandKind(amount)) { return .none }
        return arithmetic(.multiplicationOperator, amount, rate, in: customization)
    }

    /// An operator on two function values; unlike a line, a none operand makes the result none (`1/2 on 1/4`).
    /// Temperatures on two scales combine as kelvins, as `quotient` reads them (`what % is 10 C with 50 F` = 50%).
    static func arithmetic(_ operation: TokenSubType, _ lhs: EvaluationResult, _ rhs: EvaluationResult, in customization: EngineCustomization) -> EvaluationResult {
        if case .none = lhs.resolved { return .none }
        if case .none = rhs.resolved { return .none }
        let isSum = [.additionOperator, .subtractionOperator].contains(operation)
        let sides = isSum ? UnitArithmetic.temperatures([lhs, rhs], in: UnitIdentifier.kelvin.unit) : [lhs, rhs]
        return Operation.binary(operation, sides[0], sides[1], in: customization)
    }

    /// `part / whole` after unit conversion; none for a zero whole. A number over an amount is a plain ratio, not the
    /// operator's per-unit rate (`10 of $20` = 50%); a fraction over an amount is none (`1/2 as a % of $5`).
    static func quotient(_ part: EvaluationResult, _ whole: EvaluationResult, in customization: EngineCustomization) -> EvaluationResult {
        guard whole.decimalValue != 0 else { return .none }
        let ratio = arithmetic(.divisionOperator, part, whole, in: customization)
        if case .decimalRate(let rate) = ratio, !part.resolved.isFraction { return .decimal(rate.value) }
        return ratio
    }

    /// A ratio shown as a percentage. A ratio the operators left as a percentage gives none (`10% is what % of 50`).
    static func percentage(_ ratio: EvaluationResult) -> EvaluationResult {
        if case .percentage = ratio.resolved { return .none }
        return ratio.decimalValue.map { .percentage(Percentage(decimalValue: $0)) } ?? .none
    }

    /// `X / p`, or `X / (1 - P)` and `X / (P + 1)` through the operators, so a fraction P keeps its kind (`30 is 1/2 off
    /// what` = 60 fraction) and `P + 1` stays a percentage (`50% on what is 10%` = 0.0667, a percentage over a percentage).
    private static func whole(_ part: EvaluationResult, _ rate: EvaluationResult, _ operation: TokenSubType?, in customization: EngineCustomization) -> EvaluationResult {
        guard let p = fraction(rate) else { return .none }
        switch operation {
        case nil: return arithmetic(.divisionOperator, part, .decimal(p), in: customization)
        case .additionOperator?: return arithmetic(.divisionOperator, part, arithmetic(.additionOperator, rate.resolved, .decimal(1), in: customization), in: customization)
        case let operation?: return arithmetic(.divisionOperator, part, arithmetic(operation, .decimal(1), rate.resolved, in: customization), in: customization)
        }
    }

    /// `N is p%, what is q%` = N / p * q; `N is p%, what is M` = M / N * p as a percentage. N and p come in either order;
    /// with two percentages the first is p and N acts as M (`if 15% is 1%, what is 3` = 15%, with a `q%` query none), and
    /// so does an N without a value (`if fifty is 20% what is 60` = 20%).
    private static func ruleOfThree(_ first: EvaluationResult, _ second: EvaluationResult, _ query: EvaluationResult, in customization: EngineCustomization) -> EvaluationResult {
        let (number, rate) = fraction(first) == nil ? (first, second) : (second, first)
        guard let p = fraction(rate) else { return .none }
        let isPercentageNumber = fraction(number) != nil || number.resolved == .none
        if let q = fraction(query) {
            guard !isPercentageNumber else { return .none }
            guard p != 0 else { return .error(.Infinity) }
            return Operation.binary(.multiplicationOperator, Operation.binary(.divisionOperator, number, .decimal(p), in: customization), .decimal(q), in: customization)
        }
        guard let m = query.decimalValue, let n = isPercentageNumber ? m : number.decimalValue, n != 0 else { return .none }
        return .percentage(Percentage(decimalValue: m / n * p))
    }
}

extension WordFunctionCall {
    /// A number word has no value beside a percentage or fraction in these functions (`20% of fifty`, `fifty of 20%`, `fifty is 20% on
    /// what` are none; `fifty is 20% of what` = 250 and `10 on twelve` keep it).
    var unspelled: WordFunctionCall {
        guard values.contains(where: { WordFunctionHandler.fraction($0) != nil }) else { return self }
        let arguments = arguments.map { $0.matchedToken.type == .numberWord ? WordFunctionArgument(matchedToken: $0.matchedToken, functionArgument: .none) : $0 }
        return WordFunctionCall(identifier: identifier, prototypeExpression: prototypeExpression, arguments: arguments, token: token, evaluator: evaluator)
    }
}

extension EvaluationResult {
    var isFraction: Bool {
        if case .fraction = self { return true }
        return false
    }

    var listValue: List? {
        if case .list(let list) = self { return list }
        return nil
    }
}
