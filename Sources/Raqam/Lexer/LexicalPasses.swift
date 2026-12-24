import Foundation

extension Lexer {
    /// Multi-word fixtures and number words. A phrase that starts with a statistic word stays words: es `máximo común divisor`
    /// is `máximo` (greater) and two word comments.
    static func matchPhrases(_ tokens: [Token], _ source: Source, _ setup: Setup) -> [Token] {
        var result = TokenRewrite(tokens)
        var i = 0
        while i < tokens.count {
            guard tokens[i].type != .statisticType, let phrase = setup.phrases(tokens[i].stringValue)?.first(where: { phrase in
                i + phrase.lexemes.count <= tokens.count
                    && zip(phrase.lexemes.dropFirst(), tokens[(i + 1)...]).allSatisfy { Vocabulary.matches($1.stringValue, lexeme: $0) }
            }) else {
                result.keep(i)
                i += 1
                continue
            }
            let parts = Array(tokens[i..<(i + phrase.lexemes.count)])
            i += parts.count
            if let value = phrase.value {
                result.append(source.token(.numberWord, .decimalNumber, spanning: parts, keepChildren: false, metadata: TokenMetadata(value: .decimal(value))))
                continue
            }
            let fixture = phrase.fixture!
            let children = parts.map { $0.isWhitespace || setup.fixture($0.stringValue[...]) != nil ? $0 : $0.retyped(.unidentified, .notSpecified) }
            result.append(source.token(fixture.type, fixture.subType, spanning: children, keepChildren: fixture.type != .statisticType))
        }
        return result.tokens
    }

    /// A lone `!` before a boolean, or before an open bracket that has a matching close bracket, is a logical not.
    static func markLogicalNots(_ tokens: [Token]) -> [Token] {
        var open: [Int] = []
        var matched: Set<Int> = []
        for (index, token) in tokens.enumerated() {
            if token.is(.bracket, .openBracket) {
                open.append(index)
            } else if token.is(.bracket, .closeBracket), let match = open.popLast() {
                matched.insert(match)
            }
        }
        var next: Int?
        var result = tokens
        for index in tokens.indices.reversed() {
            let token = tokens[index]
            if token.is(.wordComment), token.stringValue == "!", let target = next, tokens[target].type == .boolean || matched.contains(target) {
                result[index] = token.retyped(.operator, .logicalNotOperator)
            }
            if !token.isWhitespace { next = index }
        }
        return result
    }

    /// An integer, whitespace and a fraction below one join (`5 0.5` = 50.5; fr `1 0,5 0,5` = `1 0,5`, `0,5` once the space-grouped
    /// run is rejected), unless the integer was split from a letter prefix (`x57 0.5`).
    static func joinFractionalContinuations(_ tokens: [Token], _ context: ParseContext, _ setup: Setup) -> [Token] {
        let source = context.source
        let numbers = setup.numbers
        guard tokens.contains(where: { $0.type == .number }) else { return tokens }
        var result = TokenRewrite(tokens)
        var joined = false
        for (index, token) in tokens.enumerated() {
            if !joined, isFractionalTail(token, numbers), let head = integerHead(result.built, numbers, source) {
                let merged = head[0].stringValue.filter { $0 != " " } + token.stringValue
                let reparsed = Lexer.tokens(context.relexing(merged), setup)
                if reparsed.count == 1, let value = reparsed[0].value {
                    let parts = head + [token]
                    result.removeLast(2)
                    var number = source.token(.number, .decimalNumber, spanning: parts, keepChildren: false, metadata: TokenMetadata(value: value))
                    number.metadata?.scalarSymbol = token.scalarSymbol
                    result.append(number)
                    joined = true
                    continue
                }
            }
            if !token.isWhitespace { joined = false }
            result.keep(index)
        }
        return result.tokens
    }

    /// An integer and the whitespace after it ending the tokens.
    private static func integerHead(_ tokens: ArraySlice<Token>, _ numbers: Setup.Numbers, _ source: Source) -> [Token]? {
        let count = tokens.count
        guard count >= 2, tokens[count - 1].isWhitespace, isIntegerHead(tokens[count - 2], numbers), !gluedAfterLetter(tokens[count - 2], source) else { return nil }
        return [tokens[count - 2], tokens[count - 1]]
    }

    private static func gluedAfterLetter(_ token: Token, _ source: Source) -> Bool {
        guard let start = source.index(utf16: token.range.location) else { return false }
        return source.isLetter(start - 1)
    }

    private static func isIntegerHead(_ token: Token, _ numbers: Setup.Numbers) -> Bool {
        token.is(.number, .decimalNumber) && token.subtokens == nil && token.scalarSymbol == nil && !token.stringValue.isEmpty
            && token.stringValue.allSatisfy { $0.isASCIIDigit || numbers.isGrouping($0) || $0 == "’" || $0 == "_" }
    }

    private static func isFractionalTail(_ token: Token, _ numbers: Setup.Numbers) -> Bool {
        guard token.is(.number, .decimalNumber), token.subtokens == nil, let separator = token.stringValue.firstIndex(where: numbers.isDecimal),
              token.stringValue[..<separator].allSatisfy({ $0 == "0" }), let value = token.value?.decimalValue else { return false }
        return value != 0
    }

    /// A sign joins the number after it unless a value comes before it. A `+` at the start of a line also joins a variable that
    /// holds a plain number: `+qty` is the number `+qty` (`-qty` stays an operator and a variable until a number word folds it).
    static func mergeSigns(_ tokens: [Token], _ source: Source, variables: VariableList? = nil, setup: Setup? = nil) -> [Token] {
        var result = TokenRewrite(tokens)
        var i = 0
        while i < tokens.count {
            let token = tokens[i]
            let atLineStart = result.built.allSatisfy(\.isWhitespace)
            if atLineStart, token.is(.operator, .additionOperator), let target = tokens[(i + 1)...].firstIndex(where: { !$0.isWhitespace }),
               tokens[target].type == .variable, let value = plainNumber(variables?[tokens[target].stringValue]?.definition) {
                result.append(source.token(.number, .decimalNumber, spanning: Array(tokens[i...target]), metadata: TokenMetadata(value: .decimal(value))))
                i = target + 1
                continue
            }
            // A sign declared as a variable is the variable (`- = 5`, then `- 2` = 10).
            if isSign(token, atLineStart: atLineStart), variables?[token.stringValue] == nil,
               let target = tokens[(i + 1)...].firstIndex(where: { !$0.isWhitespace }), let head = signTarget(tokens[target]),
               !blocksSign(result.built, setup, beforePercentSign: isGluedPercentSign(tokens, after: target)),
               setup?.signsPercentages != false || !isBeforePercentSign(tokens, after: target) {
                let parts = tokens[i..<target] + [head]
                let value = token.subType == .subtractionOperator ? negated(head.value) : head.value
                let number = source.token(.number, .decimalNumber, spanning: Array(parts), metadata: TokenMetadata(value: value))
                if tokens[target].type == .numberCluster, let rest = tokens[target].children.last {
                    if token.subType == .subtractionOperator {
                        result.append(contentsOf: [number, rest.retyped(.wordComment)])
                    } else {
                        result.append(source.token(.numberCluster, .numberHeadCluster, spanning: [number, rest]))
                    }
                } else {
                    result.append(number)
                }
                i = target + 1
                continue
            }
            result.keep(i)
            i += 1
        }
        return result.tokens
    }

    private static func isSign(_ token: Token, atLineStart: Bool) -> Bool {
        token.is(.operator, .subtractionOperator) || atLineStart && token.is(.operator, .additionOperator)
    }

    private static func signTarget(_ token: Token) -> Token? {
        let head = token.is(.numberCluster, .numberHeadCluster) ? token.children.first : token
        guard let head, head.type == .number, head.range.length > 0, head.value?.decimalValue != 0 else { return nil }
        return head
    }

    private static func negated(_ value: EvaluationResult?) -> EvaluationResult? {
        switch value {
        case .decimal(let decimal): .decimal(-decimal)
        case .hex(let unsigned), .binary(let unsigned), .octal(let unsigned): .decimal(-Decimal(unsigned))
        default: value
        }
    }

    private static let valuelessWords: Set<TokenType> = [.wordComment, .numberWord, .unidentified]
    private static let lookBackSkipped = valuelessWords.union([.whitespace, .prepositionWord, .conjunctionWord, .comma, .converterSymbol])
    private static let values: Set<TokenType> = [.number, .numberCluster, .unit, .unitExpression, .boolean, .dateWord, .datestamp, .datespan, .timespan, .fraction, .wordFunction, .functionExpression, .percentage]
    private static let lookBackValues = values.union([.subexpression, .ordinalSuffix, .ordinalWord])

    /// A number word before the sign never blocks it, also when it ends a fold or words follow it: `twenty one - 0xf` = 21 + -15,
    /// `3 seven abc - 3` = 21 and -3. Nor does
    /// a word that ends a name (`5 Paris - 3`, `5 abc New York - 3`); a word after the name still looks past it (`5 Paris abc - 3`).
    /// Before a glued percent sign a date word across words does not block either (`5pm foo -4%` = -4%; `5pm foo -4 %` = -0.04).
    /// With calendar calculations off a date word is a plain word (`this quarter-1 year 2 months` = -1 year 2 months).
    private static func blocksSign(_ previous: ArraySlice<Token>, _ setup: Setup?, beforePercentSign: Bool = false) -> Bool {
        guard let last = previous.last(where: { !$0.isWhitespace }), last.type != .numberWord else { return false }
        // `10 in - 2 in` takes inches off inches.
        if last.is(.converterSymbol, .converterSymbolIn), previous.dropLast().last(where: { !$0.isWhitespace && $0 != last })?.is(.number, .decimalNumber) == true { return true }
        let isPlainDateWord = { (token: Token) in token.type == .dateWord && setup?.readsCalendar == false }
        guard valuelessWords.contains(last.type) || isPlainDateWord(last) else { return values.contains(last.type) || isAttachedPercentSign(last, previous) }
        guard let earlier = previous.last(where: { !lookBackSkipped.contains($0.type) && !isPlainDateWord($0) || $0.type == .numberWord }),
              !(beforePercentSign && earlier.type == .dateWord), lookBackValues.contains(earlier.type) || earlier.is(.bracket, .closeBracket) else { return false }
        return setup.map { !($0.signsAfterNames && $0.endsWithName(NamedWords.window(ending: previous))) } ?? true
    }

    private static func isGluedPercentSign(_ tokens: [Token], after index: Int) -> Bool {
        index + 1 < tokens.count && tokens[index + 1].type == .percentageSymbol && tokens[index].range.upperBound == tokens[index + 1].range.location
    }

    private static func isBeforePercentSign(_ tokens: [Token], after index: Int) -> Bool {
        tokens[(index + 1)...].first { !$0.isWhitespace }.map { $0.type == .percentageSymbol && $0.stringValue == "%" } == true
    }

    private static func isAttachedPercentSign(_ token: Token, _ previous: ArraySlice<Token>) -> Bool {
        guard token.type == .percentageSymbol, let index = previous.lastIndex(where: { $0.range == token.range }), index > previous.startIndex else { return false }
        return values.contains(previous[index - 1].type) && previous[index - 1].range.upperBound == token.range.location
    }

    /// The value a variable folds with: a plain number, a fraction without a unit, or a radix number (shown in decimal after the fold).
    /// Money, percentages, units, dates and booleans do not fold.
    private static func plainNumber(_ definition: EvaluationResult?) -> Decimal? {
        switch definition {
        case .decimal(let value), .scientificNotation(let value): value
        case .fraction(let fraction) where fraction.unitValue == nil: fraction.decimalValue
        case .binary(let value), .octal(let value), .hex(let value): Decimal(value)
        default: nil
        }
    }

    /// A `-` before a variable that heads a fold joins the fold when no value comes before the `-`: `-qty two` = -3 × 2.
    private static func signBeforeVariable(_ result: ArraySlice<Token>, _ index: Int) -> Int? {
        guard result[index].type == .variable else { return nil }
        var sign = index - 1
        if sign >= 0, result[sign].isWhitespace { sign -= 1 }
        guard sign >= 0, result[sign].is(.operator, .subtractionOperator), !blocksSign(result[..<sign], nil) else { return nil }
        return sign
    }

    /// At most 599 folds per line: 601 `one`s give a 600-word number and a lone `one`.
    static let maximumNumberWordFolds = 599

    /// Words that read as one number build it (`SpelledNumber`); other neighbours multiply when the left one is not larger and add
    /// otherwise or after `and` (`five twenty` = 100, `five and twenty` = 25).
    ///
    /// A constant word folds with the number word after it, and again with a number that a fold just made:
    /// `pi five` = pi × 5, `pi one` = pi + 1, `pi 2 five` = pi × (2 five). So does a declared variable whose value is a plain
    /// number (`qty two` = 5 with `qty = 3`; not with `qty = 5 m`, `$4` or `20%`), and the empty number of a superscript power
    /// (`3² five` = 3^(2 × 5)). A radix number folds like a decimal one: `0x10 hundred` = 1,600, `0xff and five` = 260.
    static func foldNumberWords(_ tokens: [Token], _ source: Source, variables: VariableList? = nil, budget: Int = maximumNumberWordFolds) -> [Token] {
        var result = TokenRewrite(tokens)
        var folds = 0
        var readings: [Int: SpelledNumber] = [:]
        let value = { (token: Token) -> Decimal? in
            token.type == .variable ? plainNumber(variables?[token.stringValue]?.definition) : token.value?.decimalValue
        }
        for index in tokens.indices {
            guard tokens[index].type == .numberWord else {
                result.keep(index)
                continue
            }
            var pending = tokens[index]
            var folded = false
            var reading: SpelledNumber?
            while folds < budget, pending.type == .numberWord || folded,
                  let right = pending.value?.decimalValue, let (variableIndex, hasAnd) = foldableLeft(result.built),
                  var left = value(result.built[variableIndex]) {
                folds += 1
                var leftIndex = variableIndex
                if let sign = signBeforeVariable(result.built, variableIndex) {
                    leftIndex = sign
                    left = -left
                }
                let before = result.built[variableIndex]
                let earlier = readings[before.range.location] ?? (before.type == .numberWord ? SpelledNumber(word: before, value: left) : SpelledNumber(literal: left))
                let next = reading.map { earlier.followed(by: $0) } ?? earlier.followed(by: pending, right, hasAnd: hasAnd)
                let total = next?.value ?? (hasAnd || left > right ? left + right : left * right)
                let parts = Array(result.built[leftIndex...]).enumerated().map { $0.offset == 0 ? asNumber($0.element) : $0.element } + [asNumber(pending)]
                result.removeLast(result.built.count - leftIndex)
                pending = source.token(.number, .decimalNumber, spanning: parts, metadata: TokenMetadata(value: .decimal(total)))
                reading = next ?? SpelledNumber(literal: total)
                folded = true
            }
            if folded {
                readings[pending.range.location] = reading
                result.append(pending)
            } else {
                result.keep(index)
            }
        }
        return result.tokens
    }

    private static func isConstant(_ token: Token) -> Bool {
        token.type == .number && [.constantWordPi, .constantWordTau, .constantWordPhi].contains(token.subType) && token.range.length > 0
    }

    private static func foldableLeft(_ result: ArraySlice<Token>) -> (Int, Bool)? {
        var index = result.count - 1
        guard index >= 0 else { return nil }
        if result[index].isWhitespace { index -= 1 }
        guard index >= 0 else { return nil }
        var hasAnd = false
        if result[index].is(.conjunctionWord, .conjunctionWordAnd), index >= 2, result[index - 1].isWhitespace {
            hasAnd = true
            index -= 2
        }
        let left = result[index]
        let isPower = left.is(.number, .decimalNumber) && left.range.length == 0 && index > 0 && result[index - 1].is(.operator, .powerOperator)
        let isRadix = [.hexadecimalNumber, .binaryNumber, .octalNumber].contains(left.subType) && left.type == .number
        guard left.type == .numberWord || (left.is(.number, .decimalNumber) || isRadix) && left.range.length > 0 || isPower || isConstant(left) || left.type == .variable,
              !isTimePart(result, index) else { return nil }
        return (index, hasAnd)
    }

    /// The minutes of a clock time (`12:30 two` = 12:30, 2) or the last part of a colon run of three or more numbers (`1:30:0 two`)
    /// do not fold: the date stage reads them as one time. `5:3 two`, `12:60 two`, `25:30 two` fold.
    private static func isTimePart(_ tokens: ArraySlice<Token>, _ index: Int) -> Bool {
        func gluedColonNumber(_ i: Int) -> Bool {
            i >= 2 && tokens[i - 1].type == .colon && tokens[i - 1].stringValue == ":" && tokens[i - 2].type == .number
                && tokens[i - 2].range.upperBound == tokens[i - 1].range.location && tokens[i - 1].range.upperBound == tokens[i].range.location
        }
        guard tokens[index].type == .number, gluedColonNumber(index) else { return false }
        if gluedColonNumber(index - 2) { return true }
        let minutes = tokens[index].stringValue, hours = tokens[index - 2].stringValue
        guard minutes.count == 2, minutes.allSatisfy(\.isASCIIDigit), hours.allSatisfy(\.isASCIIDigit), let m = Int(minutes), let h = Int(hours) else { return false }
        return m < 60 && h < 24
    }

    private static func asNumber(_ token: Token) -> Token {
        token.type == .numberWord ? token.retyped(.number) : token
    }
}

extension ParseContext {
    func relexing(_ text: String) -> ParseContext {
        ParseContext(source: Source(text), customization: customization, variables: variables, commenting: commenting, vocabulary: vocabulary)
    }
}
