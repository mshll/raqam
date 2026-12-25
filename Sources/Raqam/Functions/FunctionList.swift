import Foundation

/// The built-in prototype sequences of one setup in matching order (`ExpressionCatalogue`). A sequence is compiled when a line first holds
/// the text of its literal words, since it can match no other line.
final class FunctionList: Sendable {
    private struct State {
        var index = SequenceIndex()
        var isCompiled: [Bool]
        /// The last line whose sequences were compiled: a parse asks for the same line several times.
        var line: String?
        /// Whether that line's words had an `of`.
        var readsOf = false
        /// Whether an expression has the word as a literal, for each word asked.
        var literals: [String: Bool] = [:]
    }

    private let catalogue: ExpressionCatalogue
    private let state: Mutex<State>

    init(_ customization: EngineCustomization) {
        catalogue = .current(ExpressionCatalogue.Key(customization.featureFlags))
        state = Mutex(State(isCompiled: Array(repeating: false, count: catalogue.expressions.count)))
    }

    /// The sequences whose literal words are all in `words`, the lowercased words of `context`'s line.
    func contained(in words: Set<String>, _ context: ParseContext) -> [PrototypeSequence] {
        compileLine(context, readsOf: words.contains("of"))
        return state.withLock { $0.index.contained(in: words) }
    }

    /// Whether a sequence has `word`, a lowercased word of the line, as a literal.
    func hasWord(_ word: String, _ context: ParseContext) -> Bool {
        if let known = state.withLock({ $0.literals[word] }) { return known }
        compile(context) { isCompiled in catalogue.expressions(holding: word).filter { !isCompiled[$0] } }
        return state.withLock { state in
            let isLiteral = state.index.hasWord(word)
            state.literals[word] = isLiteral
            return isLiteral
        }
    }

    /// Whether `word`, a lowercased word of the line, stands between two unit slots in a three-part sequence.
    func joinsUnits(_ word: String, _ context: ParseContext) -> Bool {
        compileLine(context)
        return state.withLock { $0.index.joinsUnits(word) }
    }

    /// Every sequence, compiled.
    func sequences(_ context: ParseContext) -> [PrototypeSequence] {
        compile(context) { isCompiled in isCompiled.indices.filter { !isCompiled[$0] } }
        return state.withLock(\.index.sequences)
    }

    /// `SpokenAmounts` reads `max(3, 9)` as `max of 3, 9`, so an `of` can be missing from the text.
    private func compileLine(_ context: ParseContext, readsOf: Bool = false) {
        let line = context.source.text
        guard state.withLock({ $0.line != line || readsOf && !$0.readsOf }) else { return }
        compile(context) { catalogue.expressions(in: readsOf ? line + " of" : line, isCompiled: $0) }
        state.withLock { ($0.line, $0.readsOf) = (line, readsOf) }
    }

    /// Compiles outside the lock, so two threads may compile one expression; the first result stays.
    private func compile(_ context: ParseContext, _ missing: ([Bool]) -> [Int]) {
        let missing = missing(state.withLock(\.isCompiled))
        guard !missing.isEmpty else { return }
        let setup = Lexer.Setup(PrototypeSequence.lexing("", context))
        let compiled = missing.map { ($0, catalogue.expressions[$0].compile(context, setup)) }
        state.withLock { state in
            for (position, sequence) in compiled where !state.isCompiled[position] {
                state.isCompiled[position] = true
                if let sequence { state.index.insert(sequence, at: position) }
            }
        }
    }

    /// Every customization input a compile reads besides the locale. The lexer asks only whether a word names a unit, so custom units
    /// key by name. `CustomFunction ==` ignores custom types, so their symbols are keyed. Month and weekday words come from the
    /// customization calendar, so the calendar is keyed. A sign after a place name reads custom places and zone options.
    struct CompileInputs: Hashable {
        let language: String
        let policy: MisplacedThousandsSeparatorBehavior
        let detectsURLs: Bool
        let seeksDate: Bool
        let customUnitNames: Set<String>
        let customTypeSymbols: [String]
        let dateWords: DateWords.Source
        let places: PrototypeLexing.NameInputs

        init(_ customization: EngineCustomization) {
            language = StaticResources.vocabularyLanguage
            policy = customization.featureFlags.misplacedThousandsSeparatorBehavior
            detectsURLs = customization.featureFlags.urlDetection
            seeksDate = customization.featureFlags.dateParsingOptions.seeksDate
            customUnitNames = Set(customization.customUnits.map(\.name))
            customTypeSymbols = LexicalClaims.customTypeSymbols(customization)
            dateWords = DateWords.Source(customization)
            places = PrototypeLexing.NameInputs(customization)
        }
    }

    private struct Key: Hashable {
        let inputs: CompileInputs
        let expressions: ExpressionCatalogue.Key
        let locale: LexicalLocale

        init(_ customization: EngineCustomization) {
            inputs = CompileInputs(customization)
            expressions = ExpressionCatalogue.Key(customization.featureFlags)
            locale = LexicalLocale(customization.locale)
        }
    }

    /// Lists keyed by customization keep at most this many entries each.
    static let compileCacheCapacity = 160

    private static let cache = Mutex(LastHitCache<Key, FunctionList>(capacity: compileCacheCapacity))

    /// One list per locale and compile inputs.
    static func current(_ customization: EngineCustomization) -> FunctionList {
        let key = Key(customization)
        return cache.withLock { $0[key] ?? $0.insert(FunctionList(customization), for: key) }
    }
}

/// The built-in expressions for one vocabulary language in matching order: FunctionIdentifier case order, then the order in
/// `functions.json` (vocabulary language, then English), each expression's variants after the JSON expressions.
final class ExpressionCatalogue: Sendable {
    struct Expression: Sendable {
        let identifier: FunctionIdentifier
        let text: String

        /// Nil for an expression that matches nothing.
        func compile(_ context: ParseContext, _ setup: Lexer.Setup) -> PrototypeSequence? {
            guard let prototypes = PrototypeSequence.compile(text, context, setup), !prototypes.isEmpty else { return nil }
            return PrototypeSequence(producer: .function(identifier), expression: text, prototypes: prototypes)
        }
    }

    struct Key: Hashable {
        private let language = StaticResources.vocabularyLanguage
        private let variants: Bool
        private let disabled: Set<FunctionIdentifier>
        private let cadence: Bool
        private let historical: Bool

        init(_ flags: EngineFeatureFlags) {
            variants = !flags.skipFunctionVariants
            disabled = flags.disabledFunctions ?? []
            cadence = flags.cadenceParsing
            historical = flags.historicalCurrencyQueries
        }

        private func allows(_ identifier: FunctionIdentifier) -> Bool {
            WordFunctionHandler.registry[identifier] != nil && !disabled.contains(identifier) && (cadence || !identifier.isCadence)
                && (historical || identifier != .historicalCurrencyConversion)
        }

        func expressions() -> [Expression] {
            var expressions: [FunctionIdentifier: [String]] = [:]
            var english: [FunctionIdentifier: [String]] = [:]
            for localization in language == "en" ? ["en"] : [language, "en"] {
                for (name, phrases) in StaticResources.decode([String: [String]].self, "functions", in: localization) {
                    guard let identifier = FunctionIdentifier(rawValue: name) else { continue }
                    expressions[identifier, default: []] += phrases
                    if localization == "en" { english[identifier] = phrases }
                }
            }
            var list: [Expression] = []
            for identifier in FunctionIdentifier.allCases where allows(identifier) {
                guard var all = expressions[identifier] else { continue }
                if variants { all += FunctionVariants.expand(all, identifier) + FunctionVariants.dated(english[identifier] ?? [], identifier) }
                var seen = Set<String>(minimumCapacity: all.count)
                for expression in all where seen.insert(expression).inserted {
                    list.append(Expression(identifier: identifier, text: expression))
                }
            }
            return list
        }
    }

    let expressions: [Expression]
    private let runs: LetterRuns
    /// The runs of each expression.
    private let needs: [[Int]]
    /// The expressions that wait for each run, their rarest; `unanchored` have none.
    private let anchored: [[Int]]
    private let unanchored: [Int]

    private init(_ expressions: [Expression]) {
        self.expressions = expressions
        var runs = LetterRuns()
        needs = expressions.map { runs.intern($0.text) }
        var frequency = Array(repeating: 0, count: runs.count)
        for run in needs.joined() { frequency[run] += 1 }
        var anchored = Array(repeating: [Int](), count: runs.count), unanchored: [Int] = []
        for (position, needs) in needs.enumerated() {
            if let anchor = needs.min(by: { frequency[$0] < frequency[$1] }) { anchored[anchor].append(position) } else { unanchored.append(position) }
        }
        self.runs = runs
        self.anchored = anchored
        self.unanchored = unanchored
    }

    /// The expressions not compiled yet whose every run is in `line`.
    func expressions(in line: String, isCompiled: [Bool]) -> [Int] {
        let (isFound, found) = runs.found(in: line)
        var result = unanchored.filter { !isCompiled[$0] }
        for run in found {
            result += anchored[run].lazy.filter { !isCompiled[$0] && self.needs[$0].allSatisfy { isFound[$0] } }
        }
        return result
    }

    /// The expressions with a run that holds `word`.
    func expressions(holding word: String) -> [Int] {
        let holding = runs.holding(word)
        return needs.indices.filter { needs[$0].contains(where: holding.contains) }
    }

    /// Whether an expression holds `word` as a whole run of letters.
    func hasRun(_ word: String) -> Bool { runs.contains(word) }

    private static let cache = Mutex(LRUCache<Key, ExpressionCatalogue>(capacity: 16))

    static func current(_ key: Key) -> ExpressionCatalogue {
        if let catalogue = cache.withLock({ $0[key] }) { return catalogue }
        let catalogue = ExpressionCatalogue(key.expressions())
        return cache.withLock { $0.insert(catalogue, for: key) }
    }
}

/// The distinct runs of letters in a set of expressions, numbered. The words of a match stand in the line as they do in the expression, so a
/// line that lacks one of an expression's runs has no match of it, however either is cut into words.
struct LetterRuns {
    private var numbers: [String: Int] = [:]
    private var runs: [[UInt32]] = []
    private var pieces: [Substring: [Int]] = [:]
    /// The runs by their first two scalars, or their only one: a table for ASCII letters, since every word of a line is looked up.
    private var starts: [UInt64: [Int]] = [:]
    private var asciiStarts = Array(repeating: [Int](), count: 27 * 27)

    var count: Int { runs.count }

    /// The runs of `expression`, outside its placeholders.
    mutating func intern(_ expression: String) -> [Int] {
        var result: [Int] = []
        for piece in expression.utf8.split(separator: UInt8(ascii: " ")).map(Substring.init) {
            for run in pieces[piece] ?? intern(piece) where !result.contains(run) { result.append(run) }
        }
        return result
    }

    private mutating func intern(_ piece: Substring) -> [Int] {
        let scalars = Array(Self.scalars(String(piece)))
        var result: [Int] = [], run: [UInt32] = []
        var index = 0
        func isPlaceholderPart(_ scalar: UInt32) -> Bool { scalar == 0x5F || scalar < 0x80 && Self.isLetter(scalar) }
        while index <= scalars.count {
            if index < scalars.count, Self.isLetter(scalars[index]) {
                run.append(scalars[index])
                index += 1
                continue
            }
            if !run.isEmpty { result.append(number(run)) }
            run = []
            if scalars[index...].starts(with: [0x5F, 0x5F]) {
                index = scalars[index...].firstIndex { !isPlaceholderPart($0) } ?? scalars.count
                if index == scalars.count { break }
            } else {
                index += 1
            }
        }
        pieces[piece] = result
        return result
    }

    private mutating func number(_ run: [UInt32]) -> Int {
        let text = String(String.UnicodeScalarView(run.compactMap(Unicode.Scalar.init)))
        if let number = numbers[text] { return number }
        numbers[text] = runs.count
        let second = run.count > 1 ? run[1] : 0
        if let slot = Self.asciiSlot(run[0], second) {
            asciiStarts[slot].append(runs.count)
        } else {
            starts[Self.start(run[0], second), default: []].append(runs.count)
        }
        runs.append(run)
        return runs.count - 1
    }

    /// Whether each run is in `line`, and the runs that are.
    func found(in line: String) -> (isFound: [Bool], runs: [Int]) {
        let scalars = Array(Self.scalars(line.lowercased()))
        var isFound = Array(repeating: false, count: runs.count), found: [Int] = []
        func look(_ candidates: [Int], at index: Int) {
            for run in candidates where !isFound[run] && scalars[index...].starts(with: runs[run]) {
                isFound[run] = true
                found.append(run)
            }
        }
        for index in scalars.indices {
            let first = scalars[index]
            guard first >= 0x61 else { continue }
            for second in index + 1 < scalars.count ? [0, scalars[index + 1]] : [0] {
                if let slot = Self.asciiSlot(first, second) {
                    look(asciiStarts[slot], at: index)
                } else if first >= 0x80 || second >= 0x80, let candidates = starts[Self.start(first, second)] {
                    look(candidates, at: index)
                }
            }
        }
        return (isFound, found)
    }

    func contains(_ run: String) -> Bool { numbers[run] != nil }

    func holding(_ word: String) -> Set<Int> {
        Set(numbers.lazy.filter { $0.key.contains(word) }.map(\.value))
    }

    /// The slot of an ASCII lowercase letter and the letter after it, 0 for none.
    private static func asciiSlot(_ first: UInt32, _ second: UInt32) -> Int? {
        guard (0x61...0x7A).contains(first), second == 0 || (0x61...0x7A).contains(second) else { return nil }
        return Int(first - 0x61) * 27 + (second == 0 ? 0 : Int(second - 0x60))
    }

    private static func start(_ first: UInt32, _ second: UInt32) -> UInt64 { UInt64(first) << 32 | UInt64(second) }

    private static func isLetter(_ scalar: UInt32) -> Bool {
        guard let scalar = Unicode.Scalar(scalar) else { return false }
        return scalar.isCommonLetter || !scalar.isASCII && scalar.properties.isAlphabetic
    }

    private static func scalars(_ text: String) -> some Sequence<UInt32> {
        (text.utf8.allSatisfy { $0 < 0x80 } ? text : text.precomposedStringWithCanonicalMapping).unicodeScalars.lazy.map(\.value)
    }
}

/// Every combination of the word aliases that apply to an identifier.
enum FunctionVariants {
    private struct Alias {
        let identifiers: Set<FunctionIdentifier>
        let phrase: ContiguousArray<CChar>
        let primary: [Substring]
        let aliases: [[Substring]]

        init(_ identifiers: Set<FunctionIdentifier>, _ primary: String, _ aliases: [String]) {
            self.identifiers = identifiers
            phrase = primary.utf8CString
            self.primary = primary.split(separator: " ")
            self.aliases = aliases.map { $0.split(separator: " ") }
        }

        func isIn(_ text: UnsafePointer<CChar>) -> Bool {
            phrase.withUnsafeBufferPointer { strstr(text, $0.baseAddress!) != nil }
        }
    }

    private static let loans: Set<FunctionIdentifier> = [
        .totalInterestOnLoanRepayment, .periodicInterestOnLoanRepayment, .periodicLoanRepayment, .totalLoanRepayment,
        .compoundInterestCompoundingOverPeriod, .compoundInterest, .compoundInterestSansPrincipal, .compoundInterestSansPrincipalCompoundingOverPeriod,
        .returnOnInvestmentAfter,
    ]
    private static let cadences: Set<FunctionIdentifier> = [
        .cadenceEvery, .cadenceEveryUntil, .cadenceEveryStarting, .cadenceEveryFromUntil, .cadenceEveryOther, .cadenceNthWeekdayOfMonth,
    ]
    private static let growth: Set<FunctionIdentifier> = [
        .exponentialGrowth, .exponentialDecay, .timeRequiredForExponentialChange, .timeRequiredForLinearChange, .growthOverExponentialChange,
    ]
    private static let rounding: Set<FunctionIdentifier> = [.roundUpXToNearestY, .roundDownXToNearestY]
    private static let lesserGreater: Set<FunctionIdentifier> = [.lesserOf, .greaterOf]

    private static let table: [Alias] = [
        Alias([.xToYIsWhatPercentage, .isWhatPercentOf, .whatPercentOfXIsY, .isWhatPercentWith, .isWhatPercentOff, .isWhatPercentOn, .calendarUnitPercentage], "%", ["percent", "percentage"]),
        Alias([.percentageRuleOfThree], "if", ["given"]),
        Alias(loans, "for", ["after", "over"]),
        Alias(loans, "compounding", ["compounded"]),
        Alias(loans, "repayment", ["payment", "paid"]),
        Alias([.investmentRequiredForReturn], "investment", ["savings", "deposit", "capital", "principal", "money", "amount"]),
        Alias([.investmentRequiredForReturn], "required", ["needed", "in bank", "in the bank"]),
        Alias([.squareRoot], "squared", ["square"]),
        Alias([.cubedRoot], "cubed", ["cube"]),
        Alias([.nthLog, .nthLogReversed], "logarithm", ["log"]),
        Alias(lesserGreater, "lesser", ["smaller", "smallest"]),
        Alias(lesserGreater, "greater", ["larger", "greatest", "largest"]),
        Alias(rounding, "nearest", ["the nearest"]),
        Alias(rounding, "next", ["the next"]),
        Alias(rounding, "last", ["the last"]),
        Alias(cadences, "every", ["per", "each"]),
        Alias(cadences, "until", ["through", "till"]),
        Alias(cadences, "starting", ["beginning"]),
        Alias(growth, "every", ["per", "each"]),
        Alias(growth, "from 20 to 30", ["to 30", "to send 30", "to download 30", "to upload 30", "to transfer 30", "until 30"]),
        Alias([.calendarUnitToDate, .calendarUnitSinceDate, .calendarUnitLeftInDate], "__duration", ["time"]),
        Alias([.timeInTimezone, .dateInTimezone], "__timezone", ["__unit"]),
        Alias([.distanceBetweenPlaces], "__timezone", ["__gpsCoordinates"]),
        Alias([.xToYIsWhatMultiplier, .isWhatMultiplierOn, .isWhatMultiplierOff, .isWhatMultiplierOf], "multiplier", ["x", "multiple"]),
    ]

    /// For these identifiers each English prototype also takes a date after it, as `on __datestamp`, `in __datestamp` or `__datestamp`
    /// (`moon phase on May 6 2024`, `London sunset April 26 2024`). Localized prototypes get none (it `fase lunare 26/04/2024` does not
    /// match).
    static func dated(_ expressions: [String], _ identifier: FunctionIdentifier) -> [String] {
        guard [.sunrise, .sunset, .sunlightHours, .moonPhase].contains(identifier) else { return [] }
        return expressions.flatMap { ["\($0) on __datestamp", "\($0) in __datestamp", "\($0) __datestamp"] }
    }

    /// The variants of `expressions`, without the expressions themselves.
    static func expand(_ expressions: [String], _ identifier: FunctionIdentifier) -> [String] {
        let aliases = table.filter { $0.identifiers.contains(identifier) }
        guard !aliases.isEmpty else { return [] }
        var variants: [String] = []
        for expression in expressions {
            guard expression.withCString({ text in aliases.contains { $0.isIn(text) } }) else { continue }
            var forms = [expression.split(separator: " ")]
            for alias in aliases {
                forms += forms.flatMap { words in alias.aliases.compactMap { replacing(alias.primary, with: $0, in: words) } }
            }
            variants += forms.dropFirst().map { $0.joined(separator: " ") }
        }
        return variants
    }

    private static func replacing(_ phrase: [Substring], with replacement: [Substring], in words: [Substring]) -> [Substring]? {
        guard words.contains(phrase[0]) else { return nil }
        var result: [Substring] = []
        var index = 0
        var replaced = false
        while index < words.count {
            if words[index...].starts(with: phrase) {
                result += replacement
                index += phrase.count
                replaced = true
            } else {
                result.append(words[index])
                index += 1
            }
        }
        return replaced ? result : nil
    }
}
