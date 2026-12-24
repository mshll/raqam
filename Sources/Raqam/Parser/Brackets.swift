import Foundation

extension MathFunction {
    /// Per first UTF-8 byte, a bit per name length: a word whose first byte and length no name has is no name.
    private static let nameShapes: [UInt64] = {
        var shapes = [UInt64](repeating: 0, count: 256)
        for function in allCases {
            let name = function.rawValue.utf8
            shapes[Int(name.first!)] |= 1 << UInt64(name.count)
        }
        return shapes
    }()

    static func named(_ text: Substring) -> MathFunction? {
        let utf8 = text.utf8
        guard let first = utf8.first, case let length = utf8.count, length < 64, nameShapes[Int(first)] & (1 << UInt64(length)) != 0 else { return nil }
        return MathFunction(rawValue: String(text))
    }

    /// A function written after its argument: a factorial or a scalar symbol.
    static func postfix(_ text: String) -> MathFunction? {
        text == "!" ? .fact : scalar(text)
    }

    /// Scalar symbols of every system (`k`, `M`, `bn`, `千`), callable only as a postfix after a bracket.
    static func scalar(_ text: String) -> MathFunction? {
        scalars[text]
    }

    private struct ScalarSets: Decodable {
        struct Set: Decodable {
            struct Scalar: Decodable {
                let symbol: String
                let aliases: [String]
            }

            let scalars: [String: Scalar]
        }

        let sets: [Set]
    }

    private static let scalars: [String: MathFunction] = {
        let functions: [String: MathFunction] = [
            "thousand": .multiplyByOneThousand, "million": .multiplyByOneMillion, "billion": .multiplyByOneBillion,
            "trillion": .multiplyByOneTrillion, "quadrillion": .multiplyByOneQuadrillion,
        ]
        var scalars: [String: MathFunction] = [:]
        for set in StaticResources.decode(ScalarSets.self, "scalars").sets {
            for (magnitude, scalar) in set.scalars {
                for symbol in [scalar.symbol] + scalar.aliases { scalars[symbol] = functions[magnitude] }
            }
        }
        return scalars
    }()
}

extension ParseContext {
    /// A sheet bracket comment after a percent sign is reopened whatever it holds, so the sign reads as `mod` (`7% (5 apples)` = 7 mod 5,
    /// `7 % (note)` = 7), and one holding only a percentage before an operator or a percentage function word is a bracket (`c = (2%) * 3` =
    /// 0.06, `c = (2%) of 10` = 0.2, while `c = (2%) 5` keeps the comment). The lexer decides every other bracket comment.
    static func reopeningBracketComments(_ tokens: [Token]) -> [Token] {
        guard tokens.contains(where: { $0.type == .bracketComment }) else { return tokens }
        var result: [Token] = []
        for (index, token) in tokens.enumerated() {
            let previous = tokens[..<index].last { !$0.isWhitespace && !$0.is(.bracket, .openBracket) }
            let next = tokens[(index + 1)...].first { !$0.isWhitespace }
            let isOperatorNext = next.map { $0.type == .operator || ["of", "off", "on"].contains($0.stringValue.lowercased()) } == true
            let reopens = token.type == .bracketComment && (previous?.type == .percentageSymbol || isOperatorNext && isPercentageOnly(token))
            result += reopens ? token.children : [token]
        }
        return result
    }

    /// A bracket comment a word function takes is a bracket (sheet: `interest repayment on 30 for (18 months) At 150%`
    /// = 46.7063122308): `stage` runs again with every bracket comment parsed as a bracket, and that run is kept when a word
    /// function holds one of them; the others stay comments.
    func reopeningCommentArguments(_ tokens: [Token], _ stage: ([Token]) -> [Token]) -> [Token] {
        let matched = stage(tokens)
        guard tokens.contains(where: { $0.type == .bracketComment }) else { return matched }
        var comments: [Token.Range: Token] = [:]
        let reopened = tokens.map { token -> Token in
            guard token.type == .bracketComment, token.children.count >= 2 else { return token }
            comments[token.range] = token
            let children = token.children
            var inner = Array(children[1..<(children.count - 1)])
            for parse in [ParseStage.units, .fractions, .dates, .places, .brackets] { inner = parse.run(inner, self) }
            return source.token(.subexpression, spanning: [children[0]] + inner + [children[children.count - 1]])
        }
        let rematched = stage(reopened)
        let isTaken = rematched.contains { $0.type == .wordFunction && $0.children.contains { $0.type == .subexpression && comments[$0.range] != nil } }
        guard isTaken else { return matched }
        return rematched.map { $0.type == .subexpression ? comments[$0.range] ?? $0 : $0 }
    }

    private static func isPercentageOnly(_ token: Token) -> Bool {
        let inner = token.children.filter { !$0.isWhitespace && $0.type != .bracket }
        return inner.count == 2 && inner[0].type == .number && inner[1].type == .percentageSymbol
            || inner.count == 1 && inner[0].type == .percentage
    }

    func brackets(_ tokens: [Token]) -> [Token] {
        let bracketed = percentages(postfixScalars(subexpressions(tokens)))
        return functionExpressions(Self.takesFactorials(bracketed) ? factorials(bracketed) : bracketed)
    }

    /// The types on a line whose `!` may be a factorial; any word keeps it an exclamation mark (`I paid 5!`, `total 5!` = 5).
    private static let factorialLine: TokenTypes = [
        .number, .operator, .bracket, .whitespace, .functionName, .percentage, .percentageSymbol, .unit, .unitExpression, .converterSymbol, .equals, .comma, .variable, .boolean, .fraction,
    ]

    /// Whether the line has a `!` and no words.
    private static func takesFactorials(_ tokens: [Token]) -> Bool {
        var pending = [tokens], hasMark = false
        while let level = pending.popLast() {
            for token in level {
                if token.type == .subexpression {
                    pending.append(token.children)
                } else if isExclamationMark(token) {
                    hasMark = true
                } else if !factorialLine.contains(token.type) {
                    return false
                }
            }
        }
        return hasMark
    }

    private static func isExclamationMark(_ token: Token) -> Bool {
        token.type == .wordComment && token.stringValue == "!"
    }

    /// A `!` glued to digits or a closing bracket and before a space, an operator, a closing bracket or the end is a factorial (`5! + 3` =
    /// 123, `(2+1)!` = 6, `sqrt(9)!` = 6), which binds before `^` and a sign (`3! ^ 2` = 36, `-3!` = -6). `3!!`, `5 !`, `5!3` and `5k!`
    /// have none.
    private func factorials(_ tokens: [Token]) -> [Token] {
        var result: [Token] = []
        for (index, token) in tokens.enumerated() {
            if token.type == .subexpression, let bracket = token.rebuilt(children: factorials(token.children)) {
                result.append(bracket)
                continue
            }
            let next = index + 1 < tokens.count ? tokens[index + 1] : nil
            guard Self.isExclamationMark(token), next.map({ $0.isWhitespace || $0.type == .operator || $0.is(.bracket, .closeBracket) }) != false,
                  let base = result.last, base.range.upperBound == token.range.location else {
                result.append(token)
                continue
            }
            let name = token.retyped(.functionName, .notSpecified)
            if base.type == .number, base.stringValue.last?.isASCIIDigit == true {
                result.removeLast()
                let isSigned = base.children.first?.type == .operator
                if isSigned { result += base.children.dropLast() }
                let argument = source.token(.subexpression, spanning: [isSigned ? base.children[base.children.count - 1] : base])
                result.append(source.token(.functionExpression, spanning: [argument, name]))
            } else if base.type == .subexpression {
                let function = result.dropLast().last { !$0.isWhitespace }?.type == .functionName ? result.lastIndex { $0.type == .functionName } : nil
                let argument = function.map { source.token(.subexpression, spanning: [source.token(.functionExpression, spanning: Array(result[$0...]))]) } ?? base
                result.removeSubrange((function ?? result.count - 1)...)
                result.append(source.token(.functionExpression, spanning: [argument, name]))
            } else {
                result.append(token)
            }
        }
        return result
    }

    /// A scalar symbol glued to a closing bracket is a postfix call (`(2)k` = 2,000); after an unpaired `)` it is
    /// only retyped (`a)b`).
    private func postfixScalars(_ tokens: [Token]) -> [Token] {
        guard tokens.contains(where: { $0.type == .subexpression || $0.type == .bracket }) else { return tokens }
        var result = TokenRewrite(tokens)
        for (index, token) in tokens.enumerated() {
            if token.type == .subexpression {
                if let bracket = token.rebuilt(children: postfixScalars(token.children)) { result.append(bracket) } else { result.keep(index) }
                continue
            }
            guard let previous = result.built.last, previous.type == .subexpression || previous.is(.bracket, .closeBracket),
                  previous.range.upperBound == token.range.location, token.subtokens == nil, token.type != .number,
                  MathFunction.scalar(token.stringValue) != nil else {
                result.keep(index)
                continue
            }
            let name = token.retyped(.functionName, .notSpecified)
            let isArgument = result.built.dropLast().last(where: { !$0.isWhitespace })?.type == .functionName
            if previous.type == .subexpression && !isArgument {
                result.removeLast()
                result.append(source.token(.functionExpression, spanning: [previous, name]))
            } else {
                result.append(name)
            }
        }
        return result.tokens
    }

    private static let words: TokenTypes = [.wordComment, .unidentified, .statisticType]

    /// A cap on bracket and function nesting: deeper input stays unpaired instead of overflowing the stack.
    static let nestingLimit = 256

    /// A word glued to a bracket calls it when it ends in a letter, digit, `_` or apostrophe (`abc(5)`, `a9(5)`, `to9353(//)`).
    private static func endsCallName(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "'" || character == "\u{2019}"
    }

    /// Whether a glued word calls a bracket's content: a short one, at most two tokens with commas and percent signs aside
    /// and glued operators taken as one (`(5)`, `(5%)`, `(//)`, `(5 m)`, `(1 m, 2 ft)`, `(1 2)`), or a longer one with no
    /// calculation (`c(x & a)`, `abc(d ^ true)`, `f(e o 9)`, `d(2 す 3/8)` are none). A call, a bracket, an operator beside
    /// a number or a word function inside is a calculation (`abc(sqrt 4)` = 4, `abc((5))` = 5, `abc(5 + 1)` = 6,
    /// `c(x + 1)` is an error, `abc(half of 10)` = 5).
    private func isCallArgument(_ tokens: [Token], beforeComparison: Bool) -> Bool {
        let significant = tokens.filter { !$0.isWhitespace && $0.type != .percentageSymbol && $0.type != .comma }
        guard !significant.contains(where: { [.functionName, .subexpression, .functionExpression].contains($0.type) }) else { return false }
        let count = significant.indices.count { index in
            index == 0 || !(significant[index].type == .operator && significant[index - 1].type == .operator
                && significant[index - 1].range.upperBound == significant[index].range.location)
        }
        // An operator beside a number calculates, however short (`abc(5 x)` = 5, `abc(+ 5)` = 5, `abc(x 5)` is an error),
        // and so does `or` or `and` before a comparison (`abc(1 or 1) >` = true, `abc(1 or 1) * 2` is an error).
        let operators: Set<TokenType> = beforeComparison ? [.operator, .conjunctionWord] : [.operator]
        // A glued `x` after a number and before no number makes a multiplier, no operator (`c(5x)` is none, `abc(2x) * 3` an
        // error; `abc(5x2)` = `abc(5x 2)` = 10).
        let isMultiplierSuffix = { (index: Int) in
            let token = significant[index]
            guard token.stringValue.lowercased() == "x", index > 0, significant[index - 1].type == .number,
                  significant[index - 1].range.upperBound == token.range.location else { return false }
            return !(index + 1 < significant.count && Self.numberLike.contains(significant[index + 1].type))
        }
        let isOperatorBesideNumber = significant.indices.contains { index in
            operators.contains(significant[index].type) && !isMultiplierSuffix(index) && [index - 1, index + 1].contains { significant.indices.contains($0) && Self.numberLike.contains(significant[$0].type) }
        }
        // So does a converter (`abc(5 to 2 dp)` = 5, `abc(5 as %)` = 500%).
        if isOperatorBesideNumber || converters(tokens).contains(where: { $0.type == .converter }) { return false }
        if count <= 2 { return true }
        // A longer content calculates with a word function too (`abc(half of 10)` = 5).
        return !wordFunctions(tokens).contains { $0.type == .wordFunction }
    }

    private static func isComparison(_ token: Token?) -> Bool {
        guard let token, token.type == .operator else { return false }
        return [TokenSubType.lessThan, .greaterThan, .equalTo, .notEqualTo, .lessThanOrEqualTo, .greaterThanOrEqualTo].contains(token.subType)
    }

    private static let numberLike: TokenTypes = [.number, .numberWord, .percentage, .unitExpression, .fraction]

    private func subexpressions(_ tokens: [Token]) -> [Token] {
        var result = TokenRewrite(tokens)
        var opens: [Int] = []
        var unpaired = 0
        for (position, token) in tokens.enumerated() {
            if token.is(.bracket, .closeBracket), unpaired > 0 {
                unpaired -= 1
            } else if token.is(.bracket, .closeBracket), let open = opens.popLast() {
                let children = Array(result.built[open...]) + [token]
                result.removeLast(result.built.count - open)
                // A word glued to a bracket calls it unless the content calculates (`abc(5)`, `a9(5)`, `max(1 m, 2 ft)`,
                // `c(x & a)` are none; `abc(5 + 1)` = 6, `abc(half of 10)` = 5, `abc((5))` = 5).
                let isCall = result.built.last.map {
                    Self.words.contains($0.type) && $0.stringValue.last.map(Self.endsCallName) == true && $0.range.upperBound == children[0].range.location
                } == true && isCallArgument(Array(children.dropFirst().dropLast()), beforeComparison: Self.isComparison(tokens[(position + 1)...].first { !$0.isWhitespace }))
                result.append(source.token(isCall ? .bracketComment : .subexpression, spanning: children))
                continue
            }
            if token.is(.bracket, .openBracket) {
                if opens.count < Self.nestingLimit { opens.append(result.built.count) } else { unpaired += 1 }
            }
            result.keep(position)
        }
        return result.tokens
    }

    private func functionExpressions(_ tokens: [Token]) -> [Token] {
        var tokens = tokens.replacing { _, token in token.type == .subexpression ? token.rebuilt(children: functionExpressions(token.children)) : nil }
        var depths: [Int: Int] = [:]
        for index in tokens.indices.reversed() where index < tokens.count && tokens[index].type == .functionName
            && (MathFunction.named(tokens[index].stringValue[...]) != nil || Self.isSuperscriptCall(tokens, index)) {
            guard let end = Self.isSuperscriptCall(tokens, index) ? index + 1 : argumentEnd(tokens, function: index) else { continue }
            let first = tokens[(index + 1)...].firstIndex { !$0.isWhitespace }!
            let depth = (depths[first] ?? 0) + 1
            guard depth <= Self.nestingLimit else { continue }
            depths[index] = depth
            let argument = tokens[first].type == .subexpression && first == end
                ? tokens[first]
                : source.token(.subexpression, spanning: Array(tokens[first...end]))
            let expression = source.token(.functionExpression, spanning: Array(tokens[index..<first]) + [argument])
            tokens.replaceSubrange(index...end, with: [expression])
        }
        return tokens
    }

    /// A leading superscript glued to a number, bracket, percentage or call is a call of an unknown function (`²1`,
    /// `²50%`, `²sqrt(4)` are none).
    private static func isSuperscriptCall(_ tokens: [Token], _ index: Int) -> Bool {
        index + 1 < tokens.count && tokens[index + 1].range.location == tokens[index].range.upperBound
            && superscriptArguments.contains(tokens[index + 1].type) && tokens[index].stringValue.allSatisfy(\.isSuperscript)
    }

    private static let superscriptArguments: TokenTypes = [.number, .subexpression, .percentage, .functionExpression]

    static let argumentBlockers: TokenTypes = [
        .wordComment, .unidentified, .numberCluster, .grammarArticleWord, .grammarPossessiveWord, .conjunctionWord, .prepositionWord,
        .comma, .dot, .converterSymbol, .questionMark, .bracket, .hashtag,
    ]

    /// Operands glued to the first one belong to the argument (`sqrt 2my` = sqrt(2 × my)).
    private static let gluedOperands: TokenTypes = [.number, .unitExpression, .percentage, .subexpression, .variable]

    private func argumentEnd(_ tokens: [Token], function index: Int) -> Int? {
        guard let first = tokens[(index + 1)...].firstIndex(where: { !$0.isWhitespace }) else { return nil }
        if tokens[first].type == .subexpression { return first }
        if isRadixTarget(tokens, index), Self.startsWithOperator(tokens[first]) { return nil }
        // `oct` without brackets is claimed by the date stage as a month (`255 in oct + 1` converts to octal).
        guard !customization.featureFlags.functionsRequireParentheses, tokens[index].stringValue != "oct",
              !Self.argumentBlockers.contains(tokens[first].type) else { return nil }
        let isBlocked = { (end: Int) in tokens[(end + 1)...].first(where: { !$0.isWhitespace }).map { Self.argumentBlockers.contains($0.type) } == true }
        // An operator is the whole argument (`tan*1` = `tan*` and 1, `sin / 2` = `sin /` and 2), unless a blocker such as
        // an unpaired bracket follows it (`sin -(9` = -9).
        if tokens[first].type == .operator { return isBlocked(first) ? nil : first }
        var end = first
        while end + 1 < tokens.count, tokens[end + 1].range.location == tokens[end].range.upperBound, Self.gluedOperands.contains(tokens[end + 1].type) {
            end += 1
        }
        if isBlocked(end) { return nil }
        // `to` after a bare argument leaves the name a word (`round 3.5 to $5` = $1.50, `sqrt 16 to 3` = -13).
        if let after = tokens[(end + 1)...].first(where: { !$0.isWhitespace }), after.is(.converterSymbol, .converterSymbolTo) || after.is(.operator, .reverseSubtractionOperator) {
            return nil
        }
        return Self.isMultiplierSign(tokens, end + 1) ? end + 1 : end
    }

    /// An operator, or a number, percentage or amount with a sign (`- 5 kg`).
    private static func startsWithOperator(_ token: Token) -> Bool {
        token.type == .operator || token.children.first.map(startsWithOperator) == true
    }

    /// `hex` or `bin` after a converter word is the converter's target, and an operator or sign after it goes on with the line (`255 as hex
    /// + 1` = 0x100, `255 in hex - 1` = 0xFE); a value after it is its argument (`255 as hex (3)` = 0x3).
    private func isRadixTarget(_ tokens: [Token], _ index: Int) -> Bool {
        let target: ConverterIdentifier
        switch tokens[index].stringValue {
        case "hex": target = .toHexadecimal
        case "bin": target = .toBinary
        default: return false
        }
        let flags = customization.featureFlags
        guard flags.converters, flags.disabledConverters?.contains(target) != true,
              let previous = tokens[..<index].last(where: { !$0.isWhitespace }) else { return false }
        return previous.type == .converterSymbol || previous.is(.operator, .reverseSubtractionOperator)
    }

    /// A glued `x` that will make the argument a multiplier belongs to it: `sqrt 2x` is `sqrt(2x)`, an incompatible
    /// units error, while `sqrt 2x 3` keeps the multiplication.
    private static func isMultiplierSign(_ tokens: [Token], _ index: Int) -> Bool {
        guard index < tokens.count, tokens[index].is(.operator, .multiplicationOperator), tokens[index].stringValue.lowercased() == "x",
              tokens[index - 1].is(.number, .decimalNumber), tokens[index - 1].range.upperBound == tokens[index].range.location else { return false }
        guard let next = tokens[(index + 1)...].first(where: { !$0.isWhitespace }) else { return true }
        return !multiplierFollowers.contains(next.type) && !(next.type == .functionName && next.stringValue.allSatisfy(\.isSuperscript))
    }
}
