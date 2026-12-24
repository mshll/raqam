import Foundation

extension ParseContext {
    /// The dates stage under `leadingYearParsing`: a line that starts with a whole number from 1000 to 5000 and goes on with words but no
    /// other amount reads the number as a year: `2024 foo` = 2024, `1234 in sci` = 1234. A month word after it is a word (`2024 March` =
    /// 2024); a quarter after words is that year's January 1 (`2024 foo Q3` = January 1, 2024). `2024 x`, `2024 rent 500`, `2024 foo kg`
    /// and `5001 foo` stay numbers.
    func datesAfterLeadingYear(_ tokens: [Token]) -> [Token] {
        guard customization.featureFlags.dateParsingOptions.leadingYearParsing, let first = tokens.firstIndex(where: { !$0.isWhitespace }),
              let year = tokens[first].leadingYear else { return dates(tokens) }
        let rest = tokens[(first + 1)...]
        let environment = DateEnvironment(customization: customization, now: customization.clock())
        guard !rest.contains(where: \.holdsAmount), rest.contains(where: { !$0.isWhitespace && $0.type != .operator }),
              let date = environment.date(year: year, month: 1, day: 1) else { return dates(tokens) }
        var marked = tokens
        marked[first] = source.token(.datestamp, spanning: [tokens[first]], keepChildren: false,
                                     metadata: TokenMetadata(value: .date(environment.stamp(date, .nakedYear))))
        let parsed = dates(marked)
        let seeking = customization.featureFlags.dateParsingOptions.seeksDate
        return quartered(seeking ? monthed(parsed, first, year, environment) : monthsAsWords(parsed), first, date, environment)
    }

    /// Seeking a date, the first month after the year joins it, across words: `2024 March` and `2024 foo March` = March 2024.
    private func monthed(_ tokens: [Token], _ first: Int, _ year: Int, _ environment: DateEnvironment) -> [Token] {
        let words = DateWords.current(customization)
        guard let index = tokens[(first + 1)...].firstIndex(where: { !$0.isWhitespace && $0.type != .wordComment }), tokens[index].isMonthStamp,
              let month = words.month(tokens[index].stringValue), let date = environment.date(year: year, month: month, day: 1),
              tokens[(first + 1)..<index].allSatisfy({ $0.isWhitespace || words.month($0.stringValue) == nil }) else { return tokens }
        // The month is a date word inside (`2024 March` = [2024] [March]).
        let stamp = source.token(.datestamp, spanning: Array(tokens[first..<index]) + [tokens[index].children[0]], metadata: TokenMetadata(value: .date(environment.stamp(date, .monthAndYear))))
        return Array(tokens[..<first]) + [stamp] + tokens[(index + 1)...]
    }

    private func monthsAsWords(_ tokens: [Token]) -> [Token] {
        tokens.replacing { _, token in
            guard token.isMonthStamp else { return nil }
            // Preserved, the month stays its date word (`3000 March Q1`: [3000] [March] [Q1]).
            return preservesAllTokenTypes ? token.children[0] : source.token(.wordComment, spanning: [token], keepChildren: false)
        }
    }

    private func quartered(_ tokens: [Token], _ first: Int, _ date: Date, _ environment: DateEnvironment) -> [Token] {
        guard let index = tokens.firstIndex(where: \.isQuarterWord), index > first else { return tokens }
        let words = DateWords.current(customization)
        let between = tokens[(first + 1)..<index]
        // A month on either side keeps the quarter a word (`2024 March Q1`, `2024 foo Q1 March` = 2024); preserved, it stays a quarter.
        let monthAfter = tokens[(index + 1)...].first(where: { !$0.isWhitespace }).map { words.month($0.stringValue) != nil } ?? false
        guard between.allSatisfy({ $0.isWhitespace || $0.type == .wordComment && words.month($0.stringValue) == nil }), !monthAfter else {
            let demoted = monthAfter || between.contains(where: { words.month($0.stringValue) != nil })
            return demoted && !preservesAllTokenTypes ? tokens.replacing(index, with: Demotion.wordComment(tokens[index])) : tokens
        }
        let quarter = source.token(.dateWord, spanning: [tokens[index]], keepChildren: false)
        let stamp = source.token(.datestamp, spanning: Array(tokens[first..<index]) + [quarter],
                                 metadata: TokenMetadata(value: .date(environment.stamp(date, .quarter))))
        return Array(tokens[..<first]) + [stamp] + tokens[(index + 1)...]
    }
}

private extension Array where Element == Token {
    func replacing(_ index: Int, with token: Token) -> [Token] {
        var result = self
        result[index] = token
        return result
    }
}

private extension Token {
    /// `2024`; not `2,024`, `02024`, `2024.0` or `-2024`.
    var leadingYear: Int? {
        guard type == .number, subType == .decimalNumber, stringValue.count == 4, stringValue.allSatisfy(\.isASCIIDigit),
              let year = Int(stringValue), (1000...5000).contains(year) else { return nil }
        return year
    }

    /// A number, constant or unit anywhere in the token (`2024 rent 500`, `2024 foo pi`, `2024 foo kg`, `2024 foo - bar`).
    var holdsAmount: Bool {
        switch type {
        case .number, .unit, .unitExpression, .compoundUnitExpression, .percentage: return true
        default:
            if case .unit? = value { return true }
            return children.contains(where: \.holdsAmount)
        }
    }

    var isMonthStamp: Bool {
        type == .datestamp && children.count == 1 && children[0].is(.dateWord, .dateWordMonthOfYear)
    }

    /// `Q1` alone, read by the dates stage as this year's first quarter.
    var isQuarterWord: Bool {
        guard type == .datespan, case .datespan(let span)? = value, span.type == .quarter, stringValue.count == 2 else { return false }
        return stringValue.first == "Q" || stringValue.first == "q"
    }
}
