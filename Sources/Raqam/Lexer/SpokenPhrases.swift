import Foundation
import Synchronization

/// Amounts said in the words of a language other than English (`spoken.json`): `un tiers de 90` = ⅓ × 90, `2 Stunden und eine halbe` = 2.5
/// hours, `полчаса` = half an hour, `5 al cuadrado` = 5², `3分の1` = ⅓, `百分之20` = 20%. `SpokenAmounts` reads the English ones.
struct SpokenPhrases {
    enum Meaning {
        /// `drittel`: a part of one, counted by the number or article before it.
        case part(Decimal)
        /// `三分之一`, `la tercera parte`: a share of what follows, or of what comes before.
        case share(Decimal)
        /// `media` before a unit.
        case half
        /// `y media` after a number or an amount.
        case plusHalf
        /// `anderthalb`.
        case number(Decimal)
        /// `mezz'ora`: an amount in one word, whose unit is the text at an offset.
        case amount(Decimal, unitAt: Int, length: Int)
        case power(Int)
        case factor(Int)
        case operation(TokenSubType)
        /// `3分の1`: the number before is the count of parts, the one after how many.
        case parts
        /// `百分之20`.
        case percentPrefix
        /// `3割`: tenths, as a percentage.
        case tenths
        /// `1000円の3割引`: tenths off the price.
        case tenthsOff
        /// `100打7折`: seven tenths of the price.
        case tenthsLeft
    }

    fileprivate struct File: Decodable {
        var articles: [String]?, of: [String]?, parts: [String: Decimal]?, shares: [String: String]?, halves: [String]?, plusHalf: [String]?, numbers: [String: Decimal]?
        var amounts: [String: [String]]?, powers: [String: Int]?, factors: [String: Int]?, plus: [String]?, minus: [String]?, times: [String]?
        var partsOf: [String]?, percentPrefix: [String]?, tenths: [String]?, tenthsOff: [String]?, tenthsLeft: [String]?
    }

    final class Table: Sendable {
        fileprivate let articles: Set<String>
        fileprivate let of: Set<String>
        /// The phrases by their first character, the longest first.
        fileprivate let phrases: [Character: [(text: [Character], meaning: Meaning)]]

        fileprivate init(_ file: File) {
            articles = Set(file.articles ?? [])
            of = Set(file.of ?? [])
            var all: [(String, Meaning)] = []
            all += (file.parts ?? [:]).map { ($0, .part($1)) }
            all += (file.shares ?? [:]).map { ($0, .share(Self.fraction($1))) }
            all += (file.halves ?? []).map { ($0, .half) }
            all += (file.plusHalf ?? []).map { ($0, .plusHalf) }
            all += (file.numbers ?? [:]).map { ($0, .number($1)) }
            all += (file.amounts ?? [:]).map { text, amount in
                let unit = text.range(of: amount[1], options: .backwards)!
                return (text, .amount(Self.fraction(amount[0]), unitAt: text.distance(from: text.startIndex, to: unit.lowerBound), length: amount[1].count))
            }
            all += (file.powers ?? [:]).map { ($0, .power($1)) }
            all += (file.factors ?? [:]).map { ($0, .factor($1)) }
            all += (file.plus ?? []).map { ($0, .operation(.additionOperator)) }
            all += (file.minus ?? []).map { ($0, .operation(.subtractionOperator)) }
            all += (file.times ?? []).map { ($0, .operation(.multiplicationOperator)) }
            all += (file.partsOf ?? []).map { ($0, .parts) }
            all += (file.percentPrefix ?? []).map { ($0, .percentPrefix) }
            all += (file.tenths ?? []).map { ($0, .tenths) }
            all += (file.tenthsOff ?? []).map { ($0, .tenthsOff) }
            all += (file.tenthsLeft ?? []).map { ($0, .tenthsLeft) }
            phrases = Dictionary(grouping: all.map { (text: Array($0.0), meaning: $0.1) }) { $0.text[0] }.mapValues { $0.sorted { $0.text.count > $1.text.count } }
        }

        private static func fraction(_ text: String) -> Decimal {
            let parts = text.split(separator: "/").map { Decimal(string: String($0), locale: NumberSyntax.posix)! }
            return parts.count == 2 ? parts[0] / parts[1] : parts[0]
        }

        private static let cache = Mutex<[String: Table]>([:])

        static func current(_ language: String) -> Table {
            if let table = cache.withLock({ $0[language] }) { return table }
            let table = Table(StaticResources.load(File.self, "spoken", in: language))
            cache.withLock { $0[language] = table }
            return table
        }
    }

    /// Whether `word` is a phrase of the vocabulary language.
    static func hasPhrase(_ word: String) -> Bool {
        let language = StaticResources.vocabularyLanguage
        guard language != "en", let first = word.first else { return false }
        return Table.current(language).phrases[first]?.contains { $0.text.elementsEqual(word) } == true
    }

    private static let half = Decimal(string: "0.5")!

    private let source: Source
    private let table: Table
    private let isUnit: (String) -> Bool
    private var tokens: [Token]

    static func read(_ tokens: [Token], _ context: ParseContext, isUnit: @escaping (String) -> Bool) -> [Token] {
        let language = StaticResources.vocabularyLanguage
        guard language != "en" else { return tokens }
        let table = Table.current(language)
        guard tokens.contains(where: { table.phrases[$0.firstLowercased] != nil }) else { return tokens }
        var phrases = SpokenPhrases(source: context.source, table: table, isUnit: isUnit, tokens: tokens)
        phrases.read()
        return phrases.tokens
    }

    private mutating func read() {
        var index = 0
        while index < tokens.count {
            guard let (range, meaning) = phrase(at: index) else { index += 1; continue }
            index = rewrite(range, meaning) ?? range.upperBound + 1
        }
    }

    /// The longest phrase that starts at a token and ends with one.
    private func phrase(at index: Int) -> (ClosedRange<Int>, Meaning)? {
        guard let candidates = table.phrases[tokens[index].firstLowercased], let start = source.index(utf16: tokens[index].range.location) else { return nil }
        for candidate in candidates where start + candidate.text.count <= source.chars.count {
            guard zip(source.chars[start...], candidate.text).allSatisfy({ $0 == $1 || $0.lowercased() == String($1) }) else { continue }
            let end = source.token(.wordComment, start, start + candidate.text.count).range.upperBound
            if let last = tokens[index...].prefix(candidate.text.count).firstIndex(where: { $0.range.upperBound >= end }), tokens[last].range.upperBound == end {
                return (index...last, candidate.meaning)
            }
        }
        return nil
    }

    /// Rewrites a phrase in its place and gives the index to go on from; nil leaves the words.
    private mutating func rewrite(_ range: ClosedRange<Int>, _ meaning: Meaning) -> Int? {
        switch meaning {
        case .part(let parts): part(range, parts)
        case .share(let value): share(range, value)
        case .half: after(range.upperBound).map(names) == true ? replace(range, with: [number(range, Self.half)]) : nil
        case .plusHalf: addHalf(range)
        case .number(let value): replace(range, with: [number(range, value)])
        case .amount(let value, let offset, let length): amount(range, value, unitAt: offset, length: length)
        case .power(let exponent): raise(range, to: exponent)
        case .factor(let factor): multiply(range, by: factor)
        case .operation(let operation): operate(range, operation)
        case .parts: parts(range)
        case .percentPrefix: percentage(after: range)
        case .tenths: tenths(range)
        case .tenthsOff: tenthsOff(range)
        case .tenthsLeft: tenthsLeft(range)
        }
    }

    /// `un tiers de 90`, `drei Viertel von 80`, `треть от 90`: counted, or alone where a term starts.
    private mutating func part(_ range: ClosedRange<Int>, _ parts: Decimal) -> Int? {
        if let count = before(range.lowerBound) {
            if table.articles.contains(tokens[count].stringValue.lowercased()) { return share(count...range.upperBound, 1 / parts) }
            if let value = whole(count), 0 < value, value < parts { return share(count...range.upperBound, value / parts) }
        }
        guard startsTerm(range.lowerBound), let next = after(range.upperBound), isOf(next) else { return nil }
        return share(range, 1 / parts)
    }

    /// A share of the value after `of`, of the value before a possessive (`90の3分の1`), of a unit (`eine halbe Stunde`), or a number of its own.
    private mutating func share(_ range: ClosedRange<Int>, _ value: Decimal) -> Int? {
        if let next = after(range.upperBound) {
            if isOf(next), let target = after(next) {
                if startsValue(target) {
                    return replace(range.lowerBound...next, with: [number(range, value), token(.operator, .multiplicationOperator, range.upperBound + 1...next)])
                }
                if names(target) { return replace(range.lowerBound...target - 1, with: [number(range, value), space(range.upperBound + 1...target - 1)]) }
                return nil
            }
            if names(next) { return replace(range, with: [number(range, value)]) }
        }
        if let of = before(range.lowerBound), of > 0, isOf(of), before(of).map(endsValue) == true {
            return replace(of...range.upperBound, with: [token(.operator, .multiplicationOperator, of...range.lowerBound - 1), number(range, value)])
        }
        guard startsTerm(range.lowerBound), after(range.upperBound).map({ [.operator, .converterSymbol].contains(tokens[$0].type) }) ?? true else { return nil }
        return replace(range, with: [number(range, value)])
    }

    /// `2 y media horas`, `2 horas y media`, `una hora y media`, `3時間半`.
    private mutating func addHalf(_ range: ClosedRange<Int>) -> Int? {
        guard let last = before(range.lowerBound) else { return nil }
        if let head = whole(last) { return replace(last...range.upperBound, with: [number(last...range.upperBound, head + Self.half)]) }
        guard names(last), let count = before(last), let head = whole(count) ?? (table.articles.contains(tokens[count].stringValue.lowercased()) ? 1 : nil) else { return nil }
        return replace(count...range.upperBound, with: [number(count...count, head + Self.half)] + tokens[(count + 1)..<range.lowerBound] + [space(range)])
    }

    /// `mezz'ora`, `un quart d'heure`, `полтора часа`: a number, its unit and any words after it.
    private mutating func amount(_ range: ClosedRange<Int>, _ value: Decimal, unitAt offset: Int, length: Int) -> Int? {
        let start = source.index(utf16: tokens[range.lowerBound].range.location)!, end = source.index(utf16: tokens[range.upperBound].range.upperBound)!
        let unit = source.token(.wordComment, start + offset, start + offset + length)
        guard isUnit(unit.stringValue) else { return nil }
        let count = source.token(.number, .decimalNumber, start, start + offset, value: .decimal(value))
        let rest = start + offset + length < end ? [source.token(.wordComment, start + offset + length, end)] : []
        return replace(range, with: [count, unit] + rest)
    }

    private mutating func raise(_ range: ClosedRange<Int>, to exponent: Int) -> Int? {
        guard let base = before(range.lowerBound), endsValue(base) else { return nil }
        let end = Token.Range(location: tokens[range.upperBound].range.upperBound, length: 0)
        let power = Token(type: .number, subType: .decimalNumber, stringValue: "", range: end, metadata: TokenMetadata(value: .decimal(Decimal(exponent))))
        return replace(range, with: [token(.operator, .powerOperator, range), power])
    }

    /// `le double de 45`.
    private mutating func multiply(_ range: ClosedRange<Int>, by factor: Int) -> Int? {
        guard let value = after(range.upperBound), startsValue(value), startsTerm(range.lowerBound), value > range.upperBound + 1 else { return nil }
        return replace(range.lowerBound...value - 1, with: [number(range, Decimal(factor)), token(.operator, .multiplicationOperator, range.upperBound + 1...value - 1)])
    }

    private mutating func operate(_ range: ClosedRange<Int>, _ operation: TokenSubType) -> Int? {
        guard let left = before(range.lowerBound), endsValue(left) || names(left), let right = after(range.upperBound), startsValue(right) else { return nil }
        return replace(range, with: [token(.operator, operation, range)])
    }

    private mutating func parts(_ range: ClosedRange<Int>) -> Int? {
        guard let bottom = before(range.lowerBound), let parts = whole(bottom), let top = after(range.upperBound), let count = whole(top), 0 < count, count < parts else { return nil }
        return share(bottom...top, count / parts) ?? top + 1
    }

    private mutating func percentage(after range: ClosedRange<Int>) -> Int? {
        guard let count = after(range.upperBound), let value = tokens[count].value?.decimalValue, isNumber(count) else { return nil }
        return replace(range.lowerBound...count, with: percentage(range.lowerBound...count, value, sign: Token.Range(location: tokens[count].range.upperBound, length: 0)))
    }

    private mutating func tenths(_ range: ClosedRange<Int>) -> Int? {
        guard let count = before(range.lowerBound), isNumber(count), let value = tokens[count].value?.decimalValue, value <= 10 else { return nil }
        return replace(count...range.upperBound, with: percentage(count...count, value * 10, sign: tokens[range.lowerBound].range))
    }

    private mutating func tenthsOff(_ range: ClosedRange<Int>) -> Int? {
        guard let count = before(range.lowerBound), isNumber(count), let value = tokens[count].value?.decimalValue, 0 < value, value < 10,
              let of = before(count), isOf(of), before(of).map(endsValue) == true else { return nil }
        return replace(of...range.upperBound, with: [token(.operator, .multiplicationOperator, of...count - 1), number(count...range.upperBound, 1 - value / 10)])
    }

    /// `打7折`, after a price.
    private mutating func tenthsLeft(_ range: ClosedRange<Int>) -> Int? {
        guard let count = after(range.upperBound), isNumber(count), let value = tokens[count].value?.decimalValue, 0 < value, let price = before(range.lowerBound),
              endsValue(price) || names(price), let end = after(count), tokens[end].stringValue.first == "折" else { return nil }
        return replace(range.lowerBound...end, with: [token(.operator, .multiplicationOperator, range), number(count...end, value / (value < 10 ? 10 : 100))])
    }

    private func percentage(_ range: ClosedRange<Int>, _ value: Decimal, sign: Token.Range) -> [Token] {
        [number(range, value), Token(type: .percentageSymbol, stringValue: "%", range: sign)]
    }

    // MARK: Tokens

    private mutating func replace(_ range: ClosedRange<Int>, with new: [Token]) -> Int {
        tokens.replaceSubrange(range, with: new)
        return range.lowerBound + new.count
    }

    private func token(_ type: TokenType, _ subType: TokenSubType, _ range: ClosedRange<Int>) -> Token {
        source.token(type, subType, spanning: Array(tokens[range]), keepChildren: false)
    }

    private func number(_ range: ClosedRange<Int>, _ value: Decimal) -> Token {
        source.token(.number, .decimalNumber, spanning: Array(tokens[range]), keepChildren: false, metadata: TokenMetadata(value: .decimal(value)))
    }

    private func space(_ range: ClosedRange<Int>) -> Token { token(.whitespace, .notSpecified, range) }

    private func after(_ index: Int) -> Int? { tokens[(index + 1)...].firstIndex { !$0.isWhitespace } }
    private func before(_ index: Int) -> Int? { tokens[..<index].lastIndex { !$0.isWhitespace } }

    private func isNumber(_ index: Int) -> Bool {
        tokens[index].type == .numberWord || tokens[index].is(.number, .decimalNumber) && tokens[index].range.length > 0
    }

    private func whole(_ index: Int) -> Decimal? {
        guard isNumber(index), let value = tokens[index].value?.decimalValue, value.isInteger, value >= 0 else { return nil }
        return value
    }

    private func isOf(_ index: Int) -> Bool {
        tokens[index].is(.grammarPossessiveWord, .grammarPossessiveWordOf) || table.of.contains(tokens[index].stringValue.lowercased())
    }

    private func names(_ index: Int) -> Bool {
        tokens[index].type == .unit || tokens[index].type == .wordComment && isUnit(tokens[index].stringValue)
    }

    private func isCurrencySymbol(_ index: Int) -> Bool {
        source.string(tokens[index].range).unicodeScalars.allSatisfy { $0.properties.generalCategory == .currencySymbol }
    }

    private func startsValue(_ index: Int) -> Bool {
        isNumber(index) || tokens[index].type == .variable || tokens[index].is(.bracket, .openBracket) || isCurrencySymbol(index) && index + 1 < tokens.count
    }

    private func endsValue(_ index: Int) -> Bool {
        isNumber(index) || tokens[index].type == .variable || tokens[index].is(.bracket, .closeBracket) || names(index)
    }

    private func startsTerm(_ index: Int) -> Bool {
        before(index).map { [.operator, .colon, .equals].contains(tokens[$0].type) || tokens[$0].is(.bracket, .openBracket) } ?? true
    }
}

private extension Token {
    var firstLowercased: Character { stringValue.first.map { Character($0.lowercased()) } ?? " " }
}
