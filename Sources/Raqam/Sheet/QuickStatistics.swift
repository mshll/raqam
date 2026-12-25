import Foundation

/// Statistics over line results.
struct QuickStatistics {
    let values: [EvaluationResult]
    let customization: EngineCustomization

    func value(_ type: StatisticType) -> EvaluationResult {
        switch type {
        case .count: .decimal(Decimal(values.count))
        case .total: total
        case .average: average
        case .median: median
        case .lesser: ranked.min { order($0, $1) == .orderedAscending } ?? .none
        case .greater: ranked.max { order($0, $1) == .orderedAscending } ?? .none
        case .lcm: amounts.first.map { first in .decimal(amounts.reduce(first, MathFunctions.lcm)) } ?? .none
        case .gcd: amounts.first.map { first in .decimal(amounts.reduce(first, MathFunctions.gcd)) } ?? .none
        case .standardDeviation: standardDeviation
        case .reduction: reduction
        }
    }

    var total: EvaluationResult {
        fold(.additionOperator).result
    }

    /// The total over the number of values in it (`today`, 10 and 20 average 15).
    private var average: EvaluationResult {
        let (total, count) = QuickStatistics(values: UnitArithmetic.temperatures(values), customization: customization).fold(.additionOperator)
        return total == .none ? .none : Operation.binary(.divisionOperator, total, .decimal(Decimal(count)), in: customization)
    }

    /// A left fold; a value the running result cannot take (another unit, `1e40` then `3`) replaces it, a time written `H:MM` adds as a
    /// length of time (`8:15` and `7:45` = 16 hours), other dates, errors and booleans add nothing, and nothing to fold is none.
    /// `count` is how many values the result holds.
    private func fold(_ operation: TokenSubType) -> (result: EvaluationResult, count: Int) {
        values.reduce(nil) { (running: (result: EvaluationResult, count: Int)?, member) in
            guard let value = SheetScope.referenced(member).map({ DateArithmetic.length($0) ?? $0 }), value.decimalValue != nil || Laptimes.durationSeconds(value) != nil, !value.isDate else { return running }
            guard let running else { return (value, 1) }
            let result = Operation.binary(operation, running.result, value, in: customization)
            if case .error = result { return (value, 1) }
            return (result, running.count + 1)
        } ?? (.none, 0)
    }

    /// Values with an amount. Declarations hold a variable, which has no amount here (verify-qs `decl-only`).
    private var ranked: [EvaluationResult] {
        values.filter { Self.amount($0) != nil }
    }

    /// Ascending, equal values in line order; `lesser` and `greater` take the first of equal values (`€5, $5`: both €5).
    private var ordered: [EvaluationResult] {
        ranked.enumerated().sorted { lhs, rhs in
            let order = order(lhs.element, rhs.element)
            return order == .orderedSame ? lhs.offset < rhs.offset : order == .orderedAscending
        }.map(\.element)
    }

    private var amounts: [Decimal] {
        values.compactMap(Self.amount)
    }

    /// The two middle values average as `upper + lower` would (`10%, 20` gives (20 + 10%) / 2 = 11).
    private var median: EvaluationResult {
        let sorted = ordered
        guard !sorted.isEmpty else { return .none }
        if sorted.count % 2 == 1 { return sorted[sorted.count / 2] }
        return QuickStatistics(values: [sorted[sorted.count / 2], sorted[sorted.count / 2 - 1]], customization: customization).value(.average)
    }

    private var standardDeviation: EvaluationResult {
        guard amounts.count > 1 else { return .none }
        let mean = amounts.reduce(0, +) / Decimal(amounts.count)
        let variance = amounts.reduce(Decimal(0)) { $0 + ($1 - mean) * ($1 - mean) } / Decimal(amounts.count - 1)
        return .decimal(MathFunctions.squareRoot(variance))
    }

    private var reduction: EvaluationResult {
        fold(.subtractionOperator).result
    }

    private static func amount(_ result: EvaluationResult) -> Decimal? {
        switch result {
        case .variable, .error, .boolean: nil
        default: result.isDate ? nil : result.decimalValue
        }
    }

    /// Same-kind units compare converted (`500 g` before `3 kg`); currencies and everything else by amount (`$1` before `¥100`, `₿1` before
    /// `$5`; `10%` is 0.1).
    private func order(_ lhs: EvaluationResult, _ rhs: EvaluationResult) -> ComparisonResult {
        if case .unitExpression(let left) = lhs, case .unitExpression(let right) = rhs, !left.unit.identifier.isCurrency, !right.unit.identifier.isCurrency,
           let difference = Operation.binary(.subtractionOperator, lhs, rhs, in: customization).decimalValue {
            return difference < 0 ? .orderedAscending : difference > 0 ? .orderedDescending : .orderedSame
        }
        let (left, right) = (Self.amount(lhs)!, Self.amount(rhs)!)
        return left < right ? .orderedAscending : left > right ? .orderedDescending : .orderedSame
    }
}

extension EvaluationResult {
    var isDate: Bool {
        switch self {
        case .date, .datespan, .iso8601: true
        default: false
        }
    }
}

/// The lines a quick statistic reads: lines with a non-empty result that are not comments, running-total starts, skipped declarations or
/// lines another line reads. A subtotal counts instead of its members only when its members are left out.
struct QuickStatisticLines {
    let lines: [Line]
    let limit: IndexSet?
    let skipsDeclarations: Bool
    let skipsReferenced: Bool

    var values: [EvaluationResult] {
        indexes.compactMap { lines[$0].result?.evaluationResult }
    }

    /// A line counts when its result is not empty: a declaration of an error counts (`t = b * 9`), one of nothing does not (`t = foo`).
    var indexes: [LineIndex] {
        let candidates = limit.map { limit in limit.filter(lines.indices.contains) } ?? Array(lines.indices)
        let positions = IndexSet(candidates)
        let skipsMembers = limit == nil
        var skipped = IndexSet()
        var names = Set<String>()
        for index in candidates {
            let line = lines[index]
            guard let result = line.result, !result.isEmptyResult, let type = line.apparentLineType, type != .comment,
                  !line.startsRunningTotal, !line.startsRunningBudget,
                  !(skipsDeclarations && type == .variableDeclaration) else {
                skipped.insert(index)
                continue
            }
            let referenced = line.indexesReferencedInExpression
            if skipsReferenced, !referenced.isEmpty {
                skipped.formUnion(referenced)
                names.formUnion(line.usedVariables.map(\.name))
                continue
            }
            guard line.isSubtotal else { continue }
            if let members = line.indexesContributingToResult, members.isSubset(of: positions) {
                skipped.insert(index)
            } else if skipsMembers {
                skipped.formUnion(referenced)
            }
        }
        return candidates.filter { index in
            let line = lines[index]
            return !skipped.contains(index) && !(line.lineReference.map { names.contains($0.UID) } ?? false)
                && !(line.declaredVariable.map { names.contains($0.name) } ?? false)
        }
    }
}

extension LineCollection {
    /// Nil when a limit index is out of range, and for a total, average or median with no value (verify-qs `decl-only`).
    public final func calculateQuickStatistic(statisticType: StatisticType, limitToIndexes: IndexSet? = nil, ignoreVariableDeclaration: Bool = true, ignoreReferencedLines: Bool = true) -> CalculationResult? {
        state.withLock { state in
            if let last = limitToIndexes?.last, last >= state.lines.count { return nil }
            let lines = QuickStatisticLines(lines: state.lines, limit: limitToIndexes, skipsDeclarations: limitToIndexes == nil && ignoreVariableDeclaration,
                                            skipsReferenced: limitToIndexes == nil && ignoreReferencedLines)
            let result = QuickStatistics(values: lines.values, customization: state.settings.customization).value(statisticType)
            if result == .none, [.total, .average, .median].contains(statisticType) { return nil }
            return state.format(result)
        }
    }

    public final var quickSum: CalculationResult? {
        calculateQuickStatistic(statisticType: .total, ignoreVariableDeclaration: false, ignoreReferencedLines: true)
    }

    public final var quickAverage: CalculationResult? {
        calculateQuickStatistic(statisticType: .average, ignoreVariableDeclaration: false, ignoreReferencedLines: false)
    }

    public final var quickCount: CalculationResult? {
        calculateQuickStatistic(statisticType: .count, ignoreVariableDeclaration: false, ignoreReferencedLines: false)
    }

    public final func quickSumOf(indexes: IndexSet) -> CalculationResult? {
        quickStatistic(.total, of: indexes)
    }

    /// An average over lines without values is an empty result, not nil.
    public final func quickAverageOf(indexes: IndexSet) -> CalculationResult? {
        quickStatistic(.average, of: indexes)
    }

    public final func quickCountOf(indexes: IndexSet) -> CalculationResult? {
        calculateQuickStatistic(statisticType: .count, limitToIndexes: indexes, ignoreVariableDeclaration: false, ignoreReferencedLines: false)
    }

    private func quickStatistic(_ type: StatisticType, of indexes: IndexSet) -> CalculationResult? {
        state.withLock { state in
            if let last = indexes.last, last >= state.lines.count { return nil }
            let values = QuickStatisticLines(lines: state.lines, limit: indexes, skipsDeclarations: false, skipsReferenced: false).values
            if values.isEmpty, type == .average { return state.format(.none) }
            let result = QuickStatistics(values: values, customization: state.settings.customization).value(type)
            return result == .none ? nil : state.format(result)
        }
    }
}

extension LineCollection.State {
    func format(_ result: EvaluationResult) -> CalculationResult {
        processor.engine.format(result, tokens: nil, preferences: settings.defaultLineFormattingPreferences)
    }
}
