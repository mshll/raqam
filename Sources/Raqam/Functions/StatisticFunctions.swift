import Foundation

/// Statistics of lists and tags; tag members come from the sheet's tag variable.
extension WordFunctionHandler {
    static var statistics: [WordFunctionHandler] {
        [
            WordFunctionHandler([.statisticOfList]) { call in
                guard let type = Statistics.type(call), let list = call.values.lazy.compactMap({ $0.resolved.listValue }).first else { return .none }
                return Statistics.evaluate(type, list.members, disabled: call.customization.featureFlags.disabledStatisticsTypes ?? [], in: call.customization)
            },
            WordFunctionHandler([.statisticOfTag]) { call in
                guard let type = Statistics.type(call),
                      let tag = call.arguments.first(where: { $0.matchedToken.type == .hashtag }),
                      let members = call.evaluator.variables[tag.matchedToken.stringValue]?.representedResults else { return .none }
                let items = type == .count ? members : members.filter { if case .error = $0 { false } else { true } }
                return Statistics.evaluate(type, items, disabled: call.customization.featureFlags.disabledStatisticsTypes ?? [], in: call.customization)
            },
        ]
    }
}

enum Statistics {
    static let types: [TokenSubType: StatisticType] = [
        .statisticWordTotal: .total, .statisticWordAverage: .average, .statisticWordCount: .count, .statisticWordMedian: .median,
        .statisticWordLesser: .lesser, .statisticWordGreater: .greater, .statisticWordLCM: .lcm, .statisticWordGCD: .gcd,
        .statisticWordStandardDeviation: .standardDeviation, .statisticWordReduction: .reduction,
    ]

    /// The statistic word, before (`sum of`) or after the values (ja `の sum`).
    static func type(_ call: WordFunctionCall) -> StatisticType? {
        call.values.lazy.compactMap { value -> StatisticType? in if case .statisticType(let type) = value { type } else { nil } }.first
    }

    /// Booleans count but add nothing: they are left out of every statistic but `count` and the average's divisor
    /// (`sum of true, 2` = 2, `average of true, 2` = 1, `max of true, true` is none); an average of no numbers is a
    /// SilentError (`average of true`, `average and`).
    static func evaluate(_ type: StatisticType, _ items: [EvaluationResult], disabled: Set<StatisticType>, in customization: EngineCustomization) -> EvaluationResult {
        guard !disabled.contains(type) else { return .none }
        let items = items.map(\.resolved)
        let numbers = items.filter { if case .boolean = $0 { false } else { true } }
        if type == .count { return .decimal(Decimal(items.count)) }
        if type == .average {
            return numbers.isEmpty ? .error(.SilentError) : Operation.binary(.divisionOperator, sum(UnitArithmetic.temperatures(numbers), in: customization), .decimal(Decimal(items.count)), in: customization)
        }
        guard !numbers.isEmpty else { return .none }
        switch type {
        case .total, .average, .count: return sum(numbers, in: customization)
        case .median: return median(numbers, in: customization)
        case .lesser: return extreme(numbers, lesser: true)
        case .greater: return extreme(numbers, lesser: false)
        case .lcm: return fold(numbers, MathFunctions.lcm)
        case .gcd: return fold(numbers, MathFunctions.gcd)
        case .standardDeviation: return standardDeviation(numbers)
        case .reduction: return .none
        }
    }

    /// `+` from left to right; an item the running total cannot take replaces it (`1 kg, $5` = $5).
    static func sum(_ items: [EvaluationResult], in customization: EngineCustomization) -> EvaluationResult {
        items.dropFirst().reduce(items[0]) { total, item in
            let next = Operation.binary(.additionOperator, total, item, in: customization)
            switch next {
            case .none, .error: return item
            default: return next
            }
        }
    }

    /// Units compare in base units but currencies by their figures (`max of ¥200, $2` = ¥200, `max of 1 km, 500 m` = 1 km).
    private static func rank(_ item: EvaluationResult) -> Decimal? {
        if let expression = item.unitExpressionValue, expression.unit.isCurrency { return expression.value }
        return item.comparableValue
    }

    private static func extreme(_ items: [EvaluationResult], lesser: Bool) -> EvaluationResult {
        var best = items[0]
        for item in items.dropFirst() {
            guard let a = rank(best), let b = rank(item) else { return .none }
            if lesser ? b < a : b > a { best = item }
        }
        return best
    }

    private static func median(_ items: [EvaluationResult], in customization: EngineCustomization) -> EvaluationResult {
        let ascending = items.enumerated().sorted { (rank($0.element) ?? 0, $0.offset) < (rank($1.element) ?? 0, $1.offset) }.map(\.element)
        let sorted = Array(ascending.reversed())
        let middle = sorted.count / 2
        guard sorted.count.isMultiple(of: 2) else { return sorted[middle] }
        return Operation.binary(.divisionOperator, sum(UnitArithmetic.temperatures([sorted[middle - 1], sorted[middle]]), in: customization), .decimal(2), in: customization)
    }

    private static func fold(_ items: [EvaluationResult], _ body: (Decimal, Decimal) -> Decimal) -> EvaluationResult {
        let numbers = items.compactMap(\.decimalValue)
        guard numbers.count == items.count else { return .none }
        return Arithmetic.result(numbers.reduce(numbers[0], body))
    }

    /// Sample standard deviation of the plain values; the unit is dropped.
    private static func standardDeviation(_ items: [EvaluationResult]) -> EvaluationResult {
        let numbers = items.compactMap(\.decimalValue)
        guard numbers.count == items.count, numbers.count > 1 else { return .none }
        let count = Decimal(numbers.count)
        let mean = numbers.reduce(0, +) / count
        let squares = numbers.reduce(Decimal(0)) { $0 + ($1 - mean) * ($1 - mean) }
        return Arithmetic.result(MathFunctions.squareRoot(squares / (count - 1)))
    }
}
