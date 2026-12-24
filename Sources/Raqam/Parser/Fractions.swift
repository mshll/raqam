import Foundation

extension ParseContext {
    /// A number, whitespace and a glued `n/m` form a mixed `fraction` token (`3 1/4`; a merged sign stays outside:
    /// `-3 1/4` = -(3 1/4)); then the remaining glued `n/m` pairs, taken right to left, form plain ones. The default view
    /// flattens them again before evaluation except inside converters, so they change values only in the preserve view:
    /// `1/4/2` = 1 / (4/2), `3 1/4/2` = (3 1/4) / 2.
    func fractions(_ tokens: [Token]) -> [Token] {
        guard tokens.contains(where: { $0.is(.operator, .divisionOperator) }) else { return tokens }
        return plainFractions(mixedFractions(unfoldingDenominators(tokens)))
    }

    /// A number word the lexer folded into a mixed fraction's denominator comes apart again, so it multiplies the mixed
    /// fraction (`1 1/2 five` = 7.5, `3 1/2 ten` = 35), while `1/2 five` = 1 / 10 keeps the fold.
    private func unfoldingDenominators(_ tokens: [Token]) -> [Token] {
        var result = TokenRewrite(tokens)
        for (index, token) in tokens.enumerated() {
            guard index >= 4, token.type == .number, token.children.count >= 3, token.children[0].type == .number,
                  token.children.dropFirst().contains(where: { $0.type == .numberWord || $0.type == .number && $0.stringValue.contains(where: \.isLetter) }),
                  tokens[index - 1].is(.operator, .divisionOperator), tokens[index - 2].type == .number, tokens[index - 3].isWhitespace,
                  tokens[index - 4].type == .number else {
                result.keep(index)
                continue
            }
            result.append(contentsOf: token.children)
        }
        return result.tokens
    }

    /// The whole and numerator are plain digits or a constant (`pi 1/4`, not `1k 1/4`, `3 1e1/4`), the denominator is
    /// unsigned (`3 1/-4` stays apart). A superscript on the denominator is orphaned as a function name (`3 1/4²` = 3.25).
    private func mixedFractions(_ tokens: [Token]) -> [Token] {
        var reversed: [Token] = []
        var changed = false
        var index = tokens.count - 1
        while index >= 0 {
            guard index >= 4, tokens[index - 3].isWhitespace, let fraction = fraction(tokens[index - 2], tokens[index - 1], tokens[index]),
                  Self.isPlainNumeral(tokens[index - 2]), tokens[index].children.first?.type != .operator,
                  let whole = mixed(tokens[index - 4], tokens[index - 3], fraction) else {
                reversed.append(tokens[index])
                index -= 1
                continue
            }
            if reversed.count >= 2, reversed[reversed.count - 1].is(.operator, .powerOperator), reversed[reversed.count - 2].stringValue.isEmpty {
                let superscript = reversed[reversed.count - 1]
                reversed.removeLast(2)
                reversed.append(superscript.retyped(.functionName, .notSpecified))
            }
            reversed += whole.reversed()
            index -= 5
            changed = true
        }
        return changed ? reversed.reversed() : tokens
    }

    /// Not after a power or a function name, which take the numerator alone (`2^1/2` = 1, `sqrt 1/4` = 0.25), nor
    /// before a multiplication sign (`1/2x` = 1 / 2x) or a percent sign (`3/5%` = 3 / 5%).
    private func plainFractions(_ tokens: [Token]) -> [Token] {
        var reversed: [Token] = []
        var changed = false
        var index = tokens.count - 1
        while index >= 0 {
            guard index >= 2, let fraction = fraction(tokens[index - 2], tokens[index - 1], tokens[index]), !isMultiplierSign(tokens, after: index),
                  tokens[(index + 1)...].first(where: { !$0.isWhitespace })?.type != .percentageSymbol,
                  !Self.takesNumerator(tokens[..<(index - 2)].last(where: { !$0.isWhitespace })) else {
                reversed.append(tokens[index])
                index -= 1
                continue
            }
            reversed.append(fraction)
            index -= 3
            changed = true
        }
        return changed ? reversed.reversed() : tokens
    }

    private static func takesNumerator(_ token: Token?) -> Bool {
        guard let token else { return false }
        return token.is(.operator, .powerOperator) && !token.stringValue.contains(where: \.isSuperscript) || token.type == .functionName
    }

    private static func isPlainNumeral(_ token: Token) -> Bool {
        token.isConstant || !token.stringValue.isEmpty && !token.stringValue.contains(where: \.isLetter)
    }

    private func fraction(_ numerator: Token, _ slash: Token, _ denominator: Token) -> Token? {
        guard numerator.type == .number, denominator.type == .number, slash.is(.operator, .divisionOperator), slash.stringValue == "/",
              numerator.range.upperBound == slash.range.location, slash.range.upperBound == denominator.range.location,
              let top = TokenEvaluator.numberValue(numerator)?.decimalValue, let bottom = TokenEvaluator.numberValue(denominator)?.decimalValue else { return nil }
        return source.token(.fraction, spanning: [numerator, slash, denominator], metadata: TokenMetadata(value: .decimal(top / bottom)))
    }

    private func mixed(_ whole: Token, _ space: Token, _ fraction: Token) -> [Token]? {
        guard whole.type == .number else { return nil }
        let sign = whole.children.first?.type == .operator ? whole.children.first : nil
        guard let number = sign == nil ? whole : whole.children.last, Self.isPlainNumeral(number), let value = TokenEvaluator.numberValue(number)?.decimalValue,
              let part = fraction.value?.decimalValue else { return nil }
        let mixed = source.token(.fraction, spanning: [number, space, fraction], metadata: TokenMetadata(value: .decimal(value + part)))
        return sign.map { [$0, mixed] } ?? [mixed]
    }

    private func isMultiplierSign(_ tokens: [Token], after index: Int) -> Bool {
        guard index + 1 < tokens.count else { return false }
        let next = tokens[index + 1]
        return next.is(.operator, .multiplicationOperator) && next.stringValue.lowercased() == "x" && next.range.location == tokens[index].range.upperBound
    }
}

extension Character {
    var isSuperscript: Bool { "⁰¹²³⁴⁵⁶⁷⁸⁹⁻".contains(self) }
}
