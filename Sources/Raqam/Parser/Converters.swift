import Foundation

struct ConverterPrototype: Sendable {
    enum Element: Sendable {
        case literal(String)
        case type(TokenType)
        case numberHeadCluster(tail: String)

        func matches(_ token: Token, lowercased: String) -> Bool {
            switch self {
            case .literal(let text): lowercased == text
            case .type(let type): token.type == type || type == .number && [.numberWord, .fraction, .unitExpression, .percentage].contains(token.type)
            case .numberHeadCluster(let tail): token.is(.numberCluster, .numberHeadCluster) && token.children.last?.stringValue.lowercased() == tail
            }
        }
    }

    let elements: [Element]
    let identifier: ConverterIdentifier
}

/// A converter whose target is a single typed token after `in`/`to`/`as` (`as %`, `in cm`), with no phrase in `converters.json`.
struct ConverterTarget: Sendable {
    let identifier: ConverterIdentifier
    let matches: @Sendable (Token) -> Bool
}

extension ConverterTarget {
    static let numberForms = [ConverterTarget(identifier: .toPercentage) { $0.type == .percentageSymbol || $0.type == .percentageWord }]

    static var all: [ConverterTarget] { numberForms + currency + units + datetime }
}

final class ConverterList: Sendable {
    /// Every prototype a line is matched against: `converters.json` in ConverterIdentifier case order, then list order (es
    /// `redondeado a 3 cifras` is `redondeado` plus `a 3 cifras`, listed first; de `to 3 dezimalstellen gerundet` is one
    /// roundedToDp), then the rate shapes (de `to lb & oz` is poundsAndOunces).
    let candidates: [ConverterPrototype]
    /// The candidates without the rate shapes (`converters.json` has no `toRate`).
    let described: [ConverterPrototype]
    /// Indices into `candidates`, ascending, of those whose last element can match a token with the key's lowercased text or type.
    private let byLast: [ElementKey: [Int]]
    /// Indices into `described` of those whose first element can match a token with the key's lowercased text or type.
    private let describedByFirst: [ElementKey: [Int]]
    /// Indices into `candidates`, ascending, of those with no element.
    private let empty: [Int]
    /// The words and types one of which every candidate needs somewhere: its first word, else a converter symbol, else its last type.
    private let anchorWords: Set<String>
    private let anchorTypes: Set<TokenType>
    /// The words right before a candidate's number (`nearest`, `next`, `base`).
    let wordsBeforeNumbers: Set<String>

    private enum ElementKey: Hashable {
        case literal(String)
        case type(TokenType)

        static func keys(_ element: ConverterPrototype.Element?) -> [ElementKey] {
            switch element {
            case .literal(let text)?: [.literal(text)]
            case .type(let type)?: [.type(type)] + (type == .number ? [.numberWord, .fraction, .unitExpression, .percentage].map { .type($0) } : [])
            case .numberHeadCluster?: [.type(.numberCluster)]
            case nil: []
            }
        }
    }

    private init(_ context: ParseContext) {
        let language = StaticResources.vocabularyLanguage
        var prototypes: [ConverterPrototype] = []
        let replay = LexingReplay(Lexer.Setup(Self.lexing("", context)))
        for localization in language == "en" ? ["en"] : [language, "en"] {
            let phrases = StaticResources.decode([String: [String]].self, "converters", in: localization)
            for identifier in ConverterIdentifier.allCases {
                prototypes += (phrases[identifier.rawValue] ?? []).compactMap { Self.elements($0, context, replay).map { ConverterPrototype(elements: $0, identifier: identifier) } }
            }
        }
        // `the` may come before `nearest`, `next` or `last` (`5 to the nearest 10`, `17 round up to the next 10`,
        // `1.3 to the nearest 8th` = 1 2/8), not before the number (`17 rounded down to the 10` is no rounding).
        let articled = prototypes.compactMap { prototype -> ConverterPrototype? in
            guard [.roundedToNearestX, .roundedUpToNearestX, .roundedDownToNearestX, .roundedToNearestFraction].contains(prototype.identifier),
                  let nearest = prototype.elements.firstIndex(where: {
                      if case .literal(let text) = $0 { ["nearest", "next", "last"].contains(text) } else { false }
                  }) else { return nil }
            var elements = prototype.elements
            elements.insert(.literal("the"), at: nearest)
            return ConverterPrototype(elements: elements, identifier: prototype.identifier)
        }
        // Division words of several words are phrases (fr `as divisé par cm`).
        let division = Fixture(.operator, .divisionOperator)
        let divisions = context.vocabulary.fixtures.filter { $0.value == division }.keys
            + context.vocabulary.phrases.values.joined().filter { $0.fixture == division }.map { $0.lexemes.joined() }
        let order = Dictionary(uniqueKeysWithValues: ConverterIdentifier.allCases.enumerated().map { ($1, $0) })
        let described = (prototypes + articled).filter { !$0.elements.isEmpty }.enumerated()
            .sorted { (order[$0.element.identifier]!, $0.offset) < (order[$1.element.identifier]!, $1.offset) }.map(\.element)
        candidates = described + ConverterPrototype.explicitRates + ConverterPrototype.rates(divisions: divisions.map { $0.lowercased() }.sorted())
        var byLast: [ElementKey: [Int]] = [:]
        var empty: [Int] = []
        for (index, candidate) in candidates.enumerated() {
            let keys = ElementKey.keys(candidate.elements.last)
            for key in keys { byLast[key, default: []].append(index) }
            if keys.isEmpty { empty.append(index) }
        }
        self.byLast = byLast
        self.empty = empty
        var anchorWords: Set<String> = []
        var anchorTypes: Set<TokenType> = [.converterSymbol]
        for candidate in candidates {
            let keys = candidate.elements.map(ElementKey.keys)
            if let word = keys.joined().firstMap({ if case .literal(let text) = $0 { text } else { nil } }) {
                anchorWords.insert(word)
            } else if !keys.joined().contains(.type(.converterSymbol)) {
                for case .type(let type) in keys.last ?? [] { anchorTypes.insert(type) }
            }
        }
        self.anchorWords = anchorWords
        self.anchorTypes = anchorTypes
        wordsBeforeNumbers = Set(candidates.flatMap { candidate in
            zip(candidate.elements, candidate.elements.dropFirst()).compactMap { word, number in
                if case .literal(let text) = word, case .type(.number) = number { text } else { nil }
            }
        })
        self.described = candidates.filter { $0.identifier != .toRate }
        var describedByFirst: [ElementKey: [Int]] = [:]
        for (index, prototype) in self.described.enumerated() {
            for key in ElementKey.keys(prototype.elements.first) { describedByFirst[key, default: []].append(index) }
        }
        self.describedByFirst = describedByFirst
    }

    /// Whether a line holding a token with lowercased text `text` and type `type` can hold a candidate or a converter target. A line
    /// with no such token converts nothing.
    func isAnchor(_ text: String, _ type: TokenType) -> Bool {
        !empty.isEmpty || anchorTypes.contains(type) || anchorWords.contains(text)
    }

    /// Whether `predicate` holds for a described candidate whose first element can match a token with lowercased text `text` and
    /// type `type`. A candidate with no element is never offered.
    func containsDescribed(startingWith text: String, _ type: TokenType, where predicate: (ConverterPrototype) -> Bool) -> Bool {
        [ElementKey.literal(text), .type(type)].contains { key in describedByFirst[key]?.contains { predicate(described[$0]) } == true }
    }

    /// The first non-nil `transform` over the candidates, in order, whose last element can match a token with lowercased text
    /// `text` and type `type`.
    func firstCandidate<T>(endingWith text: String, _ type: TokenType, _ transform: (ConverterPrototype) -> T?) -> T? {
        let literal = byLast[.literal(text)] ?? [], typed = byLast[.type(type)] ?? []
        var (nextLiteral, nextTyped, nextEmpty) = (0, 0, 0)
        while true {
            let literalIndex = nextLiteral < literal.count ? literal[nextLiteral] : Int.max
            let typedIndex = nextTyped < typed.count ? typed[nextTyped] : Int.max
            let emptyIndex = nextEmpty < empty.count ? empty[nextEmpty] : Int.max
            let index = min(literalIndex, typedIndex, emptyIndex)
            guard index != Int.max else { return nil }
            if index == literalIndex { nextLiteral += 1 } else if index == typedIndex { nextTyped += 1 } else { nextEmpty += 1 }
            if let result = transform(candidates[index]) { return result }
        }
    }

    private static let placeholders: [String: ConverterPrototype.Element] = [
        "__converter_symbol": .type(.converterSymbol), "__ordinal_number": .type(.ordinalNumber), "__unit": .type(.unit),
    ]

    /// Nil for a prototype that lexes to a number cluster, which never matches (ja `3桁に丸める`, ko `소수점 3자리`). Literals keep their case
    /// against the lowercased line, so a capitalized one never matches (de `__converter_symbol Datum`).
    private static func elements(_ prototype: String, _ context: ParseContext, _ replay: LexingReplay) -> [ConverterPrototype.Element]? {
        lexings.trace(prototype, replay) { elements(Lexer.lexicalTokens(lexing(prototype, context), $0)) }.result
    }

    private static let lexings = PrototypeLexings<String, [ConverterPrototype.Element]?>()

    private static func lexing(_ prototype: String, _ context: ParseContext) -> ParseContext {
        ParseContext(source: Source(prototype), customization: context.customization, variables: VariableList(), commenting: .none, vocabulary: context.vocabulary)
    }

    private static func elements(_ tokens: [Token]) -> [ConverterPrototype.Element]? {
        guard !tokens.contains(where: { $0.type == .numberCluster }) else { return nil }
        return tokens.compactMap { token in
            if token.isWhitespace { return nil }
            if token.type == .number { return .type(.number) }
            let text = token.stringValue
            if let placeholder = placeholders[text] { return placeholder }
            if text.hasPrefix("__headNumberCluster_") { return .numberHeadCluster(tail: String(text.dropFirst("__headNumberCluster_".count)).lowercased()) }
            return .literal(text)
        }
    }

    /// What lexing a prototype reads from the customization: the vocabulary, unit names, number syntax, URL detection, custom
    /// type symbols, the calendar's month and weekday words, and custom places and zone options, names, symbols and places only
    /// as far as a prototype compile looked them up. The builder passes no variables, so variable flags are not read.
    private struct Key: Hashable {
        let language: String
        let locale: LexicalLocale
        let seeksDate: Bool
        let customUnitNames: Set<String>
        let misplacedThousands: MisplacedThousandsSeparatorBehavior
        let urlDetection: Bool
        let customTypeSymbols: [String]
        let dateWords: DateWords.Source
        let places: PrototypeLexing.NameInputs?

        init(_ customization: EngineCustomization) {
            let flags = customization.featureFlags
            language = StaticResources.vocabularyLanguage
            locale = LexicalLocale(customization.locale)
            seeksDate = flags.dateParsingOptions.seeksDate
            customUnitNames = PrototypeLexing.queriedUnitNames(Set(customization.customUnits.map(\.name)))
            misplacedThousands = flags.misplacedThousandsSeparatorBehavior
            urlDetection = flags.urlDetection
            customTypeSymbols = PrototypeLexing.queriedSymbols(LexicalClaims.customTypeSymbols(customization))
            dateWords = DateWords.Source(customization)
            places = PrototypeLexing.nameInputs(customization)
        }
    }

    private static let cache = Mutex(LastHitCache<Key, ConverterList>(capacity: FunctionList.compileCacheCapacity))

    static func current(_ context: ParseContext) -> ConverterList {
        if let list = cache.withLock({ $0[Key(context.customization)] }) { return list }
        let list = ConverterList(context)
        // Keyed again after the build: the key must leave out only names that no compile, this one included, looked up.
        return cache.withLock { $0.insert(list, for: Key(context.customization)) }
    }
}

extension ParseContext {
    func converters(_ tokens: [Token]) -> [Token] {
        let flags = customization.featureFlags
        guard flags.converters else { return tokens }
        let disabled = flags.disabledConverters ?? []
        return converters(tokens, ConverterList.current(self), disabled, ConverterTarget.all.filter { !disabled.contains($0.identifier) })
    }

    private func converters(_ tokens: [Token], _ list: ConverterList, _ disabled: Set<ConverterIdentifier>, _ targets: [ConverterTarget]) -> [Token] {
        // Brackets and call arguments convert inside (`hex(5 in base 2)` = 0x5).
        let original = tokens.replacing { _, token in
            switch token.type {
            case .subexpression: token.rebuilt(children: converters(token.children, list, disabled, targets))
            case .functionExpression: token.rebuilt(children: token.children.replacing { _, child in
                child.type == .subexpression ? child.rebuilt(children: converters(child.children, list, disabled, targets)) : nil
            })
            default: nil
            }
        }
        let (tokens, signs) = mergingSigns(original, list.wordsBeforeNumbers)
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        // No literal names a bracket or a call.
        let lowercased = significant.map { Self.nesting.contains(tokens[$0].type) ? "" : tokens[$0].stringValue.lowercased() }
        guard significant.indices.contains(where: { list.isAnchor(lowercased[$0], tokens[significant[$0]].type) }) else { return original }
        // Matches run from the end and never overlap; they replace their spans in one pass (linear in the line). At most 599 positions are
        // tried in all, so `5` + ` to 2 dp` x25 and `5 to 2 dp` joined x18 leave the first `to` a subtraction; brackets count apart. Unit,
        // money and zone targets do not take part (`1 in km` x20 makes 20 converters, `5 in USD` x20 makes 19).
        var spans: [(first: Int, last: Int, converter: Token)] = []
        var end = significant.count - 1
        var attempts = 0
        var collapsed = 0
        var isExhausted = false
        while end >= 0 {
            guard let (count, identifier) = match(tokens, significant, lowercased, end: end, list, disabled, targets) else {
                end -= 1
                continue
            }
            // A unit target needs something before it to convert (`in cm -3` is `cm - 3`, `abc in kg` stays words).
            // A name of several words is still words here and converts (`big box in EUR` = €4.50 with `big box = 5 USD`).
            if identifier == .toUnit, !significant[..<(end - count + 1)].contains(where: { !Self.nothingToConvert.contains(tokens[$0].type) }),
               !hasPhraseVariable(tokens, before: significant[end - count + 1]) {
                end -= 1
                continue
            }
            // A zone after a timespan is words, as a place there is (`25:30 to PST`, `5 kg 12:30 in PST`).
            if identifier == .toTimezone, end - count >= 0, tokens[significant[end - count]].type == .timespan {
                end -= 1
                continue
            }
            // So is an amount after a rate or a range, and the amount stays (`5 kg/day in 2 kg` = 2 kg).
            if identifier == .toUnitExpression, end - count >= 0, [.rate, .unitRange].contains(tokens[significant[end - count]].type) {
                end -= 1
                continue
            }
            let first = significant[end - count + 1], last = significant[end]
            let isPhrase = ![.toUnit, .toUnitExpression, .toTimezone].contains(identifier)
            if isPhrase {
                // The matcher tries every token, whitespace too, from the end of the line as matches left it.
                let cost = tokens.count - last - collapsed
                if isExhausted || attempts + cost > Self.matchBudget {
                    isExhausted = true
                    end -= 1
                    continue
                }
                attempts += cost
            }
            var converter = source.token(.converter, spanning: Array(tokens[first...last]))
            converter.metadata = TokenMetadata(converterIdentifier: identifier)
            if !converter.children.contains(where: { $0.type == .converterSymbol }) {
                converter.metadata?.value = DateConversion.environmentStamp(customization)
            }
            spans.append((first, last, converter))
            collapsed += last - first
            end -= count
        }
        guard !spans.isEmpty else { return original }
        var result: [Token] = []
        result.reserveCapacity(tokens.count)
        var index = 0
        for span in spans.reversed() {
            result += tokens[index..<span.first]
            result.append(span.converter)
            index = span.last + 1
        }
        result += tokens[index...]
        return signs.isEmpty ? result : result.splicing { _, token in token.type == .number ? signs[token.range.location] : nil }
    }

    static let matchBudget = 599

    private static let nesting: TokenTypes = [.subexpression, .functionExpression]

    /// A number right before `to date` is a unix time, a date of its own, from the first second of 2000 on (`2 + 1709573400 to date`
    /// is none, `1 day + 1709573400 to date` = March 5, 2024 at 5:30:00 PM GMT; `2 + 946684799 to date` adds first). A function that
    /// takes the converter's words leaves the number (`2 + 1709573400 to date in Tokyo` = 1.709573402G).
    func unixTimestamps(_ tokens: [Token]) -> [Token] {
        tokens.replacing { index, token in
            switch token.type {
            case .subexpression, .functionExpression: return token.rebuilt(children: unixTimestamps(token.children))
            case .number:
                guard tokens[(index + 1)...].first(where: { !$0.isWhitespace })?.converterIdentifier == .toDate, let value = TokenEvaluator.numberValue(token),
                      let number = value.decimalValue, number >= 946_684_800,
                      let date = DateConversion.toDate(value, now: DateConversion.environmentStamp(customization).datestampValue, in: customization) else { return nil }
                return source.token(.unixTimestamp, spanning: [token], metadata: TokenMetadata(value: date))
            default: return nil
            }
        }
    }

    private func hasPhraseVariable(_ tokens: [Token], before end: Int) -> Bool {
        let names = variables.allVariables().map(\.name).filter { $0.contains(where: \.isWhitespace) }
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        guard !names.isEmpty else { return false }
        return (0..<end).contains { start in names.contains { span(tokens, from: start, matching: $0).map { $0 < end } == true } }
    }

    private static let nothingToConvert: TokenTypes = [.wordComment, .unidentified, .converterSymbol, .hashtag, .bracket]

    private static func stepValue(_ token: Token) -> Decimal? {
        switch token.type {
        case .number, .fraction: token.children.first?.type == .operator ? nil : token.value?.decimalValue
        case .percentage: token.children.first?.value?.decimalValue.map { $0 / 100 }
        default: nil
        }
    }

    /// A minus between a converter's word and its number is the number's sign (`37 rounded to nearest -10` = 40, `first to nearest -1/2`).
    /// The parts of each number are returned by its location, for a number no converter takes (`5 km next - 3`); after an ordinal word with
    /// no value since, the number keeps its sign.
    private func mergingSigns(_ tokens: [Token], _ words: Set<String>) -> ([Token], [Int: [Token]]) {
        guard tokens.contains(where: { $0.is(.operator, .subtractionOperator) }) else { return (tokens, [:]) }
        var result: [Token] = []
        var signs: [Int: [Token]] = [:]
        var index = 0
        while index < tokens.count {
            guard tokens[index].is(.operator, .subtractionOperator), let word = result.last(where: { !$0.isWhitespace }), !Self.nesting.contains(word.type),
                  words.contains(word.stringValue.lowercased()), let end = tokens[(index + 1)...].firstIndex(where: { !$0.isWhitespace }),
                  let step = Self.stepValue(tokens[end]) else {
                result.append(tokens[index])
                index += 1
                continue
            }
            let parts = Array(tokens[index...end])
            let number = source.token(.number, .decimalNumber, spanning: parts, metadata: TokenMetadata(value: .decimal(-step)))
            let last = result.last { Self.values.contains($0.type) }
            if last?.type != .ordinalWord || end > index + 1 { signs[number.range.location] = parts }
            result.append(number)
            index = end + 1
        }
        return (result, signs)
    }

    private static let values: TokenTypes = [.ordinalWord, .number, .numberWord, .percentage, .unitExpression, .fraction, .subexpression, .variable]

    private func match(_ tokens: [Token], _ significant: [Int], _ lowercased: [String], end: Int, _ list: ConverterList, _ disabled: Set<ConverterIdentifier>,
                       _ targets: [ConverterTarget]) -> (Int, ConverterIdentifier)? {
        if end >= 1, tokens[significant[end - 1]].type == .converterSymbol, let target = targets.first(where: { $0.matches(tokens[significant[end]]) }) {
            return (2, target.identifier)
        }
        return list.firstCandidate(endingWith: lowercased[end], tokens[significant[end]].type) { prototype in
            let count = prototype.elements.count
            guard count <= end + 1, !disabled.contains(prototype.identifier) else { return nil }
            let start = end - count + 1
            guard prototype.elements.indices.reversed().allSatisfy({ prototype.elements[$0].matches(tokens[significant[start + $0]], lowercased: lowercased[start + $0]) }) else { return nil }
            return (count, prototype.identifier)
        }
    }
}
