import Foundation

/// `if <condition> then <value> else <value>` on the top level of a line, or of a declaration's value, is one
/// `conditionalExpression` token (`if 3 > 2 then 5 else 6` = 5, `1 + if 3 > 2 then 5 else 6` = 6). It runs from the first
/// `if` to the last token that is not a word or keyword (`if 3 > 2 then 5 abc` leaves `abc` out), and forms only when
/// the condition holds an operator or a boolean and no conjunction (`if 3 then 5`, `if (3) then 5` and
/// `if true and false then 5` stay words) and a value follows the
/// first `then` or `else`. Brackets keep their keywords as words (`(if 3 > 2 then 5 else 6) + 1` = 2), and so does
/// `unless`, whose rules are not known.
enum Conditionals {
    static func formed(_ tokens: [Token], demote: ([Token]) -> [Token]) -> [Token] {
        let tokens = tokens.replacing { _, token in
            guard token.type == .variableDeclaration,
                  let assignment = token.children.firstIndex(where: { $0.type == .variableAssignmentOperator }) else { return nil }
            let value = Array(token.children[(assignment + 1)...])
            let formed = formedLine(value, demote: demote)
            guard formed.count != value.count else { return nil }
            return token.retyped(token.type, children: Array(token.children[...assignment]) + formed)
        }
        return formedLine(tokens, demote: demote)
    }

    private static func formedLine(_ tokens: [Token], demote: ([Token]) -> [Token]) -> [Token] {
        guard let start = tokens.firstIndex(where: { $0.is(.conditionalKeyword, .conditionalKeywordIf) }),
              let split = tokens[(start + 1)...].firstIndex(where: { $0.is(.conditionalKeyword, .conditionalKeywordThen) || $0.is(.conditionalKeyword, .conditionalKeywordElse) }),
              let end = tokens.lastIndex(where: { !$0.isWhitespace && $0.type != .wordComment && $0.type != .conditionalKeyword }), end > split else { return tokens }
        let condition = Array(tokens[(start + 1)..<split])
        guard !condition.contains(where: { $0.type == .conjunctionWord }), condition.contains(where: isTest) else { return tokens }
        let children = demote(Array(tokens[start...end]))
        let location = tokens[start].range.location
        let token = Token(type: .conditionalExpression, stringValue: tokens[start...end].map(\.stringValue).joined(),
                          range: Token.Range(location: location, length: tokens[end].range.upperBound - location), subtokens: TokenList(tokens: children))
        return Array(tokens[..<start]) + [token] + Array(tokens[(end + 1)...])
    }

    /// An operator or boolean, also inside a bracket, but not a sign merged into a number (`if -3 then 1` stays words) nor
    /// a conjunction between booleans (`if true and false then 5` stays words).
    private static func isTest(_ token: Token) -> Bool {
        token.type == .operator || token.type == .boolean || token.type == .subexpression && token.children.contains(where: isTest)
    }

    /// The parts of a formed conditional: the condition, the value after `then` up to the first `else`, and the value
    /// after that `else` (`if 3 < 2 then 1 then 2 else 3` = 3).
    static func parts(_ token: Token) -> (condition: [Token], then: [Token]?, otherwise: [Token]?) {
        let children = token.children
        let isWord = { (index: Int, word: String) in
            [.wordComment, .conditionalKeyword].contains(children[index].type) && children[index].stringValue.lowercased() == word
        }
        guard let split = children.indices.dropFirst().first(where: { isWord($0, "then") || isWord($0, "else") }) else { return (Array(children.dropFirst()), nil, nil) }
        let condition = Array(children[1..<split])
        guard isWord(split, "then") else { return (condition, nil, Array(children[(split + 1)...])) }
        guard let otherwise = children.indices[(split + 1)...].first(where: { isWord($0, "else") }) else { return (condition, Array(children[(split + 1)...]), nil) }
        return (condition, Array(children[(split + 1)..<otherwise]), Array(children[(otherwise + 1)...]))
    }
}
