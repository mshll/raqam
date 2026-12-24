import Foundation

/// Amounts and operations said in English words, turned into the tokens of their written form: `a third of 90` = ⅓ × 90, `2 and a half hours` =
/// 2.5 hours, `twice 45` = 2 × 45, `5 squared` = 5², `three point five` = 3.5, `3 tickets at $25` = 3 × $25, `max(3, 9)` = (max of 3, 9). A word
/// that is not in such a place stays a word.
struct SpokenAmounts {
    private let source: Source
    private let isUnit: (String) -> Bool
    private let isDay: (String) -> Bool
    private var tokens: [Token]
    private let customFunctions: [CustomFunction]
    private let seeksDate: Bool
    /// `$`, `€` and `£` on the line, whose parts `c` and `p` name.
    private let signs: Set<String>

    static func read(_ tokens: [Token], _ context: ParseContext, isUnit: @escaping (String) -> Bool, isDay: @escaping (String) -> Bool) -> [Token] {
        guard tokens.contains(where: { mayTrigger($0) }) else { return tokens }
        var amounts = SpokenAmounts(context, isUnit: isUnit, isDay: isDay, tokens: tokens)
        amounts.read()
        return amounts.tokens
    }

    private init(_ context: ParseContext, isUnit: @escaping (String) -> Bool, isDay: @escaping (String) -> Bool, tokens: [Token]) {
        source = context.source
        customFunctions = context.customization.customFunctions
        seeksDate = context.customization.featureFlags.dateParsingOptions.seeksDate
        self.isUnit = isUnit
        self.isDay = isDay
        self.tokens = tokens
        signs = Set(tokens.lazy.map(\.stringValue).filter { ["$", "€", "£"].contains($0) })
    }

    private enum Word {
        case part(Int), dozen, point, article, times, factor(Int), power(Int), at, each, of, half, euler, statistic, divided, add, subtract, cents, pence, measure, minutes, the, numeral(Decimal)
    }

    private static let words: [String: Word] = {
        var words: [String: Word] = [
            "half": .half, "halves": .part(2), "third": .part(3), "thirds": .part(3), "quarter": .part(4), "quarters": .part(4), "dozen": .dozen,
            "point": .point, "times": .times, "twice": .factor(2), "double": .factor(2), "triple": .factor(3), "quadruple": .factor(4),
            "squared": .power(2), "cubed": .power(3), "at": .at, "@": .at, "each": .each, "of": .of, "e": .euler, "a": .article, "an": .article, "m": .minutes, "the": .the,
            "¢": .cents, "c": .cents, "p": .pence,
            "divided by": .divided, "add": .add, "subtract": .subtract, "deduct": .subtract, "take": .subtract,
        ]
        for (index, name) in ["fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"].enumerated() {
            words[name] = .part(index + 4)
            words[name + "s"] = .part(index + 4)
        }
        for name in ["cup", "cups", "tbsp", "tsp", "tablespoon", "tablespoons", "teaspoon", "teaspoons"] { words[name] = .measure }
        for name in ["max", "min", "sum", "avg", "average", "mean", "median", "total"] { words[name] = .statistic }
        return words
    }()

    /// First letters of the words, so most words of a line are passed over without a lookup.
    private static let initials = Set(words.keys.map { $0.utf8.first! })

    private static func mayTrigger(_ token: Token) -> Bool {
        guard let first = token.stringValue.utf8.first, token.stringValue.utf8.count <= 11 else { return false }
        return initials.contains(first | 0x20) || initials.contains(first) || token.type == .wordComment && (UInt8(ascii: "1")...UInt8(ascii: "9")).contains(first)
    }

    private static func word(_ token: Token) -> Word? {
        guard mayTrigger(token), token.type != .variable, token.subtokens == nil || token.type == .operator else { return nil }
        if token.stringValue == "E" { return nil }
        if token.stringValue.utf8.first! < UInt8(ascii: "@") { return token.type == .wordComment ? mixedNumeral(token.stringValue).map(Word.numeral) : words[token.stringValue] }
        return words[token.stringValue.lowercased()]
    }

    /// Whether a function of the host's names the word (`double 5`), which then reads it.
    private func isTaken(_ word: Word, _ token: Token) -> Bool {
        switch word {
        case .factor, .power, .times, .each, .dozen, .statistic, .add, .subtract:
            let name = token.stringValue.lowercased()
            return customFunctions.contains { function in
                ([function.prototypeExpression] + (function.aliases ?? [])).contains { $0.lowercased().split(separator: " ").contains { $0 == name } }
            }
        default: return false
        }
    }

    /// `1½`, digits with a fraction character glued on.
    private static func mixedNumeral(_ text: String) -> Decimal? {
        guard let last = text.last, let fraction = ResultFormatter.vulgarFraction(last), let whole = Int(text.dropLast()) else { return nil }
        return Decimal(whole) + fraction
    }

    /// Amounts first, so an operation finds them on both sides (`10 times a dozen`).
    private mutating func read() {
        rewrite { amounts, index, word in
            switch word {
            case .half: amounts.half(index)
            case .part(let parts): amounts.part(index, parts)
            case .dozen: amounts.dozen(index)
            case .point: amounts.point(index)
            case .statistic: amounts.fractions(after: index) ?? amounts.list(after: index)
            case .numeral(let value): amounts.replace(index...index, with: [amounts.number(index...index, value)])
            case .article: amounts.hundred(index) ?? amounts.one(index)
            case .cents: amounts.coins(index, named: "cents", beside: ["$", "€"])
            case .pence: amounts.coins(index, named: "pence", beside: ["£"])
            case .measure: amounts.measure(index)
            case .minutes: amounts.million(index) ?? amounts.minutes(index)
            case .divided: amounts.divisor(after: index)
            case .the: amounts.period(index)
            case .of: amounts.measure(after: index)
            default: nil
            }
        }
        rewrite { amounts, index, word in
            switch word {
            case .times: amounts.times(index)
            case .factor(let factor): amounts.multiply(index, by: factor)
            case .power(let exponent): amounts.raise(index, to: exponent)
            case .at: amounts.price(index)
            case .each: amounts.each(index)
            case .of: amounts.share(index)
            case .euler: amounts.euler(index)
            case .statistic: amounts.call(index)
            case .add: amounts.add(index)
            case .subtract: amounts.subtract(index)
            default: nil
            }
        }
    }

    private mutating func rewrite(_ rule: (inout SpokenAmounts, Int, Word) -> Int?) {
        var index = 0
        while index < tokens.count {
            guard let word = Self.word(tokens[index]), !isTaken(word, tokens[index]) else { index += 1; continue }
            index = rule(&self, index, word) ?? index + 1
        }
    }

    // MARK: Fractions

    /// `2 and a half hours`, `an hour and a half`, `half a million`, `half an hour`, `half hour`, `a half cup`.
    private mutating func half(_ index: Int) -> Int? {
        if let mixed = mixed(index, Decimal(string: "0.5")!) { return mixed }
        if let article = after(index), isArticle(article), let scale = after(article), let value = Self.scale(tokens[scale]) {
            return replace(index...scale, with: [number(index...scale, value / 2, .numberWord)])
        }
        return amount(index...index, Decimal(string: "0.5")!)
    }

    /// `a third of 90`, `two thirds of 90`, `three quarters of an hour`, `a quarter mile`, `2 and three quarters`.
    private mutating func part(_ index: Int, _ parts: Int) -> Int? {
        guard let count = before(index), count == index - 2, ![.operator, .equals, .bracket, .colon].contains(tokens[count].type) else {
            // `third of 90` where a term starts.
            guard !tokens[index].stringValue.lowercased().hasSuffix("s"), let next = after(index), tokens[next].is(.grammarPossessiveWord, .grammarPossessiveWordOf) else { return nil }
            return amount(index...index, 1 / Decimal(parts))
        }
        let value: Decimal
        if isArticle(count) { value = 1 } else {
            guard let counted = whole(tokens[count]), counted >= 1, counted < Decimal(parts) else { return nil }
            value = counted
        }
        let isPlural = tokens[index].stringValue.lowercased().hasSuffix("s")
        guard isPlural == (value > 1) else { return nil }
        if let mixed = mixed(index, value / Decimal(parts), from: count) { return mixed }
        return amount(count...index, value / Decimal(parts))
    }

    /// A fraction before `of` and a value multiplies it, before a unit counts it, and is a number where a line or bracket of its own ends
    /// or an operator follows.
    private mutating func amount(_ range: ClosedRange<Int>, _ value: Decimal) -> Int? {
        guard let next = after(range.upperBound) else { return nil }
        let fraction = number(range, value)
        if tokens[next].is(.grammarPossessiveWord, .grammarPossessiveWordOf), next == range.upperBound + 2, let target = after(next) {
            // `half of` before a value is a word function of its own.
            if startsValue(target) {
                guard tokens[range.upperBound].stringValue.lowercased() != "half" || range.count > 1 else { return nil }
                return replace(range.lowerBound...next, with: [fraction, tokens[next - 1], tokens[next].retyped(.operator, .multiplicationOperator)])
            }
            guard isArticle(target), let unit = after(target), names(unit) else { return nil }
            return replace(range.lowerBound...unit - 1, with: [fraction, space(range.upperBound + 1...unit - 1)])
        }
        if isArticle(next), let unit = after(next), names(unit) {
            return replace(range.lowerBound...unit - 1, with: [fraction, space(range.upperBound + 1...unit - 1)])
        }
        guard names(next) || range.count > 1 && tokens[next].type == .operator && !isQuarters(range) else { return nil }
        return replace(range, with: [fraction])
    }

    private func isQuarters(_ range: ClosedRange<Int>) -> Bool {
        tokens[range.upperBound].stringValue.lowercased().hasPrefix("quarter")
    }

    /// `2 and a half`, `two and three quarters`: the fraction joins the number before `and`; after a unit it joins the unit's number.
    /// `20 and half of 30` are two values.
    private mutating func mixed(_ index: Int, _ value: Decimal, from count: Int? = nil) -> Int? {
        if let next = after(index), tokens[next].type == .grammarPossessiveWord { return nil }
        var start = count ?? index
        if count == nil, let article = before(index), isArticle(article) { start = article }
        guard let and = before(start), tokens[and].is(.conjunctionWord, .conjunctionWordAnd), let last = before(and) else { return nil }
        if let head = whole(tokens[last]) {
            return replace(last...index, with: [number(last...index, head + value, tokens[last].type)])
        }
        guard names(last), let amount = before(last) else { return nil }
        let head: Decimal
        if isArticle(amount) { head = 1 } else {
            guard let counted = whole(tokens[amount]) else { return nil }
            head = counted
        }
        let words = tokens[last + 1...index].map { $0.isWhitespace ? $0 : $0.retyped(.wordComment, .notSpecified) }
        return replace(amount...index, with: [number(amount...amount, head + value)] + tokens[(amount + 1)...last] + words)
    }

    // MARK: Number words

    /// `3 dozen`, `two dozen`, `a dozen eggs`.
    private mutating func dozen(_ index: Int) -> Int? {
        if let count = before(index) {
            if isArticle(count) { return replace(count...index, with: [number(count...index, 12)]) }
            if let value = whole(tokens[count]) { return replace(count...index, with: [number(count...index, value * 12)]) }
        }
        return nil
    }

    /// `three point five`, `zero point two five million`: single digit words after `point`.
    private mutating func point(_ index: Int) -> Int? {
        guard let head = before(index), tokens[head].type == .numberWord, let whole = whole(tokens[head]) else { return nil }
        var digits = "", last = index
        while let next = after(last), tokens[next].type == .numberWord, let digit = self.whole(tokens[next]), digit < 10 {
            digits += "\(digit)"
            last = next
        }
        guard !digits.isEmpty, let fraction = Decimal(string: "0." + digits, locale: NumberSyntax.posix) else { return nil }
        return replace(head...last, with: [number(head...last, whole + fraction, .numberWord)])
    }

    /// `a hundred`, `a million`: the scale's own value.
    private mutating func hundred(_ index: Int) -> Int? {
        guard let scale = after(index), tokens[scale].type == .numberWord, let value = Self.scale(tokens[scale]) else { return nil }
        return replace(index...scale, with: [number(index...scale, value, .numberWord)])
    }

    /// `a gallon in liters`, `an hour * 3`, `a cup of flour in grams`, `a week ago`, `a month from now`: one of the unit, at the start of its term. `$20 a day` is
    /// a rate.
    private mutating func one(_ index: Int) -> Int? {
        guard let unit = after(index), names(unit), let next = after(unit) else { return nil }
        if let earlier = before(index), ![.operator, .equals, .bracket, .colon].contains(tokens[earlier].type) { return nil }
        let isDistance = Self.durations.contains(tokens[unit].stringValue.lowercased()) && Self.directions.contains(tokens[next].stringValue.lowercased())
        guard isDistance || [.operator, .grammarPossessiveWord].contains(tokens[next].type) || tokens[next].type == .converterSymbol && after(next).map(names) == true else { return nil }
        return replace(index...index, with: [number(index...index, 1)])
    }

    private static let durations: Set = ["minute", "hour", "day", "week", "month", "year"]
    private static let directions: Set = ["ago", "from", "before", "after"]

    /// `$1.2m`: the `m` glued to money is millions.
    private mutating func million(_ index: Int) -> Int? {
        guard index >= 2, isNumber(tokens[index - 1]), isCurrencySymbol(index - 2), let value = tokens[index - 1].value?.decimalValue,
              index + 1 == tokens.count || tokens[index + 1].isWhitespace || [.operator, .bracket, .comma].contains(tokens[index + 1].type) else { return nil }
        return replace(index - 1...index, with: [number(index - 1...index, value * 1_000_000)])
    }

    private static let hours: Set = ["h", "hr", "hrs", "hour", "hours"]

    /// The `m` of `3h30m` and `3 h 30 m`, beside a length too (`42 km / 3h30m` = 12 km/hour).
    private mutating func minutes(_ index: Int) -> Int? {
        guard let count = before(index), isNumber(tokens[count]), let hour = before(count), Self.hours.contains(tokens[hour].stringValue.lowercased()),
              let hours = before(hour), isNumber(tokens[hours]) else { return nil }
        tokens[index] = Token(type: .unit, stringValue: "min", range: tokens[index].range, metadata: TokenMetadata(value: .unit(UnitIdentifier.minutes.unit)))
        return nil
    }

    /// `50¢`, and `25c` or `50p` on a line with a sign of their currency (`£5 + 50p`).
    private mutating func coins(_ index: Int, named name: String, beside own: Set<String>) -> Int? {
        guard index > 0, isNumber(tokens[index - 1]), index == 1 || !isCurrencySymbol(index - 2),
              tokens[index].stringValue == "¢" || !signs.isDisjoint(with: own) || isSmallChange(index) else { return nil }
        tokens[index] = Token(type: .wordComment, stringValue: name, range: tokens[index].range)
        return nil
    }

    /// `75p`: a glued count under a pound (`720p` is a picture height).
    private func isSmallChange(_ index: Int) -> Bool {
        !seeksDate && tokens[index].stringValue == "p" && tokens[index - 1].range.upperBound == tokens[index].range.location && whole(tokens[index - 1]).map { 0 < $0 && $0 < 100 } == true
    }

    /// `1/3 cup flour`: the fraction counts the cup before the ingredient is weighed.
    private mutating func measure(_ index: Int) -> Int? {
        guard let next = after(index), tokens[next].type == .wordComment || tokens[next].type == .grammarPossessiveWord, let bottom = before(index), bottom >= 2,
              tokens[bottom - 1].is(.operator, .divisionOperator), let parts = whole(tokens[bottom]), let count = whole(tokens[bottom - 2]), 0 < count, count < parts,
              before(bottom - 2).map({ tokens[$0].type != .number }) ?? true else { return nil }
        tokens.replaceSubrange(bottom - 2...bottom, with: [number(bottom - 2...bottom, count / parts)])
        return index - 1
    }

    /// `10 divided by 1/2` = 20: a glued fraction is the divisor.
    private mutating func divisor(after index: Int) -> Int? {
        guard tokens[index].is(.operator, .divisionOperator), let top = after(index), top + 2 < tokens.count, tokens[top + 1].is(.operator, .divisionOperator),
              let count = whole(tokens[top]), let parts = whole(tokens[top + 2]), parts > 0 else { return nil }
        return replace(top...top + 2, with: [number(top...top + 2, count / parts)])
    }

    /// `half of 3/4 cup`, `10% of 1/2 tsp`: a fraction before a unit is one amount.
    private mutating func measure(after index: Int) -> Int? {
        guard let top = after(index), top + 2 < tokens.count, tokens[top + 1].is(.operator, .divisionOperator), let count = whole(tokens[top]),
              let parts = whole(tokens[top + 2]), 0 < count, count < parts, let unit = after(top + 2), names(unit) else { return nil }
        return replace(top...top + 2, with: [number(top...top + 2, count / parts)])
    }

    /// `sum of 1,2,3`, `max(100,200)`: digits that grouping commas do not separate, or that are all a call holds, are a list.
    private mutating func list(after index: Int) -> Int? {
        guard let start = after(index), let digits = after(start), tokens[digits].is(.number, .decimalNumber), tokens[digits].subtokens == nil else { return nil }
        let text = tokens[digits].stringValue, parts = text.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count > 1, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCIIDigit) }) else { return nil }
        let isCall = start == index + 1 && tokens[start].is(.bracket, .openBracket) && after(digits).map { tokens[$0].is(.bracket, .closeBracket) } == true
        let isSum = ["sum", "total"].contains(tokens[index].stringValue.lowercased())
        let isGrouped = (isSum || after(digits) != nil) && parts[0].count <= 3 && parts[0].first != "0" && parts.dropFirst().allSatisfy { $0.count == 3 }
        guard isCall || tokens[start].is(.grammarPossessiveWord, .grammarPossessiveWordOf) && !isGrouped else { return nil }
        var members: [Token] = [], location = tokens[digits].range.location
        for part in parts {
            if !members.isEmpty {
                members.append(Token(type: .comma, stringValue: ",", range: Token.Range(location: location, length: 1)))
                location += 1
            }
            let value = Decimal(string: String(part), locale: NumberSyntax.posix).map { TokenMetadata(value: .decimal($0)) }
            members.append(Token(type: .number, subType: .decimalNumber, stringValue: String(part), range: Token.Range(location: location, length: part.utf16.count), metadata: value))
            location += part.utf16.count
        }
        return replace(digits...digits, with: members)
    }

    /// `days left in the month`, `end of the year`: the one that holds now.
    private mutating func period(_ index: Int) -> Int? {
        guard let unit = after(index), Self.periods.contains(tokens[unit].stringValue.lowercased()), let link = before(index), ["in", "of"].contains(tokens[link].stringValue.lowercased()),
              let word = before(link), Self.periodWords.contains(tokens[word].stringValue.lowercased()) else { return nil }
        tokens[index] = tokens[index].retyped(.dateQualifier, .dateQualifierThis)
        return nil
    }

    private static let periods: Set = ["week", "month", "quarter", "year"]
    private static let periodWords: Set = ["left", "remaining", "remain", "end", "start", "beginning"]

    // MARK: Operations

    /// `add 5 to 10`, `add 5, 6 and 7`, `add up 10, 20, 60`.
    private mutating func add(_ index: Int) -> Int? {
        guard startsTerm(index), var first = after(index) else { return nil }
        let isList = tokens[first].stringValue.lowercased() == "up"
        if isList, let next = after(first) { first = next }
        guard startsValue(first) else { return nil }
        if let to = link(after: first, where: { $0.is(.converterSymbol, .converterSymbolTo) || $0.is(.operator, .reverseSubtractionOperator) }), let target = after(to), startsOperand(target) {
            guard !isPercentage(first...to) else { return nil }
            tokens[to] = tokens[to].retyped(.operator, .additionOperator)
            return nil
        }
        let links = tokens.indices.dropFirst(first).filter { tokens[$0].type == .comma || tokens[$0].is(.conjunctionWord, .conjunctionWordAnd) }
        guard isList && !links.isEmpty || links.contains(where: { tokens[$0].type == .conjunctionWord }), links.allSatisfy({ after($0).map(startsValue) == true }) else { return nil }
        for link in links { tokens[link] = tokens[link].retyped(.operator, .additionOperator) }
        return nil
    }

    /// `subtract 5 from 20`, `take $5 from $20`: the amount's sign and a sum.
    private mutating func subtract(_ index: Int) -> Int? {
        guard startsTerm(index), let first = after(index), startsValue(first), !tokens[first].is(.bracket),
              let from = link(after: first, where: { $0.is(.prepositionWord, .prepositionWordFrom) }), !isPercentage(first...from),
              !tokens[first...from].contains(where: { $0.type == .operator }), let target = after(from), startsOperand(target) else { return nil }
        tokens[index] = tokens[index].retyped(.operator, .subtractionOperator)
        tokens[from] = tokens[from].retyped(.operator, .additionOperator)
        return nil
    }

    private func startsTerm(_ index: Int) -> Bool {
        before(index).map { [.colon, .equals].contains(tokens[$0].type) || tokens[$0].is(.bracket, .openBracket) } ?? true
    }

    /// The first token outside brackets after `start` that links an amount to another.
    private func link(after start: Int, where isLink: (Token) -> Bool) -> Int? {
        var depth = 0
        for index in start..<tokens.count {
            if tokens[index].is(.bracket, .openBracket) { depth += 1 } else if tokens[index].is(.bracket, .closeBracket) { depth -= 1 }
            if depth == 0, isLink(tokens[index]) { return index }
        }
        return nil
    }

    private func isPercentage(_ range: ClosedRange<Int>) -> Bool {
        tokens[range].contains { $0.type == .percentageSymbol || $0.type == .percentageWord }
    }

    /// A value or a day (`subtract 2 weeks from today`, `add 3 days to March 5`).
    private func startsOperand(_ index: Int) -> Bool {
        startsValue(index) || tokens[index].type == .dateWord || tokens[index].type == .wordComment && isDay(tokens[index].stringValue)
    }

    /// `1/2 of $80`, `½ of 90`, `0.25 of 200`, `3/4 of a cup`: a fraction before `of` and a value multiplies it; `5 of 20` and `1/2 of 50%` stay percentages.
    private mutating func share(_ index: Int) -> Int? {
        guard let right = after(index), let left = before(index), tokens[left].type == .number, let value = tokens[left].value?.decimalValue else { return nil }
        let unit = isArticle(right) ? after(right).flatMap { names($0) ? right : nil } : nil
        guard unit != nil || startsValue(right) && (right + 1 == tokens.count || tokens[right + 1].type != .percentageSymbol) else { return nil }
        var start = left
        if value.isInteger {
            guard left >= 2, tokens[left - 1].is(.operator, .divisionOperator), let top = whole(tokens[left - 2]), 0 < top, top < value else { return nil }
            start = left - 2
        } else {
            guard 0 < value, value < 1 else { return nil }
        }
        if let earlier = before(start), ![.operator, .equals, .bracket, .colon].contains(tokens[earlier].type) || tokens[earlier].subType == .divisionOperator { return nil }
        tokens[index] = Token(type: .operator, subType: .multiplicationOperator, stringValue: "×", range: tokens[index].range)
        if let unit { tokens[unit] = number(unit...unit, 1) }
        return nil
    }

    /// `5 times 3`, `3 times $20`; `3 times a day` and `ran 3 times` are none.
    private mutating func times(_ index: Int) -> Int? {
        guard let left = before(index), endsValue(left), let right = after(index), startsValue(right) else { return nil }
        tokens[index] = tokens[index].retyped(.operator, .multiplicationOperator)
        return nil
    }

    /// `twice 45`, `double $45`: a factor and `×` in the space after it, where a term can start.
    private mutating func multiply(_ index: Int, by factor: Int) -> Int? {
        guard index + 2 < tokens.count, tokens[index + 1].isWhitespace, startsValue(index + 2) else { return nil }
        if let previous = before(index), tokens[previous].type == .operator,
           tokens[previous].subType != .additionOperator, tokens[previous].subType != .subtractionOperator { return nil }
        let product = Token(type: .operator, subType: .multiplicationOperator, stringValue: tokens[index + 1].stringValue, range: tokens[index + 1].range)
        return replace(index...index + 1, with: [number(index...index, Decimal(factor)), product])
    }

    /// `5 squared`, `(1 + 2) cubed`.
    private mutating func raise(_ index: Int, to exponent: Int) -> Int? {
        guard index >= 2, tokens[index - 1].isWhitespace, isNumber(tokens[index - 2]) || tokens[index - 2].is(.bracket, .closeBracket) else { return nil }
        let end = Token.Range(location: tokens[index].range.upperBound, length: 0)
        let power = Token(type: .number, subType: .decimalNumber, stringValue: "", range: end, metadata: TokenMetadata(value: .decimal(Decimal(exponent))))
        return replace(index...index, with: [tokens[index].retyped(.operator, .powerOperator), power])
    }

    /// Tokens between a count and `at`.
    private static let nounLimit = 8

    /// `3 tickets at $25`, `3 @ $25`: a count at the start of its term, its noun, then a price. `iPhone 15 at $999` and `5pm at $20` are none, `bought 3 apples at $2` counts.
    private mutating func price(_ index: Int) -> Int? {
        guard let right = after(index), startsPrice(right), countsNoun(endingAt: index) else { return nil }
        tokens[index] = tokens[index].retyped(.operator, .multiplicationOperator)
        return nil
    }

    /// Whether a count that starts its term, and its noun, end before the token.
    private func countsNoun(endingAt index: Int) -> Bool {
        guard var left = before(index) else { return false }
        while tokens[left].type == .wordComment, index - left <= Self.nounLimit, let earlier = before(left) { left = earlier }
        guard isNumber(tokens[left]), !(left + 1..<index).contains(where: { isMoney(tokens[$0]) }), left == 0 || !isCurrencySymbol(left - 1) else { return false }
        guard let earlier = before(left) else { return true }
        let hasNoun = before(index) != left
        return [.operator, .equals, .comma, .bracket].contains(tokens[earlier].type) || hasNoun && tokens[earlier].type == .wordComment || endsLabel(earlier)
    }

    /// `$100 each for 4 people`, `3 apples for $2 each`: `for` multiplies.
    private mutating func each(_ index: Int) -> Int? {
        guard let left = before(index), endsValue(left) else { return nil }
        guard let by = after(index), tokens[by].is(.prepositionWord, .prepositionWordFor), let count = after(by), isNumber(tokens[count]) else {
            return priceEach(index, left)
        }
        tokens[index] = tokens[index].retyped(.wordComment, .notSpecified)
        tokens[by] = tokens[by].retyped(.operator, .multiplicationOperator)
        return nil
    }

    private mutating func priceEach(_ index: Int, _ amount: Int) -> Int? {
        guard isNumber(tokens[amount]), amount > 0, isCurrencySymbol(amount - 1), let by = before(amount - 1),
              tokens[by].is(.prepositionWord, .prepositionWordFor), countsNoun(endingAt: by) else { return nil }
        tokens[by] = tokens[by].retyped(.operator, .multiplicationOperator)
        return nil
    }

    /// `e^2`, `2 * e`, `ln(e)`, `ln e`; a lone `e` is a letter.
    private mutating func euler(_ index: Int) -> Int? {
        let previous = before(index).map { tokens[$0] }, next = after(index).map { tokens[$0] }
        let isFactor = (previous?.type == .operator || previous?.type == .functionName) && (next == nil || next?.type == .operator || next?.type == .bracket)
        guard next?.is(.operator, .powerOperator) == true || isFactor
                || previous?.is(.bracket, .openBracket) == true && next?.is(.bracket, .closeBracket) == true && isCall(before(index)!) else { return nil }
        tokens[index] = number(index...index, Self.e)
        return nil
    }

    private static let e = Decimal(string: "2.7182818284590452353602874713526624978", locale: NumberSyntax.posix)!

    /// The fractions of a list are its members' numbers (`sum of 1/2 and 1/4` = 0.75, `average of 2 1/2, 3` = 2.75).
    private mutating func fractions(after index: Int) -> Int? {
        guard let start = after(index), tokens[start].type == .grammarPossessiveWord || tokens[start].is(.bracket, .openBracket),
              tokens[start...].prefix(Self.listLimit).contains(where: { $0.type == .comma || $0.type == .conjunctionWord }) else { return nil }
        var slash = start + 2
        while slash + 1 < tokens.count, slash - start <= Self.listLimit {
            defer { slash += 1 }
            guard tokens[slash].is(.operator, .divisionOperator), let top = whole(tokens[slash - 1]), let bottom = whole(tokens[slash + 1]), bottom > 0,
                  let before = before(slash - 1), slash < 4 || tokens[slash - 2].type != .operator else { continue }
            let mixed = before == slash - 3 ? whole(tokens[before]) : nil
            let first = mixed == nil ? slash - 1 : before
            _ = replace(first...slash + 1, with: [number(first...slash + 1, (mixed ?? 0) + top / bottom)])
            slash = first
        }
        return nil
    }

    /// Tokens in the brackets of a call.
    private static let listLimit = 400

    /// `max(3, 9, 4)` as `(max of 3, 9, 4)`; a bracket without a list is no call.
    private mutating func call(_ index: Int) -> Int? {
        guard tokens[index].range.length > 1, index + 1 < tokens.count, tokens[index + 1].is(.bracket, .openBracket) else { return nil }
        var depth = 0, end = index + 1, isList = false
        while end < tokens.count, end - index <= Self.listLimit {
            if tokens[end].is(.bracket, .openBracket) { depth += 1 } else if tokens[end].is(.bracket, .closeBracket) { depth -= 1 }
            if depth == 0 { break }
            if depth == 1, [.comma, .semicolon].contains(tokens[end].type) { isList = true }
            end += 1
        }
        guard isList, end < tokens.count, depth == 0 else { return nil }
        // `min` alone is minutes.
        let word = tokens[index].stringValue.lowercased() == "min" ? Token(type: .statisticType, subType: .statisticWordLesser, stringValue: tokens[index].stringValue, range: tokens[index].range) : tokens[index]
        let name = tokens[index].range, bracket = tokens[index + 1].range
        let open = Token(type: .bracket, subType: .openBracket, stringValue: "(", range: Token.Range(location: name.location, length: 0))
        let empty = Token(type: .whitespace, stringValue: " ", range: Token.Range(location: bracket.location, length: 0))
        let of = Token(type: .grammarPossessiveWord, subType: .grammarPossessiveWordOf, stringValue: "of", range: bracket)
        let gap = Token(type: .whitespace, stringValue: " ", range: Token.Range(location: bracket.upperBound, length: 0))
        return replace(index...index + 1, with: [open, word, empty, of, gap])
    }

    // MARK: Tokens

    /// Replaces a range and gives the index after it.
    private mutating func replace(_ range: ClosedRange<Int>, with new: [Token]) -> Int {
        tokens.replaceSubrange(range, with: new)
        return range.lowerBound + new.count
    }

    private func number(_ range: ClosedRange<Int>, _ value: Decimal, _ type: TokenType = .number) -> Token {
        let subType: TokenSubType = type == .number ? .decimalNumber : tokens[range.upperBound].type == type ? tokens[range.upperBound].subType : .notSpecified
        return source.token(type, subType, spanning: Array(tokens[range]), keepChildren: false, metadata: TokenMetadata(value: .decimal(value)))
    }

    private func space(_ range: ClosedRange<Int>) -> Token {
        source.token(.whitespace, spanning: Array(tokens[range]), keepChildren: false)
    }

    private func after(_ index: Int) -> Int? { tokens[(index + 1)...].firstIndex { !$0.isWhitespace } }
    private func before(_ index: Int) -> Int? { tokens[..<index].lastIndex { !$0.isWhitespace } }

    private func isNumber(_ token: Token) -> Bool {
        token.type == .numberWord || token.is(.number, .decimalNumber) && token.range.length > 0
    }

    /// A count: a whole number in digits or words.
    private func whole(_ token: Token) -> Decimal? {
        guard isNumber(token), let value = token.value?.decimalValue, value.isInteger, value >= 0 else { return nil }
        return value
    }

    private static func scale(_ token: Token) -> Decimal? {
        if token.stringValue.lowercased() == "dozen" { return 12 }
        guard token.type == .numberWord, let value = token.value?.decimalValue, value >= 100 else { return nil }
        return value
    }

    private func isArticle(_ index: Int) -> Bool {
        tokens[index].type == .grammarArticleWord || tokens[index].type == .wordComment && tokens[index].stringValue.lowercased() == "an"
    }

    private func isMoney(_ token: Token) -> Bool {
        token.type == .unit && token.value?.unitValue?.unitType == .currency || Self.money.contains(token.stringValue.lowercased())
    }

    private static let money: Set = ["cent", "cents", "dollar", "dollars", "buck", "bucks", "euro", "euros", "pound", "pounds", "pence", "usd", "eur", "gbp"]

    private func names(_ index: Int) -> Bool {
        tokens[index].type == .unit || tokens[index].type == .wordComment && isUnit(tokens[index].stringValue)
    }

    private func isCurrencySymbol(_ index: Int) -> Bool {
        source.string(tokens[index].range).unicodeScalars.allSatisfy { $0.properties.generalCategory == .currencySymbol }
    }

    private func startsPrice(_ index: Int) -> Bool {
        if isCurrencySymbol(index) { return index + 1 < tokens.count }
        return isNumber(tokens[index]) && index + 1 < tokens.count && tokens[index + 1].range.location == tokens[index].range.upperBound && isCurrencySymbol(index + 1)
    }

    private func startsValue(_ index: Int) -> Bool {
        isNumber(tokens[index]) || tokens[index].type == .variable || tokens[index].is(.bracket, .openBracket) || isCurrencySymbol(index) && index + 1 < tokens.count
    }

    private func endsValue(_ index: Int) -> Bool {
        isNumber(tokens[index]) || tokens[index].type == .variable || tokens[index].is(.bracket, .closeBracket)
    }

    private func endsLabel(_ index: Int) -> Bool { tokens[index].type == .colon }

    private func isCall(_ bracket: Int) -> Bool {
        bracket > 0 && [.functionName, .wordComment].contains(tokens[bracket - 1].type) && tokens[bracket - 1].range.upperBound == tokens[bracket].range.location
    }
}
