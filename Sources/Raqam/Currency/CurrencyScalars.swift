import Foundation

/// Scalars next to currency amounts (`scalars.json` currency systems).
extension ParseContext {
    /// One-character scalars, including the currency systems' `B`, `m` and `t` that the lexer leaves to units.
    static func scalarPower(_ symbol: String, _ vocabulary: Vocabulary) -> Int? {
        vocabulary.scalars[symbol] ?? ["B": 9, "m": 6, "t": 12][symbol]
    }

    /// After a currency unit a number cluster splits into number and word (`$5mm` = $5); after a symbol-table symbol a
    /// glued `B` is billions (`$5B`, not `US$5B` or `EUR 5B`). Without a unit or a number word nothing changes.
    func scalingCurrencyAmounts(_ tokens: [Token]) -> [Token] {
        guard TokenTypes(tokens).containsAny(of: TokenTypes(.unit, .numberWord)) else { return tokens }
        let symbols = CurrencyCatalogue.current(customization).symbols
        var result = TokenRewrite(tokens)
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            index += 1
            guard let unit = result.built.last(where: { !$0.isWhitespace }), unit.type == .unit, unit.value?.unitValue?.isCurrency == true else {
                result.keep(index - 1)
                continue
            }
            if token.is(.numberCluster, .numberHeadCluster), token.children.count == 2 {
                result.append(contentsOf: [token.children[0], token.children[1].retyped(.wordComment, .notSpecified)])
            } else if token.is(.number, .decimalNumber), token.scalarSymbol == nil, let value = token.value?.decimalValue, symbols[unit.stringValue] != nil,
                      index < tokens.count, tokens[index].stringValue == "B", tokens[index].range.location == token.range.upperBound {
                let billions = TokenMetadata(value: .decimal(value * Decimal(sign: .plus, exponent: 9, significand: 1)), scalarSymbol: "B")
                result.append(source.token(.number, .decimalNumber, spanning: [token, tokens[index]], keepChildren: false, metadata: billions))
                index += 1
            } else {
                result.keep(index - 1)
            }
        }
        let folds = result.tokens.reduce(0) { $0 + Self.lexerFolds($1) }
        return Lexer.foldNumberWords(result.tokens, source, budget: Lexer.maximumNumberWordFolds - folds)
    }

    /// The folds the lexer made: the cap of 599 is per line, so the refold after a split gets only what is left
    /// (`USD5 thousand` after 600 `one`s stays 5). A fold is a number whose first and last parts are numbers.
    private static func lexerFolds(_ token: Token) -> Int {
        let isFold = token.is(.number, .decimalNumber) && token.children.count > 1 && token.children.first?.type == .number && token.children.last?.type == .number
        return (isFold ? 1 : 0) + token.children.reduce(0) { $0 + lexerFolds($1) }
    }

    /// A cluster whose word is a one-character scalar then a unit: `5kUSD` = $5,000, `5BUSD` = $5B (not `5mnUSD`).
    func scaledAmount(_ head: Token, _ rest: Token, _ unitWord: (String) -> RaqamUnit?) -> [Token]? {
        guard let symbol = rest.stringValue.first.map(String.init), let power = Self.scalarPower(symbol, vocabulary), let value = head.value?.decimalValue,
              let unit = unitWord(String(rest.stringValue.dropFirst())) else { return nil }
        let length = head.range.length + symbol.utf16.count
        let number = Token(type: .number, subType: .decimalNumber, stringValue: head.stringValue + symbol, range: Token.Range(location: head.range.location, length: length),
                           metadata: TokenMetadata(value: .decimal(value * Decimal(sign: .plus, exponent: power, significand: 1)), scalarSymbol: symbol))
        let unitText = Token(type: rest.type, stringValue: String(rest.stringValue.dropFirst()), range: Token.Range(location: rest.range.location + symbol.utf16.count, length: rest.range.length - symbol.utf16.count))
        return [number, unitToken([unitText], unit)]
    }

    /// A code glued to whole digits takes a one-character scalar but not a longer one: `USD5k` = $5,000, `USD5mn` and
    /// `USD5bn` stay words, while `USD1,000mn` and `USD1.5mn` scale.
    static func rejectsScalar(_ number: Token) -> Bool {
        guard let scalar = number.scalarSymbol, scalar.count > 1 else { return false }
        return number.stringValue.dropLast(scalar.count).allSatisfy(\.isASCIIDigit)
    }

    /// A code glued to whole digits and one more letter keeps the letter as a word: `USD5m` = $5, `USD5B` = $5.
    func trailingLetter(_ token: Token, _ unitWord: (String) -> RaqamUnit?) -> [Token]? {
        let text = token.stringValue
        guard let letter = text.last, letter.isLetter, letter != "x", letter != "X" else { return nil }
        let body = text.dropLast()
        guard let digits = body.lastIndex(where: { !$0.isASCIIDigit }).map({ body.index(after: $0) }), digits < body.endIndex,
              let unit = unitWord(String(body[..<digits])) else { return nil }
        let unitLength = body[..<digits].utf16.count, digitsLength = body[digits...].utf16.count
        guard let number = number(String(body[digits...]), at: token.range.location + unitLength) else { return nil }
        let unitText = Token(type: token.type, stringValue: String(body[..<digits]), range: Token.Range(location: token.range.location, length: unitLength))
        let word = Token(type: .wordComment, stringValue: String(letter), range: Token.Range(location: token.range.location + unitLength + digitsLength, length: String(letter).utf16.count))
        return [unitToken([unitText], unit), number, word]
    }
}
