import Foundation

/// Catalogue units, after currencies have claimed their words: the longest run of tokens from a word whose source text is a unit key (`km`,
/// `fl oz`, `km/h`, `m s^-2`, `L / 100 km`, `m²` with its empty exponent number), and the rest of a number cluster (`5km`, `5km/h`), whole
/// first, then a one-character scalar and a unit (`5kft` = 5,000 ft).
extension ParseContext {
    func recognizingCatalogueUnits(_ tokens: [Token]) -> [Token] {
        let list = UnitList.current(customization)
        let currencyFirstWords = CurrencyCatalogue.current(customization).firstWords
        var result = TokenRewrite(tokens)
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            let recognized = result.built.last { !$0.isWhitespace }
            let words = recognized?.is(.operator, .divisionOperator) == true ? Self.perWords : Int.max
            if Self.unitStarts.contains(token.type), isUnitStart(tokens, index, after: recognized), let (end, unit) = span(tokens, from: index, start: token.range.location, list, currencyFirstWords, words: words),
               end > index || token.type != .converterSymbol {
                result.append(catalogueUnitToken(Array(tokens[index...end]), unit))
                index = end + 1
                continue
            }
            if token.is(.numberCluster, .numberHeadCluster), let split = clusterUnit(tokens, index, list, currencyFirstWords) {
                result.append(contentsOf: split.tokens)
                index = split.end + 1
                continue
            }
            result.keep(index)
            index += 1
        }
        return result.tokens
    }

    private static let unitStarts: TokenTypes = [
        .wordComment, .unidentified, .statisticType, .functionName, .quotationMark, .converterSymbol, .ordinalWord, .timespanWord, .dateWord,
        .ordinalSuffix, .countWord,
    ]

    /// An ordinal suffix not glued to a number names a unit (`11 st` = 11 stone, `$5/st`, zh `日 in hours`; `1st` stays an ordinal). A date word names one only after a
    /// number (fr `5 heure` = 5 heures; `(5) heure` = 5, `10 minutes en heure` = 10 min; it `3 watt ora / ora` = 3 W).
    /// `"` that is no inch mark (`InchMarks`) is inches after a feet amount only (`6 ' 2 "`);
    /// `in` takes no superscript except as a target (`5 in²` = 5, `5 in^2` = 5 in², `1000 bushel in in³` converts into inches); `min` is a word
    /// function first or after a word (`min 3`), a unit after one read so far (`5 s min`); a scalar glued to a bracket scales it (`(2)M` = 2M, `(2)k` = 2,000).
    private func isUnitStart(_ tokens: [Token], _ index: Int, after recognized: Token?) -> Bool {
        let token = tokens[index]
        let previous = tokens[..<index].last { !$0.isWhitespace }
        switch token.type {
        case .quotationMark:
            let before = tokens[..<index].filter { !$0.isWhitespace }
            let closesQuote = before.filter { $0.type == .quotationMark }.count % 2 == 1
            return !closesQuote && before.count >= 2 && before[before.count - 2].stringValue == "'" && before.last?.type == .number
        case .ordinalSuffix:
            return index == 0 || tokens[index - 1].type != .number
        case .dateWord:
            return previous?.type == .number
        case .statisticType:
            guard let recognized, !recognized.is(.bracket, .openBracket) else { return false }
            return ![.wordComment, .unidentified].contains(recognized.type) || recognized.stringValue.lowercased() == "per"
        case _ where token.stringValue.lowercased() == "in":
            return index + 1 == tokens.count || !["²", "³"].contains(tokens[index + 1].stringValue.prefix(1)) || previous?.type == .converterSymbol
        default:
            return !(previous?.is(.bracket, .closeBracket) == true && previous?.range.upperBound == token.range.location
                && (vocabulary.scalars[token.stringValue] != nil || Self.unitScalars[token.stringValue] != nil || token.stringValue == "mm"))
        }
    }

    /// Unit names have at most 32 characters: `pounds of force per square inch` (31) is psi, `kilopound of force per square inch` (34) is
    /// words over in².
    private static let nameLimit = 32

    /// A date word ends a name (fr `5 watt heure` = 5 W, as `heure` is a time word; `5 watt heures` = 5 Wh).
    /// After `/` or `per` a name is at most five words: `5 kg/pound of force per square inch` reads `pound of force`, then `per square inch`.
    private static let perWords = 5

    /// Several tokens join only from a first word of a multi-lexeme unit name, over run-type tokens, at most four steps on
    /// (`runTokens`): `m` `s` = `ms`, `k` `m` stays `k`, unit `m`.
    private func span(_ tokens: [Token], from index: Int, start: Int, _ list: UnitList, _ currencyFirstWords: Set<String>, words: Int = .max) -> (Int, RaqamUnit)? {
        var best: (Int, RaqamUnit)?
        var end = index
        var count = 0
        let first = tokens[index].stringValue
        lazy var joins = [first, first.lowercased()].contains { list.firstWords.contains($0) || currencyFirstWords.contains($0) }
        while end < tokens.count {
            // A number cluster is a number and a word (`100km`).
            if !tokens[end].isWhitespace { count += tokens[end].type == .numberCluster ? 2 : 1 }
            let text = source.string(Token.Range(location: start, length: tokens[end].range.upperBound - start))
            guard count <= words, end == index || joins && count <= Self.runTokens && (tokens[end].isWhitespace || Self.runParts.contains(tokens[end].type)),
                  end == index || tokens[end].type != .dateWord, text.utf16.count <= Self.nameLimit, list.isPrefix(text) else { break }
            if let unit = list.unit(text) { best = (end, unit) }
            end += 1
        }
        return best
    }

    /// The start token and four more.
    private static let runParts: TokenTypes = [.wordComment, .unidentified, .operator, .number, .converterSymbol, .statisticType, .prepositionWord, .grammarPossessiveWord, .ordinalSuffix, .periodicity, .numberCluster]
    private static let runTokens = 5

    private func catalogueUnitToken(_ parts: [Token], _ unit: RaqamUnit) -> Token {
        let parts = parts.last?.range.length == 0 && parts.count > 1 ? Array(parts.dropLast()) : parts
        let unit = UnitClash.unit(unit, text: parts.map(\.stringValue).joined())
        return source.token(.unit, spanning: parts, keepChildren: false, metadata: TokenMetadata(value: .unit(unit)))
    }

    /// A short run of glued amounts after the first unit: `1h30m`, `1kg200g`, `2h15m30s`, or a bare number last (`1kg5` = 1 kg,
    /// `1ft5` = 1 foot 5 inches) except two digits under 60 after hours (`1h30` is a time) or after a capital letter but `T` (`5H3`, `5T3` = 5 t); a unit with digits stops it
    /// (`5ft3in` reads `ft3`).
    private func gluedRun(_ text: String, at location: Int, _ list: UnitList) -> [Token]? {
        guard text.utf16.count <= 32 else { return nil }
        for split in text.indices.reversed() where split > text.startIndex && text[split].isASCIIDigit && !text[text.index(before: split)].isASCIIDigit {
            let prefix = String(text[..<split])
            guard let unit = list.unit(prefix) else { continue }
            let suffix = text[split...]
            let digits = suffix.prefix { $0.isASCIIDigit }
            let rest = String(suffix[digits.endIndex...])
            let restLocation = location + prefix.utf16.count + digits.utf16.count
            guard list.unit(prefix + digits) == nil else { return nil }
            guard let number = number(String(digits), at: location + prefix.utf16.count) else { continue }
            let tail: [Token]
            if rest.isEmpty {
                guard unit.identifier != .hours || digits.count != 2 || Int(digits)! >= 60, !(prefix.count == 1 && prefix.first!.isUppercase && prefix != "T") else { return nil }
                tail = []
            } else if let restUnit = list.unit(rest) {
                tail = [Token(type: .unit, stringValue: rest, range: Token.Range(location: restLocation, length: rest.utf16.count), metadata: TokenMetadata(value: .unit(UnitClash.unit(restUnit, text: rest))))]
            } else if let more = gluedRun(rest, at: restLocation, list) {
                tail = more
            } else {
                continue
            }
            let range = Token.Range(location: location, length: prefix.utf16.count)
            return [Token(type: .unit, stringValue: prefix, range: range, metadata: TokenMetadata(value: .unit(UnitClash.unit(unit, text: prefix)))), number] + tail
        }
        return nil
    }

    /// Scalars the lexer leaves to units (`5B` is bytes, `5m` metres) scale a glued unit after them (`5Bs` = 5G s, `5mkm` = 5M km),
    /// and stay scalars glued to a closing bracket (`(2)m` = 2M, `(2)mm` = 2M).
    private static let unitScalars = ["B": 9, "m": 6, "t": 12]

    /// A unit name reaches at most `nameLimit` tokens past the cluster, so only those are read (long lines stay linear).
    private func clusterUnit(_ tokens: [Token], _ index: Int, _ list: UnitList, _ currencyFirstWords: Set<String>) -> (tokens: [Token], end: Int)? {
        let cluster = tokens[index]
        guard cluster.children.count == 2, let number = cluster.children.first, number.type == .number, let rest = cluster.children.last else { return nil }
        let window = [rest] + tokens[(index + 1)..<min(tokens.count, index + 1 + Self.nameLimit)]
        if let (end, unit) = span(window, from: 0, start: rest.range.location, list, currencyFirstWords) {
            return ([number, catalogueUnitToken(Array(window[...end]), unit)], index + end)
        }
        if let run = gluedRun(rest.stringValue, at: rest.range.location, list) { return ([number] + run, index) }
        return scaledUnit(number, rest, window, list, currencyFirstWords).map { ($0.tokens, index + $0.end) }
    }

    /// A one-character scalar then a unit name from the cluster's word on (`5kft` = 5,000 ft, `5mm` = 5M m once `mm` is not whole), as
    /// the number scaled and the unit; `end` is the window token the name ends in.
    func scaledUnit(_ number: Token, _ rest: Token, _ window: [Token], _ list: UnitList, _ currencyFirstWords: Set<String>) -> (tokens: [Token], end: Int)? {
        guard let scalar = rest.stringValue.first.map(String.init), let power = vocabulary.scalars[scalar] ?? Self.unitScalars[scalar], rest.stringValue.count > 1,
              case .decimal(let mantissa)? = number.value else { return nil }
        let unitStart = rest.range.location + scalar.utf16.count
        guard let (end, unit) = span(window, from: 0, start: unitStart, list, currencyFirstWords) else { return nil }
        var scaled = source.token(.number, .decimalNumber, spanning: [number, rest], metadata: TokenMetadata(value: .decimal(mantissa * Decimal(sign: .plus, exponent: power, significand: 1))))
        scaled.range = Token.Range(location: number.range.location, length: unitStart - number.range.location)
        scaled.stringValue = source.string(scaled.range)
        scaled.subtokens = nil
        scaled.metadata?.scalarSymbol = scalar
        let unitRange = Token.Range(location: unitStart, length: window[end].range.upperBound - unitStart)
        let unitToken = Token(type: .unit, stringValue: source.string(unitRange), range: unitRange, metadata: TokenMetadata(value: .unit(unit)))
        return ([scaled, unitToken], end)
    }
}

extension ParseContext {
    /// A scalar that is also a unit symbol splits from a currency symbol glued after it, as other scalars do (`5 B$` = 5 B, `x B$`
    /// reads `B` and `$`; `kg$` stays a word).
    func splittingUnitScalars(_ tokens: [Token]) -> [Token] {
        let symbols = CurrencyCatalogue.current(customization).symbols
        var known: [String: String?] = [:]
        let scalar = { (token: Token) -> String? in
            guard token.type == .wordComment, token.subtokens == nil else { return nil }
            if let letters = known[token.stringValue] { return letters }
            let letters = Self.unitScalar(token.stringValue, symbols)
            known[token.stringValue] = letters
            return letters
        }
        guard tokens.contains(where: { scalar($0) != nil }) else { return tokens }
        return tokens.splicing { _, token in
            guard let letters = scalar(token) else { return nil }
            let rest = String(token.stringValue.dropFirst(letters.count))
            let length = letters.utf16.count
            return Lexer.tokens(relexing(letters)).map { $0.shifted(by: token.range.location) } + Lexer.tokens(relexing(rest)).map { $0.shifted(by: token.range.location + length) }
        }
    }

    /// The scalar letters of a word that is one and a one-character currency symbol (`mm$`, `B€`).
    private static func unitScalar(_ word: String, _ symbols: [String: UnitIdentifier]) -> String? {
        guard let letters = ["mm", "B", "m", "t"].first(where: { word.hasPrefix($0) }), case let rest = String(word.dropFirst(letters.count)),
              rest.count == 1, symbols[rest] != nil else { return nil }
        return letters
    }

    /// `a` between a number or an amount and a unit is `per` (`$20 a day` = $20.00/day, `$1200 a month for a year` = $14,400.00, `3 a day`,
    /// `7% a year`, es `30 € por día`). Not after a date (`March 4 a day`, `12:30 a day`) or a fraction without a whole part and a unit
    /// (`1 1/2 cups a day` = 1.5 cup/day, `2 1/2 a day` = 2.5).
    func readingPerArticles(_ tokens: [Token]) -> [Token] {
        let productWords = vocabulary.productWords
        let isArticle = { (token: Token) in
            token.is(.grammarArticleWord, .indefiniteGrammarArticleWord) || token.type == .wordComment && token.stringValue == "an" || !productWords.isEmpty && productWords.contains(token.stringValue.lowercased())
        }
        guard tokens.contains(where: isArticle) else { return tokens }
        var result = tokens
        for index in tokens.indices.dropFirst(2).dropLast(2) where isArticle(tokens[index]) {
            guard tokens[index - 1].isWhitespace, tokens[index + 1].isWhitespace, tokens[index + 2].type == .unit else { continue }
            var start = index - 2
            let previous = { (position: Int) in tokens[..<position].lastIndex { !$0.isWhitespace } }
            let hasUnit = tokens[start].type == .unit
            if hasUnit || tokens[start].type == .percentageSymbol {
                guard let number = previous(start) else { continue }
                start = number
            }
            guard tokens[start].type == .number, !isDated(tokens[start], before: tokens[..<start]) else { continue }
            if !hasUnit, Self.endsWrittenDate(tokens, at: start) { continue }
            if let slash = previous(start), tokens[slash].is(.operator, .divisionOperator) {
                guard hasUnit, let numerator = previous(slash), let whole = previous(numerator), tokens[whole].type == .number else { continue }
            }
            result[index] = tokens[index].retyped(.operator, .divisionOperator)
        }
        return result
    }

    /// es `100 / 2 por 5` = 250, `3 m por 2 m` = 6 m²: the word between a value and a plain number or two lengths multiplies.
    func readingProductWords(_ tokens: [Token]) -> [Token] {
        let words = vocabulary.productWords
        guard !words.isEmpty, tokens.contains(where: { words.contains($0.stringValue.lowercased()) }) else { return tokens }
        var result = tokens
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        for position in significant.indices.dropFirst().dropLast() where words.contains(tokens[significant[position]].stringValue.lowercased()) {
            let left = tokens[significant[position - 1]], right = tokens[significant[position + 1]]
            let next = position + 2 < significant.count ? tokens[significant[position + 2]] : nil
            let isArea = left.value?.unitValue?.unitType == .length && next?.value?.unitValue?.unitType == .length
            guard [.number, .unit, .variable].contains(left.type) || left.is(.bracket, .closeBracket), [.number, .variable].contains(right.type) || right.is(.bracket, .openBracket),
                  isArea || next?.type != .unit, next?.type != .percentageSymbol else { continue }
            result[significant[position]] = tokens[significant[position]].retyped(.operator, .multiplicationOperator)
        }
        return result
    }

    /// The last number of a clock time or a dashed date written in digits (`12:30`, `2025-03-03`), not of `1:2` or `10-3`.
    private static func endsWrittenDate(_ tokens: [Token], at index: Int) -> Bool {
        let joins = { (position: Int, matches: (Token) -> Bool) in
            position >= 2 && tokens[position - 2].type == .number && matches(tokens[position - 1])
        }
        if joins(index, { $0.type == .colon }) { return tokens[index].range.length == 2 }
        let isDash = { (token: Token) in token.is(.operator, .subtractionOperator) }
        return joins(index, isDash) && joins(index - 2, isDash)
    }

    /// `in` after a number is inches where the amount ends (`5 in`, `4 in x 6 in`, `(5 in) * 2`), before a converter (`5 in in cm`, `7 in to cm`), after feet, operators between or not
    /// (`5 ft 3 in`, `2 ft - 3 in`), after feet and inches over it (`5 ft 6 in / 6 in` = 11), or later in a sum with feet;
    /// otherwise it stays a converter word (`5 in 3`, `$5 in` = $5.00, `3 min 9 in` = 3 min). After `to`, `as` or `in` with a
    /// unit earlier on the line it is the inches target (`5 cm to in` = 1.97 inches, `6 ft in in` = 72 inches, `6 feet tall in in`), and `5 TO in terabytes` = 5 inches, though after a bare number only a unit after it makes it one (`5 to in` = 5, `5 to in 3` = 3, `5 to in $3` = 5 inches).
    func inches(_ tokens: [Token]) -> [Token] {
        guard tokens.contains(where: { $0.is(.converterSymbol, .converterSymbolIn) }) else { return tokens }
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        var result = tokens
        let unit = UnitList.current(customization).unit("in") ?? UnitIdentifier.inches.unit
        let inches = { (token: Token) in
            var inches = token.retyped(.unit, .notSpecified, keepChildren: false)
            inches.metadata = TokenMetadata(value: .unit(unit))
            return inches
        }
        var firstUnit = significant.firstIndex { tokens[$0].type == .unit } ?? significant.count
        for (position, index) in significant.enumerated() where tokens[index].is(.converterSymbol, .converterSymbolIn) && position > 0 {
            let number = result[significant[position - 1]]
            let next = position + 1 < significant.count ? tokens[significant[position + 1]] : nil
            let followsUnit = firstUnit < position - 1
            let afterConverter = [.converterSymbolIn, .converterSymbolTo, .converterSymbolAs].contains(number.subType) && number.type == .converterSymbol
                && (followsUnit || number.subType != .converterSymbolIn && position > 1 && tokens[significant[position - 2]].type == .number && next?.type == .unit)
            let afterOperator = Self.isAfterFeetAndOperator(tokens, significant, position)
            guard number.type == .number || afterConverter || afterOperator else { continue }
            let afterAmount = afterOperator || Self.dividesFeetAndInches(result, significant, position) || position > 2 && tokens[significant[position - 2]].value?.unitValue?.identifier == .feet && tokens[significant[position - 3]].type == .number
            // `in per mile` is a target of a pace. Before a converter only one into a unit makes it inches (`5 in in cm`; `5 in in hex` = 0x5, `5 in in 3` = 3), or one after another
            // unit (`3 yd + 3 in in` = 3.0833333333 yd).
            let target = position + 2 < significant.count ? tokens[significant[position + 2]] : nil
            let isPaceTarget = next?.is(.operator, .divisionOperator) == true && next?.stringValue.first?.isLetter == true && target?.value?.unitValue?.unitType == .length
            let endsAmount = (next?.stringValue.lowercased() != "x" || target != nil) && !isPaceTarget
            guard next?.type == .converterSymbol && (target?.type == .unit || followsUnit) || afterAmount || afterConverter
                || next.map({ Self.amountEnds.contains($0.type) }) ?? true && endsAmount && Self.isPlainCount(result, significant, position - 1) else { continue }
            result[index] = inches(tokens[index])
            firstUnit = min(firstUnit, position)
        }
        for index in inchesInSumsWithFeet(result) { result[index] = inches(result[index]) }
        return result
    }

    /// A capital `A` after a number is amperes where the amount ends (`5 A`, `10 A * 12 V` = 120 W, `2 A for 3 hours`); before a word it stays an article.
    func amperes(_ tokens: [Token]) -> [Token] {
        guard tokens.contains(where: { $0.stringValue == "A" }) else { return tokens }
        let ends: TokenTypes = [.operator, .bracket, .comma, .semicolon, .equals, .conjunctionWord, .converterSymbol, .prepositionWord]
        return tokens.replacing { index, token in
            guard token.stringValue == "A", [.grammarArticleWord, .wordComment].contains(token.type), tokens[..<index].last(where: { !$0.isWhitespace })?.type == .number,
                  tokens[(index + 1)...].first(where: { !$0.isWhitespace }).map({ ends.contains($0.type) }) ?? true,
                  let unit = UnitList.current(customization).unit("amp") else { return nil }
            var amperes = token.retyped(.unit, .notSpecified, keepChildren: false)
            amperes.metadata = TokenMetadata(value: .unit(unit))
            return amperes
        }
    }

    /// A whole number under 60 after hours is minutes where the amount ends (`2h 30`, `8 hours 15 * $20`); `100 km/2 h 30` is no clock.
    func minutesAfterHours(_ tokens: [Token]) -> [Token] {
        let isHours = { (token: Token) in token.type == .unit && token.value?.unitValue?.identifier == .hours }
        guard tokens.contains(where: isHours) else { return tokens }
        let last = tokens.lastIndex { !$0.isWhitespace }
        return tokens.splicing { index, token in
            guard token.is(.number, .decimalNumber), index >= 3, tokens[index - 1].isWhitespace, isHours(tokens[index - 2]), token.stringValue.utf8.count <= 2,
                  let minutes = Int(token.stringValue), minutes < 60, let count = tokens[..<(index - 2)].lastIndex(where: { !$0.isWhitespace }),
                  tokens[count].type == .number, tokens[count].value?.decimalValue?.isInteger == true,
                  tokens[(index + 1)...].firstIndex(where: { !$0.isWhitespace }).map({ next in
                      let type = tokens[next].type
                      return Self.amountEnds.contains(type) || type == .converterSymbol || next == last && Self.lineEnds.contains(tokens[next].stringValue)
                  }) ?? true else { return nil }
            let end = Token.Range(location: token.range.upperBound, length: 0)
            return [token, Token(type: .unit, stringValue: "min", range: end, metadata: TokenMetadata(value: .unit(UnitIdentifier.minutes.unit)))]
        }
    }

    private static let amountEnds: TokenTypes = [.operator, .bracket, .comma, .semicolon, .equals, .conjunctionWord]
    private static let lineEnds: Set = [".", "?", "="]

    /// A number or fraction (`1/2 in`, `1 1/2 in`) that no currency symbol, colon, dash, slash or month before it makes money, a clock time
    /// or a date.
    private static func isPlainCount(_ tokens: [Token], _ significant: [Int], _ position: Int) -> Bool {
        let token = { (back: Int) in position >= back ? tokens[significant[position - back]] : nil }
        let isNumber = { (token: Token?) in token?.is(.number, .decimalNumber) == true }
        guard isNumber(token(0)) else { return false }
        var start = 0
        if let slash = token(1), slash.is(.operator, .divisionOperator), isNumber(token(2)), slash.range.upperBound == token(0)?.range.location,
           token(2)?.range.upperBound == slash.range.location { start = isNumber(token(3)) ? 3 : 2 }
        guard let before = token(start + 1), let first = token(start) else { return true }
        if before.is(.operator, .subtractionOperator) || before.is(.operator, .divisionOperator) { return before.range.upperBound < first.range.location }
        return [.operator, .equals, .comma, .semicolon, .conjunctionWord, .colon].contains(before.type) && before.stringValue != ":" || before.is(.bracket, .openBracket)
    }

    /// Whether the `in` ends `5 ft 6 in / 6 in`.
    private static func dividesFeetAndInches(_ tokens: [Token], _ significant: [Int], _ position: Int) -> Bool {
        guard position >= 6, tokens[significant[position - 2]].is(.operator, .divisionOperator) else { return false }
        let unit = { (back: Int) in tokens[significant[position - back]].value?.unitValue?.identifier }
        return unit(3) == .inches && unit(5) == .feet
    }

    private static let amountNumbers: TokenTypes = [.number, .numberWord]

    /// Whether the `in` ends `2 ft + 3 in`: a plain feet amount, any operators, a number (`2 ft * 3 in` = 0.5 ft², `2 ft > 3 in`). The feet of `1 yd 2 ft` are
    /// part of a larger amount (`1 yd 2 ft * 3 in` = 5 yd).
    private static func isAfterFeetAndOperator(_ tokens: [Token], _ significant: [Int], _ position: Int) -> Bool {
        var feet = position - 2
        while feet > 0, tokens[significant[feet]].type == .operator { feet -= 1 }
        guard feet > 0, feet < position - 2, amountNumbers.contains(tokens[significant[position - 1]].type), amountNumbers.contains(tokens[significant[feet - 1]].type),
              let unit = tokens[significant[feet]].value?.unitValue, unit.identifier == .feet else { return false }
        guard feet > 2, amountNumbers.contains(tokens[significant[feet - 3]].type), let larger = tokens[significant[feet - 2]].value?.unitValue else { return true }
        return larger.unitType != .length || larger.baseUnitValue <= unit.baseUnitValue
    }

    /// The `in` of amounts added to or taken from a sum that holds a length in feet (`5 ft 6 in + 3 in` = 5 feet 9 inches, `(2 ft) + 3
    /// in`). A converter or a list ends the sum (`2 ft to cm + 3 in` = 63.96 cm), and feet in a rate or a product of units are no length
    /// (`2 ft/day + 3 in` = 5 feet/day).
    private func inchesInSumsWithFeet(_ tokens: [Token]) -> [Int] {
        let parts = tokens.indices.filter { !tokens[$0].isWhitespace && tokens[$0].type != .bracket }
        let isProduct = { (token: Token) in token.type == .operator && [.multiplicationOperator, .divisionOperator, .rateFormingDivisionOperator].contains(token.subType) }
        let isSum = { (token: Token) in token.is(.operator, .additionOperator) || token.is(.operator, .subtractionOperator) }
        var result: [Int] = []
        var hasFeet = false
        for (position, index) in parts.enumerated() where position > 0 {
            let token = tokens[index], previous = tokens[parts[position - 1]]
            let isAmount = Self.amountNumbers.contains(previous.type)
            let before = isAmount && position > 1 ? tokens[parts[position - 2]] : nil
            switch token.type {
            case .converterSymbol where token.subType == .converterSymbolIn && hasFeet && isAmount && (before.map(isSum) == true || previous.children.first.map(isSum) == true):
                result.append(index)
            case .converterSymbol, .comma, .equals, .conjunctionWord:
                hasFeet = false
            case .operator where token.subType == .powerOperator && previous.type == .unit:
                hasFeet = false
            case .unit where isProduct(before ?? previous) && (!isAmount || position > 2 && tokens[parts[position - 3]].type == .unit):
                hasFeet = false
            case .unit where isAmount && token.value?.unitValue?.identifier == .feet:
                hasFeet = true
            default:
                break
            }
        }
        return result
    }
}
