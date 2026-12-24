import Foundation

/// A count of spans that no unit names, as the unit they are made of: `2 quarters` = 6 months, `3 decades` = 30 years, `2 Quartale`, `2 siècles`.
struct LongSpan: Decodable {
    let length: Decimal
    let unit: UnitIdentifier

    init(from decoder: Decoder) throws {
        var values = try decoder.unkeyedContainer()
        length = try values.decode(Decimal.self)
        unit = try values.decode(UnitIdentifier.self)
    }

    static func read(_ tokens: [Token], _ context: ParseContext, _ setup: Lexer.Setup) -> [Token] {
        let named = { (token: Token) in token.type == .wordComment || token.type == .dateWord ? context.vocabulary.longSpan(token.stringValue) : nil }
        guard tokens.contains(where: { named($0) != nil }) else { return tokens }
        lazy var hasTime = tokens.contains { token in
            let word = token.stringValue.lowercased()
            return timeWords.contains(word) || setup.isMonth(word) || setup.isWeekday(word)
        }
        var result = tokens
        for index in tokens.indices {
            guard let span = named(tokens[index]), let count = tokens[..<index].lastIndex(where: { !$0.isWhitespace }),
                  let value = tokens[count].countOfSpans, count == 0 || !tokens[count - 1].is(.operator, .subtractionOperator) || count == 1 || tokens[count - 2].isWhitespace else { continue }
            let next = tokens[(index + 1)...].first { !$0.isWhitespace }
            guard next?.type != .number, next?.is(.grammarPossessiveWord, .grammarPossessiveWordOf) != true, next.map({ $0.type == .wordComment && setup.isUnit($0.stringValue) }) != true,
                  !tokens[index].isFraction || hasTime else { continue }
            result[count] = context.source.token(.number, .decimalNumber, spanning: [tokens[count]], keepChildren: false, metadata: TokenMetadata(value: .decimal(value * span.length)))
            result[index] = Token(type: .unit, stringValue: span.unit.rawValue, range: tokens[index].range, metadata: TokenMetadata(value: .unit(span.unit.unit)))
        }
        return result
    }

    /// English says quarters for fourths too, so they are spans only beside one of these or a day's name: `3 quarters` alone may be ¾.
    private static let timeWords: Set = [
        "now", "today", "tomorrow", "yesterday", "ago", "day", "days", "week", "weeks", "month", "months", "year", "years", "decade", "decades",
    ]
}

private extension Token {
    var countOfSpans: Decimal? {
        type == .numberWord || self.is(.number, .decimalNumber) && range.length > 0 ? value?.decimalValue : nil
    }

    var isFraction: Bool { ["quarter", "quarters"].contains(stringValue.lowercased()) }
}
