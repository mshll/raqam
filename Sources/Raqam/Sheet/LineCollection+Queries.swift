import Foundation

extension LineCollection {
    /// The subtotal line that will sum `lineIndex`: walking down, the first line with another behaviour ends the walk, and so does a line
    /// with an empty result (`10`, `hello`, `5`, subtotal: nil for line 0; a declaration of an error is not empty).
    public final func subtotalIndexFor(lineIndex: LineIndex) -> LineIndex? {
        state.withLock { state in
            for index in state.lines.indices.dropFirst(lineIndex + 1) {
                let line = state.lines[index]
                guard line.behaviour == .evaluatesExpression else { return line.isSubtotal ? index : nil }
                guard let result = line.result, !result.isEmptyResult else { return nil }
            }
            return nil
        }
    }

    /// Variables a line sees: the scope above it, and a reference variable for every line above that has a UID and is not a divider.
    public final func variableStateOnLine(_ lineIndex: LineIndex) -> VariableList {
        state.withLock { state in
            guard lineIndex < state.lines.count else { return VariableList(variables: []) }
            let scope = state.processor.scope(before: lineIndex, in: state.lines)
            let references = state.lines.indices.prefix(lineIndex).compactMap { target -> Variable? in
                guard let reference = state.lines[target].lineReference, !state.lines[target].isDivider else { return nil }
                var variable = Variable(name: reference.UID, value: "", type: .lineReference)
                variable.definition = SheetScope.referenced(state.lines[target].result?.evaluationResult)
                variable.declaringLineIndex = target
                return variable
            }
            return VariableList(variables: scope.variables + references)
        }
    }

    public final var finalVariableState: VariableList {
        state.withLock { VariableList(variables: $0.processor.scope(before: $0.lines.count, in: $0.lines).variables) }
    }

    public final func indexesOfLinesDependentOn(variables: [Variable]) -> IndexSet {
        state.withLock { state in
            IndexSet(state.lines.indices.filter { index in variables.contains { !state.lines[index].referencesInExpressionTo(variable: $0).isEmpty } })
        }
    }

    public final func lineFor(_ variable: Variable) -> Line? {
        state.withLock { state in variable.declaringLineIndex.flatMap { state.lines.indices.contains($0) ? state.lines[$0] : nil } }
    }

    public final func formattedDefinitionOf(inlineVariable: Variable) -> String? {
        state.withLock { state in
            inlineVariable.definition.map { state.processor.engine.format($0, tokens: nil, preferences: state.settings.defaultLineFormattingPreferences).stringValue }
        }
    }

    /// Nil for an index past the last line.
    public final func indexOfFirstNonEmptyLineAbove(index: LineIndex) -> LineIndex? {
        state.withLock { state in
            guard index < state.lines.count else { return nil }
            return state.lines.prefix(index).lastIndex { $0.result.map { !$0.isEmptyResult } ?? false }
        }
    }

    public final func unformattedResultFor(lineIndex: LineIndex) -> String {
        state.withLock { state in
            guard let result = state.lines[lineIndex].result?.evaluationResult else { return "" }
            return result.decimalValue.map { "\($0)" } ?? result.stringValue ?? ""
        }
    }

    public final func tokenFor(tokenIndexPath: TokenIndexPath) -> Token? {
        state.withLock { state in
            guard state.lines.indices.contains(tokenIndexPath.lineIndex), let tokens = state.lines[tokenIndexPath.lineIndex].parsedExpression?.tokens,
                  tokens.indices.contains(tokenIndexPath.tokenIndex) else { return nil }
            return tokens[tokenIndexPath.tokenIndex]
        }
    }

    public final func indexPathFor(token: Token, onLineAt lineIndex: LineIndex) -> TokenIndexPath? {
        state.withLock { state in
            state.lines[lineIndex].parsedExpression?.tokens.firstIndex(of: token).map { TokenIndexPath(tokenIndex: $0, lineIndex: lineIndex) }
        }
    }

    public final var indexesOfTimeDependentLines: IndexSet {
        state.withLock { state in IndexSet(state.lines.indices.filter { state.lines[$0].resultDependsOnCurrentTime == true }) }
    }

    public final var indexesOfPendingLines: IndexSet {
        state.withLock { state in IndexSet(state.lines.indices.filter { state.lines[$0].result?.isPendingResult == true }) }
    }

    /// The lines `quickCount` reads (a subtotal whose members all count is left out).
    public final func resultsAsVariableWith(title: String, statistic: StatisticType?) -> Variable {
        state.withLock { state in
            let members = QuickStatisticLines(lines: state.lines, limit: nil, skipsDeclarations: false, skipsReferenced: false).indexes
            let results = members.compactMap { state.lines[$0].result?.evaluationResult }
            var variable = Variable(name: title, type: .tag)
            variable.isPhrase = false
            variable.representedResults = results
            variable.relatedLineIndexes = IndexSet(members)
            variable.definition = statistic.map { QuickStatistics(values: results, customization: state.settings.customization).value($0) }
            return variable
        }
    }

    // MARK: - State tickets

    public final func performChanges(performBlock: (LineCollection) -> Void) -> LineCollectionStateTicket {
        let ticket = UUID().uuidString
        state.withLock { $0.capturedStates[ticket] = $0.lines }
        performBlock(self)
        return ticket
    }

    @discardableResult
    public final func revertToStateWith(ticket: LineCollectionStateTicket) -> LineSheetDelta? {
        state.withLock { state in
            guard let captured = state.capturedStates[ticket] else { return nil }
            let delta = LineSheetDelta(from: state.lines, to: captured)
            state.setLines(captured)
            return delta
        }
    }

    public final func clearStates() {
        state.withLock { $0.capturedStates = [:] }
    }
}
