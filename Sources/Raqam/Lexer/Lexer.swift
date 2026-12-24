import Foundation

struct Lexer {
    let source: Source
    let setup: Setup
    let numbers: Setup.Numbers
    private let urls: [Int: Int]
    private let symbolRunEnds: Positions
    private let bangRuns: [Bool]
    private let separatorRunEnds: Positions
    private let wideGlue: [Bool]
    /// Positions of fullwidth `（` that a later `）` closes.
    private let closedWideOpens: Set<Int>
    private let rawWordEnds: Positions
    private let wideRunEnds: Positions
    private let looseApostrophes: Positions
    private let hashEndedRuns: [Bool]
    private let hashRunEnds: Positions
    private let memo: Memo
    var tokens: [Token] = []
    private var unjoinedSpaceRunEnd = 0

    private final class Memo {
        var wordEnds: PositionMemo
        var splits: [Int: Bool] = [:]
        var hashNumberWordEnds: [Int: Int] = [:]
        var hashNumberWordsFrom = Int.max
        var hashFractionWordEnds: [Int: Int] = [:]
        var hashFractionWordsFrom = Int.max
        var groupEnds: PositionMemo
        var lastClaim: (start: Int, end: Int, fixture: Fixture?)?
        var lastFixture: (start: Int, end: Int, fixture: Fixture?)?

        /// Word-end keys are below `4 * (count + 1)`, group-end keys below `3 * (count + 1)`.
        init(count: Int) {
            wordEnds = PositionMemo(count: count + 1, variants: 4)
            groupEnds = PositionMemo(count: count + 1, variants: 3)
        }
    }

    /// Source positions by `position * variants + variant`, in one table per variant: an ordinary line uses one.
    private struct PositionMemo {
        private var tables: [Positions]

        init(count: Int, variants: Int) {
            tables = Array(repeating: Positions(repeating: -1, count: count), count: variants)
        }

        subscript(key: Int) -> Int? {
            get {
                let found = tables[key % tables.count][key / tables.count]
                return found >= 0 ? found : nil
            }
            set { tables[key % tables.count][key / tables.count] = newValue ?? -1 }
        }
    }

    /// What the lexer reads from a context besides its source. Lines lexed with one customization, vocabulary and variable list
    /// share one setup: the function list builds it once for all its prototypes. Every read goes through a method that notes it
    /// when the setup records (`recording(_:)`), and `answer(_:)` asks the same question of another setup.
    struct Setup {
        private let vocabulary: Vocabulary
        private let claims: LexicalClaims
        private let units: UnitList
        private let currencies: CurrencyCatalogue
        private let rates: CurrencyRates
        private let dateWords: DateWords
        private let syntax: NumberSyntax
        private let identifier: String
        private let language: String?
        private let detectsURLsFlag: Bool
        private let unitsFlag: Bool
        private let calendarFlag: Bool
        private let customTypePhraseList: [String]
        private let customPlaces: [Place]
        private let zoneOptions: TimeZoneParsingOptions
        private let reads: LexingReads?
        /// A sign joins the number after a place, zone, substance or month name (`5 Paris - 3`); a host prototype keeps it an
        /// operator.
        var signsAfterNames = true

        init(_ context: ParseContext) {
            let locale = context.customization.locale
            let flags = context.customization.featureFlags
            vocabulary = context.vocabulary
            claims = LexicalClaims(context)
            units = UnitList.current(context.customization)
            currencies = CurrencyCatalogue.current(context.customization)
            rates = CurrencyRates(customization: context.customization)
            dateWords = DateWords.current(context.customization)
            syntax = NumberSyntax(locale: locale, policy: flags.misplacedThousandsSeparatorBehavior)
            identifier = locale.identifier
            language = locale.language.languageCode?.identifier
            detectsURLsFlag = flags.urlDetection
            unitsFlag = flags.units
            calendarFlag = flags.calendarCalculations
            customTypePhraseList = LexicalClaims.customTypeSymbols(context.customization).filter { $0.contains(where: \.isWhitespace) }
            customPlaces = context.customization.customPlaces
            zoneOptions = flags.timeZoneParsingOptions
            reads = nil
        }

        private init(_ setup: Setup, reads: LexingReads) {
            vocabulary = setup.vocabulary
            claims = setup.claims
            units = setup.units
            currencies = setup.currencies
            rates = setup.rates
            dateWords = setup.dateWords
            syntax = setup.syntax
            identifier = setup.identifier
            language = setup.language
            detectsURLsFlag = setup.detectsURLsFlag
            unitsFlag = setup.unitsFlag
            calendarFlag = setup.calendarFlag
            customTypePhraseList = setup.customTypePhraseList
            customPlaces = setup.customPlaces
            zoneOptions = setup.zoneOptions
            self.reads = reads
        }

        /// This setup noting every read into `reads`.
        func recording(_ reads: LexingReads) -> Setup {
            Setup(self, reads: reads)
        }

        private func noted<T>(_ read: @autoclosure () -> LexingRead, _ value: T, _ answer: (T) -> LexingAnswer) -> T {
            reads?.note(read(), answer(value))
            return value
        }

        func fixture(_ word: Substring) -> Fixture? {
            noted(.fixture(String(word)), vocabulary.fixture(word), LexingAnswer.fixture)
        }

        func exactFixture(_ word: String) -> Fixture? {
            noted(.exactFixture(word), vocabulary.fixtures[word], LexingAnswer.fixture)
        }

        func numberWord(_ word: Substring) -> Decimal? {
            noted(.numberWord(String(word)), vocabulary.numberWord(word), LexingAnswer.decimal)
        }

        func scalar(_ symbol: String) -> Int? {
            noted(.scalar(symbol), vocabulary.scalars[symbol], LexingAnswer.int)
        }

        func isScalarLetter(_ letter: String) -> Bool {
            noted(.scalarLetter(letter), vocabulary.scalarLetters.contains(letter), LexingAnswer.bool)
        }

        /// The power of ten of `grand`, `Mio`, `млрд`.
        func scaleWord(_ word: String) -> Int? {
            noted(.scaleWord(word), vocabulary.scaleWord(word), LexingAnswer.int)
        }

        func phrases(_ first: String) -> [Phrase]? {
            noted(.phrases(first), vocabulary.phrases[first], LexingAnswer.phrases)
        }

        /// Whether a word of `length` characters is short enough to be a vocabulary word.
        func fitsWord(_ length: Int) -> Bool {
            noted(.fitsWord(length), length <= vocabulary.longestWord, LexingAnswer.bool)
        }

        var suffixWords: [String] {
            noted(.suffixWords, vocabulary.suffixWords, LexingAnswer.strings)
        }

        func isSecond(_ word: String) -> Bool {
            vocabulary.secondWords.contains(word)
        }

        func isMonth(_ word: String) -> Bool {
            noted(.month(word), dateWords.month(word) != nil, LexingAnswer.bool)
        }

        func isWeekday(_ word: String) -> Bool {
            noted(.weekday(word), dateWords.weekday(word) != nil, LexingAnswer.bool)
        }

        /// Whether `word` is the name of a holiday or of a day, week, month or year counted from today.
        func isDayName(_ word: String) -> Bool {
            noted(.dayName(word), dateWords.day(named: DateWords.normalized(word)).core != nil, LexingAnswer.bool)
        }

        func monthName(_ month: Int) -> String? {
            noted(.monthName(month), dateWords.monthName(month), LexingAnswer.string)
        }

        func isUnit(_ name: String) -> Bool {
            noted(.unit(name), units.unit(name) != nil, LexingAnswer.bool)
        }

        /// Whether the units stage reads `name` as a currency: a catalogue word or symbol with a rate.
        func isCurrency(_ name: String) -> Bool {
            noted(.currency(name), hasRate(name), LexingAnswer.bool)
        }

        private func hasRate(_ name: String) -> Bool {
            currencies.match(name).flatMap { rates.factor($0.identifier, form: $0.form) } != nil
        }

        func claimedType(_ word: Substring) -> Fixture? {
            noted(.claim(String(word)), claims.claimedType(word), LexingAnswer.fixture)
        }

        /// Whether `words`, read into names, end on a place, zone, substance or month name.
        func endsWithName(_ words: [String]) -> Bool {
            noted(.endsWithName(words), names.endsWithName(words), LexingAnswer.bool)
        }

        private var names: NamedWords {
            NamedWords(customPlaces: customPlaces, zoneOptions: zoneOptions, vocabulary: vocabulary, dateWords: dateWords)
        }

        /// Custom type symbols with spaces, as word lists.
        var customTypePhrases: [String] {
            noted(.customTypePhrases, customTypePhraseList, LexingAnswer.strings)
        }

        /// The zh flag (`Locale.identifier.hasPrefix("zh")`).
        var isZh: Bool {
            noted(.zhIdentifier, identifier.hasPrefix("zh"), LexingAnswer.bool)
        }

        /// The zh flag for lexemes of `chars[from..<to]`: it reads only scalars from U+0080, so an ASCII range reads no flag.
        func isZh(_ chars: [Character], _ from: Int, _ to: Int) -> Bool {
            chars[from..<to].allSatisfy(\.isASCII) ? false : isZh
        }

        var isCJKIdentifier: Bool {
            noted(.cjkIdentifier, ["zh", "ja", "ko"].contains(where: identifier.hasPrefix), LexingAnswer.bool)
        }

        /// zh, ja and ko: a word glued to an integer never forms a cluster with it (`5abc` = `5`, `abc`; `5kUSD` = `5`, `kUSD`).
        var clustersGluedWords: Bool {
            noted(.cjkLanguage, !(["zh", "ja", "ko"] as Set).contains(language ?? ""), LexingAnswer.bool)
        }

        /// zh, ja and ko: a sign never joins a number a `%` follows, so it is an operator on the percentage (`-2%` = -0.02,
        /// `foo -2 %` = -0.02; `-2 percent` = -2%).
        var signsPercentages: Bool {
            noted(.cjkLanguage, !(["zh", "ja", "ko"] as Set).contains(language ?? ""), LexingAnswer.bool)
        }

        /// Outside zh a single wide symbol glues to its neighbours, and Han characters split a letters-and-digits word.
        var singleSymbolGlues: Bool {
            noted(.zhLanguage, language != "zh", LexingAnswer.bool)
        }

        var isGerman: Bool {
            noted(.deLanguage, language == "de", LexingAnswer.bool)
        }

        var eIsConjunction: Bool {
            noted(.eIsConjunction, vocabulary.fixture("e")?.type == .conjunctionWord, LexingAnswer.bool)
        }

        /// it: `o` is "or", so an octal literal before a fullwidth symbol splits (`0o7：` = `0`, `o`, `7`, `：`).
        var oIsConjunction: Bool {
            noted(.oIsConjunction, vocabulary.fixture("o")?.type == .conjunctionWord, LexingAnswer.bool)
        }

        var detectsURLs: Bool {
            noted(.detectsURLs, detectsURLsFlag, LexingAnswer.bool)
        }

        var readsUnits: Bool {
            noted(.readsUnits, unitsFlag, LexingAnswer.bool)
        }

        var readsCalendar: Bool {
            noted(.readsCalendar, calendarFlag, LexingAnswer.bool)
        }

        var numbers: Numbers {
            Numbers(syntax: syntax, reads: reads)
        }

        /// The locale's number syntax, read through notes.
        struct Numbers {
            fileprivate let syntax: NumberSyntax
            fileprivate let reads: LexingReads?

            private func noted<T>(_ read: @autoclosure () -> LexingRead, _ value: T, _ answer: (T) -> LexingAnswer) -> T {
                reads?.note(read(), answer(value))
                return value
            }

            // A read every syntax answers alike (`NumberSyntax.marks`) is not noted.
            func isDecimal(_ c: Character) -> Bool {
                c == "." || c == "," ? noted(.decimal(c), c == syntax.decimal, LexingAnswer.bool) : false
            }

            func isGrouping(_ c: Character) -> Bool {
                NumberSyntax.marks.contains(c) ? noted(.grouping(c), c == syntax.grouping, LexingAnswer.bool) : false
            }

            func isSeparator(_ c: Character) -> Bool {
                c == "'" ? noted(.separator(c), syntax.isSeparator(c), LexingAnswer.bool) : syntax.isSeparator(c)
            }

            func isRunSeparator(_ c: Character) -> Bool {
                syntax.isRunSeparator(c)
            }

            func joins(_ c: Character, digitsAfter: Int) -> Bool {
                c == "'" ? noted(.joins(c, digitsAfter), syntax.joins(c, digitsAfter: digitsAfter), LexingAnswer.bool) : syntax.joins(c, digitsAfter: digitsAfter)
            }

            func doubledSeparatorClusters(_ first: Character, _ second: Character) -> Bool {
                noted(.doubledSeparators(first, second), syntax.doubledSeparatorClusters(first, second), LexingAnswer.bool)
            }

            func value(_ text: String) -> Decimal? {
                noted(.value(text), syntax.value(text), LexingAnswer.decimal)
            }

            var groupsWithSpaces: Bool {
                noted(.groupsWithSpaces, syntax.groupsWithSpaces, LexingAnswer.bool)
            }
        }

        /// The answer this setup gives to `read`, without noting it.
        func answer(_ read: LexingRead) -> LexingAnswer {
            switch read {
            case .fixture(let word): .fixture(vocabulary.fixture(word[...]))
            case .exactFixture(let word): .fixture(vocabulary.fixtures[word])
            case .numberWord(let word): .decimal(vocabulary.numberWord(word[...]))
            case .scalar(let symbol): .int(vocabulary.scalars[symbol])
            case .scalarLetter(let letter): .bool(vocabulary.scalarLetters.contains(letter))
            case .scaleWord(let word): .int(vocabulary.scaleWord(word))
            case .phrases(let first): .phrases(vocabulary.phrases[first])
            case .fitsWord(let length): .bool(length <= vocabulary.longestWord)
            case .suffixWords: .strings(vocabulary.suffixWords)
            case .month(let word): .bool(dateWords.month(word) != nil)
            case .weekday(let word): .bool(dateWords.weekday(word) != nil)
            case .dayName(let word): .bool(dateWords.day(named: DateWords.normalized(word)).core != nil)
            case .monthName(let month): .string(dateWords.monthName(month))
            case .unit(let name): .bool(units.unit(name) != nil)
            case .currency(let name): .bool(hasRate(name))
            case .claim(let word): .fixture(claims.claimedType(word[...]))
            case .endsWithName(let words): .bool(names.endsWithName(words))
            case .customTypePhrases: .strings(customTypePhraseList)
            case .decimal(let c): .bool(c == syntax.decimal)
            case .grouping(let c): .bool(c == syntax.grouping)
            case .separator(let c): .bool(syntax.isSeparator(c))
            case .joins(let c, let digits): .bool(syntax.joins(c, digitsAfter: digits))
            case .doubledSeparators(let first, let second): .bool(syntax.doubledSeparatorClusters(first, second))
            case .value(let text): .decimal(syntax.value(text))
            case .groupsWithSpaces: .bool(syntax.groupsWithSpaces)
            case .zhIdentifier: .bool(identifier.hasPrefix("zh"))
            case .cjkIdentifier: .bool(["zh", "ja", "ko"].contains(where: identifier.hasPrefix))
            case .cjkLanguage: .bool(!(["zh", "ja", "ko"] as Set).contains(language ?? ""))
            case .zhLanguage: .bool(language != "zh")
            case .deLanguage: .bool(language == "de")
            case .eIsConjunction: .bool(vocabulary.fixture("e")?.type == .conjunctionWord)
            case .oIsConjunction: .bool(vocabulary.fixture("o")?.type == .conjunctionWord)
            case .detectsURLs: .bool(detectsURLsFlag)
            case .readsUnits: .bool(unitsFlag)
            case .readsCalendar: .bool(calendarFlag)
            }
        }
    }

    static func tokens(_ context: ParseContext, _ setup: Setup? = nil) -> [Token] {
        var lexer = Lexer(context.source, setup ?? Setup(context))
        // At most a token per character; pages it does not reach stay untouched, while growing leaves each old buffer behind.
        lexer.tokens.reserveCapacity(lexer.count)
        var i = 0
        while i < lexer.count {
            i = lexer.lex(at: i)
        }
        return lexer.clusteringWideRuns()
    }

    /// Outside zh, ja and ko integer digits split off a word keep a glued run of fullwidth symbols as a cluster, as an integer
    /// lexed whole does (a decimal keeps the run apart: `1.5（是`, `5e-3：：`): `5e3：：` = `5`, `e`, cluster `3：：`; `zz1：：`; `0o7：：`; `1e3：兆瓦：`.
    private func clusteringWideRuns() -> [Token] {
        guard setup.clustersGluedWords, wideGlue.contains(true) else { return tokens }
        var result: [Token] = []
        for token in tokens {
            if token.type == .wordComment, let start = source.index(utf16: token.range.location), wideGlue[start], let number = result.last,
               number.type == .number, number.subtokens == nil, number.range.upperBound == token.range.location, source.isDigit(start - 1),
               number.stringValue.allSatisfy(\.isASCIIDigit) || [.octalNumber, .hexadecimalNumber, .binaryNumber].contains(number.subType) {
                result[result.count - 1] = source.token(.numberCluster, .numberHeadCluster, spanning: [number, token.retyped(.unidentified)])
            } else {
                result.append(token)
            }
        }
        return result
    }

    private init(_ source: Source, _ setup: Setup) {
        self.source = source
        memo = Memo(count: source.count)
        self.setup = setup
        numbers = setup.numbers
        urls = setup.detectsURLs ? Self.detectURLs(source) : [:]
        let marks = Self.marks(source.chars, numbers)
        (symbolRunEnds, bangRuns, separatorRunEnds) = Self.runs(marks)
        wideGlue = Self.wideGlue(source, marks, setup)
        closedWideOpens = Self.closedWideOpens(marks)
        rawWordEnds = Self.rawWordEnds(source, marks)
        wideRunEnds = Self.wideRunEnds(source, marks)
        looseApostrophes = Self.looseApostrophes(source, marks)
        hashEndedRuns = Self.hashEndedRuns(source, marks)
        hashRunEnds = Self.hashRunEnds(marks)
    }

    /// The symbols the setup tables look for, one set per character. A character holds a mark only when it equals the symbol as a
    /// whole `Character`: `#` with a combining mark is not `#`.
    private struct Marks: OptionSet {
        let rawValue: UInt16
        static let apostrophe = Marks(rawValue: 1 << 0)
        static let runCharacter = Marks(rawValue: 1 << 1)
        static let bang = Marks(rawValue: 1 << 2)
        static let hash = Marks(rawValue: 1 << 3)
        static let dot = Marks(rawValue: 1 << 4)
        static let underscore = Marks(rawValue: 1 << 5)
        static let wideSymbol = Marks(rawValue: 1 << 6)
        static let wideOpen = Marks(rawValue: 1 << 7)
        static let wideClose = Marks(rawValue: 1 << 8)
        static let separator = Marks(rawValue: 1 << 9)
        static let runSeparator = Marks(rawValue: 1 << 10)
    }

    private static func marks(_ chars: [Character], _ numbers: Setup.Numbers) -> [Marks] {
        chars.map { c in
            var scalars = c.unicodeScalars.makeIterator()
            let scalar = scalars.next()!
            guard scalars.next() == nil else { return marks(of: c, numbers) }
            switch scalar.value {
            case 0x21: return [.runCharacter, .bang]
            case 0x23: return .hash
            case 0x26, 0x2A, 0x3C, 0x3D, 0x3E, 0x5E, 0x7C: return .runCharacter
            case 0xFF1A: return .wideSymbol
            case 0xFF08: return [.wideSymbol, .wideOpen]
            case 0xFF09: return [.wideSymbol, .wideClose]
            // NumberSyntax separators are only ever these characters: its decimal is `.` or `,`, its grouping one of `.,'’`.
            case 0x27, 0x2019: return separatorMarks(c, numbers).union(.apostrophe)
            case 0x2E: return separatorMarks(c, numbers).union(.dot)
            case 0x5F: return separatorMarks(c, numbers).union(.underscore)
            case 0x2C: return separatorMarks(c, numbers)
            default: return []
            }
        }
    }

    private static func separatorMarks(_ c: Character, _ numbers: Setup.Numbers) -> Marks {
        var marks: Marks = []
        if numbers.isSeparator(c) { marks.insert(.separator) }
        if numbers.isRunSeparator(c) { marks.insert(.runSeparator) }
        return marks
    }

    private static func marks(of c: Character, _ numbers: Setup.Numbers) -> Marks {
        var marks: Marks = []
        if isApostrophe(c) { marks.insert(.apostrophe) }
        if runCharacters.contains(c) { marks.insert(.runCharacter) }
        if c == "!" { marks.insert(.bang) }
        if c == "#" { marks.insert(.hash) }
        if c == "." { marks.insert(.dot) }
        if c == "_" { marks.insert(.underscore) }
        if wideSymbols.contains(c) { marks.insert(.wideSymbol) }
        if c == "\u{FF08}" { marks.insert(.wideOpen) }
        if c == "\u{FF09}" { marks.insert(.wideClose) }
        return marks.union(separatorMarks(c, numbers))
    }

    /// End of the run of word characters (letters, digits, `_`, apostrophes, number characters, `.` or `#` before a letter)
    /// from each position, ignoring number separators: `pi'3.5x` has the run `pi'3`, `pi'3_5a` the whole word.
    private static func rawWordEnds(_ source: Source, _ marks: [Marks]) -> Positions {
        var ends = Positions(count: marks.count + 1)
        for i in stride(from: marks.count - 1, through: 0, by: -1) {
            let c = marks[i]
            let joins = source.isLetter(i) || source.isDigit(i) || c.contains(.underscore) || c.contains(.apostrophe) || source.classes[i] == .numberCharacter
                || c.contains(.dot) && source.isLetter(i + 1) || c.contains(.hash) && (source.isLetter(i + 1) || source.isDigit(i + 1))
            ends[i] = joins ? ends[i + 1] : i
        }
        return ends
    }

    /// End of the glued run of letters, digits, `_`, `.`, number characters and wide characters from each position.
    private static func wideRunEnds(_ source: Source, _ marks: [Marks]) -> Positions {
        var ends = Positions(count: marks.count + 1)
        for i in stride(from: marks.count - 1, through: 0, by: -1) {
            let c = marks[i]
            let joins = source.isLetter(i) || source.isDigit(i) || c.contains(.underscore) || c.contains(.dot) || source.classes[i] == .numberCharacter
                || isWideCharacter(source, i)
            ends[i] = joins ? ends[i + 1] : i
        }
        return ends
    }

    /// A wide character that is not a fullwidth `：（）`: Han, kana, hangul, fullwidth letters, emoji.
    private static func isWideCharacter(_ source: Source, _ i: Int) -> Bool {
        i >= 0 && i < source.count && source.classes[i] == .other && source.chars[i].unicodeScalars.first!.value >= 0x3000 && !wideSymbols.contains(source.chars[i])
    }

    /// End of the `#` run from each position: hash-number words are memoized at every `#`, and rescanning a long run there is quadratic.
    private static func hashRunEnds(_ marks: [Marks]) -> Positions {
        var ends = Positions(count: marks.count + 1)
        for i in stride(from: marks.count - 1, through: 0, by: -1) where marks[i].contains(.hash) {
            ends[i] = ends[i + 1]
        }
        return ends
    }

    /// Whether the run of word characters from each position, number bodies included, ends right before a `#`:
    /// `zz#1zz#`, `zz#1.5zz#` do; `zz#1zz`, `zz#1zz#5` do not.
    private static func hashEndedRuns(_ source: Source, _ marks: [Marks]) -> [Bool] {
        guard marks.contains(where: { $0.contains(.hash) }) else { return Array(repeating: false, count: marks.count + 1) }
        var ends = Positions(count: marks.count + 1)
        for i in stride(from: marks.count - 1, through: 0, by: -1) {
            let c = marks[i]
            let joins = source.isLetter(i) || source.isDigit(i) || c.contains(.underscore) || c.contains(.apostrophe) || source.classes[i] == .numberCharacter
                || c.contains(.dot) && source.isLetter(i + 1)
                || c.contains(.hash) && (source.isLetter(i + 1) || source.isDigit(i + 1) || i + 1 < marks.count && marks[i + 1].contains(.hash) && ends[i + 1] > i + 1)
                || c.contains(.runSeparator) && source.isDigit(i - 1) && source.isDigit(i + 1)
            ends[i] = joins ? ends[i + 1] : i
        }
        return (0...marks.count).map { ends[$0] < marks.count && marks[ends[$0]].contains(.hash) }
    }

    /// Next apostrophe from each position that is not a number separator between digits (`'` outside de_CH, `’` after a letter).
    /// A run of two or more apostrophes between digits is not loose either (`398’’1`).
    private static func looseApostrophes(_ source: Source, _ marks: [Marks]) -> Positions {
        let count = marks.count
        var next = Positions(repeating: count, count: count + 1)
        guard marks.contains(where: { $0.contains(.apostrophe) }) else { return next }
        var runStarts = Positions(count: count)
        for i in marks.indices.dropFirst() where marks[i].contains(.apostrophe) && marks[i - 1].contains(.apostrophe) {
            runStarts[i] = runStarts[i - 1]
        }
        var runEnd = count
        for i in stride(from: count - 1, through: 0, by: -1) {
            guard marks[i].contains(.apostrophe) else {
                next[i] = next[i + 1]
                continue
            }
            if i + 1 == count || !marks[i + 1].contains(.apostrophe) { runEnd = i + 1 }
            let runStart = runStarts[i]
            let separates = marks[i].contains(.separator) && source.isDigit(i - 1) && source.isDigit(i + 1)
                || runEnd - runStart >= 2 && source.isDigit(runStart - 1) && source.isDigit(runEnd)
            next[i] = separates ? next[i + 1] : i
        }
        return next
    }

    /// Digits after an apostrophe stay in the word when the word goes on to end in something other than a digit or `#`, or
    /// holds another apostrophe that is not a number separator; the first such boundary decides for the whole word:
    /// `pi'3a`, `x1’000a`, `pi'3’5a`, `ab9’398'1` are one word; `pi'3`, `ab1’000`, `ab9’398’1`, `pi'3.5x`, `pi'3e5`, `pi'3a#`
    /// split after the apostrophe. In a `__` word only the end counts: `__1’9of’0` splits, `__1’9of’` does not.
    private func digitsEndWord(_ i: Int, inInternal: Bool = false) -> Bool {
        let end = rawWordEnds[i]
        return (source.isDigit(end - 1) || end < count && chars[end] == "#") && (inInternal || looseApostrophes[i] >= end)
    }

    private static let wideSymbols: Set<Character> = ["\u{FF1A}", "\u{FF08}", "\u{FF09}"]

    private static func closedWideOpens(_ marks: [Marks]) -> Set<Int> {
        var open: [Int] = [], closed: Set<Int> = []
        for (i, c) in marks.enumerated() {
            if c.contains(.wideOpen) { open.append(i) } else if c.contains(.wideClose), let start = open.popLast() { closed.insert(start) }
        }
        return closed
    }

    static func isHan(_ c: Character) -> Bool {
        let v = c.unicodeScalars.first!.value
        return (0x3400...0x4DBF).contains(v) || (0x4E00...0x9FFF).contains(v) || (0xF900...0xFAFF).contains(v) || (0x20000...0x3FFFF).contains(v)
            || v == 0x3007
    }

    /// A run of two or more fullwidth `：（）` is one word (`：（`, `（（`, `3：）` a cluster). In zh a single one beside a Han character
    /// stays a symbol (`中：` = `中`, colon); elsewhere a single one glues to a wide neighbour (`中：`, `カ（`).
    private static func wideGlue(_ source: Source, _ marks: [Marks], _ setup: Setup) -> [Bool] {
        let chars = source.chars
        var glue = Array(repeating: false, count: chars.count)
        guard marks.contains(where: { $0.contains(.wideSymbol) }) else { return glue }
        let isWide = { (i: Int) in i >= 0 && i < chars.count && source.classes[i] == .other && chars[i].unicodeScalars.first!.value >= 0x3000 }
        var i = 0
        while i < chars.count {
            guard marks[i].contains(.wideSymbol) else {
                i += 1
                continue
            }
            var end = i
            while end < chars.count, marks[end].contains(.wideSymbol) { end += 1 }
            // In zh the single symbol stays apart only when each wide neighbour is Han: `中：` splits, `カ：`, `ｋ（`, `中：ｋ` glue.
            let apart = end - i == 1 && !setup.singleSymbolGlues && [i - 1, end].allSatisfy { !isWide($0) || isHan(chars[$0]) }
            if !apart && (isWide(i - 1) || isWide(end)) || end - i >= 2 {
                for k in i..<end { glue[k] = true }
            }
            i = end
        }
        return glue
    }

    private static func runs(_ marks: [Marks]) -> (Positions, [Bool], Positions) {
        let count = marks.count
        var symbolRunEnds = Positions(count: count + 1)
        var bangRuns = Array(repeating: false, count: count + 1)
        var separatorRunEnds = Positions(count: count + 1)
        for i in stride(from: count - 1, through: 0, by: -1) {
            let c = marks[i]
            if c.contains(.runCharacter) {
                let continues = i + 1 < count && marks[i + 1].contains(.runCharacter)
                symbolRunEnds[i] = continues ? symbolRunEnds[i + 1] : i + 1
                bangRuns[i] = c.contains(.bang) && (!continues || bangRuns[i + 1])
            }
            if c.contains(.runSeparator) {
                separatorRunEnds[i] = separatorRunEnds[i + 1]
            }
        }
        return (symbolRunEnds, bangRuns, separatorRunEnds)
    }

    var chars: [Character] { source.chars }
    var count: Int { source.count }

    private mutating func emit(_ type: TokenType, _ start: Int, _ end: Int, children: [Token]? = nil) {
        emit(type, .notSpecified, start, end, children: children)
    }

    private mutating func emit(_ type: TokenType, _ subType: TokenSubType, _ start: Int, _ end: Int, children: [Token]? = nil, value: EvaluationResult? = nil) {
        tokens.append(source.token(type, subType, start, end, children: children, value: value))
    }

    private mutating func lex(at i: Int) -> Int {
        if let end = urls[i] {
            emit(.url, i, end)
            return end
        }
        let c = chars[i]
        switch source.classes[i] {
        case .whitespace:
            let end = scan(from: i) { source.classes[$0] == .whitespace }
            emit(.whitespace, i, end)
            return end
        case .superscript:
            return lexSuperscripts(at: i)
        default:
            break
        }
        if startsNumber(i) { return lexNumber(at: i) }
        if c == "." || c == ",", case let run = separatorRunEnds[i], run < count, Self.vulgarFraction(chars[run]) != nil {
            let end = scan(from: run + 1) { Self.vulgarFraction(chars[$0]) != nil || chars[$0].isASCIIDigit }
            emit(.wordComment, i, end)
            return end
        }
        if let end = symbolRunEnd(i) {
            lexSymbolRun(i, end)
            return end
        }
        if c == "#" {
            let end = hashRunEnds[i]
            if piece(at: i) == nil {
                var hashEnd = end
                if end < count, startsNumber(end), case let number = numberExtent(from: end), number.doubled == nil,
                   numbers.value(source.string(end, number.end)) == nil {
                    hashEnd = gluedWordEnd(number.end)
                }
                emit(.hash, i, hashEnd)
                return hashEnd
            }
        }
        if let first = piece(at: i) { return lexWord(at: i, first) }
        if let fixture = setup.fixture(source.substring(i, i + 1)) {
            emit(fixture.type, fixture.subType, i, i + 1, value: constantValue(fixture))
        } else {
            emit(.wordComment, i, i + 1)
        }
        return i + 1
    }

    private func scan(from i: Int, while condition: (Int) -> Bool) -> Int {
        var j = i
        while j < count, condition(j) { j += 1 }
        return j
    }

    private func startsNumber(_ i: Int) -> Bool {
        guard i < count else { return false }
        let c = chars[i]
        if c.isASCIIDigit { return true }
        let end = separatorRunEnds[i]
        guard end - i <= 2, end < count, chars[end].isASCIIDigit else { return false }
        return c == "." || c == "," || numbers.isDecimal(c) || numbers.isGrouping(c)
    }

    private func numberExtent(from start: Int, clustersInvalidTail: Bool = true) -> (end: Int, doubled: Int?) {
        var j = start + 1
        var isDecimal = numbers.isDecimal(chars[start])
        while j < count {
            if source.isDigit(j) {
                j += 1
                continue
            }
            let run = separatorRunEnds[j]
            guard run > j, run < count, chars[run].isASCIIDigit else { break }
            if run - j == 1 {
                guard numbers.joins(chars[j], digitsAfter: scan(from: run) { chars[$0].isASCIIDigit } - run) else { break }
                isDecimal = isDecimal || numbers.isDecimal(chars[j])
                j = run
                continue
            }
            guard source.isDigit(j - 1) else { break }
            guard numbers.value(source.string(start, j)) != nil || run - j != 2 || !numbers.doubledSeparatorClusters(chars[j], chars[j + 1]) else {
                return (clusterRestEnd(from: run), nil)
            }
            guard !isDecimal || numbers.value(source.string(start, j))?.isInteger == true else { break }
            if run - j == 2, numbers.doubledSeparatorClusters(chars[j], chars[j + 1]) {
                return (clusterRestEnd(from: run), j)
            }
            guard clustersInvalidTail, let tail = invalidNumberTail(j, run) else { break }
            return (clusterRestEnd(from: tail), j)
        }
        return (j, nil)
    }

    /// A separator run that ends an integer (`1._5`, `1_.5`, fr `1’’5`) leaves the number that follows it separate when that
    /// number is valid; when it is not (`1._5.5`, `1_..5`, fr `1’’5.5`), the integer and everything after it form one cluster.
    /// Returns the end of that invalid number. Runs that start with `__` (customInternal) or with `.` or `,` past a pair never do.
    private func invalidNumberTail(_ j: Int, _ run: Int) -> Int? {
        guard chars[j] != "_" || chars[j + 1] != "_" else { return nil }
        let next = scan(from: j) { $0 < run && (chars[$0] == "_" || Self.isApostrophe(chars[$0])) }
        guard startsNumber(next) else { return nil }
        let tail = numberExtent(from: next, clustersInvalidTail: false)
        let isWord = tail.end < count && source.classes[tail.end] == .numberCharacter
        return tail.doubled == nil && (isWord || numbers.value(source.string(next, tail.end)) == nil) ? tail.end : nil
    }

    /// A cluster rest runs over digits and separators, keeps trailing apostrophes, and takes a glued word that is not special:
    /// `1,,5’`, `1,,5_ab`, `1._5.5ab`; not `1,,5.`, `1,,5a`, `1,,5__`. It ends after a run of two or more apostrophes
    /// (`1,,5’’` and `5`) and before any other run of three or more separators (`12..813,0.50` and `...700`).
    private func clusterRestEnd(from start: Int) -> Int {
        var end = start
        while end < count, source.isDigit(end) || numbers.isRunSeparator(chars[end]) {
            guard !source.isDigit(end) else {
                end += 1
                continue
            }
            let run = scan(from: end) { numbers.isRunSeparator(chars[$0]) }
            if run - end >= 2, chars[end..<run].allSatisfy(Self.isApostrophe) {
                end = run
                break
            }
            guard run - end < 3 else { break }
            end = run
        }
        while numbers.isRunSeparator(chars[end - 1]), !Self.isApostrophe(chars[end - 1]) { end -= 1 }
        return gluedWordEnd(end)
    }

    /// End of a glued word that is not special, taken by a cluster rest or an invalid number (`1.2.3ab`, `,5e5`, 400 digits + `ab`
    /// are one word comment); special words stay apart (`1.2.3a`, `,5k`).
    /// After an invalid number a word that would split off a prefix glues whole: fr `.1plus1`, `1.5plus1`, en `1.2.3plus1`;
    /// a special word alone stays apart (`.1plus`).
    private func gluedWordEnd(_ end: Int, splitting: Bool = true) -> Int {
        guard let word = piece(at: end), word.kind != .numeral, !isSpecial(word), !splitting || !splits(word) else { return end }
        return wordGroupEnd(from: word)
    }

    /// Space grouping (fr `57 599`) joins only into a valid number, and not for a number glued after a colon (`a:57 599`),
    /// split from a prefix (`x57 599`) or right after a constant (fr `pi 1 2` = `pi`, `1`, `2`; `pi + 1 2` joins).
    private func joinsSpaceGroups(_ start: Int) -> Bool {
        guard start > 0 else { return true }
        if let previous = tokens.last(where: { !$0.isWhitespace }), previous.type == .number,
           [.constantWordPi, .constantWordTau, .constantWordPhi].contains(previous.subType) { return false }
        return chars[start - 1] != ":" && chars[start - 1] != "\u{FF1A}" && !(source.isLetter(start - 1) && chars[start].isASCIIDigit)
    }

    /// Space grouping joins whitespace-separated digit groups (fr `1 000 000`, `0,5 1`) when the joined run is a valid number.
    /// A group that is not a number alone (`599.5` in fr, `1½`) ends the run before it; a group with a glued suffix, a doubled
    /// separator or an ASCII apostrophe ends it after itself (`1 1k`, `1 1,,5`, `1 1'000`). When the joined run is invalid
    /// (`1,5 1,5`; 167 groups of `1` overflow the decimal), none of its groups join. Linear: a rejected run is not scanned again.
    /// Whitespace then an ASCII digit: without it `spaceGroupedExtent` joins nothing.
    private func digitGroupFollows(_ end: Int) -> Bool {
        guard end < count, source.classes[end] == .whitespace else { return false }
        let next = scan(from: end) { source.classes[$0] == .whitespace }
        return next < count && chars[next].isASCIIDigit
    }

    private mutating func spaceGroupedExtent(_ start: Int, _ first: (end: Int, doubled: Int?)) -> (end: Int, doubled: Int?) {
        var extent = first
        var groupStart = start
        while extent.doubled == nil, !chars[groupStart..<extent.end].contains("'"), extent.end < count, source.classes[extent.end] == .whitespace {
            let next = scan(from: extent.end) { source.classes[$0] == .whitespace }
            guard next < count, chars[next].isASCIIDigit else { break }
            let group = numberExtent(from: next)
            guard group.doubled != nil || numbers.value(source.string(next, group.end)) != nil,
                  group.end == count || source.classes[group.end] != .numberCharacter else { break }
            extent = group
            groupStart = next
        }
        guard extent.end > first.end else { return first }
        guard let value = numbers.value(source.string(start, extent.doubled ?? extent.end)), !isConstantAfter(extent.end) else {
            unjoinedSpaceRunEnd = extent.end
            return first
        }
        if let doubled = extent.doubled, !value.isInteger {
            return (doubled, nil)
        }
        return extent
    }

    /// A constant after the run, glued or not, keeps its groups apart (ru `2 2pi` = 2pi, `12 345 pi` = 345pi).
    private func isConstantAfter(_ end: Int) -> Bool {
        let start = scan(from: end) { source.classes[$0] == .whitespace }
        guard start < count else { return false }
        if chars[start] == "π" { return true }
        let wordEnd = scan(from: start, while: source.isLetter)
        // A digit glued after a constant word lets the groups join (`3 4 pi2` = 34 × pi × 2; `3 4π2` = 4π × 2).
        guard wordEnd == count || !source.isDigit(wordEnd) else { return false }
        guard wordEnd > start, let fixture = setup.fixture(source.substring(start, wordEnd)) else { return false }
        return fixture.type == .number && [.constantWordPi, .constantWordTau, .constantWordPhi].contains(fixture.subType)
    }

    private mutating func lexNumber(at start: Int) -> Int {
        if let end = lexNativeTime(at: start) { return end }
        var (end, doubled) = numberExtent(from: start)
        if doubled == nil, digitGroupFollows(end), numbers.groupsWithSpaces, start >= unjoinedSpaceRunEnd, joinsSpaceGroups(start),
           numbers.value(source.string(start, end)) != nil, end == count || source.classes[end] != .numberCharacter {
            (end, doubled) = spaceGroupedExtent(start, (end, doubled))
        }

        if doubled == nil, let wordEnd = footInchWordEnd(end) {
            emit(.wordComment, start, wordEnd)
            return wordEnd
        }

        if end < count, source.classes[end] == .numberCharacter {
            let isNumeral = { (k: Int) in source.isDigit(k) || source.classes[k] == .numberCharacter }
            var glued = scan(from: end, while: isNumeral)
            while numberBodyEnd(from: glued, limit: count) > glued {
                glued = scan(from: numberBodyEnd(from: glued, limit: count), while: isNumeral)
            }
            glued = gluedWordEnd(glued)
            emit(.wordComment, start, glued)
            return glued
        }

        if let doubled {
            let head = number(start, doubled, value: numbers.value(source.string(start, doubled)))
            emit(.numberCluster, .numberHeadCluster, start, end, children: [head, source.token(.unidentified, doubled, end)])
            return end
        }

        let lexeme = source.string(start, end)
        guard let mantissa = numbers.value(lexeme) else {
            let wordEnd = gluedWordEnd(end, splitting: false)
            emit(.wordComment, start, wordEnd)
            return wordEnd
        }

        let claimedSuffix = piece(at: end).map { setup.claimedType(source.substring($0.start, $0.end)) != nil } ?? false
        if !claimedSuffix, let (exponentEnd, exponent) = exponent(after: end) {
            var value = Arithmetic.scientific(mantissa, exponent: exponent), rounded = Decimal()
            NSDecimalRound(&rounded, &value, 0, .plain)
            return lexSuffix(start, exponentEnd, value, isInteger: !value.isNaN && rounded == value)
        }

        if lexeme == "0", !claimedSuffix, let piece = piece(at: end), let radix = radixLiteral(piece),
           radix.subType == .octalNumber && !setup.oIsConjunction && endsGluedRun(piece.end) || !cancelsExponent(piece.end, signed: false)
               && !((radix.subType == .binaryNumber || radix.subType == .octalNumber && setup.oIsConjunction) && piece.end < count
                    && Self.wideSymbols.contains(chars[piece.end])),
           case let next = scan(from: piece.end, while: { source.classes[$0] == .whitespace }), !startsNumber(next) || startsMixedFraction(next) {
            emit(.number, radix.subType, start, piece.end, value: radix.value)
            return piece.end
        }

        if let scaled = nativeScale(mantissa, end) {
            tokens.append(number(start, scaled.end, value: scaled.value))
            return scaled.end
        }

        if end < count, let power = setup.scalar(String(chars[end])), scalesBySymbol(end) {
            tokens.append(number(start, end + 1, value: scaled(mantissa, power), scalar: String(chars[end])))
            return end + 1
        }

        return lexSuffix(start, end, mantissa, isInteger: mantissa.isInteger)
    }

    /// The word glued after a number: a scalar (`5k`, `2E-5k`), an ordinal suffix, or a cluster when the number is an integer (`5ab`, `5e+0ab`).
    private mutating func lexSuffix(_ start: Int, _ end: Int, _ mantissa: Decimal, isInteger: Bool) -> Int {
        guard let suffix = piece(at: end) else {
            tokens.append(number(start, end, value: Arithmetic.result(mantissa)))
            return end
        }
        if isLetterBeforeTerminalDigits(suffix) {
            let letter = String(chars[suffix.start])
            if let power = setup.scalar(letter) {
                tokens.append(number(start, suffix.start + 1, value: scaled(mantissa, power), scalar: letter))
                return suffix.start + 1
            }
            tokens.append(number(start, end, value: Arithmetic.result(mantissa)))
            return end
        }
        if let operand = timesOperand(suffix) {
            tokens.append(number(start, end, value: Arithmetic.result(mantissa)))
            for k in suffix.start..<operand { emit(.operator, .multiplicationOperator, k, k + 1) }
            return operand
        }
        let suffixText = setup.fitsWord(suffix.end - suffix.start) ? source.substring(suffix.start, suffix.end) : ""
        let claimed = setup.claimedType(source.substring(suffix.start, suffix.end)) != nil
        if suffix.kind == .letters, !claimed, let power = setup.scalar(String(suffixText)) {
            tokens.append(number(start, suffix.end, value: scaled(mantissa, power), scalar: String(suffixText)))
            return suffix.end
        }
        if isInteger, suffix.kind == .letters, !claimed, setup.fixture(suffixText)?.type == .ordinalSuffix {
            tokens.append(number(start, end, value: Arithmetic.result(mantissa)))
            emit(.ordinalSuffix, suffix.start, suffix.end)
            return suffix.end
        }
        let gluedToNumeral = piece(at: suffix.end)?.kind == .numeral
        var groupEnd = !gluedToNumeral && (isSpecial(suffix) || splits(suffix)) ? suffix.start : wordGroupEnd(from: suffix)
        if !gluedToNumeral, !isSpecial(suffix), let rest = plainPrefixClusterEnd(suffix) {
            groupEnd = rest
        }
        // Letters and digits glued before `#`, `：（）` or a wide character come apart after an integer too: `1y3.5文` = `1`, `y`, `3.5`, `文`;
        // plain letters stay in the cluster (`5zz2中` = cluster `5zz`, `2`, `中`), and a run that ends in a digit is one cluster (`1y3文2`).
        if let whole = wideTailWordEnd(suffix) {
            groupEnd = whole
        } else if let segments = hashTerminatedSegments(suffix) {
            let letters = segments[0].1
            groupEnd = isPlainPrefix(suffix.start, letters) ? letters : end
            // Per character, a scalar letter right after an integer joins it: `5kg1#` = `5k`, `g`; `5ka1#` = `5k`, `a`; `5Kh1#` = `5K`,
            // `h`. `B`, `m` and `t` are units first (`5th1#` = `5`, unit `t`, `h`; `5mh1#` = `5`, `m`, `h`).
            let letter = String(chars[suffix.start])
            if isInteger, groupEnd == end, letters - suffix.start >= 2, let power = setup.scalar(letter) {
                tokens.append(number(start, suffix.start + 1, value: scaled(mantissa, power), scalar: letter))
                return suffix.start + 1
            }
        }
        if isInteger, setup.clustersGluedWords, piSplit(suffix) == nil, groupEnd - end >= 2 {
            emit(.numberCluster, .numberHeadCluster, start, groupEnd, children: [number(start, end, value: Arithmetic.result(mantissa)), source.token(.unidentified, end, groupEnd)])
            return groupEnd
        }
        tokens.append(number(start, end, value: Arithmetic.result(mantissa)))
        return end
    }

    /// A run of `#` with no letter or digit after it, or a wide character with no digit after it, ends a glued run that ends in a
    /// digit the way a space does: an octal literal stays (`0o7#`, `0o7中`), and one letter between the number and the digits
    /// splits off (`5k1#` = `5k`, `1`, `#`; `0b101#` = `0b`, `101`, `#`; `5e1中` = `5`, `e`, `1`, `中`). Binary and hex literals
    /// do not stay. Longer letter runs with a scalar or one-letter fixture lex per character (`lexSuffix`: `5kg1#` = `5k`, `g`).
    /// A radix literal stays before a mixed fraction (`0xff 1 1/2`), not before another number (`0xff 5` is a cluster and `5`).
    /// A single `!` glued after a plain word joins it before `=`, `<` or `>`: `r!=8` = word `r!`, `=`, `8` (a declaration);
    /// `r!<8`, `abc!= 8`, `r1!=8`. After a fixture word, a function or a claimed word it stays in the operator: `x!=8`, `pi!=8`.
    private func gluesBang(_ start: Int, _ i: Int) -> Bool {
        guard i + 1 < count, chars[i] == "!", chars[i + 1] != "!", symbolRunEnd(i) != nil, source.isLetter(start) || chars[start] == "_" else { return false }
        let text = source.substring(start, i)
        return setup.claimedType(text) == nil && MathFunction.named(text) == nil && (!setup.fitsWord(text.count) || setup.fixture(text) == nil)
    }

    /// Lower-case `x` after a number multiplies a `π` that ends the word or has only digits after it, or a vulgar fraction glued
    /// after it: `2xπ` = `2`, `x`, `π`; `2.5x½`, `2xxπ` (multiplier `2x`, `x`, `π`), `2xπ½`, `2xπ%`, `2x½5` = `2`, `x`, word `½5`.
    /// `2xπa`, `2Xπ`, `2xpi` stay clusters. Returns where the operand starts.
    private func timesOperand(_ suffix: Piece) -> Int? {
        guard suffix.kind == .letters, chars[suffix.start] == "x", setup.claimedType(source.substring(suffix.start, suffix.end)) == nil else { return nil }
        let xs = scan(from: suffix.start) { $0 < suffix.end && chars[$0] == "x" }
        if xs == suffix.end { return piece(at: xs)?.kind == .numeral ? xs : nil }
        guard chars[xs] == "\u{03C0}", scan(from: xs + 1, while: { $0 < suffix.end && chars[$0].isASCIIDigit }) == suffix.end else { return nil }
        return xs
    }

    /// `π` inside a word splits it when only digits follow: `aπ2` = `a`, `π`, `2`; `xπ2` = `x`, `π`, `2`; `aπ`, `aπa`, `aπ2a` stay one word.
    private func piSplit(_ piece: Piece) -> Int? {
        guard !source.isASCII, piece.kind == .letters else { return nil }
        // Bounded scans: the letters stop at the first other character, the digits at the first non-digit (`1x1x…` stays linear).
        let pi = scan(from: piece.start) { $0 < piece.end && source.isLetter($0) && chars[$0] != "\u{03C0}" }
        guard pi > piece.start, pi + 1 < piece.end, chars[pi] == "\u{03C0}",
              scan(from: pi + 1, while: { $0 < piece.end && chars[$0].isASCIIDigit }) == piece.end else { return nil }
        return pi
    }

    /// A number, `'`, digits and another apostrophe is one word comment, with further digits and apostrophes: `1'5'`, `12'50’`,
    /// `1'000’`, `1.5'5’`, `2'3'4'`, `2'3'4` (`1'5` stays feet and
    /// inches for the units stage). `'` as the locale's grouping separator does not start one.
    private func footInchWordEnd(_ end: Int) -> Int? {
        guard end + 2 < count, chars[end] == "'", !numbers.isSeparator("'"), chars[end + 1].isASCIIDigit else { return nil }
        var digits = scan(from: end + 1) { chars[$0].isASCIIDigit }
        guard digits < count, Self.isApostrophe(chars[digits]) else { return nil }
        // Further digit-apostrophe pairs stay in the word: `2'3'4'`.
        while digits + 1 < count, chars[digits + 1].isASCIIDigit, case let next = scan(from: digits + 1, while: { chars[$0].isASCIIDigit }),
              next < count, Self.isApostrophe(chars[next]) {
            digits = next
        }
        // Digits after a final ASCII `'` stay too (`2'3'4`). A `’` followed by digits groups them into one inch number, so no word
        // forms (`454'3441’3821`, `1'5’6`, `1'5’6.5`, `1'5’6a`), unless what is glued after makes it invalid: a word that is not a
        // single vocabulary or scalar letter, a wide character or a broken separator run (`1'5’6kg`, `1'5’6中`, `1'5’6..5` are words).
        if chars[digits] == "’", digits + 1 < count, chars[digits + 1].isASCIIDigit {
            let after = scan(from: digits + 1) { chars[$0].isASCIIDigit }
            guard after < count, chars[after] != "_" else { return nil }
            let body = numberBodyEnd(from: after, limit: count)
            if numbers.value(source.string(end + 1, body)) == nil { return body }
            guard body < count else { return nil }
            if source.isLetter(body) {
                let letters = scan(from: body) { source.isLetter($0) }
                return letters - body == 1 && isSegmentLetter(body) ? nil : rawWordEnds[body]
            }
            if Self.isWideCharacter(source, body) { return wideRunEnds[body] }
            let run = scan(from: body) { numbers.isRunSeparator(chars[$0]) }
            guard run > body, source.isDigit(run) else { return nil }
            return scan(from: run) { source.isDigit($0) || numbers.isRunSeparator(chars[$0]) }
        }
        return chars[digits] == "'" ? scan(from: digits + 1) { chars[$0].isASCIIDigit } : digits + 1
    }

    /// Space-grouping locales join `1 1` into one number, so `1 1/2` is not a mixed fraction there (fr `0xff 1 1/2` = cluster, 5,5).
    private func startsMixedFraction(_ i: Int) -> Bool {
        let whole = scan(from: i) { chars[$0].isASCIIDigit }
        let space = scan(from: whole) { source.classes[$0] == .whitespace }
        let numerator = scan(from: space) { chars[$0].isASCIIDigit }
        return whole > i && space > whole && numerator > space && numerator + 1 < count && chars[numerator] == "/" && chars[numerator + 1].isASCIIDigit
            && !numbers.groupsWithSpaces
    }

    private func endsGluedRun(_ i: Int) -> Bool {
        guard i < count, source.isDigit(i - 1) else { return false }
        if chars[i] == "#" {
            let after = scan(from: i) { chars[$0] == "#" }
            return after == count || !source.isLetter(after) && !source.isDigit(after)
        }
        let wide = source.classes[i] == .other && chars[i].unicodeScalars.first!.value >= 0x3000 || Self.wideSymbols.contains(chars[i])
        return wide && (!(i + 1 < count && source.isDigit(i + 1)) || closedWideOpens.contains(i))
    }

    private func isLetterBeforeTerminalDigits(_ suffix: Piece) -> Bool {
        guard suffix.kind == .letters, suffix.end - suffix.start >= 2, source.isLetter(suffix.start), chars[suffix.start].isASCII,
              chars[suffix.start] != "x", chars[suffix.start] != "X", (suffix.start + 1..<suffix.end).allSatisfy({ chars[$0].isASCIIDigit }),
              endsGluedRun(suffix.end) else { return false }
        return setup.claimedType(source.substring(suffix.start, suffix.start + 1)) == nil
    }

    /// A plain prefix that splits off a word glued to an integer stays in the cluster: `1zz2.5a` = cluster `1zz`, `2.5`, `a`.
    /// With an invalid body the body joins too (`1e3.5.5a` = cluster `1e3.5.5`, `a`); a lone `e` before a valid body does not
    /// (`1e3.5a` = `1`, `e`, `3.5`, `a`).
    private func plainPrefixClusterEnd(_ suffix: Piece) -> Int? {
        guard splits(suffix), let split = splitPoint(suffix.start, suffix.end), prefixFixture(suffix.start, split) == nil,
              MathFunction.named(source.substring(suffix.start, split)) == nil else { return nil }
        let body = numberBodyEnd(from: scan(from: split) { source.isDigit($0) }, limit: suffix.end)
        if numbers.value(source.string(split, body)) == nil { return gluedWordEnd(body) }
        return split - suffix.start == 1 && (chars[suffix.start] == "e" || chars[suffix.start] == "E") ? nil : split
    }

    private func number(_ start: Int, _ end: Int, value: Decimal?) -> Token {
        number(start, end, value: value.map(EvaluationResult.decimal))
    }

    private func number(_ start: Int, _ end: Int, value: EvaluationResult?, scalar: String? = nil) -> Token {
        var token = source.token(.number, .decimalNumber, start, end, value: value)
        if let scalar { token.metadata?.scalarSymbol = scalar }
        return token
    }

    private func scaled(_ mantissa: Decimal, _ power: Int) -> EvaluationResult {
        .decimal(mantissa * Decimal(sign: .plus, exponent: power, significand: 1))
    }

    /// Scientific notation: `e` or `E`, an optional sign, then exponent digits. Unsigned, a glued word or symbol cancels it (`5e3a`,
    /// `5e3!` are clusters); signed, it ends at the digits (`5e+0a`, `2E-5k`) unless a number character follows (`5e-3½`). A chain evaluates right to left. A chain whose first exponent
    /// is unsigned has at most two exponents and no later sign (`1e2e3`; `1e2e3e4` and `1e2e+3` are clusters).
    private func exponent(after end: Int) -> (end: Int, value: Decimal)? {
        var segments: [(negative: Bool, value: Decimal)] = []
        var marker = end
        var firstSigned = false
        while true {
            guard marker < count, chars[marker] == "e" || chars[marker] == "E" else { return nil }
            var j = marker + 1
            let negative = j < count && chars[j] == "-"
            let signed = j < count && (chars[j] == "+" || chars[j] == "-")
            if signed {
                // Where `e` is a conjunction (it: "and") a signed exponent never forms: `5e-3` = `5`, `e`, `-3`; `5e3` stays.
                guard segments.isEmpty || firstSigned, !setup.eIsConjunction else { return nil }
                firstSigned = true
                j += 1
            }
            guard j < count, chars[j].isASCIIDigit, let digits = exponentDigits(from: j) else { return nil }
            segments.append((negative, digits.value))
            j = digits.end
            if j < count, chars[j] == "e" || chars[j] == "E", startsExponentDigits(j + 1) {
                marker = j
                continue
            }
            // A fullwidth `：（）` cancels an unsigned exponent but not a radix literal: `1e3：` = `1`, `e`, `3`, `：`; `1e3（`; `0x1f：` stays.
            if cancelsExponent(j, signed: signed) || !signed && j < count && Self.wideSymbols.contains(chars[j]) { return nil }
            guard firstSigned || segments.count <= 2 else { return nil }
            var value: Decimal?
            for segment in segments.reversed() {
                value = value.map { Arithmetic.scientific(segment.value, exponent: $0) } ?? segment.value
                if segment.negative, let current = value { value = -current }
            }
            return value.map { (j, $0) }
        }
    }

    /// A later `e` continues an exponent chain only before digits, signed or not: `2e-3EB` = `2e-3`, unit `EB`; `1e2e3` chains.
    private func startsExponentDigits(_ j: Int) -> Bool {
        let digit = j < count && (chars[j] == "+" || chars[j] == "-") ? j + 1 : j
        return digit < count && chars[digit].isASCIIDigit
    }

    /// Anything glued after an unsigned exponent, or after a radix literal (`0x1f!` is a cluster), cancels it except standalone
    /// punctuation (`5e3%`, `5e3,`, `5e3^2`): letters (`5e3a`),
    /// other characters, currency and degree signs (`5e3!`, `5e3~`, `5e3$`, `5e3°`), apostrophes (`5e3'`), number characters (`5e3½`),
    /// `#` and wide characters (`5e3#`, `5e3中`). A signed exponent is cancelled only by number characters (`5e-3½` = `5`, `e`, `-`, `3½`).
    private func cancelsExponent(_ j: Int, signed: Bool) -> Bool {
        guard j < count else { return false }
        if signed { return source.classes[j] == .numberCharacter }
        return piece(at: j)?.kind == .letters || isOther(j) || Self.isApostrophe(chars[j]) || source.classes[j] == .numberCharacter || chars[j] == "#"
    }

    /// Exponent digits skip grouping separators, single or doubled, and take one decimal separator: `1e3,5` is 1e35 in en and 10^3.5 in de.
    /// After the decimal only `_` is skipped (`2e7.0_1` = 2e7.01). A grouping separator after the decimal, a second decimal, or a doubled
    /// decimal cancels the exponent; the decimal and `_` end it before a new number (`2e7._1` = `2e7`, `._1`).
    private func exponentDigits(from start: Int) -> (end: Int, value: Decimal)? {
        var j = start
        var integer = "", fraction: String?
        while j < count {
            if chars[j].isASCIIDigit {
                if fraction == nil { integer.append(chars[j]) } else { fraction?.append(chars[j]) }
                j += 1
                continue
            }
            var run = j
            while run < count, run - j < 3, chars[run] == "_" || numbers.isDecimal(chars[run]) || numbers.isGrouping(chars[run]) { run += 1 }
            guard run > j, run < count, chars[run].isASCIIDigit else { break }
            if fraction != nil {
                guard chars[j..<run].allSatisfy({ $0 == "_" }) else { break }
                j = run
                continue
            }
            if run - j == 2, numbers.isDecimal(chars[j]), chars[j + 1] == "_" { break }
            if run - j == 1, numbers.isDecimal(chars[j]) {
                fraction = ""
            } else if run - j > 2 || chars[j..<run].contains(where: numbers.isDecimal) {
                return nil
            }
            j = run
        }
        if j < count, numbers.isRunSeparator(chars[j]), fraction != nil || j + 1 < count && chars[j + 1].isASCIIDigit { return nil }
        return NumberSyntax.parse(integer, fraction ?? "").map { (j, $0) }
    }

    private func radixLiteral(_ piece: Piece) -> (subType: TokenSubType, value: EvaluationResult)? {
        // Stop at the first character no radix takes, before copying the piece: `0x1x0x1x…` stays linear.
        guard piece.kind == .letters, piece.end - piece.start > 1,
              (piece.start + 1..<piece.end).allSatisfy({ chars[$0] == "_" || chars[$0].isHexDigit }) else { return nil }
        let text = source.substring(piece.start, piece.end)
        guard let prefix = text.first else { return nil }
        let digits = text.dropFirst().filter { $0 != "_" }
        let (radix, subType): (Int, TokenSubType) = switch prefix {
        case "x": (16, .hexadecimalNumber)
        case "b": (2, .binaryNumber)
        case "o": (8, .octalNumber)
        default: (0, .notSpecified)
        }
        guard radix > 0, !digits.isEmpty, let value = UInt64(digits, radix: radix) else { return nil }
        let unsigned = UInt(value)
        return switch radix {
        case 16: (subType, .hex(unsigned))
        case 2: (subType, .binary(unsigned))
        default: (subType, .octal(unsigned))
        }
    }

    /// A superscript run is a power (`⁻`? then digits) after a power base, else a function name. Any other run (`²⁻`,
    /// an overflowing exponent) is a word: glued to an integer it forms a cluster. A word or an invalid number glued after the power
    /// clusters with its empty number (fr `2².5`, `2²1.5`).
    private mutating func lexSuperscripts(at start: Int) -> Int {
        let end = scan(from: start) { source.classes[$0] == .superscript }
        let range = source.range(start, end)
        let adjacent = tokens.last.flatMap { $0.range.upperBound == range.location ? $0 : nil }
        guard let exponent = Self.superscriptValue(chars[start..<end]) else {
            if end - start >= 2, let head = adjacent, head.is(.number, .decimalNumber), head.subtokens == nil, head.stringValue.allSatisfy(\.isASCIIDigit) {
                var clusterEnd = end
                if let word = piece(at: end), word.kind == .letters, !isSpecial(word), !splits(word) { clusterEnd = wordGroupEnd(from: word) }
                tokens.removeLast()
                tokens.append(source.token(.numberCluster, .numberHeadCluster, spanning: [head, source.token(.unidentified, start, clusterEnd)]))
                return clusterEnd
            } else {
                emit(.wordComment, start, end)
            }
            return end
        }
        // The stone word `st` takes no power: `5 st²` = 5 st, `²` a function name as after an ordinal suffix.
        guard let base = adjacent, Self.powerBases.contains(base.type) || base.is(.bracket, .closeBracket),
              !(base.type == .wordComment && base.stringValue.lowercased() == "st") else {
            emit(.functionName, start, end)
            return end
        }
        emit(.operator, .powerOperator, start, end)
        let power = Token(type: .number, subType: .decimalNumber, stringValue: "", range: Token.Range(location: range.upperBound, length: 0), metadata: TokenMetadata(value: .decimal(Decimal(exponent))))
        if startsNumber(end), case let extent = numberExtent(from: end), extent.doubled == nil, numbers.value(source.string(end, extent.end)) == nil {
            let restEnd = gluedWordEnd(extent.end, splitting: false)
            let rest = source.token(.unidentified, end, restEnd)
            tokens.append(Token(type: .numberCluster, subType: .numberHeadCluster, stringValue: rest.stringValue, range: power.range, subtokens: TokenList(tokens: [power, rest])))
            return restEnd
        }
        guard let word = piece(at: end), word.kind == .letters, !isSpecial(word), !splits(word), wordGroupEnd(from: word) - end >= 2 else {
            tokens.append(power)
            return end
        }
        let wordEnd = wordGroupEnd(from: word)
        let rest = source.token(.unidentified, end, wordEnd)
        tokens.append(Token(type: .numberCluster, subType: .numberHeadCluster, stringValue: rest.stringValue, range: power.range, subtokens: TokenList(tokens: [power, rest])))
        return wordEnd
    }

    private static func superscriptValue(_ run: ArraySlice<Character>) -> Int? {
        let digits = run.first == "\u{207B}" ? run.dropFirst() : run
        guard !digits.isEmpty else { return nil }
        var value = 0
        for character in digits {
            guard let digit = character.unicodeScalars.first?.superscriptValue else { return nil }
            let (shifted, overflow) = value.multipliedReportingOverflow(by: 10)
            let (next, carry) = shifted.addingReportingOverflow(digit)
            guard !overflow, !carry else { return nil }
            value = next
        }
        return run.first == "\u{207B}" ? -value : value
    }

    private static let powerBases: TokenTypes = [.number, .numberCluster, .wordComment, .customInternal]

    private static let runCharacters: Set<Character> = ["<", ">", "=", "!", "*", "&", "|", "^"]

    private func symbolRunEnd(_ i: Int) -> Int? {
        let end = symbolRunEnds[i]
        return end > i && !bangRuns[i] ? end : nil
    }

    private mutating func lexSymbolRun(_ start: Int, _ end: Int) {
        let run = Array(chars[start..<end])
        for (lower, upper) in Self.split(run) {
            let text = String(run[lower..<upper])
            let (from, to) = (start + lower, start + upper)
            if text == "&&" || text == "||" {
                let children = [from, from + 1].map { source.token(.operator, text == "&&" ? .bitwiseAndOperator : .bitwiseOrOperator, $0, $0 + 1) }
                emit(.operator, text == "&&" ? .logicalAndOperator : .logicalOrOperator, from, to, children: children)
            } else if let fixture = setup.fixture(Substring(text)) {
                emit(fixture.type, fixture.subType, from, to)
            } else {
                emit(.wordComment, from, to)
            }
        }
    }

    private static let pairs: [[Character]] = ["==", "!=", "<=", ">=", "=<", "=>", "=!", "<<", ">>", "**"].map(Array.init)
    private static let logicalPairs: [[Character]] = ["&&", "||"].map(Array.init)

    /// Splits a symbol run around the right-most occurrence of the first pair found, recursively. Each segment is searched in its own range
    /// of precomputed pair positions, so a run splits in O(n log n) without recursion. A `!` next to another `!` stays in its `!` run
    /// instead of pairing with `=`: `=!!` = `=`, `!!`; `!!=` = `!!`, `=`.
    private static func split(_ run: [Character]) -> [(Int, Int)] {
        let comparison = run.contains { $0 == "<" || $0 == ">" || $0 == "=" }
        let searched = pairs + (comparison ? logicalPairs : [])
        let positions = (searched + logicalPairs).map { pair in
            run.indices.dropLast().filter { k in
                run[k] == pair[0] && run[k + 1] == pair[1]
                    && !(pair == ["!", "="] && k > 0 && run[k - 1] == "!") && !(pair == ["=", "!"] && k + 2 < run.count && run[k + 2] == "!")
            }
        }
        var chosen: [Int] = []
        var segments = [0..<run.count]
        while let segment = segments.popLast() {
            guard segment.count >= 2 else { continue }
            var found: Int?
            for list in positions.prefix(searched.count) {
                if let position = lastPosition(in: list, segment) {
                    found = position
                    break
                }
            }
            if found == nil, !comparison {
                for list in positions.suffix(logicalPairs.count) {
                    if let position = firstPosition(in: list, segment) {
                        found = position
                        break
                    }
                }
            }
            guard let found else { continue }
            chosen.append(found)
            segments += [segment.lowerBound..<found, (found + 2)..<segment.upperBound]
        }
        let starts = Set(chosen)
        var parts: [(Int, Int)] = []
        var i = 0
        while i < run.count {
            if starts.contains(i) {
                parts.append((i, i + 2))
                i += 2
                continue
            }
            var j = i + 1
            if run[i] == "!" {
                while j < run.count, run[j] == "!", !starts.contains(j) { j += 1 }
            }
            parts.append((i, j))
            i = j
        }
        return parts
    }

    private static func lastPosition(in positions: [Int], _ segment: Range<Int>) -> Int? {
        var low = 0, high = positions.count
        while low < high {
            let mid = (low + high) / 2
            if positions[mid] <= segment.upperBound - 2 { low = mid + 1 } else { high = mid }
        }
        return low > 0 && positions[low - 1] >= segment.lowerBound ? positions[low - 1] : nil
    }

    private static func firstPosition(in positions: [Int], _ segment: Range<Int>) -> Int? {
        var low = 0, high = positions.count
        while low < high {
            let mid = (low + high) / 2
            if positions[mid] < segment.lowerBound { low = mid + 1 } else { high = mid }
        }
        return low < positions.count && positions[low] <= segment.upperBound - 2 ? positions[low] : nil
    }

    enum PieceKind {
        case letters
        case other
        case numeral
    }

    struct Piece {
        let kind: PieceKind
        let start: Int
        let end: Int
    }

    /// Other characters, plus currency and degree symbols, which group like other characters: `中$`, `$$`, `~$` are one word,
    /// `abc$` and `$ab` glue to non-special letters, `$a` and `per$` split at the special word, and digits after them start a number.
    /// Fullwidth `：（）` are other characters too when a run of them touches a wide other character (`中：`, `：中`, `中（`)
    /// or holds two or more of them (`Rent：：`, `：：5`, `：（`).
    /// `千` is a scalar after digits (`3千`, `5千kg`) but a word character after another wide character (`円千克`, `3中千`) and,
    /// outside zh, before one (`5千克` = `5`, `千克` in ja and ko, cluster `5千克` in en; zh `5千克` = 5,000 g).
    private func isOther(_ i: Int) -> Bool {
        guard i < count, source.classes[i] == .other || Self.isGluedSymbol(chars[i]) || wideGlue[i] || gluesThousand(i), chars[i] != "_" else { return false }
        return chars[i] != "!" || symbolRunEnd(i) == nil
    }

    private func piece(at i: Int) -> Piece? {
        guard i < count else { return nil }
        let c = chars[i]
        if source.isLetter(i) || c == "_" || source.isDigit(i) && !c.isASCIIDigit || c == "#" && startsHashWord(i) {
            return Piece(kind: .letters, start: i, end: lettersEnd(from: i))
        }
        if c == "#", let end = hashNumberWordEnd(i) ?? hashFractionWordEnd(i) ?? hashInvalidNumberEnd(i) {
            return Piece(kind: .letters, start: i, end: end)
        }
        if c == "#", joinsHash(hashRunEnds[i]) {
            return Piece(kind: .other, start: i, end: scan(from: i) { joinsHash($0) || chars[$0] == "#" })
        }
        if source.classes[i] == .numberCharacter {
            return Piece(kind: .numeral, start: i, end: numberCharacterEnd(i))
        }
        if c == "'", source.isLetter(i + 1) {
            return Piece(kind: .other, start: i, end: i + 1)
        }
        if c == "'", i + 1 < count, chars[i + 1] == "'" || isOther(i + 1) {
            return Piece(kind: .other, start: i, end: scan(from: i) { chars[$0] == "'" || isOther($0) })
        }
        if isOther(i) {
            return Piece(kind: .other, start: i, end: scan(from: i) { isOther($0) || chars[$0] == "#" || chars[$0] == "'" })
        }
        return nil
    }

    /// A number character absorbs digits and separator-digit runs; right after the character only a single separator or ASCII `'`
    /// joins: `½3..5`, `¾.5..5`, `¾'5` are one word; `¾..5`, `¾,,5`, `¾__5` end at `¾`.
    private func numberCharacterEnd(_ i: Int) -> Int {
        let isNumeral = { (k: Int) in source.isDigit(k) || source.classes[k] == .numberCharacter }
        var end = scan(from: i, while: isNumeral)
        while true {
            let body = numberBodyEnd(from: end, limit: count)
            if body > end, source.isDigit(end - 1) || separatorRunEnds[end] == end + 1 {
                end = scan(from: body, while: isNumeral)
            } else if end < count, chars[end] == "'", source.classes[end - 1] == .numberCharacter, source.isDigit(end + 1) {
                end = scan(from: end + 1, while: isNumeral)
            } else {
                return end
            }
        }
    }

    /// A claimed word after `#` that would make it a `hash` (ending in a digit) stays apart: `#x3` = `#`, `x3` once declared.
    private func startsHashWord(_ i: Int) -> Bool {
        let end = hashRunEnds[i]
        guard source.isLetter(end) || end < count && chars[end] == "_" else { return false }
        let wordEnd = lettersEnd(from: end)
        return !(source.isDigit(wordEnd - 1) && setup.claimedType(source.substring(end, wordEnd)) != nil)
    }

    /// `#`, an integer, then a letter word that does not end in a digit is one word: `#1a`, `#12ab`, `#1st`, `#0x1F`, `#1abc$`.
    /// An apostrophe after the integer glues whatever word follows: `#1'`, `#1''`, `#1'a`, `#1'5` (a `hash`, as it ends in a digit).
    /// `#12`, `#1ab5`, `#1.5a`, `#1中`, and words ending in `#` (`#0a#`, `#1e#`, `#1a#$`, `#1zz#中`) stay `#` and a number.
    /// The word can run into another `#` word (`#1ab##1ab`), so ends are memoized from the right before the first lookup:
    /// a chain of `#1a##1a##…` then costs one pass and no recursion.
    private func hashNumberWordEnd(_ i: Int) -> Int? {
        if memo.hashNumberWordsFrom > i {
            for p in stride(from: min(memo.hashNumberWordsFrom, count) - 1, through: i, by: -1) where chars[p] == "#" {
                memo.hashNumberWordsFrom = p + 1
                memo.hashNumberWordEnds[p] = unmemoizedHashNumberWordEnd(p)
            }
            memo.hashNumberWordsFrom = i
        }
        return memo.hashNumberWordEnds[i]
    }

    private func unmemoizedHashNumberWordEnd(_ i: Int) -> Int? {
        let run = hashRunEnds[i]
        guard run < count, chars[run].isASCIIDigit else { return nil }
        let digits = scan(from: run) { chars[$0].isASCIIDigit || chars[$0] == "\u{2019}" && $0 + 1 < count && chars[$0 + 1].isASCIIDigit }
        if digits < count, Self.isApostrophe(chars[digits]), !(numbers.isSeparator(chars[digits]) && source.isDigit(digits + 1)), !hashEndedRuns[run] {
            let end = scan(from: digits) { source.isLetter($0) || source.isDigit($0) || chars[$0] == "_" || Self.isApostrophe(chars[$0]) }
            guard source.isDigit(end - 1), let pair = apostrophePairBeforeDigit(digits, end) else { return end }
            return pair == digits ? nil : scan(from: pair) { Self.isApostrophe(chars[$0]) }
        }
        guard source.isLetter(digits) || digits < count && chars[digits] == "_", !hashEndedRuns[run] else { return nil }
        var end = lettersEnd(from: digits)
        while let next = piece(at: end), next.kind != .numeral {
            end = next.end
        }
        return source.isDigit(end - 1) || chars[end - 1] == "#" || end < count && chars[end] == "#" ? nil : end
    }

    /// Two or more apostrophes before a digit end a hash word that ends in a digit: right after the first digits the `#` stands
    /// alone (`#1''5` = `#`, `1''`, `5`), later the word ends after them (`#1'5''6` = `#1'5''`, `6`). `#1'5`, `#1''5a` stay whole.
    private func apostrophePairBeforeDigit(_ start: Int, _ end: Int) -> Int? {
        var i = start
        while i < end {
            let run = scan(from: i) { $0 < end && Self.isApostrophe(chars[$0]) }
            if run - i >= 2, run < end, source.isDigit(run) { return i }
            i = max(run, i + 1)
        }
        return nil
    }

    /// `#` and an integer too long for a decimal (167 digits or more) is one `hash`.
    private func hashInvalidNumberEnd(_ i: Int) -> Int? {
        let run = hashRunEnds[i]
        guard run < count, chars[run].isASCIIDigit else { return nil }
        let digits = scan(from: run) { chars[$0].isASCIIDigit }
        guard numberExtent(from: run).end == digits, NumberSyntax.parse(source.substring(run, digits), "") == nil else { return nil }
        return digits
    }

    /// `#`, a vulgar fraction, then more word characters is one word: `#⅓3`, `#⅗⅗` (`hash`), `#⅖k`, `#¾.ab` (word comment).
    /// A fraction body with a decimal or grouping separator is a `hash` with the non-special word glued to it: `#¾.5zz`, `#¾3.5`;
    /// `#¾.5k` = `#¾.5`, `k`. `#½`, `#¾..5`, `#¾__5` stay `#` and `¾`.
    /// The glued word can be another such word (`#¾.5#¾.5…` is one `hash`), so ends are memoized from the right before the
    /// first lookup, as for hash-number words.
    private func hashFractionWordEnd(_ i: Int) -> Int? {
        if memo.hashFractionWordsFrom > i {
            for p in stride(from: min(memo.hashFractionWordsFrom, count) - 1, through: i, by: -1) where chars[p] == "#" {
                memo.hashFractionWordsFrom = p + 1
                memo.hashFractionWordEnds[p] = unmemoizedHashFractionWordEnd(p)
            }
            memo.hashFractionWordsFrom = i
        }
        return memo.hashFractionWordEnds[i]
    }

    private func unmemoizedHashFractionWordEnd(_ i: Int) -> Int? {
        let run = hashRunEnds[i]
        guard run + 1 < count, source.classes[run] == .numberCharacter else { return nil }
        let body = numberCharacterEnd(run)
        if holdsPoint(run + 1, body) {
            return gluedWordEnd(body)
        }
        let isWordCharacter = { (k: Int) in
            source.isLetter(k) || source.isDigit(k) || k < count && (source.classes[k] == .numberCharacter || chars[k] == "_" && !(k + 1 < count && chars[k + 1] == "_"))
                || k < count && chars[k] == "." && source.isLetter(k + 1)
        }
        guard isWordCharacter(run + 1) else { return nil }
        return scan(from: run + 1, while: isWordCharacter)
    }

    /// A `#` word is a `hash` when an other character follows the `#` run (`#中`, `#€`) or it ends in a number, other characters
    /// after it aside (`#tag1`, `#ab½`, `#a1!`, `#a1$`); else a word comment (`#a!`, `#a1’`).
    private func isHashWord(_ start: Int, _ end: Int) -> Bool {
        let run = hashRunEnds[start]
        let last = (run..<end).last { !isOther($0) || Self.isApostrophe(chars[$0]) || chars[$0].unicodeScalars.first!.value >= 0x3000 }.map { $0 + 1 } ?? run
        return isOther(run) || end - run == 1 && joinsHash(run) || !chars[run].isASCIIDigit && last > run && (source.isDigit(last - 1) || source.classes[last - 1] == .numberCharacter)
            || chars[run].isASCIIDigit && (source.isDigit(end - 1) || Self.isApostrophe(chars[end - 1]) && source.isDigit(end)) || closesWithHash(start, run)
            || source.classes[run] == .numberCharacter && holdsPoint(run + 1, numberCharacterEnd(run))
    }

    /// A `#` word whose letters end in another `#` run is a `hash` unless `_` follows: `#zz#`, `#zz_#`, `#zz#$`, `#zz#中zz`;
    /// not `#zz#zz`, `#zz##zz`, `#zz#_`.
    private func closesWithHash(_ start: Int, _ run: Int) -> Bool {
        guard run < count, source.isLetter(run) || chars[run] == "_" else { return false }
        let end = lettersEnd(from: start)
        return end - 1 > run && chars[end - 1] == "#" && (end == count || chars[end] != "_")
    }

    private func joinsHash(_ i: Int) -> Bool {
        isOther(i) || !source.isASCII && i < count && Self.unnumberedFractions.contains(chars[i])
    }

    /// Word end from `start`. Past the first two characters the scan depends on `start` only through whether the word is
    /// internal (`__`) and whether it kept an apostrophe-digit boundary, so every position it passes is memoized under those
    /// two bits and repeated scans of one long word stay linear. A `__` word ends before an apostrophe run between digits when
    /// the word ends in a digit: `__8''5` = `__8`, `''`, `5`; `__8''5a` stays one word. A `#` run inside the word goes on before a letter, and before
    /// a digit unless the word, number bodies included, ends in `#`: `zz##1zz` is one word, `zz#1zz#` is `zz#` and `1zz#`.
    private func lettersEnd(from start: Int) -> Int {
        if !source.isASCII, chars[start] == "\u{03C0}", start + 1 == count || chars[start + 1] == "\u{03C0}" || !(source.isLetter(start + 1) && !chars[start + 1].isASCII) {
            return start + 1
        }
        let isInternal = start + 1 < count && chars[start] == "_" && chars[start + 1] == "_"
        var j = isInternal ? start + 2 : hashRunEnds[start]
        var keptBoundary = false
        let key = { (position: Int) in position * 4 + (isInternal ? 2 : 0) + (keptBoundary ? 1 : 0) }
        var visited: [Int] = []
        var end: Int?
        while j < count {
            // From the third character on the end could be noted; short words end before the notes would pay.
            if j >= start + 16 {
                if let known = memo.wordEnds[key(j)] {
                    end = known
                    break
                }
                visited.append(key(j))
            }
            let c = chars[j]
            let body = !isInternal && source.isDigit(j - 1) && numbers.isRunSeparator(c) && !(Self.isApostrophe(c) && separatorRunEnds[j] == j + 1) ? numberBodyEnd(from: j, limit: count) : j
            if isInternal, c == "'" || numbers.isSeparator(c), source.isDigit(j - 1), source.isDigit(j + 1) {
                if Self.isApostrophe(c), !keptBoundary {
                    guard !digitsEndWord(j + 1, inInternal: true) else { break }
                    keptBoundary = true
                }
                j += 1
            } else if body > j {
                j = body
            } else if source.isDigit(j) {
                if j > start, Self.isApostrophe(chars[j - 1]), !keptBoundary {
                    let run = (start..<j).last { !Self.isApostrophe(chars[$0]) }.map { $0 + 1 } ?? start
                    if isInternal, source.isDigit(run - 1), source.isDigit(rawWordEnds[j] - 1) {
                        end = run
                        break
                    }
                    guard !digitsEndWord(j) else { break }
                    keptBoundary = true
                }
                j += 1
            } else if source.isLetter(j) || c == "_" || Self.isApostrophe(c) {
                j += 1
            } else if c == ".", source.isLetter(j + 1) {
                j += 1
            } else if c == "\u{FF1A}" || c == "\u{FF08}" && !closedWideOpens.contains(j), source.isDigit(j - 1), let tail = colonTailEnd(j) {
                j = tail
            } else if c == "#", case let run = hashRunEnds[j], source.isLetter(run) || source.isDigit(run) && !hashEndedRuns[j] {
                j = run
            } else if c == "#", source.isLetter(j - 1) || chars[j - 1] == "_" || Self.isApostrophe(chars[j - 1]),
                      j - start >= 2 && !isTimesRun(start, j) || !isSpecial(Piece(kind: .letters, start: start, end: j)) {
                end = hashRunEnds[j]
                break
            } else {
                break
            }
        }
        let result = end ?? j
        for position in visited {
            memo.wordEnds[position] = result
        }
        return result
    }

    /// A fullwidth `：` run, or an unclosed `（`, between a digit and digits that end the word stays in it: `zz1：5`, `x1：5`, `zz1：：5`,
    /// `zz1：.5`, `zz1（5`; `1e3（5）` splits before the pair.
    /// `zz1：5a` and `zz1：` end before the colon.
    private func colonTailEnd(_ i: Int) -> Int? {
        let end = scan(from: i) { $0 == i || chars[$0] == "\u{FF1A}" || source.isDigit($0) || numbers.isRunSeparator(chars[$0]) && source.isDigit($0 + 1) }
        guard source.isDigit(end - 1), !source.isLetter(end), end == count || chars[end] != "_" && chars[end] != "#" else { return nil }
        return end
    }

    private static func isApostrophe(_ c: Character) -> Bool {
        c.isASCII ? c == "'" : c == "\u{2019}"
    }

    private static func isGluedSymbol(_ c: Character) -> Bool {
        c.isASCII ? c == "$" : gluedSymbols.contains(c)
    }

    private static let gluedSymbols: Set<Character> = ["$", "\u{00A3}", "\u{00A5}", "\u{20A9}", "\u{20AC}", "\u{20B9}", "\u{20BA}", "\u{20BD}", "\u{20BF}", "\u{4E30}", "\u{FDFC}",
                                                        "\u{00B0}", "\u{00BA}", "\u{2032}", "\u{2033}", "\u{2103}", "\u{2109}", "\u{2127}"]

    private func isSpecial(_ piece: Piece) -> Bool {
        guard piece.kind != .numeral else { return false }
        if isTimesRun(piece.start, piece.end) { return true }
        let text = source.substring(piece.start, piece.end)
        if text.hasPrefix("__") || claimedType(piece.start, piece.end) != nil || MathFunction.named(text) != nil { return true }
        guard setup.fitsWord(piece.end - piece.start) else { return false }
        return fixture(piece.start, piece.end) != nil || setup.numberWord(text) != nil || setup.scalar(String(text)) != nil
            || isDateWordBesideWide(piece, text)
    }

    /// A month or weekday name is identified before unidentified lexemes join, so where it breaks from a wide character it stays apart:
    /// `March도` = `March`, `도`; `Mondayテ`, zh `March中`, `도March`; `kg도`, `Sept도` stay one word.
    private func isDateWordBesideWide(_ piece: Piece, _ text: Substring) -> Bool {
        piece.kind == .letters && (Self.isWideCharacter(source, piece.end) || Self.isWideCharacter(source, piece.start - 1))
            && (setup.isMonth(String(text)) || setup.isWeekday(String(text)))
    }

    /// A word with a prefix glued to digits splits (`x3`, `pi2`, `sqrt2`, `x2x`) unless an other symbol is glued after it:
    /// `x3!`, `pi2~`, `x3.5…`, `x2x[` are one word; currency, degree and wide characters do not count (`x3$`, `x3中` split),
    /// and a word glued after a number still splits (`2x3!` = `2`, `x`, `3`, `!`).
    private func splits(_ piece: Piece) -> Bool {
        let letters = scan(from: piece.start) { $0 < piece.end && (source.isLetter($0) || chars[$0] == "_") }
        guard piece.kind == .letters, letters > piece.start, letters < piece.end, source.isDigit(letters) else { return false }
        let text = source.substring(piece.start, piece.end)
        let followsNumber = piece.start > 0 && (source.isDigit(piece.start - 1) || source.classes[piece.start - 1] == .numberCharacter)
        return piece.kind == .letters && claimedType(piece.start, piece.end) == nil && MathFunction.named(text) == nil && (followsNumber || !gluesSymbol(piece.end))
            && splitPoint(piece.start, piece.end) != nil
    }

    private func gluesSymbol(_ i: Int) -> Bool {
        isOther(i) && !Self.isGluedSymbol(chars[i]) && !wideGlue[i] && chars[i].unicodeScalars.first!.value < 0x3000
    }

    /// An operator, constant or declared-variable prefix glued to digits splits off (`x3`, `pi2`, `ab5`) when the rest after the number
    /// body is empty or starts with `.`; a constant with a rest becomes a word comment (`pi2.5a`). Otherwise it splits when the rest is
    /// claimed by a later stage, or is a variable after a variable (`k5k`; `x3x3` stays one word with `x3` declared); else not when the word ends in a digit
    /// (`x3x4`, `x1,000x2`) or the rest starts with an apostrophe (`x3.5'`); else when the rest is `x` after an operator or variable
    /// and plain digits (`x3x`, not `x3_5x`), or the body holds a decimal or grouping separator (`x3.5a`, not `x3_5a`).
    /// A word glued after a digit also splits when its rest splits (`3x4x2`). Decisions depend only on position and word end, so they
    /// are memoized and chains stay linear.
    private func splitPoint(_ start: Int, _ end: Int) -> Int? {
        let key = { $0 * (count + 1) + end }
        var links: [(position: Int, fallback: Bool)] = []
        var position = start
        var result = false
        while true {
            if let known = memo.splits[key(position)] {
                result = known
                break
            }
            let letters = scan(from: position) { $0 < end && (source.isLetter($0) || chars[$0] == "_") }
            guard letters > position, letters < end, source.isDigit(letters) else { break }
            let name = source.substring(position, letters)
            let prefix = prefixFixture(position, letters)
            let digits = scan(from: letters) { source.isDigit($0) && $0 < end }
            let body = numberBodyEnd(from: digits, limit: end)
            let wordRest = !source.isDigit(end - 1) && body < end && !Self.isApostrophe(chars[body])
            // Not after the day of a dashed date: `2025-03-03T10:00` keeps `T10` whole, so `03` stays the day and not `03T` (3 tonnes). ja
            // `5h3` splits (`5h`, 3).
            let afterDashedDay = start >= 3 && source.isDigit(start - 1) && source.isDigit(start - 2) && chars[start - 3] == "-"
            if position == start, !afterDashedDay, prefix?.type != .variable, MathFunction.named(name) == nil, numberBodyEnd(from: digits, limit: end) == end,
               prefix == nil || prefix?.type == .statisticType, isUnitPrefix(name),
               numbers.value(source.string(letters, end)) != nil {
                links.append((position, true))
                result = true
                break
            }
            if position == start, !afterDashedDay, prefix?.type != .variable,
               setup.isUnit(String(name)) && body == digits && !setup.isUnit(source.string(position, body)) && body < end && isUnitOrTimes(source.substring(body, end))
                || unitChain(start, end) != nil {
                links.append((position, true))
                result = true
                break
            }
            guard MathFunction.named(name) != nil || prefix.map({ $0.type == .operator || $0.type == .number || $0.type == .variable }) == true else {
                if position == start, wordRest, chars[body] != ".", holdsPoint(digits, body), !(body..<end).contains(where: { Self.isApostrophe(chars[$0]) }) {
                    links.append((position, true))
                }
                break
            }
            if position == start, !isTimesRun(position, letters), exponentBodyEnd(body, end) != nil {
                let valid = numbers.value(source.string(letters, body)) != nil
                links.append((position, valid))
                result = valid
                break
            }
            if body == end || chars[body] == "." && (!source.isLetter(body + 1) || source.isDigit(end - 1)) {
                let valid = numbers.value(source.string(letters, body)) != nil
                links.append((position, valid))
                result = valid
                break
            }
            let rest = source.substring(body, end)
            let fallback = setup.claimedType(rest).map { $0.type != .variable || prefix?.type == .variable } ?? false
                || wordRest && (prefix.map { $0.type == .operator || $0.type == .variable } == true && (rest == "x" || rest == "X" || source.isDigit(position - 1) && isTimesRun(body, end)) && body == digits
                    || holdsPoint(digits, body))
            links.append((position, fallback))
            guard source.isDigit(position - 1), letters - position == 1 && chars[position] == "x" || isTimesRun(position, letters), chars[body] == "x" else { break }
            position = body
        }
        for link in links.reversed() {
            result = result || link.fallback
            memo.splits[key(link.position)] = result
        }
        return memo.splits[key(start)] == true ? scan(from: start) { $0 < end && (source.isLetter($0) || chars[$0] == "_") } : nil
    }

    /// A unit name before the digits that end the word splits off: `h1`, `kg1`, `hr1`, `Kg1`, `T1` = unit, number; a single upper-case
    /// letter other than `T` stays (`H1`, `M1`), as do `d1`, `abc1`.
    private func isUnitPrefix(_ name: Substring) -> Bool {
        guard setup.isUnit(String(name)) else { return false }
        return name.count != 1 || name != name.uppercased() || name == "T"
    }

    /// A word of unit names and integers in turn, two units or more, splits into its parts: `kg7kg7kg` = `kg`, 7 kg, 7 kg; `in7in` = `in`,
    /// 7 inches; `kg7kg7` = `kg`, 7 kg, 7; `USD7USD` = $7 as `USD7`, `USD` (a currency without a rate is no unit: `XAU7XAU` stays whole). A
    /// name glued to its digits that is a unit is one part after the first (`kg7km3` = `kg`, 7 km³; `kg7km37` = `kg`, 7 km, 37; `km3km`
    /// stays whole). Any other part keeps the word whole (`kg7abc7kg`, `kg7kg7x`, `kg7.5kg7kg`), as does a currency or degree sign glued on
    /// either side, or `'`, `~`, `!`, `[`, `{` before it or a grouping comma after it (`$kg7kg7kg`, `kg7kg7kg€`, `!kg7kg7kg`,
    /// `kg7kg7kg,5`). A currency's number takes a final scalar letter (`USD12K` = $12,000.00, `EUR5M` = €5M; `kg12K` = 12 K). With units
    /// off the word stays whole (`kg7kg7kg` is none).
    private func unitChain(_ start: Int, _ end: Int) -> [(range: Range<Int>, isNumber: Bool)]? {
        guard setup.readsUnits, start == 0 || !Self.isGluedSymbol(chars[start - 1]) && !"'~![{".contains(chars[start - 1]),
              end == chars.count || !Self.isGluedSymbol(chars[end]) && !(chars[end] == "," && source.isDigit(end + 1)) else { return nil }
        let firstLetters = scan(from: start) { $0 < end && source.isLetter($0) }
        let firstDigits = scan(from: firstLetters) { $0 < end && chars[$0].isASCIIDigit }
        guard firstDigits > firstLetters, source.isLetter(firstDigits), firstDigits < end, !setup.isUnit(source.string(start, firstDigits)) else { return nil }
        if setup.isCurrency(source.string(start, firstLetters)), end - firstDigits == 1, setup.scalar(source.string(firstDigits, end)) != nil { return nil }
        var parts: [(range: Range<Int>, isNumber: Bool)] = []
        var i = start
        while i < end {
            let letters = scan(from: i) { $0 < end && source.isLetter($0) }
            let digits = scan(from: letters) { $0 < end && chars[$0].isASCIIDigit }
            guard letters > i, setup.claimedType(source.substring(i, letters)) == nil else { return nil }
            if i > start, digits > letters, setup.isUnit(source.string(i, digits)) {
                parts.append((i..<digits, false))
            } else {
                let name = source.string(i, letters)
                guard setup.isUnit(name) || setup.isCurrency(name) else { return nil }
                parts.append((i..<letters, false))
                if digits > letters { parts.append((letters..<digits, true)) }
            }
            i = digits
        }
        return parts.count(where: { !$0.isNumber }) >= 2 && parts.contains(where: \.isNumber) ? parts : nil
    }

    /// A unit part is a word for the units stage, a statistic word aside (`min7kg` = `min`, 7 kg). A number is unspecified, except before a
    /// final one-letter unit after one number (`kg7m`, `h7h`).
    private mutating func emitUnitChain(_ parts: [(range: Range<Int>, isNumber: Bool)]) {
        let decimal = parts.count == 3 && parts[2].range.count == 1
        for part in parts {
            if part.isNumber {
                tokens.append(source.token(.number, decimal ? .decimalNumber : .notSpecified, part.range.lowerBound, part.range.upperBound,
                                           value: numbers.value(source.string(part.range.lowerBound, part.range.upperBound)).map(EvaluationResult.decimal)))
            } else if setup.fixture(source.substring(part.range.lowerBound, part.range.upperBound))?.type == .statisticType {
                emitWord(part.range.lowerBound, part.range.upperBound)
            } else {
                emit(.wordComment, part.range.lowerBound, part.range.upperBound)
            }
        }
    }

    /// A unit name before an integer splits off when a unit or `x` follows the integer: `kg7kg` = `kg`, 7 kg; `in7x` = `in`, 7x.
    /// Other letters keep the word whole (`kg7y`, `kg7k`, `kg7kgs`).
    private func isUnitOrTimes(_ rest: Substring) -> Bool {
        rest == "x" || rest == "X" || setup.isUnit(String(rest))
    }

    /// One unsigned exponent without a decimal that ends the word, or ends it before a final `.`, belongs to the number body
    /// after a prefix: `x4e4`, `x4e4,5`, `x4e4.`, `pi4e4` split; `x4e4.5`, `x4e4a`, `x4e4e4` do not. Only at the start of the word
    /// and not after an `x` run: `3x4e3` splits; `3x4x2e3` and `2xx7E8` stay one word.
    private func exponentBodyEnd(_ body: Int, _ end: Int) -> Int? {
        guard body + 1 < end, chars[body] == "e" || chars[body] == "E", chars[body + 1].isASCIIDigit, let (exponentEnd, _) = exponent(after: body),
              exponentEnd <= end, !chars[body + 1..<exponentEnd].contains(where: { numbers.isDecimal($0) || $0 == "e" || $0 == "E" }) else { return nil }
        return exponentEnd == end || chars[exponentEnd] == "." && exponentEnd + 1 == end ? exponentEnd : nil
    }

    /// A declared variable, operator or constant at the start of a word glued to digits: `ab5` = `ab`, `5` once `ab` is declared.
    private func prefixFixture(_ start: Int, _ end: Int) -> Fixture? {
        let text = source.substring(start, end)
        if setup.claimedType(text) == nil, isTimesRun(start, end) { return Self.times }
        return setup.claimedType(text) ?? (setup.fitsWord(end - start) ? setup.fixture(text) : nil)
    }

    private static let times = Fixture(.operator, .multiplicationOperator)

    /// Two or more `x` right after a number are as many `x` operators wherever one `x` would be: `2xx` = 2, `x`, `x`;
    /// `5xx5` = 5, `x`, `x`, 5; `5xx5a` and `2xx_` stay clusters like `5x5a` and `2x_`.
    private func isTimesRun(_ start: Int, _ end: Int) -> Bool {
        end - start >= 2 && start > 0 && (source.isDigit(start - 1) || source.classes[start - 1] == .numberCharacter)
            && chars[start..<end].allSatisfy { $0 == "x" }
    }

    /// A single locale decimal or grouping separator in a number body splits a prefix off (`x3.5a`, `x1,000a`); `_`, apostrophes,
    /// doubled separators and separators the locale does not use do not (`x3_5a`, `x1’000a`, `in0,,939timesfive`, ru `537E1.7k`).
    private func holdsPoint(_ start: Int, _ end: Int) -> Bool {
        (start..<end).contains { (numbers.isDecimal(chars[$0]) || numbers.isGrouping(chars[$0])) && !Self.isApostrophe(chars[$0])
            && separatorRunEnds[$0] == $0 + 1 && !numbers.isRunSeparator(chars[$0 - 1]) }
    }

    /// Letters with no one-letter fixture or scalar in them (`e`, `qq`, `one`): before a number with a separator and a rest they split off
    /// as a word comment (`e5.7a` = `e`, `5.7`, `a`). Prefixes such as `ab`, `th` or `kg` split per letter (`5hk1#` = `5h`, `k`).
    private func isPlainPrefix(_ start: Int, _ end: Int) -> Bool {
        (start..<end).allSatisfy { !isSegmentLetter($0) && setup.claimedType(source.substring($0, $0 + 1)) == nil }
    }

    /// Separator runs that stay between digits: one joining separator, or a pair that keeps a cluster (`1’,5`); three or more never.
    private func numberBodyEnd(from start: Int, limit: Int) -> Int {
        var j = start
        while j < limit {
            let run = min(separatorRunEnds[j], limit)
            guard run > j, run < limit, source.isDigit(run) else { return j }
            let digits = scan(from: run) { source.isDigit($0) && $0 < limit }
            switch run - j {
            case 1: guard numbers.joins(chars[j], digitsAfter: digits - run) else { return j }
            case 2: guard numbers.doubledSeparatorClusters(chars[j], chars[j + 1]) else { return j }
            default: return j
            }
            j = digits
        }
        return j
    }

    /// The group end depends only on the position and the previous piece kind, so every state a scan passes is memoized:
    /// the right-to-left warm-up of `#` words starts a scan at each `#`, and unmemoized scans would make it quadratic.
    /// Whether the character before `i` is a wide character or part of a fullwidth symbol run.
    private func endsWide(_ i: Int) -> Bool {
        i > 0 && (wideGlue[i - 1] || source.classes[i - 1] == .other && chars[i - 1].unicodeScalars.first!.value >= 0x3000)
    }

    private func wordGroupEnd(from first: Piece) -> Int {
        var end = first.end
        var previous = first.kind
        var visited: [Int] = []
        while true {
            let key = end * 3 + (previous == .letters ? 0 : previous == .other ? 1 : 2)
            if let known = memo.groupEnds[key] {
                end = known
                break
            }
            visited.append(key)
            guard let next = piece(at: end), previous == .numeral || piece(at: next.end)?.kind == .numeral || !isSpecial(next) && !splits(next)
                    || previous == .other && endsWide(end) && splits(next) else { break }
            end = next.end
            previous = next.kind
        }
        for key in visited { memo.groupEnds[key] = end }
        return end
    }

    /// Whether `piece` is ascii letters alone between spaces: nothing around it can split, join or scale it.
    private func isPlainWord(_ piece: Piece) -> Bool {
        source.isASCII && (piece.start == 0 || source.classes[piece.start - 1] == .whitespace)
            && (piece.end == count || source.classes[piece.end] == .whitespace)
            && source.classes[piece.start..<piece.end].allSatisfy { $0 == .letter }
    }

    private mutating func lexWord(at start: Int, _ first: Piece) -> Int {
        if isPlainWord(first) {
            emitWord(first.start, first.end)
            return first.end
        }
        // A word of letters and digits glued to `!=` keeps the `!` whole, before a claimed prefix splits it: `r1!=8` with `r` declared.
        if case let raw = rawWordEnds[start], raw < count, chars[raw] == "!", source.isLetter(start),
           (start..<raw).allSatisfy({ source.isLetter($0) || chars[$0].isASCIIDigit }), gluesBang(start, raw) {
            emit(.wordComment, start, raw + 1)
            return raw + 1
        }
        var groupStart: Int?
        var groupKind: PieceKind?
        var previous: PieceKind?
        var i = start
        while let piece = i == start ? first : piece(at: i) {
            defer { previous = piece.kind }
            if groupStart != nil, groupKind == .numeral || groupKind == .other && piece.kind == .numeral {
                flush(&groupStart, i)
            }
            if groupStart == nil, let end = scientificFraction(piece) {
                return end
            }
            if groupStart == nil, let scaled = scaledFraction(piece) {
                tokens.append(scaled.token)
                return scaled.end
            }
            if groupStart == nil, let end = wideTailWordEnd(piece) {
                emit(.wordComment, piece.start, end)
                return end
            }
            if groupStart == nil, let segments = hashTerminatedSegments(piece) {
                for (from, to, isNumber) in segments {
                    // Before a wide character the last number lexes on its own, so it clusters with a glued wide word: `x2上海`.
                    if isNumber, to == piece.end, splitsBeforeWide(piece.end) { return from }
                    if isNumber {
                        tokens.append(number(from, to, value: numbers.value(source.string(from, to))))
                    } else {
                        emitLetterSegments(from, to)
                    }
                }
                return piece.end
            }
            if groupStart == nil, let pi = piSplit(piece) {
                emitWord(piece.start, pi)
                return pi
            }
            let gluedToNumeral = chars[piece.start] != "\u{03C0}" && (previous == .numeral && groupStart != nil || self.piece(at: piece.end)?.kind == .numeral)
            // A fullwidth symbol run or wide character takes a glued prefix-and-digits word whole: `：）（x1e3`, `：：pi2`, `中x1`
            // (`：：x` keeps `x` apart).
            let afterWideRun = groupStart != nil && groupKind == .other && endsWide(i)
            if !gluedToNumeral, !afterWideRun, splits(piece), let split = splitPoint(piece.start, piece.end) {
                flush(&groupStart, i)
                if let parts = unitChain(piece.start, piece.end) {
                    emitUnitChain(parts)
                    return piece.end
                }
                let body = numberBodyEnd(from: scan(from: split) { source.isDigit($0) }, limit: piece.end)
                let name = source.substring(piece.start, split)
                let prefix = prefixFixture(piece.start, split)
                if prefix == nil && MathFunction.named(name) == nil || body < piece.end && chars[body] != "." && prefix?.type == .number && exponentBodyEnd(body, piece.end) == nil {
                    guard numbers.value(source.string(split, body)) != nil else {
                        emit(.wordComment, piece.start, body)
                        return body
                    }
                    // Letters before a separated number and a rest split at scalar and one-letter vocabulary letters, as
                    // before `#` (`zab1.5k` = `z`, `a`, `b`, 1.5k; `GBP1.5mn` = `G`, `B`, `P`, 1.5mn); plain letters stay one word.
                    if !setup.isCurrency(String(name)), BaseLexemes.splitsPerCharacter(chars, piece.start, piece.end, zh: setup.isZh(chars, piece.start, piece.end)) { emitLetterSegments(piece.start, split) } else { emit(.wordComment, piece.start, split) }
                } else if BaseLexemes.splitsPerCharacter(chars, piece.start, piece.end, zh: setup.isZh(chars, piece.start, piece.end)) {
                    // Before a separated number and a rest a vocabulary word is letters like any other (`mod2.5a` = `m`, `od`;
                    // `as3,540mod` = `a`, `s`; `the2.5a` = `t`, `he`); the unit pass joins units again (`ms`, `min`; `km` = `k`, `m`).
                    emitLetterSegments(piece.start, split)
                } else {
                    emitWord(piece.start, split, splitPrefix: true)
                }
                guard (split..<body).contains(where: { numbers.isRunSeparator(chars[$0]) && numbers.isRunSeparator(chars[$0 + 1]) }) else { return split }
                tokens.append(number(split, body, value: numbers.value(source.string(split, body))))
                return body
            }
            // zh keeps a Han fixture glued after letters: `kyat直到`, `abc作为` are one word for the suffix splitter.
            let hanAfterLetters = piece.kind == .other && groupStart != nil && groupKind == .letters
                && (piece.start..<piece.end).allSatisfy { Self.isHan(chars[$0]) } && !setup.singleSymbolGlues
            if !gluedToNumeral, !hanAfterLetters, isSpecial(piece) {
                flush(&groupStart, i)
                emitWord(piece.start, piece.end)
            } else if groupStart == nil {
                groupStart = piece.start
                groupKind = piece.kind
            }
            i = piece.end
        }
        if let start = groupStart, groupKind == .letters, gluesBang(start, i) {
            emit(.wordComment, start, i + 1)
            return i + 1
        }
        if let start = groupStart, groupKind != .numeral, i < count, !chars[i].isASCIIDigit || groupKind == .other, startsNumber(i) {
            let extent = numberExtent(from: i)
            // A number character after the number makes it invalid too: `日1.5½원` is one word.
            let numberCharacterFollows = groupKind == .other && extent.end < count && source.classes[extent.end] == .numberCharacter
            if extent.doubled == nil, numbers.value(source.string(i, extent.end)) == nil || numberCharacterFollows {
                let end = gluedWordEnd(scan(from: extent.end) { source.classes[$0] == .numberCharacter })
                emit(.wordComment, start, end)
                return end
            }
        }
        flush(&groupStart, i)
        return i
    }

    /// Letters and numbers glued together and ending in a number right before `#` or a fullwidth `：（）` come apart, claimed or not: `a1#` =
    /// `a`, `1`, `#`; `zz1.5：` = `zz`, `1.5`, `：`; `foo3#`, `x3x3#`, `e3.5#`. Letters after the first split further at unit and fixture
    /// letters (`ab1#` = `a`, `b`, ...). Before a wide character they come apart too (`y2中` = `y`, `2`, `中`; `x2上海` = `x`, `2上海`) unless
    /// the glued run ends in a digit or number character: `y2中2`, `x2上海2`, `y2中.2` are one word, but not before `#` or `：（）` (`y2中2：`).
    private func hashTerminatedSegments(_ piece: Piece) -> [(Int, Int, Bool)]? {
        guard piece.kind == .letters, source.isLetter(piece.start), piece.end < count,
              chars[piece.end] == "#" || Self.wideSymbols.contains(chars[piece.end]) || splitsBeforeWide(piece.end),
              source.isDigit(piece.end - 1) else { return nil }
        // A run ending in `_` or a letter after the `#` is one word lexeme (`zab1#_`).
        let runEnd = scan(from: piece.end) { $0 < count && (source.isLetter($0) || source.isDigit($0) || chars[$0] == "_" || chars[$0] == "#") }
        let runStart = piece.start == 0 || !(source.isLetter(piece.start - 1) || source.isDigit(piece.start - 1))
        guard chars[piece.end] != "#" || !runStart || BaseLexemes.splitsPerCharacter(chars, piece.start, runEnd, zh: setup.isZh(chars, piece.start, runEnd)) else { return nil }
        var segments: [(Int, Int, Bool)] = []
        var i = piece.start
        while i < piece.end {
            let letters = scan(from: i) { $0 < piece.end && source.isLetter($0) }
            let digits = scan(from: letters) { $0 < piece.end && source.isDigit($0) }
            let body = numberBodyEnd(from: digits, limit: piece.end)
            guard letters > i, digits > letters else { return nil }
            segments += [(i, letters, false), (letters, body, true)]
            i = body
        }
        // Before a wide character an invalid number keeps the run whole: fr `y3.5한`, `1e3.5한`.
        if splitsBeforeWide(piece.end), segments.contains(where: { $0.2 && numbers.value(source.string($0.0, $0.1)) == nil }) { return nil }
        return segments
    }

    private func gluesThousand(_ i: Int) -> Bool {
        !source.isASCII && chars[i] == "\u{5343}" && (Self.isWideCharacter(source, i - 1) || setup.singleSymbolGlues && Self.isWideCharacter(source, i + 1))
    }

    /// A scalar symbol glued after a number scales it, except `千` that glues to a following wide character outside zh.
    private func scalesBySymbol(_ i: Int) -> Bool {
        source.classes[i] == .symbol && !(chars[i] == "\u{5343}" && setup.singleSymbolGlues && Self.isWideCharacter(source, i + 1))
    }

    /// zh keeps a Han character glued to letters and digits (`y2中`, `x2上海` are one word); kana, hangul and other wide characters split.
    private func splitsBeforeWide(_ i: Int) -> Bool {
        Self.isWideCharacter(source, i) && (setup.singleSymbolGlues || !Self.isHan(chars[i]))
    }

    private func wideTailWordEnd(_ piece: Piece) -> Int? {
        guard piece.kind == .letters, source.isLetter(piece.start), source.isDigit(piece.end - 1), splitsBeforeWide(piece.end) else { return nil }
        let end = wideRunEnds[piece.end]
        guard end == count || chars[end] != "#" && !Self.wideSymbols.contains(chars[end]) else { return nil }
        return source.isDigit(end - 1) || source.classes[end - 1] == .numberCharacter ? end : nil
    }

    /// Letters before the number split at scalar and single-letter vocabulary letters: `zab2#` = `z`, `a`, `b`; `kg2中` = `k`, `g`;
    /// `zz2中` and `pi2中` stay one word.
    private mutating func emitLetterSegments(_ start: Int, _ end: Int) {
        var run = start
        for k in start..<end where isSegmentLetter(k) {
            if run < k { emitSegment(run, k) }
            emitWord(k, k + 1)
            run = k + 1
        }
        if run < end { emitSegment(run, end) }
    }

    private mutating func emitSegment(_ start: Int, _ end: Int) {
        if end - start == 1 { emitWord(start, end) } else { emit(.wordComment, start, end) }
    }

    private func isSegmentLetter(_ k: Int) -> Bool {
        let letter = source.substring(k, k + 1)
        return setup.isScalarLetter(String(letter)) || setup.fixture(letter) != nil
    }

    private mutating func flush(_ groupStart: inout Int?, _ end: Int) {
        guard let start = groupStart else { return }
        groupStart = nil
        if end - start == 1, let fraction = Self.vulgarFraction(chars[start]) {
            emit(.number, .decimalNumber, start, end, value: .decimal(fraction))
        } else {
            emitWord(start, end)
        }
    }

    /// `wie viele Zentimeter sind 5 Zoll`: `sind` means "are" unless it calls a bracket.
    private func isGermanVerb(_ word: Substring, before end: Int) -> Bool {
        word == "sind" && setup.isGerman && !(end < count && chars[end] == "(")
    }

    private mutating func emitWord(_ start: Int, _ end: Int, splitPrefix: Bool = false) {
        let text = source.substring(start, end)
        let claimed = claimedType(start, end)
        if claimed == nil, isTimesRun(start, end) {
            for k in start..<end { emit(.operator, .multiplicationOperator, k, k + 1) }
        } else if let claimed {
            emit(claimed.type, claimed.subType, start, end)
        } else if text.hasPrefix("__") {
            emit(.customInternal, start, end)
        } else if text.first == "#" {
            emit(isHashWord(start, end) ? .hash : .wordComment, start, end)
        } else if MathFunction.named(text) != nil, !isGermanVerb(text, before: end) {
            emit(.functionName, start, end)
        } else if setup.fitsWord(end - start), let fixture = fixture(start, end),
                  fixture.type != .ordinalSuffix || text.lowercased() != "st" || !isStoneWord(start) {
            // `st` after a number and a space or after a converter symbol is a word the units stage reads as stone (`5 st`,
            // `time in ST`); elsewhere it stays a suffix (`1.5st`, `πst`, `st three` = 3), and `nd`, `rd`, `th` always do.
            let subType = splitPrefix && fixture.type == .number && text != "\u{03C0}" ? TokenSubType.decimalNumber : fixture.subType
            emit(fixture.type, subType, start, end, value: constantValue(fixture))
        } else if setup.fitsWord(end - start), let value = setup.numberWord(text) {
            emit(.numberWord, .decimalNumber, start, end, value: .decimal(value))
        } else {
            emit(.wordComment, start, end)
        }
    }

    private func claimedType(_ start: Int, _ end: Int) -> Fixture? {
        if let known = memo.lastClaim, known.start == start, known.end == end { return known.fixture }
        let fixture = setup.claimedType(source.substring(start, end))
        memo.lastClaim = (start, end, fixture)
        return fixture
    }

    private func fixture(_ start: Int, _ end: Int) -> Fixture? {
        if let known = memo.lastFixture, known.start == start, known.end == end { return known.fixture }
        let fixture = setup.fixture(source.substring(start, end))
        memo.lastFixture = (start, end, fixture)
        return fixture
    }

    private func isStoneWord(_ start: Int) -> Bool {
        guard start > 0, source.classes[start - 1] == .whitespace, let previous = tokens.last(where: { !$0.isWhitespace }) else { return false }
        return previous.type == .number || previous.type == .converterSymbol
    }

    private func constantValue(_ fixture: Fixture) -> EvaluationResult? {
        guard fixture.type == .number else { return nil }
        return .decimal(Constants.value(fixture.subType))
    }

    /// A vulgar fraction or `π` with an exponent is one number: `½e3` = 500, `⅓e-3`, `πe3`, `½e+3k` = 500k; `½e3a` stays `½`, `e3a`.
    private mutating func scientificFraction(_ piece: Piece) -> Int? {
        guard piece.end - piece.start == 1 else { return nil }
        let mantissa: Decimal
        if piece.kind == .numeral, let fraction = Self.vulgarFraction(chars[piece.start]) {
            mantissa = fraction
        } else if piece.kind == .letters, chars[piece.start] == "\u{03C0}" {
            mantissa = Constants.pi
        } else {
            return nil
        }
        let claimed = self.piece(at: piece.end).map { setup.claimedType(source.substring($0.start, $0.end)) != nil } ?? false
        guard !claimed, let (end, exponent) = exponent(after: piece.end) else { return nil }
        return lexSuffix(piece.start, end, Arithmetic.scientific(mantissa, exponent: exponent), isInteger: false)
    }

    /// A vulgar fraction or `π` with a scalar suffix is one number: `½k`, `¼M`, `½bn`, `πk`, `½千`.
    private func scaledFraction(_ piece: Piece) -> (token: Token, end: Int)? {
        guard piece.end - piece.start == 1 else { return nil }
        let mantissa: Decimal
        if piece.kind == .numeral, let fraction = Self.vulgarFraction(chars[piece.start]) {
            mantissa = fraction
        } else if piece.kind == .letters, chars[piece.start] == "\u{03C0}" {
            mantissa = Constants.pi
        } else {
            return nil
        }
        if piece.end < count, scalesBySymbol(piece.end), let power = setup.scalar(String(chars[piece.end])) {
            return (number(piece.start, piece.end + 1, value: scaled(mantissa, power), scalar: String(chars[piece.end])), piece.end + 1)
        }
        guard let suffix = self.piece(at: piece.end), suffix.kind == .letters, setup.fitsWord(suffix.end - suffix.start) else { return nil }
        let symbol = source.string(suffix.start, suffix.end)
        guard let power = setup.scalar(symbol), setup.claimedType(symbol[...]) == nil else { return nil }
        return (number(piece.start, suffix.end, value: scaled(mantissa, power), scalar: symbol), suffix.end)
    }

    /// `⅐ ⅑ ⅒ ↉` are not numbers: alone they are word comments, after `#` they join the `hash`.
    private static let unnumberedFractions: Set<Character> = ["\u{2150}", "\u{2151}", "\u{2152}", "\u{2189}"]

    private static func vulgarFraction(_ c: Character) -> Decimal? {
        guard !c.isASCII, let scalar = c.unicodeScalars.first, let value = vulgarFractions[scalar], !unnumberedFractions.contains(c) else { return nil }
        return value
    }

    /// Every scalar named `VULGAR FRACTION …`.
    private static let vulgarFractions: [Unicode.Scalar: Decimal] = {
        let codes: [ClosedRange<UInt32>] = [0xBC...0xBE, 0x2150...0x215E, 0x2189...0x2189]
        let scalars = codes.joined().compactMap(Unicode.Scalar.init)
        return Dictionary(uniqueKeysWithValues: scalars.compactMap { scalar in scalar.properties.numericValue.map { (scalar, Decimal($0)) } })
    }()

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static func detectURLs(_ source: Source) -> [Int: Int] {
        guard let detector = linkDetector, mayHoldLink(source.text) else { return [:] }
        var urls: [Int: Int] = [:]
        let text = source.text as NSString
        for match in detector.matches(in: source.text, range: NSRange(location: 0, length: text.length)) {
            let link = text.substring(with: match.range)
            guard link.contains("://") || link.contains("@") || link.lowercased().hasPrefix("www."),
                  let start = source.index(utf16: match.range.location), let end = source.index(utf16: match.range.upperBound) else { continue }
            urls[start] = end
        }
        return urls
    }

    /// The detector is slow on long runs of `.` or `:`. Only a text that holds `@`, `://` or `www.`
    /// can give a link that `detectURLs` keeps, so other texts skip it.
    private static func mayHoldLink(_ text: String) -> Bool {
        func isW(_ unit: UInt16) -> Bool { unit == 0x77 || unit == 0x57 }
        var (first, second, third): (UInt16, UInt16, UInt16) = (0, 0, 0)
        for unit in text.utf16 {
            if unit == 0x40 { return true }
            if unit == 0x2F, second == 0x3A, third == 0x2F { return true }
            if unit == 0x2E, isW(first), isW(second), isW(third) { return true }
            (first, second, third) = (second, third, unit)
        }
        return false
    }
}

enum Constants {
    static let pi = Decimal(string: "3.141592653589793238462643383279503", locale: NumberSyntax.posix)!
    static let tau = Decimal(string: "6.283185307179586476925286766559006", locale: NumberSyntax.posix)!
    static let phi = Decimal(string: "1.618033988749894848204586834365638", locale: NumberSyntax.posix)!

    static func value(_ subType: TokenSubType) -> Decimal {
        switch subType {
        case .constantWordTau: tau
        case .constantWordPhi: phi
        default: pi
        }
    }
}
