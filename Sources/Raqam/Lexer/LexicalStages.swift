import Foundation

extension Lexer {
    /// A trailing comment keeps its tokens as lexed: no logical nots, sign merges or number word folds after its start.
    /// `phraseSetup` is given for the text of a function phrase, whose words are the ones a line's glued words are cut into.
    static func lexicalTokens(_ context: ParseContext, _ phraseSetup: Setup? = nil) -> [Token] {
        let source = context.source
        let setup = phraseSetup ?? Setup(context)
        let words = segmentApostropheWords(phraseSetup == nil ? WideWords.split(tokens(context, setup), context, setup) : tokens(context, setup), context, setup)
        let lexed = splitSuffixWords(segmentHanFixtures(joinCustomTypePhrases(matchPhrases(words, source, setup), context, setup), context, setup), context, setup)
        let commentStart = context.commenting.trailingComments ? Comments.trailingCommentStart(lexed) ?? lexed.count : lexed.count
        var tokens = commentStart == lexed.count ? lexed : Array(lexed[..<commentStart])
        tokens = markLogicalNots(joinArrows(tokens, source))
        tokens = joinFractionalContinuations(tokens, context, setup)
        tokens = ignoringFinalEquals(tokens)
        tokens = markScaleWords(tokens, source, setup)
        if phraseSetup == nil {
            tokens = joinRatios(readSpokenDates(tokens, source, setup), source)
            tokens = SpokenPhrases.read(tokens, context) { setup.isUnit($0) || setup.isCurrency($0) }
            tokens = MathNotation.read(LongSpan.read(tokens, context, setup), source)
        }
        tokens = SpokenAmounts.read(tokens, context, isUnit: setup.isUnit) { setup.isMonth($0) || setup.isWeekday($0) }
        tokens = mergeSigns(tokens, source, variables: context.variables, setup: setup)
        let folded = foldNumberWords(tokens, source, variables: context.variables)
        return commentStart == lexed.count ? folded : folded + lexed[commentStart...]
    }

    /// `5 km -> m` converts; `5 -> 3` compares with -3.
    private static func joinArrows(_ tokens: [Token], _ source: Source) -> [Token] {
        guard let head = tokens.indices.dropLast().first(where: { tokens[$0 + 1].is(.operator, .greaterThan) && tokens[$0].is(.operator, .subtractionOperator)
                && tokens[$0].range.upperBound == tokens[$0 + 1].range.location }),
              tokens[..<head].contains(where: { $0.type == .number || $0.type == .numberWord }),
              let next = tokens[(head + 2)...].first(where: { !$0.isWhitespace }), ![TokenType.number, .numberWord, .bracket, .operator].contains(next.type) else { return tokens }
        var result = tokens
        result.replaceSubrange(head...head + 1, with: [source.token(.converterSymbol, .converterSymbolTo, spanning: Array(tokens[head...head + 1]), keepChildren: false)])
        return result
    }

    /// `3 + 5 =` asks for the answer; `x =` declares nothing yet.
    private static func ignoringFinalEquals(_ tokens: [Token]) -> [Token] {
        guard let last = tokens.lastIndex(where: { !$0.isWhitespace }), tokens[last].type == .equals,
              !tokens[..<last].contains(where: { $0.type == .equals }), tokens[..<last].contains(where: { $0.type == .operator || $0.type == .percentageSymbol }) else { return tokens }
        var result = tokens
        result[last] = tokens[last].retyped(.wordComment, .notSpecified)
        return result
    }

    /// Zh, ja and ko only: a word that ends in a suffix word (the longest first) and is longer than it splits once into the rest and the
    /// suffix word, typed as its fixture: ja `what` = `wh`, `at`; ko `까지의` = `까지`, `의`. A grammarSuffix-only word cuts only when the rest
    /// is a fixture or a unit name (ko `kg을`, `까지에서`; `사과을` stays whole). The rest is typed as a fixture when it is one, else stays a word.
    static func splitSuffixWords(_ tokens: [Token], _ context: ParseContext, _ setup: Setup) -> [Token] {
        guard setup.isCJKIdentifier else { return tokens }
        // A declared name is one word: `what = 5` declares `what`.
        let nameEnd = tokens.firstIndex { $0.type == .equals } ?? 0
        return tokens.splicing { index, token in
            let text = token.stringValue
            if token.type == .statisticType, index > 0, !tokens[index - 1].isWhitespace, let parts = possessedStatistic(token, setup) { return parts }
            guard index >= nameEnd, token.type == .wordComment, token.subtokens == nil, !setup.isUnit(text) else { return nil }
            for word in setup.suffixWords where word.count < text.count && text.hasSuffix(word) {
                let rest = text.dropLast(word.count)
                guard let fixture = setup.fixture(word[...]) else { continue }
                if fixture.type == .grammarSuffix, setup.fixture(rest) == nil, !setup.isUnit(String(rest)) {
                    continue
                }
                let length = rest.utf16.count
                context.suffixCuts.insert(token.range.location + length)
                let head = Token(type: .wordComment, stringValue: String(rest), range: Token.Range(location: token.range.location, length: length))
                let tail = Token(type: fixture.type, subType: fixture.subType, stringValue: word,
                                 range: Token.Range(location: token.range.location + length, length: word.utf16.count))
                let restFixture = setup.fixture(rest)
                return [restFixture.map { head.retyped($0.type, $0.subType) } ?? head, tail]
            }
            return nil
        }
    }

    /// `3、5、10の合計`: the possessive and the name of the statistic after the glued list.
    private static func possessedStatistic(_ token: Token, _ setup: Setup) -> [Token]? {
        let link = token.stringValue.prefix(1), name = token.stringValue.dropFirst()
        guard let possessive = setup.fixture(link), possessive.type == .grammarPossessiveWord, let statistic = setup.fixture(name), statistic.type == .statisticType else { return nil }
        return [
            Token(type: possessive.type, subType: possessive.subType, stringValue: String(link), range: Token.Range(location: token.range.location, length: 1)),
            Token(type: statistic.type, subType: statistic.subType, stringValue: String(name), range: Token.Range(location: token.range.location + 1, length: token.range.length - 1)),
        ]
    }

    /// A word with an apostrophe or `#` that lexes one character at a time (`BaseLexemes`): its lexemes are identified (numbers, scalar and
    /// one-letter vocabulary letters, a quarter `Q1`, a vocabulary word) or not, and neighbouring unidentified lexemes join: `abc'Q1` =
    /// `a`, `b`, `c'`, `Q1`; it `dell'Q1` = `d`, `e`, `ll'`, `Q1`; `xx'5` = `x`, `x`, `'`, `5`; `zab'ab5` = `z`, `a`, `b`, `'ab5`; `zz'q1`
    /// = `zz'`, `q1`; `zab#` = `z`, `a`, `b`, `#`; `abar#` = `a`, `b`, `a`, `r#`; `q#` one word. `dell'a` is one word lexeme.
    static func segmentApostropheWords(_ tokens: [Token], _ context: ParseContext, _ setup: Setup) -> [Token] {
        let source = context.source, numbers = setup.numbers
        var result = TokenRewrite(tokens)
        var i = 0
        while i < tokens.count {
            let token = tokens[i]
            // The word, with the glued words, units and numbers the lexer split off it (`abc'` `5`, `dell'` `anno` `5`).
            var end = i + 1
            while end < tokens.count, tokens[end].subtokens == nil, tokens[end].range.location == tokens[end - 1].range.upperBound, !context.wideCuts.contains(tokens[end].range.location),
                  tokens[end].type == .wordComment || tokens[end].type == .unit || tokens[end].type == .hash || tokens[end].is(.number, .decimalNumber) {
                end += 1
            }
            guard token.type == .wordComment || token.type == .hash, token.subtokens == nil, let start = source.index(utf16: token.range.location),
                  let wordEnd = source.index(utf16: tokens[end - 1].range.upperBound),
                  // Under zh a wordNumberCluster cannot start at a non-ASCII letter: `é1` = `é`, `1`.
                  source.chars[start..<wordEnd].contains(where: { $0 == "'" || $0 == "#" }) || !source.chars[start].isASCII && setup.isZh && !setup.endsWithName([token.stringValue]) && !setup.isDayName(token.stringValue),
                  source.chars[start] != "#" || start + 1 < wordEnd && source.chars[start + 1].isLetter,
                  BaseLexemes.splitsPerCharacter(source.chars, start, wordEnd, zh: setup.isZh(source.chars, start, wordEnd)) else {
                result.keep(i)
                i += 1
                continue
            }
            // Lexemes as (start, end, identified).
            var pieces: [(start: Int, end: Int, identified: Bool, number: Bool)] = []
            for lexeme in BaseLexemes.lexemes(source.chars, start, wordEnd, zh: setup.isZh(source.chars, start, wordEnd)) {
                let text = source.substring(lexeme.start, lexeme.end)
                let isQuarter = text.count == 2 && (text.first == "Q" || text.first == "q") && ("1"..."4").contains(text.last!)
                let identified: Bool
                switch lexeme.kind {
                case .number: identified = true
                case .word, .wordNumberCluster, .other:
                    let single = text.count == 1 && text.first!.isLetter && setup.isScalarLetter(String(text))
                    identified = single || isQuarter || text.first!.isLetter && setup.fixture(text) != nil
                // A symbol joins unidentified neighbours unless it is vocabulary (`が$5` = `が$`, 5).
                case .symbol: identified = setup.fixture(text) != nil
                default: identified = true
                }
                if !identified, let last = pieces.last, !last.identified {
                    pieces[pieces.count - 1].end = lexeme.end
                } else {
                    pieces.append((lexeme.start, lexeme.end, identified, lexeme.kind == .number))
                }
            }
            // A scalar letter glued after a number joins it: `#a1b#` = `#`, `a`, `1b` (1G), `#`.
            var powers: [Int: Int] = [:]
            var k = 0
            while k + 1 < pieces.count {
                if pieces[k].number, pieces[k + 1].start == pieces[k].end, pieces[k + 1].end - pieces[k + 1].start == 1,
                   let power = setup.scalar(String(source.substring(pieces[k + 1].start, pieces[k + 1].end))) {
                    pieces[k].end = pieces[k + 1].end
                    powers[pieces[k].start] = power
                    pieces.remove(at: k + 1)
                }
                k += 1
            }
            let original = tokens[i..<end].compactMap { source.index(utf16: $0.range.location) }
            // An unidentified letter glued after a number stays whole (`#a1bc#`).
            let numberBeforeLetter = pieces.indices.dropLast().contains { pieces[$0].number && !pieces[$0 + 1].identified && source.chars[pieces[$0 + 1].start].isLetter }
            guard pieces.map(\.start) != original, !numberBeforeLetter else {
                result.keep(i..<end)
                i = end
                continue
            }
            for piece in pieces {
                let a = piece.start, b = piece.end
                if piece.number, let power = powers[a] {
                    let mantissa = numbers.value(source.string(a, b - 1))
                    var token = source.token(.number, .decimalNumber, a, b, value: mantissa.map { .decimal($0 * Decimal(sign: .plus, exponent: power, significand: 1)) })
                    token.metadata?.scalarSymbol = String(source.substring(b - 1, b))
                    result.append(token)
                } else if piece.number {
                    result.append(source.token(.number, .decimalNumber, a, b, value: numbers.value(source.string(a, b)).map(EvaluationResult.decimal)))
                } else if source.substring(a, b) == "#" {
                    result.append(source.token(.hash, .notSpecified, a, b))
                } else if piece.identified, let fixture = setup.fixture(source.substring(a, b)) {
                    result.append(source.token(fixture.type, fixture.subType, a, b))
                } else {
                    result.append(source.token(.wordComment, a, b))
                }
            }
            i = end
        }
        return result.tokens
    }

    /// Zh only: a Han character that is a fixture on its own is its own token, wherever it sits in a word; the other characters of the word
    /// stay together: `作为` = `作`, `为`; `中作为` = `中作`, `为`; `日本` = `日`, `本`; `东的京` = `东`, `的`, `京`; `abc为def` = `abc`, `为`, `def`. A fixture
    /// piece and the glued piece after it join when together they are a fixture: `每天` stays the daily word. `一天`, `东京`, `abc中文` stay whole, and so does the name of a place or day.
    static func segmentHanFixtures(_ tokens: [Token], _ context: ParseContext, _ setup: Setup? = nil) -> [Token] {
        let setup = setup ?? Setup(context)
        guard context.source.chars.contains(where: isHan), setup.isZh else { return tokens }
        return tokens.splicing { index, token in
            let text = token.stringValue
            // After a glued number the ordinal suffix stays one (`12日是` = ordinal `12日`, `是`).
            let afterNumber = index > 0 && tokens[index - 1].type == .number && tokens[index - 1].range.upperBound == token.range.location
            guard token.subtokens == nil, text.count >= 2, token.type == .wordComment || setup.fixture(text[...]) == Fixture(token.type, token.subType),
                  text.contains(where: { isHan($0) && setup.exactFixture(String($0)) != nil }), !setup.endsWithName([text]), !setup.isDayName(text) else { return nil }
            var pieces: [(text: String, fixture: Fixture?)] = []
            // A quarter before the Han text is a lexeme of its own (`Q1作为` = `Q1`, `作`, `为`); a plain word joins (`Q5作为` = `Q5作`, `为`).
            let lead = text.prefix { !isHan($0) }
            if lead.count == 2, lead.first == "Q" || lead.first == "q", let quarter = Int(lead.dropFirst()), (1...4).contains(quarter) {
                pieces.append((String(lead), Fixture(.wordComment)))
            }
            for character in text.dropFirst(pieces.first?.text.count ?? 0) {
                if isHan(character), let fixture = setup.exactFixture(String(character)) {
                    pieces.append((String(character), fixture))
                } else if let last = pieces.last, last.fixture == nil {
                    pieces[pieces.count - 1].text.append(character)
                } else {
                    pieces.append((String(character), nil))
                }
            }
            var joined: [(text: String, fixture: Fixture?)] = []
            for piece in pieces {
                if piece.fixture == nil, let last = joined.last, last.fixture != nil, let fixture = setup.exactFixture(last.text + piece.text) {
                    joined[joined.count - 1] = (last.text + piece.text, fixture)
                } else {
                    joined.append((piece.text, piece.fixture ?? setup.exactFixture(piece.text)))
                }
            }
            guard joined.count > 1 else { return nil }
            var location = token.range.location
            return joined.indices.map { k in
                let piece = joined[k]
                defer { location += piece.text.utf16.count }
                // An ordinal suffix alone is a word the units stage reads (`日本` = unit `日`, `本`).
                let fixture = piece.fixture.flatMap { $0.type == .ordinalSuffix && !(k == 0 && afterNumber) ? nil : $0 } ?? Fixture(.wordComment)
                return Token(type: fixture.type, subType: fixture.subType, stringValue: piece.text, range: Token.Range(location: location, length: piece.text.utf16.count))
            }
        }
    }

    /// A custom type symbol with spaces is one `customType` token when its words follow each other: `banana split`.
    static func joinCustomTypePhrases(_ tokens: [Token], _ context: ParseContext, _ setup: Setup) -> [Token] {
        let phrases = setup.customTypePhrases.map { $0.split(whereSeparator: \.isWhitespace).map(String.init) }
        guard !phrases.isEmpty else { return tokens }
        var result: [Token] = []
        var i = 0
        outer: while i < tokens.count {
            for words in phrases where i + 2 * words.count - 1 <= tokens.count {
                let span = tokens[i..<(i + 2 * words.count - 1)]
                let matches = span.enumerated().allSatisfy { offset, token in
                    offset % 2 == 1 ? token.isWhitespace : token.stringValue == words[offset / 2] && !token.isWhitespace
                }
                if matches {
                    result.append(context.source.token(.customType, spanning: Array(span), keepChildren: false))
                    i += 2 * words.count - 1
                    continue outer
                }
            }
            result.append(tokens[i])
            i += 1
        }
        return result
    }
}

/// The offsets where one pass cut words in one parse.
final class WordCuts: @unchecked Sendable {
    private var offsets: Set<Int> = []

    func insert(_ offset: Int) { offsets.insert(offset) }

    func contains(_ offset: Int) -> Bool { offsets.contains(offset) }

    /// Whether a span from `start` to `end` begins or ends at a cut.
    func splits(_ start: Int, _ end: Int) -> Bool {
        !offsets.isEmpty && (offsets.contains(start) || offsets.contains(end))
    }
}
