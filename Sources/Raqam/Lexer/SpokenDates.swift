import Foundation

/// Quarters and years said in words, turned into the tokens of their written form: `first quarter of 2024` = `Q1 of 2024`, `1. Quartal`, `3-й квартал`,
/// `第1四半期`, `март 2024 года` = `март 2024`.
extension Lexer {
    static func readSpokenDates(_ tokens: [Token], _ source: Source, _ setup: Setup) -> [Token] {
        guard setup.readsCalendar else { return tokens }
        return joinYearWords(turnYearQuarters(joinQuarters(tokens, source, setup), setup), setup)
    }

    private static func joinQuarters(_ tokens: [Token], _ source: Source, _ setup: Setup) -> [Token] {
        guard tokens.contains(where: { quarterNameLength($0, setup) != nil }) else { return tokens }
        var result = tokens
        var index = 0
        while index < result.count {
            if let length = quarterNameLength(result[index], setup),
               let (first, number) = ordinal(before: index, in: result, setup) ?? nativeOrdinal(before: index, nameLength: length, in: result, source),
               !measures(after: index, in: result, setup) {
                let article = result[..<first].lastIndex { !$0.isWhitespace }.flatMap { result[$0].is(.grammarArticleWord, .definiteGrammarArticleWord) ? $0 : nil }
                let start = article ?? first
                let range = Token.Range(location: result[start].range.location, length: result[index].range.upperBound - result[start].range.location)
                result.replaceSubrange(start...index, with: [Token(type: .wordComment, stringValue: "Q\(number)", range: range)])
                index = start
            }
            index += 1
        }
        return result
    }

    /// `2024 Q1` = `Q1 2024`, each token at the place of the other. A year after a month or another quarter belongs to that (`March 4 2024 Q1`,
    /// `Q1 2024 Q2`).
    private static func turnYearQuarters(_ tokens: [Token], _ setup: Setup) -> [Token] {
        guard tokens.contains(where: isQuarter) else { return tokens }
        var result = tokens
        for index in result.indices.dropFirst(2) where isQuarter(result[index]) && result[index - 1].isWhitespace && isYear(result[index - 2]) {
            let before = Array(result[..<(index - 2)].reversed().lazy.filter { !$0.isWhitespace }.prefix(2)), after = result[(index + 1)...].first { !$0.isWhitespace }
            guard !before.contains(where: { isQuarter($0) || setup.isMonth($0.stringValue) }), before.first.map(isYear) != true,
                  after.map({ isQuarter($0) || isYear($0) || setup.isMonth($0.stringValue) }) != true else { continue }
            let (year, quarter) = (result[index - 2], result[index])
            result[index - 2] = Token(type: quarter.type, subType: quarter.subType, stringValue: quarter.stringValue, range: year.range)
            result[index] = Token(type: year.type, subType: year.subType, stringValue: year.stringValue, range: quarter.range, metadata: TokenMetadata(value: year.value))
        }
        return result
    }

    private static func isQuarter(_ token: Token) -> Bool {
        token.type == .wordComment && token.stringValue.count == 2 && "Qq".contains(token.stringValue.first!) && "1234".contains(token.stringValue.last!)
    }

    /// The length of the quarter's name a token is, or ends with in Han text (`第一季度`).
    private static func quarterNameLength(_ token: Token, _ setup: Setup) -> Int? {
        if token.is(.dateWord, .dateWordQuarter) { return token.stringValue.count }
        guard token.type == .wordComment, token.stringValue.last.map({ !$0.isASCII }) == true else { return nil }
        return (2...3).first { $0 < token.stringValue.count && setup.fixture(token.stringValue.suffix($0)) == Fixture(.dateWord, .dateWordQuarter) }
    }

    private static func ordinal(before index: Int, in tokens: [Token], _ setup: Setup) -> (start: Int, number: Int)? {
        guard tokens[index].type == .dateWord, let last = tokens[..<index].lastIndex(where: { !$0.isWhitespace }) else { return nil }
        let word = tokens[last]
        if let number = ordinals[word.subType] { return (last, number) }
        if setup.isSecond(word.stringValue.lowercased()) { return (last, 2) }
        if StaticResources.vocabularyLanguage == "ru", let number = quarterNumber(word) { return (last, number) }
        guard word.type == .ordinalSuffix || word.type == .dot, last > 0 else { return nil }
        let isHyphenated = last > 1 && tokens[last - 1].is(.operator, .subtractionOperator)
        let start = isHyphenated ? last - 2 : last - 1
        return quarterNumber(tokens[start]).map { (start, $0) }
    }

    /// `第1四半期`, `1분기`, `一季度`. A Japanese count without `第` is a length (`2四半期`).
    private static func nativeOrdinal(before index: Int, nameLength: Int, in tokens: [Token], _ source: Source) -> (start: Int, number: Int)? {
        guard ["ja", "ko", "zh-Hans"].contains(StaticResources.vocabularyLanguage), let end = source.index(utf16: tokens[index].range.upperBound),
              let number = quarterDigit(source, end - nameLength - 1) else { return nil }
        let hasPrefix = end - nameLength - 2 >= 0 && source.chars[end - nameLength - 2] == "第"
        guard hasPrefix || StaticResources.vocabularyLanguage != "ja" else { return nil }
        let first = source.range(end - nameLength - (hasPrefix ? 2 : 1), end).location
        return tokens[...index].lastIndex { $0.range.location == first }.map { ($0, number) }
    }

    /// The quarter a digit or Han numeral at `position` names, not as part of a longer number or of a count (`前三季度`).
    static func quarterDigit(_ source: Source, _ position: Int) -> Int? {
        guard position >= 0, let index = quarterDigits.firstIndex(where: { $0.contains(source.chars[position]) }) else { return nil }
        if position > 0, source.chars[position - 1].isASCIIDigit || "前近十百".contains(source.chars[position - 1]) { return nil }
        return index + 1
    }

    private static let quarterDigits: [Set<Character>] = [["1", "一"], ["2", "二"], ["3", "三"], ["4", "四"]]
    private static let ordinals: [TokenSubType: Int] = [.ordinalWordFirst: 1, .ordinalWordSecond: 2, .ordinalWordThird: 3, .ordinalWordFourth: 4]

    private static func quarterNumber(_ token: Token) -> Int? {
        token.is(.number, .decimalNumber) ? Int(token.stringValue).flatMap { (1...4).contains($0) ? $0 : nil } : nil
    }

    /// `first quarter mile`, `first quarter of an hour`, `first quarter moon`: no quarter of a year.
    private static func measures(after index: Int, in tokens: [Token], _ setup: Setup) -> Bool {
        let next = { (index: Int) in tokens[(index + 1)...].firstIndex { !$0.isWhitespace } }
        guard let after = next(index) else { return false }
        if tokens[after].is(.grammarPossessiveWord, .grammarPossessiveWordOf) { return next(after).map { !isYear(tokens[$0]) } ?? false }
        return tokens[after].type == .wordComment && (setup.isUnit(tokens[after].stringValue) || tokens[after].stringValue.lowercased() == "moon")
    }

    private static func isYear(_ token: Token) -> Bool {
        token.is(.number, .decimalNumber) && token.stringValue.count == 4 && token.stringValue.allSatisfy(\.isASCIIDigit)
    }

    /// The Russian word for year after a month's or quarter's year is part of the date.
    private static func joinYearWords(_ tokens: [Token], _ setup: Setup) -> [Token] {
        guard StaticResources.vocabularyLanguage == "ru", tokens.contains(where: { isYearWord($0) }) else { return tokens }
        var result = tokens
        var index = 0
        while index < result.count {
            if isYearWord(result[index]), let year = result[..<index].lastIndex(where: { !$0.isWhitespace }), isYear(result[year]),
               let day = result[..<year].last(where: { !$0.isWhitespace })?.stringValue, setup.isMonth(day) || DateScanner.isQuarterWord(day) {
                let end = index + 1 < result.count && result[index].stringValue == "г" && result[index + 1].type == .dot ? index + 1 : index
                let range = Token.Range(location: result[year].range.location, length: result[end].range.upperBound - result[year].range.location)
                result.replaceSubrange(year...end, with: [Token(type: .number, subType: .decimalNumber, stringValue: result[year].stringValue, range: range, metadata: result[year].metadata)])
                index = year
            }
            index += 1
        }
        return result
    }

    private static func isYearWord(_ token: Token) -> Bool {
        ["г", "года", "году"].contains(token.stringValue)
    }
}
