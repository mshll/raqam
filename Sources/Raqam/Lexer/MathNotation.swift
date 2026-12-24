import Foundation

/// Signs of written mathematics as the calls they stand for: `|3 - 10|` = abs(3 - 10), `5C2` = 5 choose 2, `10P3`.
enum MathNotation {
    static func read(_ tokens: [Token], _ source: Source) -> [Token] {
        readSelections(readBars(tokens), source)
    }

    /// Bars that all pair up around values are absolute values; any other bar on the line is an operator (`5|3`) or a table's (`| 5 | 3 |`).
    private static func readBars(_ tokens: [Token]) -> [Token] {
        let bars = tokens.indices.filter { tokens[$0].isBar }
        guard bars.count > 1, bars.count.isMultiple(of: 2) else { return tokens }
        var depth = 0
        var open: [(index: Int, depth: Int)] = []
        var pairs: [Int: Int] = [:]
        for (index, token) in tokens.enumerated() {
            if token.is(.bracket, .openBracket) { depth += 1 } else if token.is(.bracket, .closeBracket) { depth -= 1 }
            guard token.isBar else { continue }
            if let last = open.last, last.depth == depth, endsValue(tokens, at: index - 1), endsTerm(tokens, after: index) {
                pairs[last.index] = index
                open.removeLast()
            } else if startsTerm(tokens, before: index), index + 1 < tokens.count, !tokens[index + 1].isWhitespace {
                open.append((index, depth))
            } else {
                return tokens
            }
        }
        guard open.isEmpty else { return tokens }
        let closing = Set(pairs.values)
        return tokens.splicing { index, token in
            guard token.isBar else { return nil }
            guard !closing.contains(index) else { return [Token(type: .bracket, subType: .closeBracket, stringValue: ")", range: token.range)] }
            let name = Token(type: .functionName, stringValue: "abs", range: Token.Range(location: token.range.location, length: 0))
            return [name, Token(type: .bracket, subType: .openBracket, stringValue: "(", range: token.range)]
        }
    }

    /// `5C2` is lexed as a number and a word or as one word, `10P3` as one word.
    private static func readSelections(_ tokens: [Token], _ source: Source) -> [Token] {
        guard tokens.contains(where: endsSelection) else { return tokens }
        var result = TokenRewrite(tokens)
        for (index, token) in tokens.enumerated() {
            let isGlued = index > 0 && tokens[index - 1].is(.number, .decimalNumber) && token.stringValue.utf8.first == UInt8(ascii: "C")
            let start = isGlued ? index - 1 : index
            guard endsSelection(token), let value = selections(tokens[start...index].map(\.stringValue).joined()),
                  startsTerm(tokens, before: start), endsTerm(tokens, after: index) else {
                result.keep(index)
                continue
            }
            if isGlued { result.removeLast() }
            result.append(source.token(.number, .decimalNumber, spanning: Array(tokens[start...index]), keepChildren: false, metadata: TokenMetadata(value: .decimal(value))))
        }
        return result.tokens
    }

    /// Digits after a capital `C` or `P` in a word (`C2`, `5C2`, `10P3`).
    private static func endsSelection(_ token: Token) -> Bool {
        guard token.type == .wordComment || token.type == .numberCluster else { return false }
        let text = token.stringValue.utf8, digits = text.reversed().prefix { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }.count
        guard digits > 0, digits < text.count else { return false }
        return [UInt8(ascii: "C"), UInt8(ascii: "P")].contains(text[text.index(text.endIndex, offsetBy: -digits - 1)])
    }

    private static func selections(_ text: String) -> Decimal? {
        guard let sign = text.lastIndex(where: { $0 == "C" || $0 == "P" }) else { return nil }
        let counts = [text[..<sign], text[text.index(after: sign)...]].compactMap { $0.count <= 6 && $0.allSatisfy(\.isASCIIDigit) ? Int($0) : nil }
        guard counts.count == 2, counts[1] <= counts[0] else { return nil }
        return Combinatorics.selections(of: counts[1], from: counts[0], ordered: text[sign] == "P")
    }

    private static func startsTerm(_ tokens: [Token], before index: Int) -> Bool {
        guard let token = tokens[..<index].last(where: { !$0.isWhitespace }) else { return true }
        return [.operator, .equals, .colon, .comma, .semicolon].contains(token.type) || token.is(.bracket, .openBracket)
    }

    private static func endsValue(_ tokens: [Token], at index: Int) -> Bool {
        index >= 0 && !tokens[index].isWhitespace && tokens[index].type != .operator && !tokens[index].is(.bracket, .openBracket)
    }

    private static func endsTerm(_ tokens: [Token], after index: Int) -> Bool {
        guard let token = tokens[(index + 1)...].first(where: { !$0.isWhitespace }) else { return true }
        return [.operator, .equals, .comma, .semicolon, .converterSymbol].contains(token.type) || token.is(.bracket, .closeBracket)
    }
}

private extension Token {
    var isBar: Bool { self.is(.operator, .bitwiseOrOperator) }
}
