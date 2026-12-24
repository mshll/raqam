import Foundation

extension ParseContext {
    /// A percentage anywhere on the line, also in a bracket, keeps every `%` a percent sign: `5 % 5` = 0, but
    /// `5 % 5 + 1%` = 5.05 and `1% + 5 % - 5` = 501%.
    func percentages(_ tokens: [Token]) -> [Token] {
        guard Self.hasPercentSign(tokens) else { return tokens }
        return percentages(tokens, allowsMod: !formsPercentage(tokens))
    }

    private static func hasPercentSign(_ tokens: [Token]) -> Bool {
        tokens.contains { [.percentageSymbol, .percentageWord].contains($0.type) || $0.type == .subexpression && hasPercentSign($0.children) }
    }

    private func formsPercentage(_ tokens: [Token]) -> Bool {
        let mods = Set(modIndices(tokens))
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        for (position, index) in significant.enumerated().dropFirst()
        where [.percentageSymbol, .percentageWord].contains(tokens[index].type) && !mods.contains(index) && [.number, .numberWord].contains(tokens[significant[position - 1]].type) {
            return true
        }
        return tokens.contains { $0.type == .subexpression && formsPercentage($0.children) }
    }

    private func percentages(_ tokens: [Token], allowsMod: Bool) -> [Token] {
        var tokens = tokens.replacing { _, token in token.type == .subexpression ? token.rebuilt(children: percentages(token.children, allowsMod: allowsMod)) : nil }
        // A `%` kept from mod stays a bare sign between its numbers (`100 % - 5`); evaluation passes over it.
        let mods = Set(modIndices(tokens))
        if allowsMod {
            for index in mods { tokens[index] = tokens[index].retyped(.operator, .modOperator) }
        }
        var result = TokenRewrite(tokens)
        for (index, token) in tokens.enumerated() {
            guard token.type == .percentageSymbol || token.type == .percentageWord, !mods.contains(index),
                  let number = result.built.lastIndex(where: { !$0.isWhitespace }), result.built[number].type == .number || result.built[number].type == .numberWord else {
                result.keep(index)
                continue
            }
            let parts = [result.built[number].retyped(.number)] + result.built[(number + 1)...] + [token]
            result.removeLast(result.built.count - number)
            result.append(source.token(.percentage, spanning: parts))
        }
        return result.tokens
    }

    /// A name of several words starts at `index`, the variables stage not having joined it yet (`my var = 3`: `7% my var` = 1).
    private func startsPhraseVariable(_ tokens: [Token], _ index: Int) -> Bool {
        guard tokens[index].type == .wordComment else { return false }
        let phrases = variables.allVariables().filter { $0.name.contains(where: \.isWhitespace) && Self.holdsNumber($0) }
        guard !phrases.isEmpty else { return false }
        var text = ""
        var end = index
        let longest = phrases.map(\.name.count).max() ?? 0
        while end < tokens.count, text.count < longest + 1 {
            text += tokens[end].stringValue
            end += 1
        }
        return phrases.contains { phrase in
            text.hasPrefix(phrase.name) && text.dropFirst(phrase.name.count).first.map { !$0.isLetter && !$0.isNumber } != false
        }
    }

    private static func holdsNumber(_ variable: Variable) -> Bool {
        guard let definition = variable.definition else { return true }
        return [.decimal, .fraction, .scientificNotation, .binary, .octal, .hex].contains(OperandKind(definition))
    }

    private func modIndices(_ tokens: [Token]) -> [Int] {
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        let isNumber = { (position: Int) in
            guard significant.indices.contains(position) else { return false }
            let token = tokens[significant[position]]
            // Only a variable holding a number is one (`x = km`: `5% x` = 5%; `x = 5 kg`: `7% x` = 0.35 kg, `x % 3` = 3).
            if token.type == .variable, let variable = variables.allVariables().first(where: { $0.name == token.stringValue }), !Self.holdsNumber(variable) {
                return false
            }
            return [.number, .numberWord, .variable, .numberCluster].contains(token.type) || token.type == .fraction && !token.children.contains { $0.type == .fraction }
                || startsPhraseVariable(tokens, significant[position])
        }
        /// `50% 2x` keeps the percentage: `2x` becomes a multiplier unless an operand follows the `x` (`50% 2x 3` = 0).
        let isMultiplier = { (position: Int) in
            let index = significant[position]
            guard index + 1 < tokens.count, tokens[index + 1].is(.operator, .multiplicationOperator), tokens[index + 1].stringValue.lowercased() == "x",
                  tokens[index + 1].range.location == tokens[index].range.upperBound else { return false }
            guard let next = tokens[(index + 2)...].first(where: { !$0.isWhitespace }) else { return true }
            return !Self.multiplierFollowers.contains(next.type) && next.type != .functionName
        }
        let isCall = { (position: Int) in
            significant.indices.contains(position) && [.subexpression, .functionExpression].contains(tokens[significant[position]].type)
        }
        /// After a number `%` is mod before a number or a spaced bracket (`50% (3)` = 2, `50%(3)` = 1.5); after a
        /// bracket or call it is mod before any operand (`(2)% sqrt(4)` = 0). A variable or number cluster counts as a number (`7% a` = 7 mod a, `50% 1abc` = 50).
        let isMod = { (position: Int, index: Int) in
            if isCall(position - 1) {
                return isNumber(position + 1) || isCall(position + 1) || significant.indices.contains(position + 1) && tokens[significant[position + 1]].type == .functionName
            }
            guard isNumber(position - 1) else { return false }
            return isNumber(position + 1) && !isMultiplier(position + 1)
                || significant.indices.contains(position + 1) && tokens[significant[position + 1]].type == .subexpression && significant[position + 1] > index + 1
        }
        // Right to left, so a `%` already taken as mod does not count as a following percent sign (`10 % 3 % 2` = 1).
        var mods: [Int] = []
        for (position, index) in significant.enumerated().reversed() where tokens[index].type == .percentageSymbol && isMod(position, index) {
            if significant.indices.contains(position + 2), case let after = significant[position + 2], !mods.contains(after),
               [.percentageSymbol, .percentageWord].contains(tokens[after].type) { continue }
            mods.append(index)
        }
        return mods
    }
}
