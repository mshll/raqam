import Foundation

extension ParseContext {
    /// `cadenceParsing` cadences the parse forms as one token: a period word no word function took (`weekly`, `$5 weekly` = $5.00, `3
    /// weekly` = weekly) and `N per <unit>`, `N/<unit>`, `N a <unit>` or `N times per <unit>` with a whole N from 1 and an hour, day, week,
    /// month or year unit (`10/day`, `3 times per wk`; `3.5 times per week` and `$10 per week` stay rates, `3 times per quarter` 3, `3
    /// times a day` 3, `10 an hour` 10).
    func cadenceTokens(_ tokens: [Token]) -> [Token] {
        guard customization.featureFlags.cadenceParsing else { return tokens }
        var result: [Token] = []
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            if [.subexpression, .variableDeclaration].contains(token.type) {
                result.append(token.retyped(token.type, children: cadenceTokens(token.children)))
            } else if token.type == .periodicity, let period = Self.periods[token.subType] {
                result.append(cadence(spanning: [token], .interval(count: 1, period: period)))
            } else if token.type == .rate, let (end, count, period) = timesPer(token.children, 0), end == token.children.count - 1 {
                result.append(cadence(spanning: [token], .timesPerPeriod(count: count, period: period)))
            } else if let (end, count, period) = timesPer(tokens, index) {
                result.append(cadence(spanning: Array(tokens[index...end]), .timesPerPeriod(count: count, period: period)))
                index = end + 1
                continue
            } else {
                result.append(token)
            }
            index += 1
        }
        return result
    }

    private func cadence(spanning tokens: [Token], _ kind: Cadence.Kind) -> Token {
        let text = source.string(Token.Range(location: tokens[0].range.location, length: tokens.last!.range.upperBound - tokens[0].range.location))
        return source.token(.cadence, spanning: tokens, keepChildren: false,
                            metadata: TokenMetadata(value: .cadence(Cadence(sourceText: text, endCondition: nil, startAnchor: nil, kind: kind))))
    }

    private func timesPer(_ tokens: [Token], _ index: Int) -> (Int, Int, Periodicity)? {
        let significant = Array(tokens[index...].indices.filter { !tokens[$0].isWhitespace }.prefix(4))
        guard significant.count >= 3, significant[0] == index else { return nil }
        let words = significant.map { tokens[$0].stringValue.lowercased() }
        let sign = words[1] == "times" ? 2 : 1
        guard sign + 1 < significant.count, sign == 1 ? ["per", "/", "a"].contains(words[1]) : words[2] == "per" else { return nil }
        let number = tokens[index], unit = tokens[significant[sign + 1]]
        guard number.is(.number, .decimalNumber), let value = number.value?.decimalValue ?? Decimal(string: number.stringValue, locale: NumberSyntax.posix),
              value.isInteger, value >= 1, let count = value.checkedInt,
              unit.type == .unit || unit.type == .wordComment, case .unit(let measure)? = unit.value, let period = Cadences.period(measure.identifier) else { return nil }
        return (significant[sign + 1], count, period)
    }

    private static let periods: [TokenSubType: Periodicity] = [
        .periodWordHourly: .hourly, .periodWordDaily: .daily, .periodWordWeekly: .weekly, .periodWordMonthly: .monthly,
        .periodWordQuarterly: .quarterly, .periodWordYearly: .yearly,
    ]
}
