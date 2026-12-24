import Foundation

/// A sheet's configuration as its processor sees it.
struct SheetSettings {
    var customization: EngineCustomization
    var variableList: VariableList?
    var defaultLineFormattingPreferences: FormattingPreferences?
    var commentingOptions = CommentingOptions.all
    var options = AdditionalOptions()
}

/// Evaluates sheet lines top-down, each against the stored results of the lines above it.
struct SheetProcessor {
    let engine: Engine
    let settings: SheetSettings
    let base: [Variable]

    init(_ settings: SheetSettings, lines: [Line]) {
        var customization = settings.customization
        customization.featureFlags.additionalOptions = settings.options
        customization.featureFlags.additionalOptions.tripPlanning = settings.options.tripPlanning && lines.contains(where: \.isWaypoint)
        customization.featureFlags.commentingOptions = settings.commentingOptions
        if settings.options.tripPlanning {
            customization.featureFlags.dateParsingOptions.defaultTimeForSingleDate = .noon
            customization.featureFlags.dateParsingOptions.defaultTimeForDateRange = .noon
        }
        let engine = Engine(customization: customization)
        self.engine = engine
        self.settings = settings
        base = (settings.variableList?.allVariables() ?? []).map { variable in
            var variable = variable
            variable.isPhrase = variable.isPhrase ?? variable.name.contains { $0.isWhitespace }
            if variable.definition == nil {
                variable.definition = variable.value.map { engine.run($0, variables: VariableList(), commenting: settings.commentingOptions, mode: .sheet).result } ?? EvaluationResult.none
            }
            return variable
        }
    }

    func scope(shapes: ScopeShapes? = nil) -> SheetScope {
        SheetScope(base: base, resetsAtDividers: engine.customization.featureFlags.dividersResetVariableScope, tracksTags: settings.commentingOptions.hashTags, customization: engine.customization, shapes: shapes)
    }

    func scope(before index: LineIndex, in lines: [Line], shapes: ScopeShapes? = nil) -> SheetScope {
        var scope = scope(shapes: shapes)
        for above in lines.indices.prefix(index) {
            scope.absorb(lines[above], at: above)
        }
        return scope
    }

    /// Evaluates `indexes` in ascending order. Lines between them are read as stored, running values included. An evaluated line loses its
    /// running value until the runs are worked out after the last line, so a line below that reads it gets its plain value, in a dependency
    /// round too (`5` budget, `68`, `x = ↑`, `41`, `↑ + 0` gives `x` 68 in the first round and -63 in the second). A round works the runs
    /// out for its lines and the next round reads them; the rounds' copy is written back only for the dependents (`n = rate2 * ↑` reads
    /// -5,482, a run value of `27` that the sheet never shows). Returns the running-total members that changed.
    @discardableResult
    func evaluate(_ indexes: IndexSet, in lines: inout [Line], inRound: Bool = false, earlier: IndexSet = [], memo: RoundMemo? = nil) -> IndexSet {
        guard let first = indexes.first else { return IndexSet() }
        let running = RunningTotals(customization: engine.customization) { value, line in
            Engine.onLargeStack(for: line.expression) { engine.format(value, tokens: line.parsedExpression, preferences: preferences(line)) }
        }
        var scope = scope(before: first, in: lines, shapes: memo?.shapes)
        let referenced = lines.indices.filter { lines[$0].lineReference != nil }
        for index in first..<lines.count {
            if indexes.contains(index) {
                if !lines[index].keepsRunningValue {
                    lines[index].runningResult = nil
                    lines[index].runningMarker = nil
                }
                evaluate(index, in: &lines, scope: scope, referenced: referenced, memo: memo)
            }
            scope.absorb(lines[index], at: index)
        }
        return running.apply(to: &lines, evaluated: indexes, inRound: inRound, earlier: earlier)
    }

    private func preferences(_ line: Line) -> FormattingPreferences? {
        line.formattingPreferences ?? settings.defaultLineFormattingPreferences
    }

    func evaluate(_ index: LineIndex, in lines: inout [Line], scope: SheetScope, referenced: [LineIndex], memo: RoundMemo? = nil) {
        Engine.onLargeStack(for: lines[index].expression) { evaluateLine(index, in: &lines, scope: scope, referenced: referenced, memo: memo) }
    }

    private func evaluateLine(_ index: LineIndex, in lines: inout [Line], scope: SheetScope, referenced: [LineIndex], memo: RoundMemo?) {
        let expression = lines[index].expression
        let style = LineStyle(expression)
        lines[index].lineIndex = index
        if style == .comment {
            lines[index].result = nil
            lines[index].parsedExpression = commentTokens(expression, scope.merged)
            lines[index].apparentLineType = .comment
            lines[index].variableEnvironment = scope.list
            lines[index].resultDependsOnCurrentTime = false
            memo?.store(nil, index, expression, scope, parsed: nil, references: [])
            lines[index].indexesContributingToResult = nil
            if lines[index].isSubtotal {
                let (total, range) = SheetTotals(lines: lines, customization: engine.customization).subtotal(at: index)
                lines[index].result = total.map { engine.format($0, tokens: nil, preferences: preferences(lines[index])) }
                lines[index].indexesContributingToResult = range.isEmpty ? nil : range
            }
            return
        }
        let calls = HostCalls.count
        let relative = RelativeVariables(lines: lines, index: index, options: settings.options, referenced: referenced)
        let cached = memo?.entry(index, expression, scope)
        let scoped = scope.list
        var parsed: (tokens: [Token], prepared: [Token])?
        var references: [Variable] = []
        if relative.isPossible {
            parsed = cached?.parsed ?? {
                let tokens = engine.parse(expression, variables: scoped, commenting: settings.commentingOptions).tokens
                return (tokens, engine.prepared(tokens))
            }()
            references = relative.variables(parsed!.prepared)
        }
        let environment = references.isEmpty ? scoped : scope.list(adding: references)
        // `contextualDate` is outside Variable's equality, and a date line turned declaration changes only it.
        let sameReferences = { (cached: [Variable]) in cached == references && cached.map(\.contextualDate) == references.map(\.contextualDate) }
        let outcome = cached.flatMap { sameReferences($0.references) ? $0.outcome : nil } ?? {
            let (tokens, evaluated) = engine.run(expression, variables: environment, commenting: settings.commentingOptions, mode: .sheet, parsed: references.isEmpty ? parsed?.tokens : nil)
            let result = settings.options.rawStringVariableDefinitions ? Self.rawDefinition(evaluated, tokens.tokens, expression) : evaluated
            let time = TimeDependence.contains(tokens.tokens)
            let outcome = RoundMemo.Outcome(tokens: tokens, result: engine.format(result, tokens: tokens, preferences: preferences(lines[index])),
                                            type: Self.apparentType(style, expression, tokens.tokens), dependsOnTime: time)
            if let memo {
                let volatile = HostCalls.count != calls || time || tokens.tokens.flatMap(\.flattened).contains { $0.functionIdentifier == .makeRandomNumber }
                memo.store(volatile ? nil : outcome, index, expression, scope, parsed: parsed, references: references)
            }
            return outcome
        }()
        lines[index].result = outcome.result
        lines[index].parsedExpression = outcome.tokens
        lines[index].indexesContributingToResult = nil
        if lines[index].isSubtotal {
            let (total, range) = SheetTotals(lines: lines, customization: engine.customization).subtotal(at: index)
            lines[index].result = total.map { engine.format($0, tokens: outcome.tokens, preferences: preferences(lines[index])) }
            lines[index].indexesContributingToResult = range.isEmpty ? nil : range
        }
        lines[index].variableEnvironment = environment
        lines[index].apparentLineType = outcome.type
        lines[index].resultDependsOnCurrentTime = outcome.dependsOnTime
    }

    /// A `// ` line is one trailing comment holding the line parsed as plain text: its variables are read by name but point at no line (`a
    /// = 5`, `// a` gives `//`, `a` and references no index).
    private func commentTokens(_ expression: String, _ variables: [VariableName: Variable]) -> TokenList {
        var commenting = settings.commentingOptions
        commenting.trailingComments = false
        let unlinked = variables.mapValues { variable in
            var variable = variable
            variable.declaringLineIndex = nil
            variable.relatedLineIndexes = nil
            return variable
        }
        let children = engine.parse(expression, variables: VariableList(map: unlinked), commenting: commenting)
        let comment = Token(type: .trailingComment, stringValue: expression, range: Token.Range(location: 0, length: expression.utf16.count), subtokens: children)
        return TokenList(tokens: [comment])
    }

    /// Any `=` reads as a declaration (`5 == 5`, `a >= b`, `10 // x = 5`) unless the line starts with one (`= 5`, `===`).
    private static func apparentType(_ style: LineStyle, _ expression: String, _ tokens: [Token]) -> Line.ApparentLineType {
        switch style {
        case .heading: return .header
        case .divider: return .divider
        default: break
        }
        if tokens.contains(where: { $0.type == .functionExpression && $0.children.first?.stringValue == "assert" }) { return .assertion }
        let body = expression.drop { $0.isWhitespace }
        if body.contains("="), !body.hasPrefix("=") { return .variableDeclaration }
        return .regular
    }

    /// With raw string definitions a declaration whose value does not evaluate keeps the value's text (`name = John`).
    private static func rawDefinition(_ result: EvaluationResult, _ tokens: [Token], _ expression: String) -> EvaluationResult {
        guard case .variable(var variable) = result, variable.definition == nil || variable.definition == EvaluationResult.none,
              let declaration = tokens.first(where: { $0.type == .variableDeclaration }),
              let assignment = declaration.children.first(where: { $0.type == .variableAssignmentOperator }) else { return result }
        let start = assignment.range.upperBound
        let text = (expression as NSString).substring(with: NSRange(location: start, length: declaration.range.upperBound - start)).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return result }
        variable.definition = .rawString(text)
        return .variable(variable)
    }
}

extension Engine {
    /// Runs `body` on the evaluator's 64 MB thread when `expression` nests deep enough to overflow the caller's stack (a
    /// cooperative or dispatch thread has 512 KB), so the sheet's own parses, token scans and formats are as safe as `run`.
    static func onLargeStack<T>(for expression: String, _ body: () -> T) -> T {
        guard needsLargeStack(expression) else { return body() }
        return withoutActuallyEscaping(body) { body in
            let box = LargeStackBox(body)
            let done = DispatchSemaphore(value: 0)
            LargeStackThread.run {
                box.run()
            } completion: {
                done.signal()
            }
            done.wait()
            return box.value!
        }
    }
}

/// The caller waits for the thread, so the body and its result never cross threads concurrently. The body is dropped before the signal:
/// `withoutActuallyEscaping` crashes if it outlives the call.
private final class LargeStackBox<T>: @unchecked Sendable {
    private var body: (() -> T)?
    var value: T?

    init(_ body: @escaping () -> T) {
        self.body = body
    }

    func run() {
        value = body?()
        body = nil
    }
}

/// The engine calls of one run of dependency rounds, by line. A round evaluates a line again whenever it reads a line of
/// the round before, mostly with the same inputs. The engine's answer is a function of the expression and the variables
/// (a name-keyed list), and a variable whose name is not in the expression is matched by nothing, so only its name and
/// kind count: the scope's shape. A call with the same shape, the same values for the variables the expression names and
/// the same line references reuses the last answer. Lines that read the clock, draw a random number or call host code
/// always run.
final class RoundMemo {
    /// What a call leaves on the line.
    struct Outcome {
        let tokens: TokenList
        let result: CalculationResult?
        let type: Line.ApparentLineType
        let dependsOnTime: Bool
    }

    struct Entry {
        let expression: String
        let shape: Int
        let named: [(name: VariableName, variable: Variable)]
        let parsed: (tokens: [Token], prepared: [Token])?
        let references: [Variable]
        let outcome: Outcome
    }

    let shapes = ScopeShapes()
    private var entries: [LineIndex: Entry] = [:]
    /// The lines evaluated without reusing a call since the last `takeChanged()`: only their stored tokens can differ.
    private var changed = IndexSet()
    private var mentioned: [String: [VariableName: Bool]] = [:]
    private var firstWords: [VariableName: String] = [:]

    /// The last call for the line when the expression and what it can see of the scope are unchanged.
    func entry(_ index: LineIndex, _ expression: String, _ scope: SheetScope) -> Entry? {
        guard let entry = entries[index], entry.expression == expression, entry.shape == scope.shape,
              entry.named.allSatisfy({ scope.merged[$0.name] == $0.variable }) else { return nil }
        return entry
    }

    func store(_ outcome: Outcome?, _ index: LineIndex, _ expression: String, _ scope: SheetScope, parsed: (tokens: [Token], prepared: [Token])?, references: [Variable]) {
        changed.insert(index)
        entries[index] = outcome.map { outcome in
            Entry(expression: expression, shape: scope.shape, named: named(expression, scope.merged), parsed: parsed, references: references, outcome: outcome)
        }
    }

    func takeChanged() -> IndexSet {
        defer { changed = IndexSet() }
        return changed
    }

    /// The variables whose first word is in the expression, ignoring case, diacritics and width.
    private func named(_ expression: String, _ variables: [VariableName: Variable]) -> [(name: VariableName, variable: Variable)] {
        var text: String?
        var mentions = mentioned[expression] ?? [:]
        defer { mentioned[expression] = mentions }
        return variables.filter { name, _ in
            if let known = mentions[name] { return known }
            let word = firstWords[name] ?? {
                let word = Self.fold(name).split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
                firstWords[name] = word
                return word
            }()
            text = text ?? Self.fold(expression)
            let mentioned = word.isEmpty || text!.containsText(word)
            mentions[name] = mentioned
            return mentioned
        }.map { ($0.key, $0.value) }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
