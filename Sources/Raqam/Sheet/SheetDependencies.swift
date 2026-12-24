import Foundation

/// The lines below a set of evaluated lines that read them, found from each line's stored tokens and results, stale or not.
struct SheetDependencies {
    let lines: [Line]
    let options: AdditionalOptions
    let customization: EngineCustomization
    var cache: ReaderCache?

    init(lines: [Line], options: AdditionalOptions, customization: EngineCustomization, cache: ReaderCache? = nil) {
        self.lines = lines
        self.options = options
        self.customization = customization
        self.cache = cache
    }

    /// A line below an evaluated line depends on it when it references its index, uses a name it declares or its UID, reads
    /// it as `↑` or the previous-line words (with `includeVariableReferencingPreviousLine` on), starts its run there, or
    /// mentions a variable it creates. The evaluated lines are indexed by what a reader can match, each with the first such
    /// line, so a test is a lookup.
    func dependents(of evaluated: IndexSet) -> IndexSet {
        let sources = evaluated.filteredIndexSet { lines.indices.contains($0) }
        guard let first = sources.first else { return IndexSet() }
        let index = SourceIndex(sources.map { ($0, cache?.reader(at: $0, lines[$0]).declared ?? lines[$0].declaredNames, lines[$0].lineReference?.UID, created(at: $0)) })
        var dependents = IndexSet()
        for line in (first + 1)..<lines.count {
            let reader = cache?.reader(at: line, lines[line]) ?? Reader(lines[line])
            if reader.hasIndex && reader.referenced.contains(where: { $0 < line && sources.contains($0) })
                || reader.usedNames.contains(where: { index.declaring($0, before: line) || index.referencing($0, before: line) })
                || options.includeVariableReferencingPreviousLine && reader.readsPreviousLine
                    && RelativeVariables.previousLineWithResult(lines, before: line).map(sources.contains) == true
                || lines[line].runningStatisticStartingIndex.map({ $0 < line && sources.contains($0) }) == true
                || index.mentioned(by: reader, before: line) {
                dependents.insert(line)
            }
        }
        return dependents.union(SheetTotals(lines: lines, customization: customization).changedSubtotals(around: sources))
    }

    /// What a line declares: its variable when it is a declaration, else its hashtags.
    private func created(at index: LineIndex) -> [CreatedVariable] {
        let line = lines[index]
        guard let type = line.apparentLineType, line.parsedExpression != nil else { return [] }
        if type == .variableDeclaration, let variable = line.declaredVariable { return [CreatedVariable(name: variable.name, isTag: false)] }
        return line.hashtags.map { CreatedVariable(name: $0, isTag: true) }
    }
}

struct CreatedVariable {
    let name: VariableName
    let isTag: Bool
}

/// The readers of the lines a run of dependency rounds has not evaluated again: a reader follows only from what the line
/// stored when it was evaluated.
final class ReaderCache {
    fileprivate var readers: [LineIndex: Reader] = [:]

    fileprivate func reader(at index: LineIndex, _ line: Line) -> Reader {
        if let reader = readers[index] { return reader }
        let reader = Reader(line)
        readers[index] = reader
        return reader
    }

    func forget(_ indexes: IndexSet) {
        for index in indexes { readers[index] = nil }
    }
}

/// The evaluated lines by what a reader can match, each with the first evaluated line that has it.
fileprivate struct SourceIndex {
    private var declared: [VariableName: LineIndex] = [:]
    private var references: [String: LineIndex] = [:]
    private var created: [VariableName: LineIndex] = [:]
    private var tagWords: [String: LineIndex] = [:]
    private var byFirstPart: [String: [(line: LineIndex, parts: [String])]] = [:]
    /// Created names that are not ASCII: Foundation's `contains` may match them in a name that differs byte by byte.
    private var unusual: [(line: LineIndex, name: VariableName)] = []

    init(_ sources: [(line: LineIndex, declared: [VariableName], reference: String?, created: [CreatedVariable])]) {
        for source in sources {
            for name in source.declared where declared[name] == nil { declared[name] = source.line }
            if let reference = source.reference, references[reference] == nil { references[reference] = source.line }
            for variable in source.created {
                if created[variable.name] == nil { created[variable.name] = source.line }
                if variable.isTag {
                    let word = String(variable.name.dropFirst())
                    if tagWords[word] == nil { tagWords[word] = source.line }
                }
                let parts = variable.name.split(whereSeparator: \.isWhitespace).map(String.init)
                if let head = parts.first { byFirstPart[head, default: []].append((source.line, parts)) }
                if !variable.name.isASCIIText { unusual.append((source.line, variable.name)) }
            }
        }
    }

    func declaring(_ name: VariableName, before line: LineIndex) -> Bool {
        declared[name].map { $0 < line } ?? false
    }

    func referencing(_ name: VariableName, before line: LineIndex) -> Bool {
        references[name].map { $0 < line } ?? false
    }

    /// Whether the reader mentions a variable created above it: a declared name containing the variable's (`total` holds `a`),
    /// the bare tag name, the name's words among the reader's words, or the name itself.
    func mentioned(by reader: Reader, before line: LineIndex) -> Bool {
        guard let words = reader.words else { return false }
        for name in reader.declared {
            if unusual.contains(where: { $0.line < line && name.contains($0.name) }) { return true }
            if let substrings = reader.substrings(of: name) {
                if substrings.contains(where: { created[$0].map { $0 < line } ?? false }) { return true }
            } else if created.contains(where: { $0.value < line && name.containsText($0.key) }) {
                return true
            }
        }
        for word in words {
            if created[word].map({ $0 < line }) ?? false || tagWords[word].map({ $0 < line }) ?? false { return true }
            if byFirstPart[word]?.contains(where: { $0.line < line && $0.parts.allSatisfy(words.contains) }) ?? false { return true }
        }
        return false
    }
}

/// What a candidate line reads, from its stored tokens.
fileprivate struct Reader {
    let hasIndex: Bool
    let referenced: IndexSet
    let usedNames: Set<VariableName>
    let readsPreviousLine: Bool
    let declared: [VariableName]
    let words: Set<String>?
    /// The substrings of each short ASCII declared name, by bytes.
    private let declaredSubstrings: [VariableName: [String]]

    init(_ line: Line) {
        let used = line.usedVariables
        hasIndex = line.lineIndex != nil
        referenced = line.indexesRead
        usedNames = Set((used + line.redeclaredVariables).map(\.name))
        readsPreviousLine = used.contains { $0.type == .relativeLineReference }
        declared = line.declaredNames
        let typed = line.apparentLineType.map { [.regular, .variableDeclaration, .assertion].contains($0) } ?? false
        words = typed ? line.parsedExpression.map { Self.words($0.tokens, splitting: line.seesPhrase) } : nil
        declaredSubstrings = words == nil ? [:] : Dictionary(declared.filter { $0.utf8.count <= 64 && $0.isASCIIText }.map { name in
            let bytes = Array(name.utf8)
            return (name, bytes.indices.flatMap { start in (start + 1...bytes.count).map { String(decoding: bytes[start..<$0], as: UTF8.self) } })
        }) { first, _ in first }
    }

    func substrings(of name: VariableName) -> [String]? {
        declaredSubstrings[name]
    }

    /// With a multi-word variable in scope a token's words also count one by one: `my var = 5 + 9` mentions `my var +` (from `my var += 5`)
    /// only below `tax rate = 1`.
    private static func words(_ tokens: [Token], splitting: Bool) -> Set<String> {
        let words = tokens.flatMap(\.words)
        guard splitting else { return Set(words) }
        return Set(words + words.flatMap { $0.split(whereSeparator: \.isWhitespace).map(String.init) })
    }
}

/// Changes made between `beginChanges` and `endChanges`, recorded at the index each change had when it was made.
struct SheetBatch {
    var edited = IndexSet()
    var inserted = IndexSet()
    var removed = IndexSet()

    /// The lines to evaluate again: edited and inserted lines; after an insert or removal also the subtotals around the inserts and
    /// removals, not the edits, a line below an insert that reads `↑`, and lines whose reads, redeclared lines and the stored run start
    /// included, point at a removed line or past it (`x = 1`, `x = 32`, `x += 6`, remove line 1: `x += 6` is evaluated; run members below a
    /// removal). A change recorded past the last line (`set 3`, then `remove 0`) evaluates every line.
    func isPastEnd(_ count: Int) -> Bool {
        edited.union(inserted).contains { $0 >= count }
    }

    func changed(in lines: [Line], customization: EngineCustomization) -> IndexSet {
        var changed = edited.union(inserted)
        if isPastEnd(lines.count) { return IndexSet(lines.indices) }
        guard !inserted.isEmpty || !removed.isEmpty else { return changed }
        changed.formUnion(SheetTotals(lines: lines, customization: customization).changedSubtotals(around: inserted.union(removed)))
        changed.formUnion(IndexSet(inserted.map { $0 + 1 }.filter { lines.indices.contains($0) && lines[$0].usedVariables.contains { $0.type == .relativeLineReference } }))
        changed.formUnion(IndexSet(lines.indices.filter { index in
            let read = lines[index].indexesRead.union(lines[index].runningStatisticStartingIndex.map { IndexSet(integer: $0) } ?? IndexSet())
            return !read.isDisjoint(with: removed) || removed.last.map { last in read.contains { $0 > last } } ?? false
        }))
        return changed
    }
}

extension Line {
    /// The lines a line reads: `indexesReferencedInExpression` and the line a redeclaration (`n = 49`, `n += 1` after `n = 30`) redeclares,
    /// which the public set leaves out.
    var indexesRead: IndexSet {
        indexesReferencedInExpression.union(IndexSet(redeclaredVariables.compactMap(\.declaringLineIndex)))
    }

    /// Whether a variable named with several words is in scope.
    var seesPhrase: Bool {
        variableEnvironment?.hasPhraseName ?? false
    }

    /// The names in the line's `declaredVariable` tokens.
    var declaredNames: [VariableName] {
        (parsedExpression?.tokens ?? []).flatMap(\.flattened).filter { $0.type == .declaredVariable }.map(\.stringValue)
    }

    /// The variables a declaration's name already referred to.
    var redeclaredVariables: [Variable] {
        (parsedExpression?.tokens ?? []).flatMap(\.flattened).filter { $0.type == .declaredVariable }.flatMap(\.children)
            .compactMap { $0.type == .variable ? $0.variable : nil }
    }

    /// Hashtags at the top level, in a comment (`(note #t)`) or in a declaration that declares nothing (a subtotal with nothing to sum: `//
    /// c`, `my var = #t`, then `32 + #t * 19` follows it); one inside a bracket or function (`sqrt(4 #t)`, `sum #t`) creates nothing.
    var hashtags: [VariableName] {
        let comments: Set<TokenType> = [.trailingComment, .legacyQuotationComment, .bracketComment, .labelExpression, .variableDeclaration]
        return (parsedExpression?.tokens ?? []).flatMap { comments.contains($0.type) ? $0.children : [$0] }.filter { $0.type == .hashtag }.map(\.stringValue)
    }
}

extension Token {
    /// Token texts other than whitespace and the parts of a unit expression.
    var words: [String] {
        (isWhitespace ? [] : [stringValue]) + (type == .unitExpression ? [] : children.flatMap(\.words))
    }
}

extension String {
    /// `contains(_:)` with a byte search when both strings are ASCII, where Foundation's comparison is byte for byte.
    func containsText(_ other: String) -> Bool {
        guard utf8.allSatisfy({ $0 < 0x80 }), other.utf8.allSatisfy({ $0 < 0x80 }) else { return contains(other) }
        let haystack = Array(utf8), needle = Array(other.utf8)
        guard !needle.isEmpty else { return contains(other) }
        guard needle.count <= haystack.count else { return false }
        return (0...(haystack.count - needle.count)).contains { start in haystack[start..<(start + needle.count)].elementsEqual(needle) }
    }
}
