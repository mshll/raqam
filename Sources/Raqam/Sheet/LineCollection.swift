import Foundation

public final class LineCollection: @unchecked Sendable {
    public typealias EvaluatedLinesHandler = (_ evaluatedIndexes: IndexSet) -> Void
    public typealias MultiLineText = String
    public typealias LineCollectionStateTicket = String

    struct State {
        var settings: SheetSettings
        var lines: [Line] = []
        var capturedStates: [LineCollectionStateTicket: [Line]] = [:]
        var batch: SheetBatch?

        var processor: SheetProcessor { SheetProcessor(settings, lines: lines) }
    }

    let state: Mutex<State>
    private let sheet: Mutex<LineSheet>

    public init(customization: EngineCustomization) {
        let state = Mutex(State(settings: SheetSettings(customization: customization)))
        self.state = state
        sheet = Mutex(LineSheet(collection: state))
    }

    public convenience init(multiLineText: MultiLineText, customization: EngineCustomization? = nil) {
        self.init(customization: customization ?? .notepad)
        setLinesWithExpressions(multiLineText.components(separatedBy: "\n"))
    }

    public final class func textViewReadyLineCollectionWith(customization: EngineCustomization) -> LineCollection {
        LineCollection(multiLineText: "", customization: customization)
    }

    public static var basic: LineCollection {
        LineCollection(customization: EngineCustomization(locale: .current))
    }

    /// The lines as they are, with the default settings for everything but the customization.
    public final var deepCopy: LineCollection {
        let copy = LineCollection(customization: customization)
        let lines = self.lines
        copy.state.withLock { $0.lines = lines }
        return copy
    }

    public final var customization: EngineCustomization { state.withLock { $0.settings.customization } }

    public final func set(customization: EngineCustomization) {
        state.withLock { $0.settings.customization = customization }
    }

    /// Setting hands out a new view and leaves the old one with the old lines.
    public final var lineSheet: LineSheet {
        get { sheet.withLock { $0 } }
        set {
            let lines = newValue.lines
            sheet.withLock { sheet in
                sheet.detach()
                state.withLock { $0.setLines(lines) }
                sheet = LineSheet(collection: state)
            }
        }
    }

    public final var variableList: VariableList? {
        get { state.withLock { $0.settings.variableList } }
        set { state.withLock { $0.settings.variableList = newValue } }
    }

    public final var defaultLineFormattingPreferences: FormattingPreferences? {
        get { state.withLock { $0.settings.defaultLineFormattingPreferences } }
        set { state.withLock { $0.settings.defaultLineFormattingPreferences = newValue } }
    }

    public final var commentingOptions: CommentingOptions {
        get { state.withLock { $0.settings.commentingOptions } }
        set { state.withLock { $0.settings.commentingOptions = newValue } }
    }

    public final var includeVariablesReferencingPreviousLine: Bool {
        get { option(\.includeVariableReferencingPreviousLine) }
        set { setOption(\.includeVariableReferencingPreviousLine, newValue) }
    }

    public final var includeVariablesReferencingLineNumbers: Bool {
        get { option(\.includeVariablesReferencingLineNumbers) }
        set { setOption(\.includeVariablesReferencingLineNumbers, newValue) }
    }

    public final var rawStringVariableDefinitions: Bool {
        get { option(\.rawStringVariableDefinitions) }
        set { setOption(\.rawStringVariableDefinitions, newValue) }
    }

    public final var unitDeclarations: Bool {
        get { option(\.unitDeclarations) }
        set { setOption(\.unitDeclarations, newValue) }
    }

    public final var remoteQueries: Bool {
        get { option(\.remoteQueries) }
        set { setOption(\.remoteQueries, newValue) }
    }

    public final var contextualDatespans: Bool {
        get { option(\.contextualDatespans) }
        set { setOption(\.contextualDatespans, newValue) }
    }

    public final var tripPlanning: Bool {
        get { option(\.tripPlanning) }
        set { setOption(\.tripPlanning, newValue) }
    }

    public final var generateVariablesFromLabels: Bool {
        get { option(\.generateTagVariablesFromLabels) }
        set { setOption(\.generateTagVariablesFromLabels, newValue) }
    }

    private func option(_ keyPath: KeyPath<AdditionalOptions, Bool>) -> Bool {
        state.withLock { $0.settings.options[keyPath: keyPath] }
    }

    private func setOption(_ keyPath: WritableKeyPath<AdditionalOptions, Bool>, _ value: Bool) {
        state.withLock { $0.settings.options[keyPath: keyPath] = value }
    }
}

// MARK: - Lines

extension LineCollection {
    public final var lineCount: Int { state.withLock { $0.lines.count } }
    public final var lines: [Line] { state.withLock { $0.lines } }
    public final var allIndexes: IndexSet { IndexSet(integersIn: 0..<lineCount) }
    public final var firstIndex: Int { 0 }
    public final var lastIndex: Int { lineCount - 1 }
    public final var isEmpty: Bool { state.withLock { $0.lines.allSatisfy { $0.expression.isEmpty } } }

    public final func isValidIndex(_ lineIndex: LineIndex) -> Bool {
        state.withLock { $0.lines.indices.contains(lineIndex) }
    }

    public final func areValidIndexes(_ indexes: IndexSet) -> Bool {
        state.withLock { lines in indexes.allSatisfy { lines.lines.indices.contains($0) } }
    }

    public final func linesAtIndexes(indexes: IndexSet) -> [Line] {
        state.withLock { state in indexes.map { state.lines[$0] } }
    }

    public final subscript(index: LineIndex) -> Line {
        get { state.withLock { $0.lines[index] } }
        set { state.withLock { $0.replace(newValue, at: index) } }
    }

    public final subscript(safe index: LineIndex) -> Line? {
        state.withLock { $0.lines.indices.contains(index) ? $0.lines[index] : nil }
    }

    public final var text: MultiLineText {
        state.withLock { $0.lines.map(\.expression).joined(separator: "\n") }
    }

    @discardableResult
    public final func addLine(_ expression: String = "") -> Line {
        let line = Line(expression)
        state.withLock { $0.insert(line, at: $0.lines.count) }
        return line
    }

    public final func setLinesWithExpressions(_ expressions: [RawExpression]) {
        state.withLock { $0.setLines(expressions.map(Line.init)) }
    }

    public final func insertLineBelow(lineIndex: LineIndex, with expression: String) {
        state.withLock { $0.insert(Line(expression), at: lineIndex + 1) }
    }

    public final func insertLineAt(lineIndex: LineIndex, with expression: String) {
        state.withLock { $0.insert(Line(expression), at: lineIndex) }
    }

    public final func insert(line: Line, at lineIndex: LineIndex) {
        state.withLock { $0.insert(line, at: lineIndex) }
    }

    /// The lines from the source to the target are evaluated again, also inside a batch.
    public final func moveLineAt(lineIndex: LineIndex, toLineIndex: LineIndex) {
        state.withLock { state in
            let line = state.remove(at: lineIndex)
            state.insert(line, at: toLineIndex)
            state.processor.evaluate(IndexSet(Swift.min(lineIndex, toLineIndex)...Swift.max(lineIndex, toLineIndex)), in: &state.lines)
        }
    }

    public final func removeLineAt(lineIndex: LineIndex) {
        state.withLock { _ = $0.remove(at: lineIndex) }
    }

    public final func replaceLineAt(lineIndex: LineIndex, with newLine: Line) {
        state.withLock { state in
            state.replace(newLine, at: lineIndex)
            state.batch?.edited.insert(lineIndex)
        }
    }

    /// The line keeps its settings and type but loses its result, tokens and variables until it is evaluated again.
    public final func setExpression(expression: String, forLineAt index: LineIndex) {
        state.withLock { state in
            state.lines[index].expression = expression
            state.lines[index].result = nil
            state.lines[index].runningResult = nil
            state.lines[index].parsedExpression = nil
            state.lines[index].variableEnvironment = nil
            state.batch?.edited.insert(index)
        }
    }

    public final func setFormatting(formattingPreferences: FormattingPreferences) {
        state.withLock { $0.settings.defaultLineFormattingPreferences = formattingPreferences }
    }

    public final func setFormatting(formattingPreferences: FormattingPreferences?, forLineAt index: LineIndex) {
        state.withLock { $0.lines[index].formattingPreferences = formattingPreferences }
    }

    public final func setAlignment(alignment: Line.ExpressionAlignment, forLineAt index: LineIndex) {
        state.withLock { $0.lines[index].expressionAlignment = alignment }
    }

    public final func setHighlight(color: Line.HighlightColor?, for portion: Line.HighlightPortion, forLineAt index: LineIndex) {
        state.withLock { $0.lines[index].set(color: color, for: portion) }
    }

    public final func setAttribution(attribution: String?, forLineAt index: LineIndex) {
        state.withLock { $0.lines[index].attributionID = attribution }
    }

    /// Also sets the behaviour: a grand total sums lines above, and unsetting one leaves a plain line, also on a subtotal or running line.
    public final func set(isGrandTotal: Bool, forLineAt index: LineIndex) {
        state.withLock {
            $0.lines[index].subtotalOptions.isGrand = isGrandTotal
            $0.lines[index].behaviour = isGrandTotal ? .sumsLinesAbove : .evaluatesExpression
        }
    }

    public final func setBehaviour(behaviour: Line.CalculationBehaviour, forLineAt index: LineIndex) {
        state.withLock { $0.lines[index].behaviour = behaviour }
    }

    public final func setTransformer(reference: LineReference?, forLineAt index: LineIndex) {
        state.withLock { $0.lines[index].transformerReference = reference }
    }

    public final func cancelPendingAnswer(forLineAt lineIndex: LineIndex) {
        state.withLock { state in
            if state.lines[lineIndex].result?.isPendingResult == true { state.lines[lineIndex].result = nil }
        }
    }

    public final func append(otherLineCollection: LineCollection) {
        let other = otherLineCollection.lines
        state.withLock { state in
            for line in other { state.insert(line, at: state.lines.count) }
        }
    }

    @discardableResult
    public final func replaceOccurancesInExpressions(replacements: [String: String], forTypes: Set<TokenType>? = nil) -> IndexSet {
        state.withLock { $0.replaceOccurances(replacements, types: forTypes ?? [.variable, .timezone, .unit]) }
    }

    public final func expressionAt(lineIndex: LineIndex, substituteReferences: Bool) -> String {
        state.withLock { $0.lines[lineIndex].expression }
    }
}

/// Every line carries its position as soon as it is in the collection.
extension LineCollection.State {
    mutating func setLines(_ lines: [Line]) {
        self.lines = lines
        renumber(from: 0)
    }

    mutating func replace(_ line: Line, at index: LineIndex) {
        lines[index] = line
        lines[index].lineIndex = index
    }

    mutating func insert(_ line: Line, at index: LineIndex) {
        lines.insert(line, at: index)
        renumber(from: index)
        batch?.inserted.insert(index)
    }

    mutating func remove(at index: LineIndex) -> Line {
        let line = lines.remove(at: index)
        renumber(from: index)
        batch?.removed.insert(index)
        return line
    }

    private mutating func renumber(from start: LineIndex) {
        for index in lines.indices.dropFirst(start) {
            lines[index].lineIndex = index
        }
    }

    mutating func replaceOccurances(_ replacements: [String: String], types: Set<TokenType>) -> IndexSet {
        var replacements = replacements
        var replaced = IndexSet()
        for index in lines.indices where !lines[index].isHeading {
            guard let tokens = lines[index].parsedExpression?.tokens else { continue }
            if let name = lines[index].declaredVariable?.name { replacements[name] = nil }
            let matches = tokens.flatMap(\.flattened).filter { types.contains($0.type) && replacements[$0.stringValue] != nil }
            guard !matches.isEmpty else { continue }
            var text = Array(lines[index].expression.utf16)
            for match in matches.sorted(by: { $0.range.location > $1.range.location }) {
                text.replaceSubrange(match.range.lowerBound..<match.range.upperBound, with: Array(replacements[match.stringValue]!.utf16))
            }
            lines[index].expression = String(decoding: text, as: UTF16.self)
            lines[index].result = nil
            lines[index].parsedExpression = nil
            batch?.edited.insert(index)
            replaced.insert(index)
        }
        return replaced
    }
}

extension LineCollection: Sequence {
    public final func makeIterator() -> LineCollectionIterator {
        LineCollectionIterator(lines: lines)
    }
}

public final class LineCollectionIterator: IteratorProtocol {
    public typealias Element = Line

    private var remaining: IndexingIterator<[Line]>

    init(lines: [Line]) {
        remaining = lines.makeIterator()
    }

    public func next() -> Line? {
        remaining.next()
    }
}

extension LineCollection: CustomDebugStringConvertible {
    public final var debugDescription: String {
        "LineCollection (\(Self.address(self)))) with \(lineSheet.debugDescription) \n"
    }

    static func address(_ object: AnyObject) -> String {
        String(format: "0x%016lx", UInt(bitPattern: ObjectIdentifier(object).hashValue))
    }
}
