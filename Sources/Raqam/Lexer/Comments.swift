import Foundation

enum Comments {
    static func apply(_ tokens: [Token], _ context: ParseContext) -> [Token] {
        let source = context.source, options = context.commenting
        var tokens = tokens
        if options.trailingComments {
            tokens = trailingComment(tokens, source, raw: context.preservesAllTokenTypes)
        }
        if InchMarks.areAll(tokens) {
            tokens = tokens.map { $0.type == .quotationMark ? $0.retyped(.unidentified) : $0 }
        } else if options.quotationMarkComments {
            tokens = quotations(tokens, source)
        }
        if options.hashTags {
            tokens = tokens.map(hashtagged)
        }
        if options.bracketComments {
            tokens = bracketComments(tokens, context)
        }
        if options.labelComments || !context.preservesAllTokenTypes {
            tokens = formLabels(tokens, source)
        }
        tokens = ordinalNumbers(tokens, source)
        if options.labelComments {
            tokens = labelExpression(tokens, source)
        }
        return tokens
    }

    private static func ordinalNumbers(_ tokens: [Token], _ source: Source) -> [Token] {
        guard tokens.contains(where: { $0.type == .ordinalSuffix }) else { return tokens }
        var result: [Token] = []
        for token in tokens {
            if token.type == .ordinalSuffix, let number = result.last, number.is(.number, .decimalNumber), number.subtokens == nil,
               let value = number.value?.decimalValue, value > 0, value.isInteger, number.range.upperBound == token.range.location {
                result[result.count - 1] = source.token(.ordinalNumber, spanning: [number, token], keepChildren: false, metadata: number.metadata)
            } else {
                result.append(token)
            }
        }
        return result
    }

    private static let commentContainers: TokenTypes = [.trailingComment, .legacyQuotationComment, .bracketComment, .labelExpression]

    /// Colons in a run (whitespace between them allowed) pair from the right into `::` labels; an odd first colon labels the token
    /// before it: `Rent::` = `Rent`, `::`; `abc:::` = `abc:`, `::`; `abc::::` = `abc`, `::`, `::`. Returns closing index -> opening index.
    private static func pairedColons(_ tokens: [Token]) -> [Int: Int] {
        var pairs: [Int: Int] = [:]
        var run: [Int] = []
        for index in tokens.indices + [tokens.count] {
            if index < tokens.count, tokens[index].type == .colon {
                run.append(index)
            } else if index == tokens.count || !tokens[index].isWhitespace {
                for k in stride(from: run.count - 1, to: 0, by: -2) { pairs[run[k]] = run[k - 1] }
                run = []
            }
        }
        return pairs
    }

    static func formLabels(_ tokens: [Token], _ source: Source) -> [Token] {
        guard tokens.contains(where: { $0.type == .colon || commentContainers.contains($0.type) }) else { return tokens }
        var result: [Token] = []
        let pairs = pairedColons(tokens)
        let openings = Set(pairs.values)
        var openingPositions: [Int: Int] = [:]
        for (index, token) in tokens.enumerated() {
            if commentContainers.contains(token.type) {
                result.append(token.retyped(token.type, children: formLabels(token.children, source)))
                continue
            }
            if openings.contains(index) {
                openingPositions[index] = result.count
                result.append(token)
                continue
            }
            if let opening = pairs[index], let position = openingPositions[opening] {
                let parts = Array(result[position...]) + [token]
                result.removeSubrange(position...)
                result.append(source.token(.label, spanning: parts))
                continue
            }
            guard token.type == .colon,
                  let labelled = result.lastIndex(where: { !$0.isWhitespace }),
                  result[labelled].type != .label, !isNumberColon(tokens, index, after: result[labelled]) else {
                result.append(token)
                continue
            }
            var parts = Array(result[labelled...]) + [token]
            result.removeSubrange(labelled...)
            // A sign merged into the labelled number stays out of the label (`-24:` = `-`, label `24:`).
            if Demotion.isSignMerged(parts[0]), let number = parts[0].children.last {
                result += parts[0].children.dropLast()
                parts[0] = number
            }
            if parts[0].type == .wordComment { parts[0] = parts[0].retyped(.unidentified) }
            if parts[0].type == .numberWord { parts[0] = parts[0].retyped(.numberWord, .notSpecified) }
            result.append(source.token(.label, spanning: parts))
        }
        return result
    }

    /// A `hash` then whitespace starts a trailing comment, unless the next word is a `hash` too (`5 # #tag1 x` starts at `#tag1`).
    /// Only a line without `hash` tokens can have a `// ` comment. A line that starts with `#` has none.
    static func trailingCommentStart(_ tokens: [Token]) -> Int? {
        if tokens.first(where: { !$0.isWhitespace })?.type == .hash { return nil }
        let hasHash = tokens.contains { $0.type == .hash }
        return tokens.indices.first { commentSubType(tokens, $0) == (hasHash ? .hashTrailingComment : .slashTrailingComment) }
    }

    private static func commentSubType(_ tokens: [Token], _ start: Int) -> TokenSubType? {
        if isSlash(tokens, start), isSlash(tokens, start + 1), tokens[start].range.upperBound == tokens[start + 1].range.location,
           start + 2 < tokens.count, tokens[start + 2].isWhitespace {
            return .slashTrailingComment
        }
        if tokens[start].type == .hash, start + 1 < tokens.count, tokens[start + 1].isWhitespace,
           tokens[(start + 1)...].first(where: { !$0.isWhitespace })?.type != .hash {
            return .hashTrailingComment
        }
        return nil
    }

    /// In the raw view the comment's words are `unidentified` and its number words lose their sub type.
    private static func trailingComment(_ tokens: [Token], _ source: Source, raw: Bool) -> [Token] {
        guard let start = trailingCommentStart(tokens), let subType = commentSubType(tokens, start) else { return tokens }
        if start == 0 { return [] }
        let end = tokens.lastIndex { !$0.isWhitespace }!
        var children = Array(tokens[start...end])
        if raw {
            children = children.map { child in
                switch child.type {
                case .wordComment: child.retyped(.unidentified)
                case .numberWord: child.retyped(.numberWord, .notSpecified)
                default: child
                }
            }
        }
        let comment = source.token(.trailingComment, subType, spanning: children)
        return Array(tokens[..<start]) + [comment] + tokens[(end + 1)...]
    }

    private static func isSlash(_ tokens: [Token], _ index: Int) -> Bool {
        index < tokens.count && tokens[index].is(.operator, .divisionOperator) && tokens[index].stringValue == "/"
    }

    private static func quotations(_ tokens: [Token], _ source: Source) -> [Token] {
        guard tokens.contains(where: { $0.type == .quotationMark }) else { return tokens }
        var result: [Token] = []
        var open: Int?
        for token in tokens {
            result.append(token)
            guard token.type == .quotationMark else { continue }
            if let start = open {
                let quote = source.token(.legacyQuotationComment, spanning: Array(result[start...]))
                result.removeSubrange(start...)
                result.append(quote)
                open = nil
            } else {
                open = result.count - 1
            }
        }
        return result
    }

    /// A `#` word, `wordComment` or `hash`, is a hashtag: `#tag`, `#tag1`, `#1a`, `#中`, inside quotation comments too (`"#t" 5`).
    /// Inside a trailing comment only a `hash` word is.
    private static func hashtagged(_ token: Token) -> Token {
        if token.type == .trailingComment, let children = token.subtokens?.tokens {
            return token.retyped(.trailingComment, children: children.map { $0.type == .hash ? hashtagged($0) : $0 })
        }
        if token.type == .legacyQuotationComment, let children = token.subtokens?.tokens {
            return token.retyped(.legacyQuotationComment, children: children.map(hashtagged))
        }
        let isHashtag = token.type == .wordComment || token.type == .hash
        return isHashtag && token.stringValue.hasPrefix("#") && token.stringValue.contains { $0 != "#" } ? token.retyped(.hashtag) : token
    }

    private static func bracketComments(_ tokens: [Token], _ context: ParseContext) -> [Token] {
        let names = multiWordVariableNames(context)
        let enclosed = enclosedOpens(tokens)
        var result: [Token] = []
        var open: Int?
        for (index, token) in tokens.enumerated() {
            result.append(token)
            if token.is(.bracket, .openBracket) {
                open = enclosed.contains(index) ? nil : result.count - 1
            } else if token.is(.bracket, .closeBracket), let start = open {
                open = nil
                let before = result[..<start].last { !$0.isWhitespace }, after = tokens[(index + 1)...].first { !$0.isWhitespace }
                if before?.type == .functionName { continue }
                let opensOperand = before.map { [.operator, .equals, .wordComment, .unidentified].contains($0.type) } ?? true
                // After an amount it opens no operand either (`5 kg (5 abc) + 1 kg` = 6 kg).
                let besideOperator = before?.type == .operator || after?.type == .operator && opensOperand
                    && (before.map { $0.type == .operator } ?? true || context.units(Array(result[..<start])).last { !$0.isWhitespace }?.type != .unitExpression)
                let content = timed(joiningVariables(Array(result[(start + 1)..<(result.count - 1)]), names, context.source), context)
                if (before == nil || before?.type == .equals) && after == nil && isAmount(content, context) { continue }
                if readsAsMath(content, besideOperator: besideOperator, context) { continue }
                let comment = context.source.token(.bracketComment, spanning: [result[start]] + content + [token])
                result.removeSubrange(start...)
                result.append(comment)
            }
        }
        return result
    }

    /// An amount alone on its line, or alone after a name, is a value (`(6'2")`, `wall = (5 ft 6 in)`).
    private static func isAmount(_ content: [Token], _ context: ParseContext) -> Bool {
        let items = context.units(content).filter { !$0.isWhitespace }
        return items.count == 1 && [.unitExpression, .compoundUnitExpression].contains(items[0].type)
    }

    /// A bracket pair is a comment unless its content reads as math: two numbers (`(5 abc 3)`, `(1, 2)`), a function
    /// (`(abc sqrt 4)`), an operator inside or right outside with a value (`(5 + abc)`, `(abc + two)`, `(price ×)`,
    /// `(5 abc) + 2`, `2 + (5 abc)`, `abc (5 abc) + 2`, `(five) * 2`, a hashtag `(#abc def) * 2`; `(abc) + 2` stays a comment, and so does a pair after a
    /// number, bracket or `%`: `5 (5 abc) + 2`, `(5) (5 abc) + 2`), no words and two or more items (`(price 5)`, `(two qty)`,
    /// `(5abc 3)`, `(two 5%)`, `(+ +)`, `(5abc %)`), or one number or variable alone (`(price)`, `(my var)`); one number word,
    /// number cluster, percentage or symbol alone is a comment (`(two)`, `(5abc)`, `(5%)`, `(price%)`, `(%)`, `(+)`).
    /// Words are word comments, hashtags, articles, conjunctions, prepositions, converter and date words and `,`; a word function
    /// anywhere makes the pair math (`(price of qty)`, `(half of 10 abc)`, `(abc square root of 16)`), and so does a money amount
    /// (`($5)`, `(5 USD abc)`, `(abc $ 5)`, `($5 two abc)`, `($5 $6 abc)`) unless a variable or number cluster and a word stand beside it (`(qty $5 abc)`,
    /// `($5 t abc)`, `(on 0x1f 5 USD)` are comments, `(qty $5)` and the word function `(5 USD on frac)` are math); other units do not (`(5 kg abc)` is a comment).
    /// A value then `%` is one percentage item (`(5 %)`), or `mod` before another value (`(5% qty)`). Function arguments are
    /// never comments (`sqrt (abc)`).
    private static func readsAsMath(_ content: [Token], besideOperator: Bool, _ context: ParseContext) -> Bool {
        // Labels count only where the labels stage forms them (`labelComments` off in the raw view keeps `(Rent: 5)` a comment).
        let labels = context.commenting.labelComments || !context.preservesAllTokenTypes
        var content = labels && content.contains(where: { $0.type == .colon }) ? formLabels(content, context.source) : content
        // Beside a label, units are items, not words: `(abc: kg)`, `(abc: 5 kg)` are math; `(5 kg)` stays a comment.
        if content.contains(where: { $0.type == .label }) { content = formLabels(context.units(content), context.source) }
        // A unit before a variable, or money after one with no number next, is an amount (`x = 1.5`: `($x)`, `(x USD)`, `($x abc)` = $1.50, `(kg x)` =
        // 1.5 kg; `(x km)` stays a comment).
        let items = context.units(content).filter { !$0.isWhitespace }
        func isMoney(_ token: Token) -> Bool {
            let unit: Token? = token.type == .converter ? token.children.first : token
            return unit?.type == .unit && unit?.value?.unitValue?.isCurrency == true
        }
        if items.indices.dropLast().contains(where: { index in
            items[index].type == .unit && items[index + 1].type == .variable
                || items[index].type == .variable && isMoney(items[index + 1]) && items.dropFirst(index + 2).first?.type != .number
        }) { return true }
        let formed = formedItems(content, context)
        // A single date or compound amount is one item, whatever numbers it holds (`(3 March 2024)`, `(5'3 abc)` are comments).
        let names = DateWords.current(context.customization)
        let counts = BracketCounts(formed, names)
        if counts.readsAsMath(besideOperator: besideOperator) { return true }
        let units = context.units(content)
        let money = units.contains(where: { $0.type == .unitExpression && $0.value?.unitExpressionValue?.unit.isCurrency == true })
        if money, !units.contains(where: { $0.type == .variable || $0.type == .numberCluster }) || BracketCounts(units, names).words == 0 { return true }
        return context.wordFunctions(percentagesJoined(money ? units : content, context.source)).contains { $0.type == .wordFunction }
    }

    /// Content with its units, dates, places, converters and word functions formed, which is what the count reads: `(5 in km)`, `(5 Monday)`,
    /// `(kg g)`, `(days until Monday)`, `(5pm PST)` are math, `(5 Tokyo)`, `(in EUR)`, `(3-5 days)` comments.
    private static func formedItems(_ content: [Token], _ context: ParseContext) -> [Token] {
        let units = context.units(content)
        let placed = context.places(context.dates(units))
        return context.withUnitWords(context.converters(placed), context.wordFunctions)
    }

    /// Content with a colon time is read, and kept in a comment, with the time formed: a time is one weak value (`(12:30)`,
    /// `(1:30:00 abc)`, `(at 12:30)` are comments; `(12:30 5)`, `(12:30 abc) + 1` math). Labels are formed for the count: a label
    /// is an item but not a word (`(abc: 5)`, `(abc: 5%)`, `(abc: +)` are math; `(abc:)`, `(abc: 5 def)` comments).
    private static func timed(_ content: [Token], _ context: ParseContext) -> [Token] {
        guard content.contains(where: { $0.type == .colon }) else { return content }
        let dated = context.dates(content)
        return dated.contains { [.datestamp, .laptime, .frametime].contains($0.type) && $0.children.contains { $0.type == .colon } } ? dated : content
    }

    /// Opening brackets of pairs inside another closed pair: a nested pair is never a comment (`((5 abc) 3)` = 15), and a pair holding one
    /// is never a comment either. Inside an unclosed `(` a pair can still be one (`( (5 abc)`).
    private static func enclosedOpens(_ tokens: [Token]) -> Set<Int> {
        var stack: [(index: Int, children: [Int])] = []
        var enclosed: Set<Int> = []
        for (index, token) in tokens.enumerated() {
            if token.is(.bracket, .openBracket) {
                stack.append((index, []))
            } else if token.is(.bracket, .closeBracket), let pair = stack.popLast() {
                enclosed.formUnion(pair.children)
                if !stack.isEmpty { stack[stack.count - 1].children.append(pair.index) }
            }
        }
        return enclosed
    }

    private struct BracketCounts {
        var numbers = 0, values = 0, weakValues = 0, units = 0, operators = 0, functions = 0, words = 0, hashtags = 0, items = 0, strongItems = 0

        init(_ content: [Token], _ names: DateWords) {
            var previousIsValue = false, previousIsBase = false
            for (index, token) in content.enumerated() where !token.isWhitespace {
                var isValue = false, isBase = false
                switch token.type {
                case .number: numbers += 1; values += 1; strongItems += 1; isValue = true; isBase = true
                case .variable: values += 1; strongItems += 1; isValue = true; isBase = true
                case .wordFunction, .timespan: functions += 1
                case .rate: numbers += 1; values += 1; strongItems += 1; isValue = true
                // A unit after a variable makes one amount of both (`(x km)`).
                case .unit where Self.previous(content, index)?.type == .variable, .converter where token.children.count == 1 && Self.previous(content, index)?.type == .variable:
                    strongItems -= 1
                    continue
                case .converter where token.children.count == 1 && token.children[0].type == .unit: units += 1
                case .converter:
                    // With only words before it a converter is words (`(foo in km)`, `(in EUR)`).
                    if items > words { functions += 1 } else { words += 1 }
                case .unit: units += 1
                case .unitExpression: numbers += 1; weakValues += 1; isValue = true
                case .compoundUnitExpression, .unitRange, .multiplier: weakValues += 1; isValue = true
                // A glued `x` with no value after it makes the number a multiplier, one item (`(3x)`, `(abc 3x)` are comments).
                case .operator where token.stringValue.lowercased() == "x" && index > 0 && content[index - 1].type == .number
                    && !(content[(index + 1)...].first { !$0.isWhitespace }.map { !bracketWords.contains($0.type) } ?? false):
                    values -= 1
                    strongItems -= 1
                    weakValues += 1
                    continue
                case .operator: operators += 1
                case .functionName: functions += 1
                case .numberWord: weakValues += 1; isValue = true; isBase = true
                case .numberCluster: weakValues += 1; isValue = true
                case .percentageSymbol where previousIsValue && Self.valueFollows(content, index):
                    operators += 1
                case .percentageSymbol where previousIsBase:
                    if Self.previous(content, index)?.type != .numberWord {
                        strongItems -= 1
                        values -= 1
                        weakValues += 1
                    }
                    previousIsBase = false
                    continue
                case .label: items += 1; continue
                case .datestamp, .datespan, .laptime, .frametime:
                    if token.children.contains(where: { [.timezone, .converter].contains($0.type) }) || token.type == .datespan && token.children.contains(where: { $0.type == .operator }) { functions += 1 }
                    if token.children.contains(where: { $0.type == .number }) { numbers += 1 }
                    weakValues += 1
                    isValue = true
                case .hashtag: words += 1; hashtags += 1
                // A weekday or unit made a word is still an item (`(Monday 5)`, `(kg 7)`).
                case .wordComment where token.value != nil, _ where names.weekday(token.stringValue) != nil: break
                case let type where bracketWords.contains(type): words += 1
                default: break
                }
                items += 1
                previousIsValue = isValue
                previousIsBase = isBase
            }
        }

        func readsAsMath(besideOperator: Bool) -> Bool {
            numbers >= 2 || functions > 0 || (operators > 0 || besideOperator) && values + weakValues > 0
                || words == 0 && (items >= 2 || items == 1 && strongItems == 1) || besideOperator && (hashtags > 0 || units > 0)
        }

        private static func previous(_ content: [Token], _ index: Int) -> Token? {
            content[..<index].last { !$0.isWhitespace }
        }

        private static func valueFollows(_ content: [Token], _ index: Int) -> Bool {
            guard let next = content[(index + 1)...].first(where: { !$0.isWhitespace }) else { return false }
            return [.number, .variable, .numberWord, .numberCluster].contains(next.type)
        }
    }

    private static let bracketWords: TokenTypes = [
        .wordComment, .unidentified, .hashtag, .grammarArticleWord, .grammarPossessiveWord, .conjunctionWord, .prepositionWord,
        .converterSymbol, .comma, .dateWord, .timezone, .dynamicPlace,
    ]

    /// Multi-word variable names inside the pair become one `variable` token (`(my var abc)`).
    private static func joiningVariables(_ content: [Token], _ names: Set<String>, _ source: Source) -> [Token] {
        guard !names.isEmpty else { return content }
        var result: [Token] = []
        var i = 0
        while i < content.count {
            if let end = multiWordVariableEnd(content, i, names) {
                result.append(source.token(.variable, spanning: Array(content[i...end]), keepChildren: false))
                i = end + 1
            } else {
                result.append(content[i])
                i += 1
            }
        }
        return result
    }

    /// A number or variable then `%` is a percentage for the word-function slots (`(10% of qty)`).
    private static func percentagesJoined(_ content: [Token], _ source: Source) -> [Token] {
        var result: [Token] = []
        for token in content {
            if token.type == .percentageSymbol, let last = result.last, last.type == .number || last.type == .variable {
                result[result.count - 1] = source.token(.percentage, spanning: [last, token])
            } else {
                result.append(token)
            }
        }
        return result
    }

    /// Declared names with whitespace, which the lexer leaves as separate words (single-word names are claimed `variable`s).
    private static func multiWordVariableNames(_ context: ParseContext) -> Set<String> {
        let tags = context.customization.featureFlags.additionalOptions.generateTagVariablesFromLabels
        return Set(context.variables.allVariables().filter { ($0.type != .tag || tags) && $0.name.containsWhitespace }
            .map { $0.name.split(whereSeparator: \.isWhitespace).joined(separator: " ") })
    }

    private static func multiWordVariableEnd(_ tokens: [Token], _ start: Int, _ names: Set<String>) -> Int? {
        guard !names.isEmpty, !tokens[start].isWhitespace else { return nil }
        var text = ""
        var match: Int?
        for end in start..<tokens.count {
            text += tokens[end].isWhitespace ? " " : tokens[end].stringValue
            if names.contains(text) { match = end }
            if !names.contains(where: { $0.hasPrefix(text) }) { break }
        }
        return match
    }

    /// The label ends at the last colon outside brackets: `(abc: 5) def: 6` labels up to `def:`; `(abc: 5`, `x (abc: 5)` have none. A colon
    /// with nothing before it labels nothing: `: = 5` declares `:`.
    private static func labelExpression(_ tokens: [Token], _ source: Source) -> [Token] {
        var depth = 0
        let outside = tokens.map { token -> Bool in
            if token.is(.bracket, .openBracket) { depth += 1 } else if token.is(.bracket, .closeBracket) { depth = max(0, depth - 1) }
            return depth == 0
        }
        guard let colon = tokens.indices.last(where: { index in
            outside[index] && !isISOColon(tokens, index) && (tokens[index].type == .label || tokens[index].type == .colon && !isClockColon(tokens, index)
                && !(tokens[..<index].last { !$0.isWhitespace }.map { isNumberColon(tokens, index, after: $0) } ?? false))
        }), tokens[...colon].flatMap(\.flattened).dropLast().contains(where: { !$0.isWhitespace }) else { return tokens }
        let label = source.token(.labelExpression, spanning: Array(tokens[...colon]))
        return [label] + tokens[(colon + 1)...]
    }

    /// An ASCII colon after a number labels it only when whitespace follows: `5: 23` is a label, `5 :23`, `pi:35`, `5:` are not.
    /// Without whitespace only an hour (0-23 once rounded, sign aside) or a number or variable after the colon keeps it: `23.4:` = 23.4,
    /// `30:5` = 5; `24:`, `23.5:`, `5e3:`, `1,000:`, `30:abc` are labels. A fullwidth colon always labels (`5：23`).
    private static func isNumberColon(_ tokens: [Token], _ index: Int, after previous: Token) -> Bool {
        tokens[index].stringValue == ":" && previous.type == .number && (index + 1 == tokens.count || !tokens[index + 1].isWhitespace)
            && (isHour(previous) || index + 1 < tokens.count && [.number, .variable].contains(tokens[index + 1].type))
    }

    private static func isHour(_ number: Token) -> Bool {
        guard var magnitude = number.value?.decimalValue.map(abs) else { return true }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &magnitude, 0, .plain)
        return rounded < 24
    }

    /// A colon, or a label ending in one, inside an ISO 8601 date-time labels nothing (`2026-03-01T10:00:00Z` in a sheet;
    /// `2026-03-01T10: 5` = 5).
    private static func isISOColon(_ tokens: [Token], _ index: Int) -> Bool {
        guard tokens[index].type == .colon || tokens[index].type == .label else { return false }
        var start = index, end = index
        while start > 0, !tokens[start - 1].isWhitespace, tokens[start - 1].range.upperBound == tokens[start].range.location { start -= 1 }
        while end + 1 < tokens.count, !tokens[end + 1].isWhitespace, tokens[end].range.upperBound == tokens[end + 1].range.location { end += 1 }
        let colon = tokens[start...index].map(\.stringValue).joined().count - 1
        return DateScanner.isoLength(tokens[start...end].map(\.stringValue).joined()).map { $0 > colon } ?? false
    }

    static func isClockColon(_ tokens: [Token], _ index: Int) -> Bool {
        guard index > 0, index + 1 < tokens.count else { return false }
        let before = tokens[index - 1], after = tokens[index + 1]
        return before.type == .number && after.type == .number
            && before.range.upperBound == tokens[index].range.location && tokens[index].range.upperBound == after.range.location
    }
}
