import Foundation

/// Subtotal lines and running totals and budgets.
struct SheetTotals {
    let lines: [Line]
    let customization: EngineCustomization

    /// The lines a subtotal sums and their total: everything since the previous heading, divider or subtotal line; a grand total sums the
    /// subtotals since the previous grand total or divider. Line 0 totals 0.
    func subtotal(at index: LineIndex) -> (result: EvaluationResult?, range: IndexSet) {
        guard lines[index].isSubtotal else { return (nil, IndexSet()) }
        if lines[index].isGrandSubtotal {
            let start = lines[..<index].lastIndex { $0.isGrandSubtotal || $0.isDivider }.map { $0 + 1 } ?? 0
            let members = IndexSet(lines[start..<index].indices.filter { lines[$0].isSubtotal })
            if index == 0 { return (.decimal(0), members) }
            return (sum(members), members)
        }
        let boundary = lines[..<index].lastIndex { $0.isSubtotal || $0.isHeading || $0.isDivider }
        let range = IndexSet((boundary.map { $0 + 1 } ?? 0)..<index)
        if range.isEmpty { return (index == 0 ? .decimal(0) : nil, range) }
        return (sum(IndexSet(range.filter { !lines[$0].startsRunningTotal && !lines[$0].startsRunningBudget })), range)
    }

    /// Members without a value and errors, also inside a declaration, add nothing (`10`, `t = 1/0`, `5` gives 15); with nothing added the
    /// total is nil (`hello`, subtotal). A `// ` line adds nothing either, also when it shows a subtotal: a grand total over only that is
    /// nil.
    private func sum(_ indexes: IndexSet) -> EvaluationResult? {
        indexes.reduce(nil) { (total: EvaluationResult?, index) in
            guard lines[index].apparentLineType != .comment,
                  let value = lines[index].result.map({ Self.value($0.evaluationResult) }), value != .none else { return total }
            if case .error = value { return total }
            return total.map { Operation.binary(.additionOperator, $0, value, in: customization) } ?? Operation.binary(.additionOperator, .none, value, in: customization)
        }
    }

    /// A declaration's value, errors kept (SheetScope.referenced reads errors as none for now).
    static func value(_ result: EvaluationResult) -> EvaluationResult {
        guard case .variable(let variable) = result else { return result }
        return variable.definition.map(value) ?? .none
    }

    /// The nearest subtotal above the first change and the nearest at or below the last, when the range it would sum now differs from the
    /// range it stored.
    func changedSubtotals(around changes: IndexSet) -> IndexSet {
        guard let first = changes.first, let last = changes.last else { return IndexSet() }
        let above = first >= 2 && lines.count >= 3 ? lines[..<min(first, lines.count)].lastIndex(where: \.isSubtotal) : nil
        let below = last >= 0 && last < lines.count - 1 ? lines[last...].firstIndex(where: \.isSubtotal) : nil
        return IndexSet([above, below].compactMap { $0 }.filter { index in
            let range = subtotal(at: index).range
            return (range.isEmpty ? nil : range) != lines[index].indexesContributingToResult
        })
    }
}

/// After lines are evaluated, every run that holds an evaluated line is worked out again.
struct RunningTotals {
    let customization: EngineCustomization
    let format: (EvaluationResult, Line) -> CalculationResult

    /// Runs go from a start line down to the next heading, divider or subtotal; a start inside a run adds nothing. Runs are worked out last
    /// to first, so an outer run's values win (`10` total, `20` budget, `30` shows 40). Evaluated lines other than subtotals lose their
    /// running value first; a start inside a run does not reopen it. When some member changed, every evaluated start shows its marker; when
    /// none did, none does. In a dependency round (`inRound`) an evaluated start with a member that has a value always shows it; one
    /// without such members (`""`, `// c`) shows it only when some member changed. When some member changed, the starts of the `earlier`
    /// rounds show it too. Returns the changed members.
    func apply(to lines: inout [Line], evaluated: IndexSet, inRound: Bool = false, earlier: IndexSet = []) -> IndexSet {
        for index in evaluated where lines.indices.contains(index) && !lines[index].keepsRunningValue {
            lines[index].runningResult = nil
            lines[index].runningMarker = nil
        }
        var changed = IndexSet()
        let starts = lines.indices.filter { Self.starts(lines[$0]) }
        func members(_ start: LineIndex) -> [LineIndex] {
            let end = lines[(start + 1)...].firstIndex { $0.isHeading || $0.isDivider || $0.isSubtotal } ?? lines.count
            return ((start + 1)..<end).filter { !Self.starts(lines[$0]) }
        }
        for start in starts.reversed() {
            let members = members(start)
            guard evaluated.contains(start) || members.contains(where: evaluated.contains) else { continue }
            changed.formUnion(work(start, members, in: &lines))
        }
        guard inRound || !changed.isEmpty else { return changed }
        func valued(_ start: LineIndex) -> Bool {
            members(start).contains { lines[$0].result.map { !$0.isEmptyResult } ?? false }
        }
        for start in starts where evaluated.contains(start) && (!inRound || !changed.isEmpty || valued(start))
            || earlier.contains(start) && !changed.isEmpty {
            lines[start].runningMarker = lines[start].startsRunningTotal ? "📶" : "🔽"
            if lines[start].result == nil { lines[start].runningResult = EmptyResult }
        }
        return changed
    }

    private static func starts(_ line: Line) -> Bool {
        line.startsRunningTotal || line.startsRunningBudget
    }

    /// Each member with a non-empty result adds to (or, in a budget, takes from) the value before it: the last member that got a running
    /// value, else the start line. A run total that comes out as nothing (two errors, or nothing and an error) leaves the member alone,
    /// except in a budget, where it shows empty. Members without a result or with an empty one keep their old value.
    private func work(_ start: LineIndex, _ members: [LineIndex], in lines: inout [Line]) -> IndexSet {
        let budget = lines[start].startsRunningBudget
        let kind = lines[start].result.flatMap { $0.isEmptyResult ? nil : SheetTotals.value($0.evaluationResult) }
        var running = SheetTotals.value(lines[start].runningResult?.evaluationResult ?? lines[start].result?.evaluationResult ?? .none)
        var changed = IndexSet()
        for index in members {
            let before = (lines[index].runningResult, lines[index].runningStatisticStartingIndex)
            lines[index].runningStatisticStartingIndex = start
            defer {
                if before != (lines[index].runningResult, lines[index].runningStatisticStartingIndex) { changed.insert(index) }
            }
            guard let result = lines[index].result, !result.isEmptyResult else { continue }
            let total = combine(running, SheetTotals.value(result.evaluationResult), budget: budget)
            if !budget, total == .none { continue }
            running = kind.map { Self.cast(total, to: $0) } ?? total
            lines[index].runningResult = format(running, lines[index])
        }
        return changed
    }

    /// An error or nothing on either side gives the other side (`5`, `1/0` shows 5; `1/0`, `10%` budget shows 10%).
    private func combine(_ total: EvaluationResult, _ value: EvaluationResult, budget: Bool) -> EvaluationResult {
        switch (Self.isNothing(total), Self.isNothing(value)) {
        case (true, true): .none
        case (true, false): value
        case (false, true): total
        case (false, false): Operation.binary(budget ? .subtractionOperator : .additionOperator, total, value, in: customization)
        }
    }

    private static func isNothing(_ value: EvaluationResult) -> Bool {
        if case .error = value { return true }
        return value == .none
    }

    /// A run shows its total in the start line's kind: a plain start drops units (`10`, `$5` = 15), a percentage start reads the amount as
    /// a percentage (1,010% then `$5` = 5,550%), a currency start converts (`$10`, `€5` = $15.69).
    private static func cast(_ value: EvaluationResult, to start: EvaluationResult) -> EvaluationResult {
        switch (start, value) {
        case (.decimal, .unitExpression), (.decimal, .percentage):
            value.decimalValue.map(EvaluationResult.decimal) ?? value
        case (.percentage, .decimal), (.percentage, .unitExpression):
            value.decimalValue.map { .percentage(Percentage(decimalValue: $0)) } ?? value
        case (.unitExpression(let unit), .unitExpression(let expression)) where unit.unit.identifier.isCurrency && expression.unit.identifier.isCurrency && unit.unit != expression.unit:
            .unitExpression(expression.converted(to: unit.unit))
        default:
            value
        }
    }
}

extension Line {
    /// A subtotal line keeps a running value from when it was a run member, also through `evaluateAll`; a `// ` line with the behaviour
    /// does not.
    var keepsRunningValue: Bool {
        isSubtotal && LineStyle(expression) != .comment
    }
}
