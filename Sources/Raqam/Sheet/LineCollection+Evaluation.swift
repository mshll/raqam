import Foundation

extension LineCollection {
    public final func evaluateAll() {
        state.withLock { state in
            let processor = state.processor
            processor.evaluate(IndexSet(state.lines.indices), in: &state.lines)
        }
    }

    /// Evaluates `indexes` synchronously and returns them, out-of-range ones included, with the running-total members whose value changed.
    /// With a handler, the lines that read them are re-evaluated before returning, round by round, and the handler receives them when there
    /// are any; without one they stay as they were.
    @discardableResult
    public final func evaluateLinesAt(indexes: IndexSet, dependenciesUpdatedHandler: EvaluatedLinesHandler? = nil) -> IndexSet {
        let (evaluated, dependents) = state.withLock { $0.evaluate(indexes, updatingDependents: dependenciesUpdatedHandler != nil) }
        if !dependents.isEmpty { dependenciesUpdatedHandler?(dependents) }
        return evaluated
    }

    public final func beginChanges() {
        state.withLock { $0.batch = SheetBatch() }
    }

    @discardableResult
    public final func endChanges() -> IndexSet {
        state.withLock { state in
            guard let (changed, pastEnd) = state.endBatch() else { return IndexSet() }
            let evaluated = state.evaluate(changed, updatingDependents: false).evaluated
            // Past the end every line is evaluated but none is returned (batchindex: bo-batch7).
            return pastEnd ? IndexSet() : evaluated
        }
    }

    public final func endChangesWith(evaluationHandler: EvaluatedLinesHandler?, dependenciesHandler: EvaluatedLinesHandler?) {
        let outcome = state.withLock { state in
            state.endBatch().map { state.evaluate($0.changed, updatingDependents: dependenciesHandler != nil) }
        }
        guard let (evaluated, dependents) = outcome else { return }
        evaluationHandler?(evaluated)
        if !dependents.isEmpty { dependenciesHandler?(dependents) }
    }
}

extension LineCollection.State {
    /// A round evaluates the lines that read the previous round's lines, the round's own lines included, so a line that reads another line
    /// of the round is evaluated again in the next round (up to 100 rounds). The rounds work on a copy and only the dependents are written
    /// back: other running values they change are dropped.
    mutating func evaluate(_ indexes: IndexSet, updatingDependents: Bool) -> (evaluated: IndexSet, dependents: IndexSet) {
        let requested = indexes.filteredIndexSet { lines.indices.contains($0) }
        guard !requested.isEmpty else { return (indexes, IndexSet()) }
        let processor = processor
        let evaluated = requested.union(processor.evaluate(requested, in: &lines))
        guard updatingDependents else { return (indexes.union(evaluated), IndexSet()) }
        var working = lines
        var dependents = IndexSet()
        let memo = RoundMemo(), readers = ReaderCache()
        var round = SheetDependencies(lines: working, options: settings.options, customization: processor.engine.customization, cache: readers).dependents(of: evaluated)
        for _ in 0..<100 where !round.isEmpty {
            processor.evaluate(round, in: &working, inRound: true, earlier: dependents, memo: memo)
            readers.forget(memo.takeChanged())
            dependents.formUnion(round)
            round = SheetDependencies(lines: working, options: settings.options, customization: processor.engine.customization, cache: readers).dependents(of: round)
        }
        for index in dependents { lines[index] = working[index] }
        return (indexes.union(evaluated), dependents)
    }

    mutating func endBatch() -> (changed: IndexSet, pastEnd: Bool)? {
        guard let batch else { return nil }
        self.batch = nil
        return (batch.changed(in: lines, customization: settings.customization), batch.isPastEnd(lines.count))
    }
}
