import Foundation

extension Lexer {
    /// `16:9`, `2.39:1`: a number glued by a colon to one digit is their quotient where it stands alone, beside an operator or beside `ratio`. With
    /// anything else around it the number is a label (`5:3 two` = 5) and with two digits after the colon it is a clock time.
    static func joinRatios(_ tokens: [Token], _ source: Source) -> [Token] {
        guard tokens.contains(where: { $0.type == .colon }) else { return tokens }
        var result = TokenRewrite(tokens)
        var index = 0
        while index < tokens.count {
            guard Comments.isClockColon(tokens, index + 1), tokens[index + 1].type == .colon, let width = tokens[index].value?.decimalValue,
                  tokens[index + 2].stringValue.count == 1, let height = tokens[index + 2].value?.decimalValue, height > 0,
                  isRatioEdge(tokens[..<index].last { !$0.isWhitespace }, .openBracket),
                  isRatioEdge(tokens[(index + 3)...].first { !$0.isWhitespace }, .closeBracket) else {
                result.keep(index)
                index += 1
                continue
            }
            result.append(source.token(.number, .decimalNumber, spanning: Array(tokens[index...index + 2]), keepChildren: false, metadata: TokenMetadata(value: .decimal(width / height))))
            index += 3
        }
        return result.tokens
    }

    private static func isRatioEdge(_ token: Token?, _ bracket: TokenSubType) -> Bool {
        guard let token else { return true }
        return token.type == .operator || token.type == .equals || token.is(.bracket, bracket) || ["ratio", "aspect"].contains(token.stringValue.lowercased())
    }
}
