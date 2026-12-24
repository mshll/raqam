import Foundation

/// Weak dates become words after parsing: `today`, `tomorrow`, `yesterday`, `now` and a bare month with words or line edges on both sides
/// (`foo today`, `until now`, `(today)`, `now UTC`; alone on the line they stay dates), a bare month beside an operator, and a datespan
/// next to another operand (`2024 Q1`, `$5 Q2`, `5 next quarter`). Outside a date operation, a dashed date on a line with a number and a
/// month and year next to a number fall back to their pieces.
enum WeakDates {
    private static let relativeTypes: Set<Datestamp.DatestampType> = [.today, .tomorrow, .yesterday, .now, .nakedMonth]

    private static let wordLike: TokenTypes = [
        .wordComment, .unidentified, .numberCluster, .grammarArticleWord, .grammarPossessiveWord, .conjunctionWord,
        .prepositionWord, .comma, .dot, .quotationMark, .bracket, .converterSymbol, .timezone, .dateQualifier, .ordinalSuffix,
    ]

    private static let operands = ParseContext.operandTypes.subtracting([.datestamp, .datespan, .iso8601])

    private static let monthValues = operands.subtracting([.wordFunction]).reduce(into: [.bracketComment] as TokenTypes) { $0.insert($1) }

    /// A bare month is also weak beside an operator (`Monday - March` = Monday, `March + 1` = 1), unless a duration is
    /// added to or taken from it (`March + 1 day`).
    private static let monthBreakers: TokenTypes = [.operator, .variableAssignmentOperator, .questionMark]

    private static func isShifted(_ tokens: [Token], _ significant: [Int], _ position: Int) -> Bool {
        guard position + 2 < significant.count else { return false }
        let sign = tokens[significant[position + 1]], amount = tokens[significant[position + 2]]
        guard sign.subType == .additionOperator || sign.subType == .subtractionOperator else { return false }
        return isDurationAmount(amount)
    }

    private static func isDurationAmount(_ token: Token) -> Bool {
        token.type == .timespan || DateScanner.isDuration(token) && token.type != .subexpression && token.type != .wordComment
    }

    /// A date-seeking parse keeps a bare month beside an operator (`March + 1` = March 2, `oct + 1`).
    /// Preserved, only an unanchored bare month falls back, to its month word (`jan foo 3`: [jan], `March kg`).
    static func demoted(_ input: [Token], seeksDate: Bool = false, preserving: Bool = false, inDeclaration: Bool = false) -> [Token] {
        guard input.contains(where: { [.subexpression, .variableDeclaration].contains($0.type) || isDateValued($0) }) else { return input }
        let tokens = preserving ? input : demotingUnitsBesideDates(input)
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        var positions = [Int?](repeating: nil, count: tokens.count)
        for (position, index) in significant.enumerated() { positions[index] = position }
        let hasPlainOperand = significant.contains { isPlainOperand(tokens[$0]) }
        let hasDuration = significant.contains { [.timespan, .unitExpression].contains(tokens[$0].type) && isDurationAmount(tokens[$0]) }
        lazy var segments = valueSegments(tokens, significant)
        var monthWords = Set<Int>()
        return tokens.splicing { index, token in
            if token.type == .subexpression || token.type == .variableDeclaration {
                return [token.retyped(token.type, children: demoted(token.children, seeksDate: seeksDate, preserving: preserving, inDeclaration: token.type == .variableDeclaration))]
            }
            guard let position = positions[index], isDateValued(token) else { return nil }
            if preserving, token.value?.datestampValue?.type != .nakedMonth || token.children.count != 1 { return nil }
            // A month already made a word counts as one for the date after it (`March today` is none, `today March` = today).
            let neighbours = [position - 1, position + 1].map { near in
                significant.indices.contains(near) ? monthWords.contains(near) ? tokens[significant[near]].retyped(.wordComment, .notSpecified) : flattened(tokens, significant, near) : nil
            }
            let types = neighbours.map { $0?.type }
            switch token.value {
            case .date? where token.type == .datestamp && numberAcrossWord(tokens, significant, position) != nil:
                // A numeric date joins the signed number across the words (`2025-03-03 foo + 1` = 2,020); any other
                // stays a date that the evaluator passes over (`5pm - foo 5` = -5, `1 + 5pm - foo 5` = -4).
                if isNumeric(token) { return [evaluatingPieces(token)] }
                let number = numberAcrossWord(tokens, significant, position)!
                let bracketed = (position + 1..<number).contains { tokens[significant[$0]].type == .subexpression }
                // A bare month, and a relative day with a word before the sign, is a word (`March - foo 4` = 4, `today foo -4` = -4).
                let type = token.value?.datestampValue?.type
                let wordBefore = significant.indices.contains(position + 1) && tokens[significant[position + 1]].type != .operator
                let weak = type == .nakedMonth || type.map(relativeTypes.contains) == true && wordBefore
                let anchored = type == .nakedMonth && neighbours[0].map(isAnchor) == true
                guard bracketed || weak && !anchored else { return nil }
            case .date(let stamp)? where token.type == .datestamp && relativeTypes.contains(stamp.type):
                let month = stamp.type == .nakedMonth
                // A month after a preposition, `to` or `in` keeps its date before a unit or `time` (`foo from jan bar`, `foo from jan time`
                // = January; `foo jan bar` is none).
                let anchored = month && neighbours[0].map(isAnchor) == true
                // A declaration keeps its dates among words (`x = foo today`, `x = from jan`; `x = foo jan` is empty).
                guard !inDeclaration || month && !anchored else { return nil }
                // A localized until word between two dates keeps both (ja `now まで 5pm`, zh `today 直到 christmas` are none).
                // `Jan time` is words, `3pm in Jan time` January: a `time` word beside a month counts as a word.
                let acrossIndices = [position - 2, position + 2].map { significant.indices.contains($0) ? significant[$0] : nil }
                let across = acrossIndices.map { $0.map { tokens[$0] } }
                // A month after a quarter keeps its operator as a date-seeking parse does (`Q1 March + 1` = March 2, `Q1 5th Jan + 1`
                // = January 2; `th Jan + 1` is words).
                let quartered = token.children.first.map { $0.type == .dateWord && DateScanner.isQuarterWord($0.stringValue) } == true
                    || neighbours[0]?.type == .ordinalSuffix && across[0]?.value?.datespanValue?.type == .quarter
                let keepsOperator = seeksDate || month && quartered
                // Seeking a date, a quote mark beside a bare month is no word (`Mar '24`, `Mar ' foo` = March). A grammar suffix
                // counts as a word beside a month only (ko `March는` is none, `today는` a date).
                // So does a value, unless a converter word follows or the value is a year (`true March` = true, `March 50 kg`; `true March in
                // foo`, `next March true`, `March 2025 kg` and `3000 March` keep the month).
                let isYear = { (side: Token?) in side.map { $0.type == .number ? $0 : $0.children.first }?.map { $0.is(.number, .decimalNumber) && $0.stringValue.count == 4 } ?? false }
                let isBesideValue = neighbours[0]?.type != .dateQualifier && neighbours[1]?.type != .converterSymbol && !neighbours.contains(where: isYear)
                let monthWeak = anchored ? wordLike : seeksDate ? wordLike.subtracting([.quotationMark]) : quartered ? wordLike : wordLike.union(monthBreakers).union(isBesideValue ? monthValues : [])
                // A sheet label before counts as a word (`x: today` is none in a sheet); a line's label only before a month (`x: March`).
                let weak = (month ? monthWeak : wordLike).union(month ? [.grammarSuffix, .label, .labelExpression] : [.labelExpression])
                // A `time` word before counts as a word (`time tomorrow` is none), after it does not (`tomorrow time`).
                // A unit after it that became a word is still a unit (`now kg foo`, `now St Punta Cana` keep now; `foo kg now` does not).
                // Seeking a date, so is a unit after a bare month (`foo March bar` = March).
                let unitAfter = (!month || seeksDate || anchored) && neighbours[1].map(isUnitWord) == true || anchored && neighbours[1]?.is(.dateWord, .dateWordTime) == true
                // An unanchored bare month across it is no date (`March until today` is words).
                let datedAcross = acrossIndices.map { $0.map { tokens[$0].value?.datestampValue != nil && !isUnanchoredMonth(tokens, $0) } ?? false }
                // An unanchored month gives way to a relative day beside it and to a date led by a month after it (`today April` = today,
                // `April March 3` = March 3; `today April in foo`, `March 3 April`, `jan next week` and `foo to jan feb` keep both).
                let givesWay = { (side: Token?, isAfter: Bool) in
                    guard let side, side.type == .datestamp, isAfter || neighbours[1]?.type != .converterSymbol, let type = side.value?.datestampValue?.type else { return false }
                    if type == .nakedMonth || quartered { return type == .nakedMonth && isAfter }
                    return relativeTypes.contains(type) || isAfter && side.children.first?.is(.dateWord, .dateWordMonthOfYear) == true
                }
                let sides = month && !anchored
                    ? zip(neighbours, [false, true]).map { givesWay($0, $1) ? $0?.retyped(.wordComment, .notSpecified) : $0 } : neighbours
                let wordy = !unitAfter && zip(sides, zip(across, datedAcross)).allSatisfy { neighbour, pair in
                    let (across, isDatedAcross) = pair
                    // A quarter before gives way to it and is a word (`Q1 2024 today` is words).
                    return neighbour.map { weak.contains($0.type) || $0.value?.datespanValue?.type == .quarter && across == nil || $0.subType == .reverseSubtractionOperator && !isDatedAcross || month && !anchored && ($0.is(.dateWord, .dateWordMonthOfYear) || !keepsOperator && isSigned($0) || $0.is(.dateWord, .dateWordTime)) } ?? true
                }
                    || !month && !unitAfter && neighbours[0]?.is(.dateWord, .dateWordTime) == true && neighbours[1].map { weak.contains($0.type) } ?? true
                // `in Jan time`, `kg to March time`: a month between a converter word and `time` is the month.
                let zoneTarget = month && (neighbours[0]?.type == .converterSymbol || neighbours[0]?.subType == .reverseSubtractionOperator)
                    && neighbours[1]?.is(.dateWord, .dateWordTime) == true
                guard significant.count > 1, wordy, !zoneTarget, !(month && isShifted(tokens, significant, position)) else { return nil }
            // A month with its quarter's year stays a date (`3000 March Q2 2024` = 3,000).
            case .date(let stamp)? where token.type == .datestamp && (stamp.type == .monthAndYear && !hasQuarterWord(token) || token.children.contains { $0.type == .operator }):
                let partnered = stamp.type == .monthAndYear ? neighbours.contains { $0.map(isPlainOperand) ?? false } : hasPlainOperand
                let computed = stamp.type != .monthAndYear && isComputed(tokens, significant, position)
                // A numeric date written with a year outside 1900-3000 is its arithmetic unless it is written `1500-01-31` or a duration
                // moves it (`01/01/3001` = 0.0003332223, `01/01/1500 + 1 day` = January 2, 1500).
                let farYear = token.children.indices.contains { isFarYear(token.children[$0]) && !startsDashedDate(token.children[$0...]) }
                    && !isShifted(tokens, significant, position)
                guard farYear || computed || !types.contains(.operator) && partnered else { return nil }
                // The token stays and its arithmetic answers (`2025-03-03 5` = 2,019, `2025-03-03 T 5 USD` = 2,019); beside a duration it
                // stays a date (`500 2025-06-01 3 hours` = 3 hours).
                if isNumeric(token), !farYear { return hasDuration ? nil : [evaluatingPieces(token)] }
                return token.children.map { $0.type == .dateWord ? $0.retyped(.wordComment, .notSpecified, keepChildren: false) : $0 }
            case .datespan(let span)? where token.type == .datespan:
                let ended = types.contains(.questionMark) || types.contains(.semicolon)
                // A dashed day range keeps its run when the other values come before it (`5 to March 4 - 10`, `5 kg foo March 4 - 10`
                // = 6 days; `March 4 - 10 foo 5` = 5, `5 to Q1` = 5).
                let isDashed = span.type == .dateInterval && token.children.contains { $0.type == .operator }
                // A quarter gives way to a date after it, or to a date before it that is no weak date (`Q1 as Jan time` = January,
                // `March 5 in Q1` = March 5; `today in Q1` is Q1), unless they are an operation (`Q1 - 5pm`, `March 4 2024 + Q1 2024`)
                // or the quarter is converted (`Q1 in Paris time now` is Q1).
                // After a month word it gives way to a relative day too (`today March Q1` = today). `to` is no operation here
                // (`Q1 to today` is words).
                let afterMonth = neighbours[0]?.is(.dateWord, .dateWordMonthOfYear) == true
                // A quarter's day before an ordinal suffix gives way across an operation before it (`2 * Q1 5th Jan` is words).
                let isOperation = types[1] != .ordinalSuffix && neighbours.contains { $0?.type == .operator && $0?.subType != .reverseSubtractionOperator }
                let givesWay = span.type == .quarter && !isOperation && types[1] != .converter && significant.indices.contains { other in
                    // A lone weekday after it counts (`Q1 foo friday` is words).
                    if other > position, tokens[significant[other]].is(.dateWord, .dateWordDayOfWeek) { return true }
                    guard case .date(let stamp)? = tokens[significant[other]].value, tokens[significant[other]].type == .datestamp else { return false }
                    return other > position || !relativeTypes.contains(stamp.type) || afterMonth && stamp.type != .nakedMonth
                }
                // A day range keeps a number or percentage right beside it as its factor (`3-5 March 4` = 8 days).
                let factored = span.type == .dateInterval && neighbours.contains { $0.map { $0.type == .number || $0.type == .percentage } ?? false }
                guard !factored else { return nil }
                guard ended || givesWay || span.type == .quarter && hasUnitAfter(tokens, significant, position) || segments[position] && !(isDashed && !hasValueAfter(tokens, significant, position))
                    || neighbours.contains(where: { $0.map { operands.contains($0.type) && !isSigned($0) } ?? false }) else { return nil }
            // A stamp less a number (`3pm - 1`) after an amount is a word (`5 days 3pm - 1` = 5 days, `$5 3pm - 1` = $5); after a
            // number it stays (`5 3pm - 1` = 50 hours).
            case .timespan? where token.type == .datespan:
                guard let before = neighbours[0], before.type == .unitExpression, !isSigned(before) else { return nil }
            default:
                return nil
            }
            // An unanchored bare month is a plain word (`Mar foo`: [Mar] [foo]; `from Mar`, `today foo`, `Q1 5th Mar` and, seeking a date,
            // `Mar foo` keep it inside).
            if !seeksDate, tokens[..<index].last(where: { !$0.isWhitespace })?.type != .ordinalSuffix, case .date(let stamp)? = token.value, stamp.type == .nakedMonth, token.children.count == 1, isUnanchoredMonth(tokens, index) {
                monthWords.insert(position)
                return [preserving ? token.children[0] : token.retyped(.wordComment, .notSpecified, keepChildren: false)]
            }
            guard !preserving else { return nil }
            return [token.retyped(.wordComment, .notSpecified, children: token.children.map { $0.retyped(.wordComment, .notSpecified, keepChildren: false) })]
        }
    }

    /// Whether a date whose month lacks its day (`2025-02-30`) stands where a real one gives way: a numeric one in an operation with a
    /// plain value (`5 + 2025-02-30`), or any beside a value it is not joined to (`$5 on Feb 30 2024` = $5.00). The line is then read
    /// without such dates; `Feb 30 2024 + 1 day` and `3 days after Feb 30 2024` have no answer.
    static func givesWayToValues(_ tokens: [Token]) -> Bool {
        guard tokens.contains(where: isImpossible) else { return false }
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        let hasPlainOperand = significant.contains { isPlainOperand(tokens[$0]) }
        let hasDuration = significant.contains { isDurationAmount(tokens[$0]) }
        return significant.indices.contains { position in
            let date = tokens[significant[position]]
            guard isImpossible(date) else { return false }
            if isNumeric(date), isComputed(tokens, significant, position) || numberAcrossWord(tokens, significant, position) != nil { return true }
            let neighbours = [significant[..<position].last { tokens[$0].type != .bracket }, significant[(position + 1)...].first { tokens[$0].type != .bracket }]
                .compactMap { $0.map { tokens[$0] } }
            if neighbours.contains(where: { [.operator, .converterSymbol].contains($0.type) }) { return false }
            return hasPlainOperand || hasDuration && !neighbours.contains { $0.type == .prepositionWord }
        }
    }

    private static func isImpossible(_ token: Token) -> Bool {
        guard token.type == .datestamp, case .error? = token.value else { return false }
        return true
    }

    private static func isDateValued(_ token: Token) -> Bool {
        switch token.value {
        case .date?, .datespan?, .timespan?: true
        default: false
        }
    }

    /// A bare month after a preposition, `to` or `in`, or before `to`, is anchored: an interval takes it (`today until April`,
    /// `March to today`; `March until today` and `today through April` are none) and, made a word, it keeps its child
    /// (`from jan`: [jan [jan]]; `jan foo`: [jan]).
    static func isUnanchoredMonth(_ tokens: [Token], _ index: Int) -> Bool {
        guard tokens[index].type == .datestamp, case .date(let stamp)? = tokens[index].value, stamp.type == .nakedMonth else { return false }
        let before = tokens[..<index].last { !$0.isWhitespace }, after = tokens[(index + 1)...].first { !$0.isWhitespace }
        return before.map(isAnchor) != true && after?.is(.converterSymbol, .converterSymbolTo) != true
    }

    /// A bare unit beside a relative day, or before `to` and a date, is a word unless it goes on into a unit, a converter or an
    /// operation (`kg today kg` = today, `kg now + 1` = tomorrow, `half of km to 1920`; `today kg in g`, `today kg / g`).
    private static func demotingUnitsBesideDates(_ tokens: [Token]) -> [Token] {
        guard tokens.contains(where: { $0.type == .unit }), tokens.contains(where: { $0.type == .datestamp }) else { return tokens }
        return tokens.splicing { index, token in
            guard token.type == .unit else { return nil }
            let before = tokens[..<index].last { !$0.isWhitespace }
            let following = tokens[(index + 1)...].lazy.filter { !$0.isWhitespace }.prefix(2)
            let after = following.first
            let continues = { (side: Token?) in side.map { [.unit, .converter, .converterSymbol, .operator].contains($0.type) } ?? false }
            let isRelative = { (side: Token?) in side?.type == .datestamp && side?.value?.datestampValue.map { relativeTypes.contains($0.type) } == true }
            guard isRelative(before) && !continues(after) || isRelative(after) && !continues(before)
                || after?.is(.converterSymbol, .converterSymbolTo) == true && following.dropFirst().first?.type == .datestamp && !continues(before) else { return nil }
            return [token.retyped(.wordComment, .notSpecified)]
        }
    }

    private static func isAnchor(_ token: Token) -> Bool {
        [.prepositionWord, .converterSymbol].contains(token.type) || token.subType == .reverseSubtractionOperator
    }

    /// A converter with only words before it converts nothing and falls back to words, so a weak date beside it is among
    /// words (`in PST now`, `foo in London tomorrow`, `(in JFK now)`; `in PST now + 1 hour` keeps the date).
    private static func flattened(_ tokens: [Token], _ significant: [Int], _ position: Int) -> Token {
        let token = tokens[significant[position]]
        guard token.type == .converter, significant[..<position].allSatisfy({ wordLike.contains(tokens[$0].type) && tokens[$0].type != .bracket || tokens[$0].is(.bracket, .openBracket) }) else { return token }
        return token.retyped(.wordComment, .notSpecified, keepChildren: false)
    }

    /// A numeric date in an operation with a plain value is the arithmetic it is written as (`5 + 03-02-1970` = -1,964,
    /// `03-02-1970 * 2`), but a number added to or taken from it after it moves the date (`03-02-1970 + 1`).
    private static func isComputed(_ tokens: [Token], _ significant: [Int], _ position: Int) -> Bool {
        let at = { (offset: Int) in significant.indices.contains(position + offset) ? tokens[significant[position + offset]] : nil }
        if let sign = at(-1), sign.type == .operator, sign.subType != .reverseSubtractionOperator, let operand = at(-2), isPlainOperand(operand) { return true }
        guard let sign = at(1), sign.type == .operator, sign.subType != .reverseSubtractionOperator, let operand = at(2), isPlainOperand(operand) else { return false }
        return sign.subType != .additionOperator && sign.subType != .subtractionOperator || operand.type != .number
    }

    /// `5pm foo + 3` = 3, `5pm + foo 3` = 3, `5pm Utc+3` = 3: a whole number moves a date only right beside its operator.
    private static func numberAcrossWord(_ tokens: [Token], _ significant: [Int], _ position: Int) -> Int? {
        let at = { (k: Int) in significant.indices.contains(k) ? tokens[significant[k]] : nil }
        let isWord = { (token: Token) in
            [.wordComment, .unidentified, .converterSymbol].contains(token.type)
                || token.type == .subexpression && token.children.allSatisfy { $0.isWhitespace || [.bracket, .wordComment, .unidentified].contains($0.type) }
        }
        var k = position + 1
        while let token = at(k), isWord(token) { k += 1 }
        let before = k - position - 1
        let sign = at(k).map { $0.is(.operator, .additionOperator) || $0.is(.operator, .subtractionOperator) } ?? false
        if sign { k += 1 }
        let start = k
        while let token = at(k), isWord(token) { k += 1 }
        guard before + k - start > 0, let number = at(k), number.type == .number, sign || before > 0 && isSigned(number),
              at(k + 1).map({ $0.type == .operator }) ?? true else { return nil }
        return k
    }

    /// `- 5.5%` after a month: the lexer merged the operator into the value.
    private static func isSigned(_ token: Token) -> Bool {
        var leaf = token
        while let first = leaf.children.first { leaf = first }
        return leaf.type == .operator || token.stringValue.first.map { "+-−".contains($0) } == true && token.type != .operator
    }

    private static func isUnitWord(_ token: Token) -> Bool {
        guard token.type == .wordComment, case .unit? = token.value else { return false }
        return true
    }

    private static func hasQuarterWord(_ token: Token) -> Bool {
        token.children.contains { $0.is(.dateWord, .notSpecified) }
    }

    /// For each significant token, whether another plain value shares its run between operators (`5 in Q1`, `$1,000 tip Q1`,
    /// `0 to q2`), so a datespan there is a word; `to` counts as a word, any other operator or a unit converter ends the run
    /// (`Q1 2024 * 2`, `Q1 in days 5` = 90 days; `Q1 in PST 5` = 5).
    private static func valueSegments(_ tokens: [Token], _ significant: [Int]) -> [Bool] {
        var result = [Bool](repeating: false, count: significant.count)
        var start = 0
        for end in 0...significant.count {
            let isBreak = end == significant.count || tokens[significant[end]].type == .operator && tokens[significant[end]].subType != .reverseSubtractionOperator
                || tokens[significant[end]].type == .converter && tokens[significant[end]].converterIdentifier == .toUnit
            let isSign = end < significant.count && end > start && tokens[significant[end]].type != .operator && isSigned(tokens[significant[end]])
            guard isBreak || isSign else { continue }
            let values = (start..<end).filter { operands.contains(tokens[significant[$0]].type) }.count
            for position in start..<end { result[position] = values - (operands.contains(tokens[significant[position]].type) ? 1 : 0) > 0 }
            start = isSign ? end : end + 1
        }
        return result
    }

    /// Whether a value follows in the run `valueSegments` reads.
    private static func hasValueAfter(_ tokens: [Token], _ significant: [Int], _ position: Int) -> Bool {
        for index in significant[(position + 1)...] {
            let token = tokens[index]
            if token.type == .operator && token.subType != .reverseSubtractionOperator || token.type == .converter && token.converterIdentifier == .toUnit || isSigned(token) { return false }
            if operands.contains(token.type) { return true }
        }
        return false
    }

    /// A bare unit or `%` after a quarter counts as a value (`Q1 EUR`, `Q1 foo kg` and `Q1 %` are none, `Q1 kg + 1` = 1; `kg Q1` is Q1).
    private static func hasUnitAfter(_ tokens: [Token], _ significant: [Int], _ position: Int) -> Bool {
        significant[(position + 1)...].lazy.map { tokens[$0] }.prefix { ![.operator, .converter].contains($0.type) }
            .contains { [.unit, .percentageSymbol].contains($0.type) || isUnitWord($0) }
    }

    private static func isNumeric(_ date: Token) -> Bool {
        date.children.contains { $0.type == .operator } && date.children.allSatisfy { $0.type == .number || $0.type == .operator }
    }

    private static func isFarYear(_ part: Token) -> Bool {
        part.type == .number && part.stringValue.count == 4 && !(1900...3000).contains(Int(part.stringValue) ?? 0)
    }

    /// `1500-01-31`: a four-digit year, then a two-digit month and day.
    private static func startsDashedDate(_ parts: ArraySlice<Token>) -> Bool {
        let parts = parts.prefix(5)
        return parts.map(\.stringValue.count) == [4, 1, 2, 1, 2] && zip(parts, [false, true, false, true, false]).allSatisfy { part, isDash in
            isDash ? part.is(.operator, .subtractionOperator) : part.type == .number
        }
    }

    private static func evaluatingPieces(_ date: Token) -> Token {
        var pieces = date
        pieces.metadata?.evaluatesPieces = true
        return pieces
    }

    /// A number, amount or percentage that is not a duration: `500 foo 2025-06-01` reads the date as the subtraction 2025 - 6 - 1
    /// and `500 March 2025` as the year, while `2025-06-01 5 days` keeps the date.
    private static func isPlainOperand(_ token: Token) -> Bool {
        guard operands.contains(token.type), ![.timespan, .wordFunction, .laptime, .frametime, .boolean].contains(token.type) else { return false }
        // A bracket around one duration is none either (`(3 hours) to 2025-03-03` = March 3, 2025; `2025-03-03 - (1 day 2 hours)` =
        // March 2, 2025 at 10:00 AM; `(10) to 2025-03-03` = 2,019).
        if token.type == .subexpression, case let inner = token.children.filter({ !$0.isWhitespace && $0.type != .bracket }), inner.count == 1 {
            return ![.unitExpression, .timespan].contains(inner[0].type) || isPlainOperand(inner[0])
        }
        guard case .unitExpression(let expression)? = token.value else { return true }
        return Timespans.rank(expression.unit.identifier) == nil && Timespans.component(expression.unit.identifier) == nil
    }
}
