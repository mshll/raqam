import Foundation

/// One question a lexer asks its setup: a vocabulary, unit, claim, date word or number syntax lookup, or a locale or flag test.
/// The source text and the empty variable list of a prototype compile are fixed, so these are everything else a compile reads.
/// Month and weekday reads are answered in the customization calendar, so a compile is shared only across calendars that name
/// the read words alike.
enum LexingRead: Hashable, Sendable {
    case fixture(String)
    case exactFixture(String)
    case numberWord(String)
    case scalar(String)
    case scalarLetter(String)
    case scaleWord(String)
    case phrases(String)
    case fitsWord(Int)
    case suffixWords
    case month(String)
    case weekday(String)
    case dayName(String)
    case monthName(Int)
    case unit(String)
    case currency(String)
    case claim(String)
    case endsWithName([String])
    case customTypePhrases
    case decimal(Character)
    case grouping(Character)
    case separator(Character)
    case joins(Character, Int)
    case doubledSeparators(Character, Character)
    case value(String)
    case groupsWithSpaces
    case zhIdentifier
    case cjkIdentifier
    case cjkLanguage
    case zhLanguage
    case deLanguage
    case eIsConjunction
    case oIsConjunction
    case detectsURLs
    case readsUnits
    case readsCalendar
}

enum LexingAnswer: Hashable, Sendable {
    case bool(Bool)
    case fixture(Fixture?)
    case decimal(Decimal?)
    case int(Int?)
    case phrases([Phrase]?)
    case strings([String])
    case string(String?)
}

/// The reads of prototype compiles under one setup and their answers: each read once, a compile's reads by position.
final class LexingReads {
    private var positions: [LexingRead: Int32] = [:]
    private var reads: [LexingRead] = []
    private var answers: [LexingAnswer] = []
    /// The compile that last noted each read.
    private var compiles: [Int32] = []
    private var compile: Int32 = 0
    private var noted: [Int32] = []
    /// The interned facts of the first reads; the rest are interned when a trace needs them.
    private var facts: [Int32] = []

    func note(_ read: LexingRead, _ answer: @autoclosure () -> LexingAnswer) {
        let next = Int32(reads.count)
        let position = positions[read, default: next]
        if position == next {
            positions[read] = next
            reads.append(read)
            answers.append(answer())
            compiles.append(-1)
        }
        guard compiles[Int(position)] != compile else { return }
        compiles[Int(position)] = compile
        noted.append(position)
    }

    /// The positions of the reads noted since the last call.
    func takeNoted() -> [Int32] {
        defer {
            noted.removeAll(keepingCapacity: true)
            compile += 1
        }
        return Array(noted)
    }

    func lexingFacts(_ positions: some Sequence<Int32>) -> LexingFacts {
        if facts.count < reads.count {
            let new = reads[facts.count...]
            PrototypeLexing.noteQueried(new)
            facts += PrototypeLexing.interned(zip(new, answers[facts.count...]))
        }
        return LexingFacts(ids: positions.map { facts[Int($0)] })
    }
}

/// What a setup must answer to lex a text as an earlier compile did, by interned fact.
struct LexingFacts: Sendable {
    fileprivate let ids: [Int32]

    fileprivate init(ids: [Int32]) {
        self.ids = ids
    }

    func hold(in replay: LexingReplay) -> Bool {
        ids.allSatisfy(replay.holds)
    }
}

/// One setup's answers to interned reads, each asked once.
final class LexingReplay {
    private let setup: Lexer.Setup
    private let reads = LexingReads()
    private var facts: [PrototypeLexing.Fact] = []
    private var held: [Bool?] = []
    private var answers: [LexingRead: LexingAnswer] = [:]

    init(_ setup: Lexer.Setup) {
        self.setup = setup
    }

    fileprivate func holds(_ id: Int32) -> Bool {
        let id = Int(id)
        if id >= facts.count {
            facts = PrototypeLexing.internedFacts()
            held += Array(repeating: nil, count: facts.count - held.count)
        }
        if let held = held[id] { return held }
        let fact = facts[id]
        let answer = answers[fact.read] ?? setup.answer(fact.read)
        answers[fact.read] = answer
        held[id] = answer == fact.answer
        return answer == fact.answer
    }

    /// The result of `compile`, given the setup, and the facts it read.
    fileprivate func recording<Result>(_ compile: (Lexer.Setup) -> Result) -> (LexingFacts, Result) {
        let result = compile(setup.recording(reads))
        return (reads.lexingFacts(reads.takeNoted()), result)
    }
}

/// Prototype lexings shared across customizations and locales: a setup that answers every read of an earlier compile of the same
/// text alike lexes it alike, so it takes that compile's result.
final class PrototypeLexings<Text: Hashable & Sendable, Result: Sendable>: Sendable {
    final class Trace: Sendable {
        let facts: LexingFacts
        let result: Result

        init(_ facts: LexingFacts, _ result: Result) {
            self.facts = facts
            self.result = result
        }
    }

    /// Traces kept per text; a text that lexes in more ways than this drops its oldest.
    private static var tracesPerText: Int { 8 }

    private let traces = Mutex([Text: [Trace]]())

    /// `compile` lexes `text` with the setup it is given and derives the result from the tokens alone.
    func trace(_ text: Text, _ replay: LexingReplay, _ compile: (Lexer.Setup) -> Result) -> Trace {
        if let trace = traces.withLock({ $0[text]?.first { $0.facts.hold(in: replay) } }) { return trace }
        let (facts, result) = replay.recording(compile)
        let recorded = Trace(facts, result)
        return traces.withLock { traces in
            if let stored = traces[text]?.first(where: { $0.facts.hold(in: replay) }) { return stored }
            Self.add(recorded, to: &traces[text, default: []])
            return recorded
        }
    }

    private static func add(_ trace: Trace, to traces: inout [Trace]) {
        if traces.count >= tracesPerText { traces.removeFirst() }
        traces.append(trace)
    }
}

/// Unit names and claimed words that any prototype compile has looked up. A custom unit or custom type symbol outside these never
/// changes a compile, so the converters' cache key leaves it out.
enum PrototypeLexing {
    private struct Queried {
        var units: Set<String> = []
        var lowercasedUnits: Set<String> = []
        var claims: Set<String> = []
        var names = false
    }

    private static let queried = Mutex(Queried())

    struct Fact: Sendable {
        let read: LexingRead
        let answer: LexingAnswer
        /// The last fact interned before this one with the same read.
        let earlier: Int32?
    }

    private struct Interned {
        var latest: [LexingRead: Int32] = [:]
        var facts: [Fact] = []
    }

    /// Every fact any trace holds, numbered; bounded by the prototype texts and the ways they lex.
    private static let interned = Mutex(Interned())

    static func interned(_ facts: some Sequence<(LexingRead, LexingAnswer)>) -> [Int32] {
        interned.withLock { table in
            facts.map { read, answer in
                let latest = table.latest[read]
                var known = latest
                while let id = known {
                    if table.facts[Int(id)].answer == answer { return id }
                    known = table.facts[Int(id)].earlier
                }
                let id = Int32(table.facts.count)
                table.latest[read] = id
                table.facts.append(Fact(read: read, answer: answer, earlier: latest))
                return id
            }
        }
    }

    static func internedFacts() -> [Fact] {
        interned.withLock { $0.facts }
    }

    static func noteQueried(_ reads: some Sequence<LexingRead>) {
        var units: [String] = [], claims: [String] = []
        var names = false
        for read in reads {
            switch read {
            case .unit(let name): units.append(name)
            case .claim(let word):
                claims.append(word)
                // A glued zone code is claimed per zone options, which the name inputs key.
                names = names || TimeZones.isCode(word)
            case .endsWithName: names = true
            default: continue
            }
        }
        guard !units.isEmpty || !claims.isEmpty || names else { return }
        queried.withLock {
            $0.units.formUnion(units)
            $0.lowercasedUnits.formUnion(units.map { $0.lowercased() })
            $0.claims.formUnion(claims)
            $0.names = $0.names || names
        }
    }

    /// What a name read answers from besides the calendar: custom places and zone options. Nil while no compile read a name.
    struct NameInputs: Hashable, Sendable {
        let customPlaces: [Place]
        let zoneOptions: TimeZoneParsingOptions

        init(_ customization: EngineCustomization) {
            customPlaces = customization.customPlaces
            zoneOptions = customization.featureFlags.timeZoneParsingOptions
        }
    }

    static func nameInputs(_ customization: EngineCustomization) -> NameInputs? {
        queried.withLock(\.names) ? NameInputs(customization) : nil
    }

    /// The custom unit names a compile can read: queried names and their lowercase forms (`unit(_:)` tries both).
    static func queriedUnitNames(_ names: Set<String>) -> Set<String> {
        guard !names.isEmpty else { return names }
        return queried.withLock { queried in names.filter { queried.units.contains($0) || queried.lowercasedUnits.contains($0) } }
    }

    /// Custom type symbols a compile can read: whole-word symbols it looked up, and every symbol with spaces (read as one list).
    static func queriedSymbols(_ symbols: [String]) -> [String] {
        guard !symbols.isEmpty else { return symbols }
        return queried.withLock { queried in symbols.filter { $0.contains(where: \.isWhitespace) || queried.claims.contains($0) } }
    }
}
