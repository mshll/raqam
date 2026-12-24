import Foundation

enum Demotion {
    private static let conversionBlockers: TokenTypes = [.wordComment, .unidentified, .numberCluster, .grammarArticleWord, .grammarPossessiveWord, .comma, .dot, .prepositionWord, .converterSymbol, .conditionalKeyword, .timezone, .bracket, .bracketComment]

    /// Number words convert on the flat token list, so a neighbour is the nearest lexical token, also inside or outside a group: `)` and
    /// `(` block (`(3) five` = 3, `five (3)` = 3), a call's name does not (`five sqrt(16)` = 20), nor does a converter symbol (`five in
    /// hex` is none).
    static func convertNumberWords(_ tokens: [Token]) -> [Token] {
        guard hasNumberWordLeaf(tokens) else { return tokens }
        var leaves: [Token] = []
        var timed: [Bool] = []
        collectLeaves(tokens, into: &leaves, timed: &timed)
        guard leaves.contains(where: { $0.type == .numberWord }) else { return tokens }
        var hyphens: Set<Int> = []
        let converts = leaves.indices.map { index in
            guard leaves[index].type == .numberWord else { return false }
            // Across `and` only a number counts, not one in a date, time or percentage (`5 and five` = 10, `$5 and five` = $10;
            // `12:30 and five` = 12:30 PM, `5 kg and five` = 5 kg).
            let sides = [neighbour(leaves, from: index, step: -1), neighbour(leaves, from: index, step: 1)].map { side in
                guard side.lookedThroughConjunction, let position = side.position, leaves[position].type != .number || timed[position] else { return side }
                return (token: Optional<Token>.none, lookedThroughConjunction: true, position: Optional<Int>.none)
            }
            let isAlone = sides.allSatisfy { $0.token == nil && !$0.lookedThroughConjunction }
            // A minus before a word that is not a unit joins it to the number word, which stays a word (`five - apples` is none,
            // `2 + five - apples` = 7).
            let hyphen = hyphen(leaves, after: index)
            // A word or zone inside a date is the date's and does not block (`5pm PST five` = 5, `Q1 five` = 5; `PST five` is none).
            let converts = isAlone || sides.enumerated().contains { side, neighbour in
                let isDated = neighbour.position.map { timed[$0] } == true
                return neighbour.token.map { isDated || !conversionBlockers.contains($0.type) || isUnitWord($0) } == true && !(side == 1 && hyphen != nil)
            }
            if !converts, let hyphen, !isInGluedSignChain(leaves, hyphen) { hyphens.insert(hyphen) }
            return converts
        }
        var next = 0
        return converted(tokens, converts, hyphens, &next)
    }

    /// A bare unit the units stage made a word converts the number word beside it (`Day one` = 1, `foo one` is none).
    private static func isUnitWord(_ token: Token) -> Bool {
        guard token.type == .wordComment, case .unit? = token.value else { return false }
        return true
    }

    private static func hyphen(_ leaves: [Token], after index: Int) -> Int? {
        guard let minus = leaves.indices[(index + 1)...].first(where: { !leaves[$0].isWhitespace }), leaves[minus].is(.operator, .subtractionOperator),
              let word = leaves.indices[(minus + 1)...].first(where: { !leaves[$0].isWhitespace }), leaves[word].type == .wordComment else { return nil }
        // A bare unit the units stage made a word does not join (`five - EUR` = 5).
        if case .unit? = leaves[word].value { return nil }
        return minus
    }

    /// Labels and comments are formed before number words convert, so they count as one neighbour (`two words: 10`).
    private static func isLeaf(_ token: Token) -> Bool {
        token.subtokens == nil || [.number, .numberWord, .operator, .label, .trailingComment, .bracketComment].contains(token.type)
    }

    private static func hasNumberWordLeaf(_ tokens: [Token]) -> Bool {
        tokens.contains { isLeaf($0) ? $0.type == .numberWord : hasNumberWordLeaf($0.children) }
    }

    private static func collectLeaves(_ tokens: [Token], into leaves: inout [Token], timed: inout [Bool], inside: Bool = false) {
        for token in tokens {
            if isLeaf(token) {
                leaves.append(token)
                timed.append(inside)
            } else {
                collectLeaves(token.children, into: &leaves, timed: &timed, inside: inside || timedContainers.contains(token.type))
            }
        }
    }

    private static let timedContainers: TokenTypes = [.datestamp, .timespan, .frametime, .laptime, .percentage, .iso8601, .datespan]

    private static func converted(_ tokens: [Token], _ converts: [Bool], _ hyphens: Set<Int>, _ next: inout Int) -> [Token] {
        tokens.map { token in
            guard isLeaf(token) else { return token.retyped(token.type, children: converted(token.children, converts, hyphens, &next)) }
            defer { next += 1 }
            if hyphens.contains(next) { return wordComment(token) }
            return converts[next] ? token.retyped(.number) : token
        }
    }

    private static func neighbour(_ tokens: [Token], from index: Int, step: Int) -> (token: Token?, lookedThroughConjunction: Bool, position: Int?) {
        var i = index + step
        var lookedThrough = false
        while tokens.indices.contains(i) {
            if tokens[i].type == .conjunctionWord {
                lookedThrough = true
            } else if !tokens[i].isWhitespace {
                return (tokens[i], lookedThrough, i)
            }
            i += step
        }
        return (nil, lookedThrough, nil)
    }

    private static let demotedTypes: TokenTypes = [
        .conjunctionWord, .grammarArticleWord, .grammarPossessiveWord, .grammarSuffix, .prepositionWord, .statisticType, .timezone,
        .relativePlaceWord, .substance, .dateWord, .dateQualifier, .comma, .dot, .questionMark, .quotationMark, .numberCluster,
        .unidentified, .numberWord, .constantWord, .timespanWord, .periodicity, .converterSymbol, .conditionalKeyword,
        .ordinalNumber, .functionName, .scalar, .anyWord, .literal,
    ]

    private static let demotingContainers: TokenTypes = [.number, .label, .subexpression, .list, .trailingComment, .legacyQuotationComment, .bracketComment]

    private static let wordLike: TokenTypes = [
        .wordComment, .unidentified, .numberCluster, .numberWord, .grammarArticleWord, .grammarPossessiveWord, .conjunctionWord,
        .prepositionWord, .comma, .dot, .quotationMark, .bracket, .bracketComment, .converterSymbol, .dateWord, .dateQualifier, .periodicity,
        .statisticType, .conditionalKeyword, .ordinalNumber, .timezone, .relativePlaceWord, .substance, .questionMark, .grammarSuffix, .hashtag,
    ]

    /// How a token is rewritten: `.member` tokens are judged with their siblings (stray operators, glued numbers),
    /// `.shape` keeps the lexical shape, `.comment` and `.nestedComment` turn whole subtrees into word comments,
    /// `.flatten` replaces a converter with nothing to convert, or a fraction, by its demoted parts (`to 2 dp` = 2), `.kept` is a
    /// role the caller keeps: it holds its shape, and a phrase's parts are words (`up to`).
    private enum Mode {
        case member, shape, comment, nestedComment, keep, flatten, kept
    }

    /// Children modes are resolved when a node is entered; the node is rebuilt once its children are done.
    /// Iterative because number-word folds nest one level per word.
    private struct Frame {
        let parent: Token?
        let parentMode: Mode
        let tokens: [Token]
        let modes: [Mode]
        var index = 0
        var output: TokenRewrite

        init(parent: Token?, parentMode: Mode, tokens: [Token], modes: [Mode]) {
            self.parent = parent
            self.parentMode = parentMode
            self.tokens = tokens
            self.modes = modes
            output = TokenRewrite(tokens)
        }
    }

    /// Tokens `keeping` names keep their role whether or not evaluation uses them.
    static func demote(_ tokens: [Token], keeping: (Token) -> Bool = { _ in false }, demotesStrayOperators: Bool = true) -> [Token] {
        rewrite(tokens, modes: memberModes(tokens, demotesStrayOperators: demotesStrayOperators, keeping: keeping), keeping: keeping)
    }

    static func wordComment(_ token: Token) -> Token {
        rewrite([token], modes: [.comment])[0]
    }

    private static func rewrite(_ tokens: [Token], modes: [Mode], keeping: (Token) -> Bool = { _ in false }) -> [Token] {
        var stack = [Frame(parent: nil, parentMode: .keep, tokens: tokens, modes: modes)]
        while true {
            let top = stack.count - 1
            let index = stack[top].index
            guard index < stack[top].tokens.count else {
                let frame = stack.removeLast()
                guard let parent = frame.parent else { return frame.output.tokens }
                if frame.parentMode == .flatten {
                    stack[top - 1].output.append(contentsOf: frame.output.tokens)
                } else {
                    stack[top - 1].output.append(rebuilt(parent, frame.parentMode, children: frame.output.tokens))
                }
                continue
            }
            let token = stack[top].tokens[index], mode = stack[top].modes[index]
            stack[top].index += 1
            if let (resolved, children) = descent(token, mode, keeping: keeping) {
                stack.append(Frame(parent: token, parentMode: resolved, tokens: token.children, modes: children))
            } else if let changed = leaf(token, mode) {
                stack[top].output.append(changed)
            } else {
                stack[top].output.keep(index)
            }
        }
    }

    private static func descent(_ token: Token, _ mode: Mode, keeping: (Token) -> Bool) -> (Mode, [Mode])? {
        guard token.subtokens != nil, mode != .keep else { return nil }
        let children = token.children
        switch mode {
        case .flatten:
            // A month a converter read as its target is a word with it (`time in Oct`, `abc to Oct` are none).
            let modes = memberModes(children, demotesStrayOperators: true, keeping: keeping)
            guard token.type == .converter else { return (.flatten, modes) }
            return (.flatten, zip(children, modes).map { $0.type == .datestamp ? .comment : $1 })
        case .comment, .nestedComment:
            if mode == .nestedComment && isSignMerged(token) { return nil }
            return (.comment, children.map { _ in .nestedComment })
        case .member where demotedTypes.contains(token.type):
            return (.comment, children.map { _ in .nestedComment })
        case .member, .shape, .kept:
            if isSignMerged(token) || token.type == .converter { return nil }
            if mode == .member && token.type == .labelExpression { return nil }
            if isPhrase(token) { return (.shape, children.map { $0.isWhitespace ? .keep : .comment }) }
            if mode == .member && demotingContainers.contains(token.type) {
                // Alone in quotes `until` is a word (`"until" 3`; `"until foo" 3` and `"on" 3` keep their roles).
                let isLoneQuote = token.type == .legacyQuotationComment && children.count { !$0.isWhitespace && $0.type != .quotationMark } == 1
                return (.shape, memberModes(children, demotesStrayOperators: token.type != .legacyQuotationComment, nested: token.type == .subexpression,
                                            keeping: { keeping($0) && !(isLoneQuote && $0.is(.prepositionWord, .prepositionWordUntil)) }))
            }
            if mode == .member && token.type == .variableDeclaration, let assignment = children.firstIndex(where: { $0.type == .variableAssignmentOperator }) {
                let value = Array(children[(assignment + 1)...])
                let isPlace = value.filter { !$0.isWhitespace }.map { $0.value?.placeValue != nil } == [true]
                return (.shape, children[...assignment].map { _ in .shape } + (isPlace ? value.map { _ in .keep } : memberModes(value, demotesStrayOperators: true, nested: true, keeping: keeping)))
            }
            return (.shape, children.map { $0.type == .subexpression ? .member : .shape })
        case .keep:
            return nil
        }
    }

    /// Nil when the token stays as it is.
    private static func leaf(_ token: Token, _ mode: Mode) -> Token? {
        switch mode {
        case .keep, .flatten: return nil
        case .comment: return token.retyped(.wordComment, .notSpecified)
        case .nestedComment: return token.retyped(.wordComment, .notSpecified, keepChildren: !isSignMerged(token))
        case .member where demotedTypes.contains(token.type): return token.retyped(.wordComment, .notSpecified)
        case .member where token.type == .labelExpression:
            return token.retyped(token.type, children: leaves(token.children).map { $0.retyped(.wordComment, .notSpecified) })
        case .member, .shape, .kept: return nil
        }
    }

    private static func rebuilt(_ token: Token, _ mode: Mode, children: [Token]) -> Token {
        mode == .comment ? token.retyped(.wordComment, .notSpecified, children: children) : token.retyped(token.type, children: children)
    }

    /// Stray operators sit between words or edges; an operator demoted before another one counts as a word
    /// (`== == 3`). A power leading a bracket or a declaration value is stray (`(^ 3)` is none, `(^ 50%)` = 50%).
    private static func memberModes(_ tokens: [Token], demotesStrayOperators: Bool, nested: Bool = false, keeping: (Token) -> Bool) -> [Mode] {
        var modes: [Mode] = []
        // Inside a bracket, or after an unpaired open bracket, which starts one (`(^ 5` is none like `(^ 5)`).
        let firstOpen = tokens.firstIndex { $0.is(.bracket, .openBracket) } ?? tokens.count
        let opensBracket = { (index: Int) in nested || firstOpen < index }
        // Whether every token before `index` is a word, kept as the loop goes so long lines stay linear.
        var isWordsOnly = true
        // Whether every token before `index` is a word or a flattened converter, kept the same way.
        var convertsNothing = true
        for index in tokens.indices {
            defer { isWordsOnly = isWordsOnly && isWordOnly(tokens, index, demoted: modes) }
            defer {
                // A converter flattened before is words too (`to EST foo to PST` is words). An ordinal label is words here (`Day 3 in km`
                // is words).
                let token = tokens[index]
                convertsNothing = convertsNothing && (token.isWhitespace || wordLike.contains(token.type) && token.type != .bracketComment || modes[index] == .comment
                    || token.type == .ordinalLabel || token.type == .converter && modes[index] == .flatten)
            }
            let token = tokens[index]
            let isAfterWordOnly = token.subType == .powerOperator && token.stringValue != "**" || token.stringValue == "&"
            let isSign = token.subType == .additionOperator || token.subType == .subtractionOperator
            if demotesStrayOperators, isPowerOperand(tokens, index, modes, nested: opensBracket(index)) {
                modes.append(.comment)
            } else if demotesStrayOperators, token.type == .operator, token.subType != .logicalNotOperator, token.subType != .divisionOperator || token.stringValue.count > 1, !Self.neverStray.contains(token.stringValue), !token.isPrepositionOperator,
               isAfterWordOnly
                ? isWordBefore(tokens, index, demoted: modes) || opensBracket(index) && token.subType == .powerOperator && isLeading(tokens, index)
                : token.stringValue.count > 1 && !isSign
                ? isWordsOnly || token.stringValue == "**" && (isWordBefore(tokens, index, demoted: modes) || opensBracket(index) && isLeading(tokens, index))
                : isWordLikeOrEdge(tokens, from: index, step: -1, demoted: modes) && isWordLikeOrEdge(tokens, from: index, step: 1, demoted: modes)
                    && !isSignBeforeGluedFactor(tokens, index) && !isInGluedSignChain(tokens, index) && !isBeforeNumberCluster(tokens, index)
                    && !isBeforeWeakDate(tokens, index) {
                modes.append(.comment)
            } else if isRootBeforeUnpairedBracket(tokens, index) {
                modes.append(.keep)
            } else if token.type == .fraction || token.type == .converter && convertsNothing {
                modes.append(.flatten)
            } else if keeping(token) {
                modes.append(.kept)
            } else {
                modes.append(token.type == .number && (isGluedToASCIIWord(tokens, index) || isAfterGluedBareUnit(tokens, index)) ? .comment : .member)
            }
        }
        return modes
    }

    /// An operator before a date the weak-date rule made a word stays (`x March`, `abc * Jan` are silent errors).
    private static func isBeforeWeakDate(_ tokens: [Token], _ index: Int) -> Bool {
        guard let next = tokens.indices[(index + 1)...].first(where: { !tokens[$0].isWhitespace }), tokens[next].type == .wordComment,
              case .date? = tokens[next].value else { return false }
        return true
    }

    /// An operator before a cluster led by a number stays (`* 2abc`, `abc + 2abc` and `x 2abc` are silent errors).
    private static func isBeforeNumberCluster(_ tokens: [Token], _ index: Int) -> Bool {
        tokens.indices[(index + 1)...].first { !tokens[$0].isWhitespace }.map { tokens[$0].is(.numberCluster, .numberHeadCluster) } == true
    }

    /// Signs glued into one run with words keep their operators when the run has two or more (`a-b-c`, `abc -def-ghi`,
    /// `abc+def+ghi` are errors, `abc-def-first` = 1), while one sign is a hyphen (`a-b`, `abc-def -ghi` are none).
    static func isInGluedSignChain(_ tokens: [Token], _ index: Int) -> Bool {
        let isSign = { (token: Token) in token.is(.operator, .subtractionOperator) || token.is(.operator, .additionOperator) }
        let isPart = { (token: Token) in isSign(token) || [.wordComment, .unidentified, .ordinalWord, .numberWord].contains(token.type) }
        guard isSign(tokens[index]) else { return false }
        var start = index, end = index
        while start > 0, isPart(tokens[start - 1]), tokens[start - 1].range.upperBound == tokens[start].range.location { start -= 1 }
        while end + 1 < tokens.count, isPart(tokens[end + 1]), tokens[end].range.upperBound == tokens[end + 1].range.location { end += 1 }
        let run = tokens[start...end]
        return run.filter(isSign).count >= 2 && zip(run, run.dropFirst()).allSatisfy { !(isSign($0) && isSign($1)) }
    }

    /// A leading sign before a word glued to `*` or `/` stays a sign, and the word drops out: `+abc/7` = 7, `-kr1*7` = 7,
    /// `(+abc/7)` = 7, while `+abc /7` and `+abc def/7` are errors.
    static func isSignBeforeGluedFactor(_ tokens: [Token], _ index: Int) -> Bool {
        let token = tokens[index]
        guard token.is(.operator, .additionOperator) || token.is(.operator, .subtractionOperator),
              tokens[..<index].allSatisfy({ $0.isWhitespace || $0.is(.bracket, .openBracket) }),
              let word = tokens.indices[(index + 1)...].first(where: { !tokens[$0].isWhitespace }), tokens[word].type == .wordComment,
              word + 1 < tokens.count, tokens[word + 1].is(.operator, .multiplicationOperator) || tokens[word + 1].is(.operator, .divisionOperator) else { return false }
        return tokens[word + 1].range.location == tokens[word].range.upperBound
    }

    /// Word and multi-character operators other than signs are stray only before any operand (`abc mod 7` = 7,
    /// `21 abc mod 7` = 0); `plus` and `minus` are stray between words, like `+` and `-` (`abc plus 3` = 3, `5 abc plus def` = 5).
    private static func isWordOnly(_ tokens: [Token], _ i: Int, demoted: [Mode]) -> Bool {
        tokens[i].isWhitespace || isWord(tokens[i], demoted[i]) || demoted[i] == .comment && tokens[i].type == .operator
            || tokens[i].type == .variableAssignmentOperator
            || tokens[i].is(.wordComment) && tokens[i].stringValue.allSatisfy { $0 == "!" }
    }

    /// Operators kept between words besides division (`b < c` is a SilentError). Powers and `&` are demoted only after a word, whatever
    /// follows (`^ b` is a SilentError, `b & (5)` = 5).
    private static let neverStray: Set<String> = ["<", ">", "|"]

    /// A power demoted after a word, or leading a bracket, takes a plain number with it (`21 abc ^ 7` = 21), not a
    /// bracket, a typed value or an operator (`e ^ -(2)` = -2, `abc ^ * 3` is a SilentError); `**` leading the line
    /// does not (`** 2` = 2).
    private static func isPowerOperand(_ tokens: [Token], _ index: Int, _ modes: [Mode], nested: Bool) -> Bool {
        guard tokens[index].type == .number,
              let previous = tokens[..<index].lastIndex(where: { !$0.isWhitespace }) else { return false }
        return tokens[previous].is(.operator, .powerOperator) && modes[previous] == .comment && (nested || isWordBefore(tokens, previous, demoted: modes))
    }

    /// First in the line or right after an open bracket (`(^ 3)`, `2 (^2` = 2, `2 (** 2` = 2).
    private static func isLeading(_ tokens: [Token], _ index: Int) -> Bool {
        tokens[..<index].last { !$0.isWhitespace }.map { $0.is(.bracket, .openBracket) } ?? true
    }

    private static func isWordBefore(_ tokens: [Token], _ index: Int, demoted: [Mode]) -> Bool {
        guard let previous = tokens[..<index].lastIndex(where: { !$0.isWhitespace }) else { return false }
        let isHashtagBeforeAnd = tokens[previous].type == .hashtag && tokens[index].stringValue == "&"
        // A kept role is no word to `&` (`the & 3` is an error, `the ^ 2` none).
        let isKeptBeforeAnd = demoted[previous] == .kept && tokens[index].stringValue == "&"
        return isWord(tokens[previous], demoted[previous]) && tokens[previous].type != .bracket && !isHashtagBeforeAnd && !isKeptBeforeAnd || demoted[previous] == .comment
            || tokens[index].stringValue == "&" && isBareUnit(tokens[previous])
    }

    /// `&` after a bare unit is a word, the units staying (`kg g & 2` = 2, `kg/h & 2` = Error: incompatible units); after an amount
    /// or an `in` conversion it is an operator (`5 kg & 2`, `kg in g & 2` are none).
    private static func isBareUnit(_ token: Token) -> Bool {
        token.type == .unit || token.type == .converter && token.converterIdentifier == .toUnit && !token.children.contains { $0.type == .converterSymbol }
    }

    /// A kept ordinal is an operand, so an operator after it stays (`2nd ^ 2` = 4); other kept roles are words (`the ^ 2` is none).
    private static func isWord(_ token: Token, _ mode: Mode) -> Bool {
        wordLike.contains(token.type) && !(mode == .kept && token.type == .ordinalNumber)
    }

    /// A number glued after a bare unit the units stage made a word goes with it (`Mar '24`, `abc °24`, `5 + '24 + 1` = 6;
    /// `abc ' 24` = 24).
    private static func isAfterGluedBareUnit(_ tokens: [Token], _ index: Int) -> Bool {
        index > 0 && isUnitWord(tokens[index - 1]) && tokens[index - 1].range.upperBound == tokens[index].range.location
    }

    private static func isGluedToASCIIWord(_ tokens: [Token], _ index: Int) -> Bool {
        let token = tokens[index]
        if index + 1 < tokens.count, tokens[index + 1].range.location == token.range.upperBound {
            let next = tokens[index + 1]
            // A demoted date glued after it leaves the number (`5Q3` = 5), as does a bare unit word glued before more digits (units off
            // `5h60` = 5, `5kg2` = 5).
            let isUnitWordBeforeDigits = isUnitWord(next) && index + 2 < tokens.count && tokens[index + 2].type == .number && tokens[index + 2].range.location == next.range.upperBound
            if next.type == .converterSymbol || next.type == .wordComment && next.stringValue.first?.isASCIILetter == true && next.children.isEmpty && !isUnitWordBeforeDigits { return true }
        }
        guard index > 0, token.children.first?.type == .operator, wordLike.contains(tokens[index - 1].type), !tokens[index - 1].is(.bracket, .openBracket),
              tokens[index - 1].range.upperBound == token.range.location else { return false }
        return tokens[(index + 1)...].first(where: { !$0.isWhitespace })?.type != .operator
    }

    /// A `√` left over by the functions stage still applies to a glued number, also across unpaired open brackets
    /// (`√9 abc` = 3, `√(4` = 2, `√((4` = 2); a top-level bracket token is always unpaired.
    static func isRootBeforeUnpairedBracket(_ tokens: [Token], _ index: Int) -> Bool {
        guard tokens[index].is(.functionName, .squareRootSymbol) else { return false }
        var i = index + 1
        while tokens.indices.contains(i), tokens[i].is(.bracket, .openBracket), tokens[i].range.location == tokens[i - 1].range.upperBound { i += 1 }
        return tokens.indices.contains(i) && tokens[i].type == .number && tokens[i].range.location == tokens[i - 1].range.upperBound
    }

    /// An unpaired open bracket after an operator is skipped: `-(1` = -1, `-(abc` is none.
    private static func isWordLikeOrEdge(_ tokens: [Token], from index: Int, step: Int, demoted: [Mode]) -> Bool {
        var i = index + step
        while tokens.indices.contains(i), tokens[i].isWhitespace || tokens[i].is(.wordComment) && tokens[i].stringValue.allSatisfy({ $0 == "!" })
            || step == 1 && tokens[i].is(.bracket, .openBracket) { i += step }
        // A statistic word is a word on the left only (`total -` is none, `abc - total` an error).
        // A date word is a word on the left only (`time - abc` is none, `abc - time`, `abc - pm` are errors).
        if step == 1, tokens.indices.contains(i), tokens[i].type == .dateWord { return false }
        return !tokens.indices.contains(i) || isEdgeWord(tokens[i]) && !(step == 1 && isSymbolBeforeNumber(tokens, i)) || isEmptyBracket(tokens[i])
            || step == -1 && tokens[i].type == .statisticType
            || demoted.indices.contains(i) && demoted[i] == .comment && tokens[i].type == .operator
    }

    /// A symbol glued to a number reads like an amount, so a sign before it stays (`-§5` = -5, `-₾5 + 1` = -4), while
    /// `-§ 5` and `-abc 5` = 5.
    private static func isSymbolBeforeNumber(_ tokens: [Token], _ index: Int) -> Bool {
        let token = tokens[index]
        guard token.is(.wordComment), !token.stringValue.contains(where: { $0.isLetter || $0.isNumber }), index + 1 < tokens.count else { return false }
        return tokens[index + 1].type == .number && tokens[index + 1].range.location == token.range.upperBound
    }

    /// Words that have a type of their own at demotion (statistics, ordinals, date qualifiers, periodicities, substances, `?`, stray units)
    /// do not let a single-character operator beside them go: `- total`, `* next`, `- €` and `EUR + EUR` are silent errors, `- abc` is none.
    private static let typedWords: TokenTypes = [.dateQualifier, .periodicity, .statisticType, .substance, .questionMark, .ordinalNumber]

    private static func isEdgeWord(_ token: Token) -> Bool {
        guard wordLike.contains(token.type), !typedWords.contains(token.type) else { return false }
        if case .unit = token.value { return false }
        return true
    }

    /// Emptiness is judged one level deep, before number words become words: `-(note)` is demoted, `- ((note))` and
    /// `-(five)` keep their operator, as does one before a bracket with a unit in it (`-(kg km)`, `(kg) + (kg)`).
    private static func isEmptyBracket(_ token: Token) -> Bool {
        token.type == .subexpression && !token.children.contains {
            $0.value?.unitValue != nil || $0.type == .operator || $0.type == .semicolon || $0.type == .colon || $0.type == .numberWord || ParseContext.operandTypes.contains($0.type)
        }
    }

    private static func isPhrase(_ token: Token) -> Bool {
        demotedTypes.contains(token.type) || token.type == .percentageWord
            || token.type == .operator && token.subType != .logicalAndOperator && token.subType != .logicalOrOperator
    }

    /// A sign the lexer merged into a number: the sign and the number are its only children (`- 3`, not `-5 1/2`).
    static func isSignMerged(_ token: Token) -> Bool {
        token.type == .number && token.children.first?.type == .operator && token.children.count(where: { !$0.isWhitespace }) == 2
    }

    static func leaves(_ tokens: [Token]) -> [Token] {
        var result: [Token] = []
        var pending = Array(tokens.reversed())
        while let token = pending.popLast() {
            if token.subtokens == nil {
                result.append(token)
            } else {
                pending += token.children.reversed()
            }
        }
        return result
    }
}

extension Token {
    /// A bare unit inside, converted or not, is not empty (`(km in USD) * (km in USD)` keeps its operators; preserved,
    /// `(kg km) & 2` = 2).
    var isEmptySubexpression: Bool {
        type == .subexpression && !children.contains {
            $0.type == .operator || $0.type == .semicolon || $0.type == .colon || ParseContext.operandTypes.contains($0.type) && !$0.isEmptySubexpression
                || $0.type == .unit || $0.type == .converter && $0.children.contains { $0.type == .unit }
        } && !Evaluator.isCountBeforeRounding(children.filter { !$0.isWhitespace })
    }
}
