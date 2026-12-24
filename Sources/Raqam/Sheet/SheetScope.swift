import Foundation

/// The variables a sheet line sees from the lines above it: base globals, then locals and tags declared in the current scope. Lines are
/// absorbed top-down; a divider resets the scope.
struct SheetScope {
    private var globals: [VariableName: Variable]
    private var locals: [VariableName: Variable] = [:]
    private var tags: [VariableName: Variable] = [:]
    /// The variables by name as a line sees them: a tag over a local over a global.
    private(set) var merged: [VariableName: Variable]
    /// Equal within one `ScopeShapes` when the names, types and phrase flags in `merged` are equal.
    private(set) var shape = 0
    private var phrases: Int
    /// `merged` as a log, so a line's list is a position in it instead of a copy.
    private var log: ScopeLog
    private var logged: (base: Int, count: Int)
    private let shapes: ScopeShapes?
    private let resetsAtDividers: Bool
    private let tracksTags: Bool
    private let customization: EngineCustomization

    init(base: [Variable], resetsAtDividers: Bool, tracksTags: Bool, customization: EngineCustomization, shapes: ScopeShapes? = nil) {
        globals = Dictionary(base.map { ($0.name, $0) }) { _, last in last }
        merged = globals
        phrases = Self.phrases(globals.keys)
        log = ScopeLog(globals)
        logged = (0, 1)
        self.shapes = shapes
        self.resetsAtDividers = resetsAtDividers
        self.tracksTags = tracksTags
        self.customization = customization
    }

    var variables: [Variable] {
        Array(globals.filter { locals[$0.key] == nil }.values) + Array(locals.values) + Array(tags.values)
    }

    var hasPhraseName: Bool { phrases > 0 }

    var list: VariableList {
        list(adding: [])
    }

    /// The scope with `extra` over it.
    func list(adding extra: [Variable]) -> VariableList {
        let (log, (base, count)) = (log, logged)
        return VariableList(source: { extra.reduce(into: log.map(base, count)) { $0[$1.name] = $1 } },
                            hasPhraseName: hasPhraseName || extra.contains { $0.name.containsWhitespace })
    }

    private static func phrases(_ names: some Collection<VariableName>) -> Int {
        names.count { $0.contains(where: \.isWhitespace) }
    }

    mutating func absorb(_ line: Line, at index: LineIndex) {
        let style = LineStyle(line.expression)
        // A divider resets the scope once it is evaluated: one set without evaluation does not.
        if line.apparentLineType == .divider, resetsAtDividers {
            for name in locals.keys { globals[name] = nil }
            locals = [:]
            tags = [:]
            merged = globals
            phrases = Self.phrases(globals.keys)
            shape = shapes?.reset(globals.keys) ?? 0
            record(.base(globals))
        }
        guard style != .heading, style != .comment, let result = line.result else { return }
        if var variable = line.declaredVariable {
            variable.type = .local
            variable.declaringLineIndex = index
            variable.definition = SheetScope.referenced(variable.definition)
            locals[variable.name] = variable
            if tags[variable.name] == nil { merge(variable) }
        }
        if tracksTags {
            // A member reads like `↑`: a running value set by an earlier round counts (`total #t` under `5 - ↑ #t` in a run after
            // evaluateLinesAt).
            let member = (line.referencableResult ?? result).evaluationResult
            for name in Set(line.tagNames) {
                let tag = adding(member, at: index, to: tags[name] ?? Variable(name: name, type: .tag))
                tags[name] = tag
                merge(tag)
            }
        }
    }

    private mutating func merge(_ variable: Variable) {
        let old = merged.updateValue(variable, forKey: variable.name)
        record(.set(variable))
        if old == nil, variable.name.contains(where: \.isWhitespace) { phrases += 1 }
        guard let shapes, old?.type != variable.type || old?.isPhrase != variable.isPhrase else { return }
        shape = shapes.set(shape, variable)
    }

    /// A copy of the scope that absorbed lines of its own starts a log of its own.
    private mutating func record(_ entry: ScopeLog.Entry) {
        if log.count != logged.count {
            log = ScopeLog(merged)
            logged = (0, 1)
            if case .base = entry { return }
        }
        log.append(entry)
        if case .base = entry { logged.base = logged.count }
        logged.count += 1
    }

    /// The value a reference to a declared or referenced line reads. Errors are kept (`a = 1/0`, `a * 3` is an error); the
    /// evaluator reads an error operand like an empty bracket.
    static func referenced(_ result: EvaluationResult?) -> EvaluationResult? {
        switch result {
        case .variable(let variable): referenced(variable.definition)
        default: result
        }
    }

    private func adding(_ result: EvaluationResult, at index: LineIndex, to tag: Variable) -> Variable {
        var tag = tag
        tag.representedResults = (tag.representedResults ?? []) + [result]
        tag.relatedLineIndexes = (tag.relatedLineIndexes ?? IndexSet()).union(IndexSet(integer: index))
        tag.declaringLineIndex = index
        tag.definition = tag.representedResults?.reduce(EvaluationResult.none) { sum, member in
            guard let value = Self.referenced(member), value != .none else { return sum }
            if case .error = value { return sum }
            return Operation.binary(.additionOperator, sum, value, in: customization)
        }
        return tag
    }
}

/// Numbers the scope shapes one run of dependency rounds meets: a shape is reached from the one before by one step, so
/// equal numbers mean equal names, types and phrase flags. After a divider the scope is the globals left.
final class ScopeShapes {
    private enum Step: Hashable {
        case set(Int, VariableName, Variable.VariableType, Bool?)
        case reset([VariableName])
    }

    private var numbers: [Step: Int] = [:]

    func set(_ shape: Int, _ variable: Variable) -> Int {
        number(.set(shape, variable.name, variable.type, variable.isPhrase))
    }

    func reset(_ globals: some Collection<VariableName>) -> Int {
        number(.reset(globals.sorted()))
    }

    private func number(_ step: Step) -> Int {
        if let number = numbers[step] { return number }
        let number = numbers.count + 1
        numbers[step] = number
        return number
    }
}

/// The changes to a scope in order: a base, then variables set over it.
final class ScopeLog {
    enum Entry {
        case base([VariableName: Variable])
        case set(Variable)
    }

    private var entries: [Entry]

    init(_ base: [VariableName: Variable]) {
        entries = [.base(base)]
    }

    var count: Int { entries.count }

    func append(_ entry: Entry) {
        entries.append(entry)
    }

    func map(_ base: Int, _ count: Int) -> [VariableName: Variable] {
        guard case .base(var map) = entries[base] else { return [:] }
        for entry in entries[(base + 1)..<count] {
            if case .set(let variable) = entry { map[variable.name] = variable }
        }
        return map
    }
}
