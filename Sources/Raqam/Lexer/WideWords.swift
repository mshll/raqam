import Foundation

/// Japanese, Chinese and Korean write words side by side: where known words cover all of a word no list holds, the names in it (days, places,
/// units, money, spoken amounts) are cut off, and what stands between them reads as it does after a space (`クリスマスまで何日` = `クリスマス`, `まで何日`).
/// A word with an unknown part stays whole.
struct WideWords {
    private let setup: Lexer.Setup
    private let phrases: ExpressionCatalogue
    private let variables: VariableList

    /// A longer run is prose, and the cuts of a run grow with its square.
    private static let longestRun = 40
    private static let longestWord = 16

    static func split(_ tokens: [Token], _ context: ParseContext, _ setup: Lexer.Setup) -> [Token] {
        guard ["ja", "ko", "zh-Hans"].contains(StaticResources.vocabularyLanguage), tokens.contains(where: mayHoldWords) else { return tokens }
        let words = WideWords(setup: setup, phrases: .current(ExpressionCatalogue.Key(context.customization.featureFlags)), variables: context.variables)
        let nameEnd = tokens.firstIndex { $0.type == .equals } ?? 0
        return tokens.splicing { index, token in
            guard index >= nameEnd, mayHoldWords(token) else { return nil }
            if let count = HanNumerals.value(of: token.stringValue), words.isCounted(tokens, index) { return [token.counting(count)] }
            let pieces = words.pieces(of: token)
            for piece in pieces?.dropFirst() ?? [] { context.wideCuts.insert(piece.range.location) }
            return pieces
        }
    }

    private static func mayHoldWords(_ token: Token) -> Bool {
        guard token.type == .wordComment, token.subtokens == nil, (1...longestRun).contains(token.stringValue.count) else { return false }
        return token.stringValue.unicodeScalars.allSatisfy { $0.value >= 0x3000 }
    }

    private func pieces(of token: Token) -> [Token]? {
        let characters = Array(token.stringValue)
        guard variables[token.stringValue] == nil, let ends = cuts(characters) else { return nil }
        var start = 0, location = token.range.location
        return ends.enumerated().map { position, end in
            let text = String(characters[start..<end])
            let word = Token(type: .wordComment, stringValue: text, range: Token.Range(location: location, length: text.utf16.count))
            start = end
            location += text.utf16.count
            if position + 1 < ends.count, let count = HanNumerals.value(of: text), countsNext(characters[end..<ends[position + 1]]) { return word.counting(count) }
            return setup.fixture(text[...]).map { word.retyped($0.type, $0.subType) } ?? word
        }
    }

    /// Whether a numeral stands beside an operator or before a unit.
    private func isCounted(_ tokens: [Token], _ index: Int) -> Bool {
        let next = tokens[(index + 1)...].first { !$0.isWhitespace }, previous = tokens[..<index].last { !$0.isWhitespace }
        return next?.type == .operator || previous?.type == .operator || next.map { countsNext($0.stringValue[...]) } == true
    }

    private func countsNext(_ word: some Sequence<Character>) -> Bool {
        let word = String(word)
        return setup.isUnit(word) || setup.isCurrency(word)
    }

    /// The ends of the pieces, nil for a known word, for one with an unknown part and for one without a name.
    private func cuts(_ characters: [Character]) -> [Int]? {
        let count = characters.count
        if count <= Self.longestWord, isKnown(String(characters)) { return nil }
        /// The fewest words from each position to the end, and the end of the first of them, the longest one.
        var best: [(words: Int, end: Int)?] = Array(repeating: nil, count: count) + [(0, count)]
        for start in (0..<count).reversed() {
            for end in ((start + 1)...min(count, start + Self.longestWord)).reversed() {
                guard let rest = best[end], rest.words + 1 < best[start]?.words ?? .max, isKnown(String(characters[start..<end])) else { continue }
                best[start] = (rest.words + 1, end)
            }
        }
        var ends: [Int] = [], start = 0, followsName = true, opensWithName = false, namesMoney = false, namesMore = false, links: [TokenType?] = []
        while start < count {
            guard let end = best[start]?.end else { return nil }
            let word = String(characters[start..<end]), isName = isName(word)
            if start == 0 { opensWithName = isName }
            if isName, !setup.isUnit(word) { if setup.isCurrency(word) { namesMoney = true } else { namesMore = true } }
            // `は何キロ` is a unit's name with its particle.
            let link = isName ? word.prefix(1) : word[...], linkType = setup.fixture(link)?.type
            if !isName || start > 0 && linkType == .prepositionWord { links.append(linkType) }
            if isName || followsName { ends.append(end) } else { ends[ends.count - 1] = end }
            followsName = isName
            start = end
        }
        // Units side by side or joined are read together (`年と月`, `초당 비트`; not `マイルは何キロ`), and so is money after a converter word
        // (`转换成人民币`).
        let areUnitsApart = !links.isEmpty && links.allSatisfy { $0 == .prepositionWord || $0 == .grammarSuffix }
        return ends.count > 1 && (namesMore || namesMoney && opensWithName || areUnitsApart) ? ends : nil
    }

    private func isKnown(_ word: String) -> Bool {
        setup.fixture(word[...]) != nil || phrases.hasRun(word) || setup.numberWord(word[...]) != nil || isName(word)
    }

    private func isName(_ word: String) -> Bool {
        variables[word] != nil || SpokenPhrases.hasPhrase(word) || HanNumerals.value(of: word) != nil || setup.isUnit(word) || setup.isCurrency(word)
            || setup.fixture(word[...])?.type == .dateWord || setup.isMonth(word) || setup.isWeekday(word)
            || setup.isDayName(word) || setup.endsWithName([word])
    }
}

/// Counts in Han numerals: `三` = 3, `两` = 2, `二十五` = 25, `一百` = 100, `三万五千` = 35,000.
enum HanNumerals {
    private static let digits: [Character: Decimal] = ["〇": 0, "零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
    private static let small: [Character: Decimal] = ["十": 10, "百": 100, "千": 1000]
    private static let large: [Character: Decimal] = ["万": 10_000, "億": 100_000_000, "亿": 100_000_000]

    static func value(of text: String) -> Decimal? {
        guard let first = text.first, digits[first] != nil || first == "十" else { return nil }
        var total = Decimal(0), group = Decimal(0), digit: Decimal?
        for character in text {
            if let value = digits[character] {
                guard digit == nil || digit == 0 else { return nil }
                digit = value
            } else if let scale = small[character] {
                group += (digit ?? 1) * scale
                digit = nil
            } else if let scale = large[character] {
                total += (group + (digit ?? 0)) * scale
                (group, digit) = (0, nil)
            } else {
                return nil
            }
        }
        let value = total + group + (digit ?? 0)
        return value.isNaN ? nil : value
    }
}

private extension Token {
    func counting(_ count: Decimal) -> Token {
        Token(type: .number, subType: .decimalNumber, stringValue: stringValue, range: range, metadata: TokenMetadata(value: .decimal(count)))
    }
}
