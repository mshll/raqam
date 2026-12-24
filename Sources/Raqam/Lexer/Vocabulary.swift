import Foundation

struct Fixture: Hashable, Sendable {
    let type: TokenType
    let subType: TokenSubType

    init(_ type: TokenType, _ subType: TokenSubType = .notSpecified) {
        self.type = type
        self.subType = subType
    }
}

struct Phrase: Hashable, Sendable {
    let lexemes: [String]
    let fixture: Fixture?
    let value: Decimal?

    init(_ text: String, fixture: Fixture? = nil, value: Decimal? = nil) {
        var lexemes: [String] = []
        var word = ""
        func endWord() {
            lexemes += word.count > 1 && word.hasSuffix(".") ? [String(word.dropLast()), "."] : [word]
            word = ""
        }
        for c in text {
            if c == " " || c == "-" {
                endWord()
                lexemes.append(String(c))
            } else {
                word.append(c)
            }
        }
        endWord()
        self.lexemes = lexemes
        self.fixture = fixture
        self.value = value
    }
}

final class Vocabulary: Sendable {
    let fixtures: [String: Fixture]
    let phrases: [String: [Phrase]]
    let numberWords: [String: Decimal]
    let scalars: [String: Int]
    /// Single-letter scalar symbols, unit symbols included (`k`, `m`, `B`), where a letters run glued to digits splits; none in zh and ru.
    let scalarLetters: Set<String>
    private let scaleWords: [String: Int]
    private let longSpans: [String: LongSpan]
    /// Words that multiply before a number and divide before a unit (es `2 por 5`, `30 € por día`).
    let productWords: Set<String>
    /// The words for second, which name a quarter; elsewhere they may be the unit (`second quarter`, `5 second`).
    let secondWords: Set<String>
    let longestWord: Int
    /// Words the CJK suffix splitter cuts off a word's end, longest first.
    let suffixWords: [String]

    init(languages: [String], locale: Locale, seeksDate: Bool = false) {
        var fixtures = Self.builtInFixtures
        var phrases = [Phrase("up to", fixture: Fixture(.prepositionWord, .prepositionWordUpTo))]
        let words = StaticResources.decode([String: [String]].self, "words", in: languages[0])
        productWords = Set(words["productWords"] ?? [])
        secondWords = Set(words["secondWords"] ?? [])
        for language in languages {
            for (string, fixture) in Self.localizedFixtures(StaticResources.decode([String: [String]].self, "words", in: language)) {
                let phrase = Phrase(string, fixture: fixture)
                if phrase.lexemes.count > 1 {
                    phrases.append(phrase)
                } else if fixtures[string] == nil || fixture.subType == .converterSymbolTo && fixtures[string]?.type == .grammarArticleWord {
                    // es and it `a` is "to": the localized converter symbol beats the built-in article (`5 km a m` = 5000 m).
                    fixtures[string] = fixture
                }
            }
        }
        if seeksDate { fixtures.merge(Self.dateSeekingFixtures) { $1 } }
        self.fixtures = fixtures

        var numberWords: [String: Decimal] = [:]
        for (words, value) in Self.spelledNumbers(locale).sorted(by: { $0.key < $1.key }) {
            let phrase = Phrase(words, value: Decimal(value))
            if phrase.lexemes.count > 1 {
                phrases.append(phrase)
            } else {
                numberWords[words] = Decimal(value)
            }
        }
        self.numberWords = numberWords
        self.phrases = Dictionary(grouping: phrases) { $0.lexemes[0] }.mapValues { $0.sorted { $0.lexemes.count > $1.lexemes.count } }

        var scalars: [String: Int] = [:]
        var scalarLetters: Set<String> = []
        let sets = StaticResources.decode(ScalarSets.self, "scalars")
        for set in sets.sets {
            for (magnitude, description) in set.scalars.sorted(by: { $0.key < $1.key }) {
                guard let power = Self.magnitudes[magnitude] else { continue }
                for symbol in [description.symbol] + description.aliases {
                    if symbol.count == 1 { scalarLetters.insert(symbol) }
                    if !Self.unitSymbols.contains(symbol) { scalars[symbol] = power }
                }
            }
        }
        self.scalars = scalars
        self.scalarLetters = ["zh", "ru"].contains(locale.language.languageCode?.identifier ?? "") ? [] : scalarLetters
        let scales = StaticResources.decode([String: [String: Int]].self, "scales")
        scaleWords = languages.reduce(into: [:]) { words, language in words.merge(scales[language] ?? [:]) { first, _ in first } }
        longSpans = StaticResources.decode([String: [String: LongSpan]].self, "spans")[languages[0]] ?? [:]
        longestWord = (Array(fixtures.keys) + numberWords.keys + scalars.keys).map(\.count).max() ?? 0
        suffixWords = fixtures.filter { Self.suffixFixtures.contains($0.value) }.keys.sorted { ($0.count, $1) > ($1.count, $0) }
    }

    /// grammarSuffix, plain converterSymbol, grammarPossessiveWordOf, prepositionWordUntil and prepositionWordAt. en `to`, `as`, `in` are converterSymbolTo/As/In in the map, so they never split.
    static let suffixFixtures: Set<Fixture> = [
        Fixture(.grammarSuffix), Fixture(.converterSymbol), Fixture(.grammarPossessiveWord, .grammarPossessiveWordOf),
        Fixture(.prepositionWord, .prepositionWordUntil), Fixture(.prepositionWord, .prepositionWordAt),
    ]

    /// A language's fixture strings with keys in sorted order, so a string listed under two keys gets one fixture in every process: it
    /// `come` is a plain converter symbol (`converterSymbols` before `converterSymbolsAs`), `ora` the now alias (`nowDateAliases` before
    /// `timeWords`).
    static func localizedFixtures(_ keys: [String: [String]]) -> [(string: String, fixture: Fixture)] {
        keys.sorted { $0.key < $1.key }.flatMap { key, strings in
            localizedKeys[key].map { fixture in strings.map { ($0, fixture) } } ?? []
        }
    }

    private struct Key: Hashable {
        let language: String
        let locale: String
        let seeksDate: Bool
    }

    private static let cache = Mutex(LastHitCache<Key, Vocabulary>(capacity: FunctionList.compileCacheCapacity))

    static func current(locale: Locale, seeksDate: Bool = false) -> Vocabulary {
        let language = StaticResources.vocabularyLanguage
        let key = Key(language: language, locale: locale.identifier, seeksDate: seeksDate)
        if let vocabulary = cache.withLock({ $0[key] }) { return vocabulary }
        let vocabulary = Vocabulary(languages: language == "en" ? ["en"] : [language, "en"], locale: locale, seeksDate: seeksDate)
        return cache.withLock { $0.insert(vocabulary, for: key) }
    }

    /// Keys keep the resource spelling: a typed word matches a key exactly or by its lowercase form, so de `Summe` matches
    /// `Summe` only (`summe`, `SUMME` are words) while `gesamt` matches `Gesamt` and `GESAMT`, and en `sum` matches `SUM`.
    func fixture(_ word: Substring) -> Fixture? {
        fixtures[String(word)] ?? fixtures[word.lowercased()]
    }

    /// A phrase lexeme after the first matches by the same rule; the first must match exactly (`Greatest common divisor` is words).
    static func matches(_ typed: String, lexeme: String) -> Bool {
        typed == lexeme || typed.lowercased() == lexeme
    }

    func numberWord(_ word: Substring) -> Decimal? {
        numberWords[word.lowercased()]
    }

    func scaleWord(_ word: String) -> Int? {
        scaleWords[word.lowercased()]
    }

    func longSpan(_ word: String) -> LongSpan? { longSpans.isEmpty ? nil : longSpans[word.lowercased()] }

    /// The size of a scale word alone: `millions`, `mln`, `thousand`.
    func scale(_ word: String) -> Decimal? {
        scaleWord(word).map { Decimal(sign: .plus, exponent: $0, significand: 1) } ?? numberWord(word[...])
    }

    private struct ScalarSets: Decodable {
        struct Set: Decodable {
            let system: String
            let scalars: [String: Description]
        }
        struct Description: Decodable {
            let symbol: String
            let aliases: [String]
        }
        let sets: [Set]
    }

    private static let magnitudes = ["thousand": 3, "million": 6, "billion": 9, "trillion": 12, "quadrillion": 15]
    private static let unitSymbols: Set<String> = ["B", "m", "t", "mm"]

    /// The number words: en_US words up to a billion, overridden by the locale's own (fr `billion` is 10^12).
    private static func spelledNumbers(_ locale: Locale) -> [String: Int64] {
        let english = spelledNumbers(in: Locale(identifier: "en_US")).filter { $0.value <= 1_000_000_000 }
        return english.merging(spelledNumbers(in: locale)) { _, local in local }
    }

    /// ICU's spelling of 0...99 and the scale values, plus derived words. The second word of a two-word spelling is worth the value
    /// divided by the first (`deux cents` gives `cents` = 100; de `einhundert milliarden` gives nothing, ICU does not parse `einhundert`).
    /// The rest of a single word worth 100 or more, after a smaller single word that divides it, is worth the quotient
    /// (`doscientos` gives `cientos` = 100, es `millones` after `mil` gives `lones` = 1000).
    /// Only locales starting with `de` drop soft hyphens, so Italian compounds (`venti\u{AD}due`) never match typed text;
    /// spellings with a scalar above U+2FFF (CJK, Hangul) are skipped.
    private static func spelledNumbers(in locale: Locale) -> [String: Int64] {
        let formatter = NumberFormatter()
        formatter.numberStyle = .spellOut
        formatter.locale = locale
        let dropsSoftHyphens = locale.identifier.hasPrefix("de")
        func spell(_ value: Int64) -> String? {
            guard var text = formatter.string(from: NSNumber(value: value)) else { return nil }
            if dropsSoftHyphens { text = text.replacingOccurrences(of: "\u{AD}", with: "") }
            text = text.lowercased()
            return text.unicodeScalars.allSatisfy { $0.value <= 0x2FFF } ? text : nil
        }
        var words: [String: Int64] = [:]
        for value in Int64(0)..<100 {
            if let text = spell(value) { words[text] = value }
        }
        for value in scaleValues {
            guard let text = spell(value) else { continue }
            words[text] = value
            let parts = text.split(separator: " ").map(String.init)
            guard parts.count == 2, words[parts[1]] == nil, let first = formatter.number(from: parts[0])?.int64Value,
                  first > 0, value % first == 0, value / first > 0 else { continue }
            words[parts[1]] = value / first
        }
        let singles = words.filter { !$0.key.contains(" ") && $0.value > 0 }.sorted { $0.key < $1.key }
        var result = words
        for (word, value) in singles where value > 99 {
            for (head, divisor) in singles where head.count < word.count && divisor < value && value % divisor == 0 && word.hasPrefix(head) {
                let rest = String(word.dropFirst(head.count))
                guard !rest.isEmpty, result[rest] == nil else { continue }
                result[rest] = value / divisor
                break
            }
        }
        return result
    }

    private static let scaleValues: [Int64] = Array(stride(from: 100, through: 900, by: 100)) + Array(stride(from: 1000, through: 9000, by: 1000))
        + [10_000, 100_000, 1_000_000, 10_000_000, 1_000_000_000, 100_000_000_000, 1_000_000_000_000, 1_000_000_000_000_000]

    private static let builtInFixtures: [String: Fixture] = [
        "+": Fixture(.operator, .additionOperator),
        "-": Fixture(.operator, .subtractionOperator),
        "*": Fixture(.operator, .multiplicationOperator),
        "/": Fixture(.operator, .divisionOperator),
        "&": Fixture(.operator, .bitwiseAndOperator),
        "|": Fixture(.operator, .bitwiseOrOperator),
        "<": Fixture(.operator, .lessThan),
        ">": Fixture(.operator, .greaterThan),
        "<<": Fixture(.operator, .bitwiseLeftShiftOperator),
        ">>": Fixture(.operator, .bitwiseRightShiftOperator),
        "==": Fixture(.operator, .equalTo),
        "&&": Fixture(.operator, .logicalAndOperator),
        "||": Fixture(.operator, .logicalOrOperator),
        "=": Fixture(.equals),
        "%": Fixture(.percentageSymbol),
        "(": Fixture(.bracket, .openBracket),
        ")": Fixture(.bracket, .closeBracket),
        ",": Fixture(.comma),
        ".": Fixture(.dot),
        ";": Fixture(.semicolon),
        "\"": Fixture(.quotationMark),
        "?": Fixture(.questionMark),
        "#": Fixture(.hash),
        "\u{221A}": Fixture(.functionName, .squareRootSymbol),
        "mod": Fixture(.operator, .modOperator),
        "xor": Fixture(.operator, .bitwiseXorOperator),
        "true": Fixture(.boolean, .true),
        "false": Fixture(.boolean, .false),
        "pi": Fixture(.number, .constantWordPi),
        "tau": Fixture(.number, .constantWordTau),
        "phi": Fixture(.number, .constantWordPhi),
        "to": Fixture(.converterSymbol, .converterSymbolTo),
        "as": Fixture(.converterSymbol, .converterSymbolAs),
        "in": Fixture(.converterSymbol, .converterSymbolIn),
        "a": Fixture(.grammarArticleWord, .indefiniteGrammarArticleWord),
        "the": Fixture(.grammarArticleWord, .definiteGrammarArticleWord),
        "from": Fixture(.prepositionWord, .prepositionWordFrom),
        "since": Fixture(.prepositionWord, .prepositionWordSince),
        "for": Fixture(.prepositionWord, .prepositionWordFor),
        "after": Fixture(.prepositionWord, .prepositionWordAfter),
        "before": Fixture(.prepositionWord, .prepositionWordBefore),
        "earlier": Fixture(.prepositionWord, .prepositionWordEarlier),
        "later": Fixture(.prepositionWord, .prepositionWordLater),
        "between": Fixture(.prepositionWord),
        "if": Fixture(.conditionalKeyword, .conditionalKeywordIf),
        "then": Fixture(.conditionalKeyword, .conditionalKeywordThen),
        "else": Fixture(.conditionalKeyword, .conditionalKeywordElse),
        "unless": Fixture(.conditionalKeyword, .conditionalKeywordUnless),
    ]

    private static let localizedKeys: [String: Fixture] = [
        "colons": Fixture(.colon),
        "nextDateQualifiers": Fixture(.dateQualifier, .dateQualifierNext),
        "thisDateQualifiers": Fixture(.dateQualifier, .dateQualifierThis),
        "previousDateQualifiers": Fixture(.dateQualifier, .dateQualifierPrevious),
        "converterSymbols": Fixture(.converterSymbol),
        "converterSymbolsTo": Fixture(.converterSymbol, .converterSymbolTo),
        "converterSymbolsAs": Fixture(.converterSymbol, .converterSymbolAs),
        "converterSymbolsIn": Fixture(.converterSymbol, .converterSymbolIn),
        "commas": Fixture(.comma),
        "grammarSuffixes": Fixture(.grammarSuffix),
        "reverseDivisionOperators": Fixture(.operator, .reverseDivisionOperator),
        "powerOperators": Fixture(.operator, .powerOperator),
        "percentWords": Fixture(.percentageWord),
        "hereAliases": Fixture(.timezone),
        "nowDateAliases": Fixture(.dateWord, .dateWordNow),
        "todayDateAliases": Fixture(.dateWord, .dateWordToday),
        "yesterdayDateAliases": Fixture(.dateWord, .dateWordYesterday),
        "tomorrowDateAliases": Fixture(.dateWord, .dateWordTomorrow),
        "midnightAliases": Fixture(.dateWord, .dateWordMidnight),
        "middayAliases": Fixture(.dateWord, .dateWordMidday),
        "ordinalSuffixes": Fixture(.ordinalSuffix),
        "conjunctionWordsAnd": Fixture(.conjunctionWord, .conjunctionWordAnd),
        "conjunctionWordsOr": Fixture(.conjunctionWord, .conjunctionWordOr),
        "prepositionWordsUntil": Fixture(.prepositionWord, .prepositionWordUntil),
        "possessiveWordsOf": Fixture(.grammarPossessiveWord, .grammarPossessiveWordOf),
        "prepositionWordsWith": Fixture(.prepositionWord, .prepositionWordWith),
        "prepositionWordsAt": Fixture(.prepositionWord, .prepositionWordAt),
        "prepositionWordsOn": Fixture(.prepositionWord, .prepositionWordOn),
        "piAliases": Fixture(.number, .constantWordPi),
        "divisionOperators": Fixture(.operator, .divisionOperator),
        "timeWords": Fixture(.dateWord, .dateWordTime),
        "timespanWords": Fixture(.timespanWord),
        "pmAliases": Fixture(.dateWord, .dateWordPm),
        "amAliases": Fixture(.dateWord, .dateWordAm),
        "lessThanOrEqualToOperators": Fixture(.operator, .lessThanOrEqualTo),
        "greaterThanOrEqualToOperators": Fixture(.operator, .greaterThanOrEqualTo),
        "isNotEqualToOperators": Fixture(.operator, .notEqualTo),
        "subtractionOperators": Fixture(.operator, .subtractionOperator),
        "reverseSubtractionOperators": Fixture(.operator, .reverseSubtractionOperator),
        "additionOperators": Fixture(.operator, .additionOperator),
        "multiplicationOperators": Fixture(.operator, .multiplicationOperator),
        "averageAliases": Fixture(.statisticType, .statisticWordAverage),
        "totalAliases": Fixture(.statisticType, .statisticWordTotal),
        "medianAliases": Fixture(.statisticType, .statisticWordMedian),
        "countAliases": Fixture(.statisticType, .statisticWordCount),
        "greaterAliases": Fixture(.statisticType, .statisticWordGreater),
        "lesserAliases": Fixture(.statisticType, .statisticWordLesser),
        "standardDeviationAliases": Fixture(.statisticType, .statisticWordStandardDeviation),
        "gcdAliases": Fixture(.statisticType, .statisticWordGCD),
        "lcmAliases": Fixture(.statisticType, .statisticWordLCM),
        "openBracketAliases": Fixture(.bracket, .openBracket),
        "closeBracketAliases": Fixture(.bracket, .closeBracket),
        "hourlyAliases": Fixture(.periodicity, .periodWordHourly),
        "dailyAliases": Fixture(.periodicity, .periodWordDaily),
        "weeklyAliases": Fixture(.periodicity, .periodWordWeekly),
        "monthlyAliases": Fixture(.periodicity, .periodWordMonthly),
        "quarterlyAliases": Fixture(.periodicity, .periodWordQuarterly),
        "yearlyAliases": Fixture(.periodicity, .periodWordYearly),
        "quarterAliases": Fixture(.dateWord, .dateWordQuarter),
        "ordinalWordFirstAliases": Fixture(.ordinalWord, .ordinalWordFirst),
        "ordinalWordSecondAliases": Fixture(.ordinalWord, .ordinalWordSecond),
        "ordinalWordThirdAliases": Fixture(.ordinalWord, .ordinalWordThird),
        "ordinalWordFourthAliases": Fixture(.ordinalWord, .ordinalWordFourth),
        "ordinalWordFifthAliases": Fixture(.ordinalWord, .ordinalWordFifth),
        "ordinalWordSixthAliases": Fixture(.ordinalWord, .ordinalWordSixth),
        "ordinalWordSeventhAliases": Fixture(.ordinalWord, .ordinalWordSeventh),
        "ordinalWordEighthAliases": Fixture(.ordinalWord, .ordinalWordEighth),
        "ordinalWordNinthAliases": Fixture(.ordinalWord, .ordinalWordNinth),
        "ordinalWordTenthAliases": Fixture(.ordinalWord, .ordinalWordTenth),
        "countWordOnceAliases": Fixture(.countWord, .countWordOnce),
        "countWordTwiceAliases": Fixture(.countWord, .countWordTwice),
    ]
}
