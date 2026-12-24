import Foundation

extension ParseContext {
    private static let comparisons: Set<TokenSubType> = [.lessThan, .greaterThan, .equalTo, .notEqualTo, .lessThanOrEqualTo, .greaterThanOrEqualTo, .bitwiseLeftShiftOperator, .bitwiseRightShiftOperator]

    static let operandTypes: Set<TokenType> = [
        .number, .percentage, .unitExpression, .subexpression, .functionExpression, .wordFunction, .variable, .boolean, .multiplier,
        .datestamp, .datespan, .timespan, .laptime, .frametime, .pace, .iso8601, .unixTimestamp, .rate, .unitRange, .fraction,
        .compoundUnitExpression, .resolution, .salesTax, .degreesMinutesSeconds, .gpsCoordinates, .pitch, .list, .conditionalExpression,
        .customType, .customUnit, .dynamicPlace, .cadence,
    ]

    /// A comparison anywhere on the line, also inside brackets and calls, makes `and`/`or` logical at every depth:
    /// `true or (1 > 2)` = true, `(1 or 0) > 2` = false.
    func operators(_ tokens: [Token]) -> [Token] {
        operators(tokens, hasComparison: Self.containsComparison(tokens))
    }

    /// Whether a leaf token at any depth is a comparison operator.
    private static func containsComparison(_ tokens: [Token]) -> Bool {
        var pending = [tokens]
        while let level = pending.popLast() {
            for token in level {
                if token.subtokens != nil {
                    pending.append(token.children)
                } else if token.type == .operator, comparisons.contains(token.subType) {
                    return true
                }
            }
        }
        return false
    }

    private func operators(_ tokens: [Token], hasComparison: Bool) -> [Token] {
        // Multipliers form first, so `to` sees them (`2x to 3x` = 1x).
        let tokens = multipliers(splitSigns(tokens.splicing { _, token in
            guard [.subexpression, .functionExpression, .variableDeclaration].contains(token.type) else { return nil }
            let children = operators(token.children, hasComparison: hasComparison)
            return token.type == .subexpression && Self.isWordList(children) ? children : token.rebuilt(children: children).map { [$0] }
        }))
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        // A number word before `to` that an operator or number before it converts is a number to `to` (`1 + five to 3` = -3,
        // `five to 3` = 3, `3 to five + 1` = 3).
        let asNumber = { (token: Token, position: Int) -> Token in
            guard token.type == .numberWord, significant.indices.contains(position), [.operator, .number].contains(tokens[significant[position]].type) else { return token }
            return token.retyped(.number)
        }
        var result = tokens
        for (position, index) in significant.enumerated() {
            let token = tokens[index]
            let before = position > 0 ? tokens[significant[position - 1]] : nil
            let after = position + 1 < significant.count ? tokens[significant[position + 1]] : nil
            if hasComparison, token.is(.operator, .logicalAndOperator) || token.is(.operator, .logicalOrOperator) {
                result[index] = token.retyped(token.type, keepChildren: false)
            } else if hasComparison, token.is(.conjunctionWord, .conjunctionWordAnd) {
                result[index] = token.retyped(.operator, .logicalAndOperator, keepChildren: false)
            } else if hasComparison, token.is(.conjunctionWord, .conjunctionWordOr) {
                result[index] = token.retyped(.operator, .logicalOrOperator, keepChildren: false)
            } else if token.is(.wordComment), token.stringValue == "!", after?.type == .subexpression {
                result[index] = token.retyped(.operator, .logicalNotOperator)
            // An until word before a bare year stays a word, where `to` subtracts (`10 until 2000` = 10, `10 to 2000` = 1,990;
            // de `zeit von (1) bis 2000 bei 5% alle year` = 5%).
            } else if token.is(.converterSymbol, .converterSymbolTo) || token.is(.prepositionWord, .prepositionWordUntil), before?.type == .unitExpression,
                      Self.isProductOfNumbers(tokens, significant, position + 1) {
                // An amount before a product of two plain numbers keeps `to` a word (`5 km to 7 * 3` = 21; `5 km to 7 * 3 km` = 16 km,
                // `5 km to 7 * 3 * 2` = 37 km).
                result[index] = token.retyped(.wordComment, .notSpecified, keepChildren: false)
            } else if token.is(.converterSymbol, .converterSymbolTo) || token.is(.prepositionWord, .prepositionWordUntil) && !Self.isBareYear(after), let before, let after,
                      Self.subtracts(asNumber(before, position - 2), after) {
                result[index] = token.retyped(.operator, .reverseSubtractionOperator)
            } else if token.is(.operator, .reverseSubtractionOperator), let before, let after, [.unitExpression, .rate, .datestamp, .timespan].contains(after.type),
                      !Self.subtracts(before, after) {
                // The units stage reads `to` before an amount as a subtraction before dates form (`12:30 to 5 kg` = 5 kg, `5 kg to 2000 kg`
                // = 5 kg with the year 2000).
                result[index] = token.retyped(.wordComment, .notSpecified)
            }
        }
        return result
    }

    /// `to`, and an until word (`until`, `till`, de `bis`), subtracts between two values of one type or between plain numbers, brackets and calls; not between a number
    /// and a percentage, multiplier, fraction or word function, nor between a date or date span and a number or amount, or a date and a bracket (`5 to March 4 - 10` = 6 days, `(10) to 2025-03-03` = 2,019, `(1 hour) to 3pm` = 3:00 PM, `2 to 3%` = 3%,
    /// `2% to 3%` = 1%, `half of 4 to 10` = 10, `half of 4 to half of 8` = 2, `2000 kg to March 3` = 2,000 kg).
    private static func subtracts(_ before: Token, _ after: Token) -> Bool {
        let types = [before.type, after.type]
        // Between two operators it subtracts too (`5 * to * 3` = -2, `* to +` is a SilentError).
        if types == [.operator, .operator] { return true }
        guard operandTypes.contains(before.type), operandTypes.contains(after.type),
              !((types.contains(.datestamp) || types.contains(.datespan)) && (types.contains(.number) || types.contains(.unitExpression))),
              !(types.contains(.subexpression) && types.contains(.datestamp)) else { return false }
        // Nor after a clock or written time, nor beside a frame time or an ISO date, nor between a plain number and a written span, nor between a rate and another kind
        // (`12:30 to 5 kg` = 5 kg, `00:01:00:12 to 30 km/h` = 30 km/h, `5 to <iso>` = the ISO date, `5 kg/h to 1` = 1, `1h30m to 5` = 1 hour 30 min,
        // `3 to 1 day 2 hours` = 1 day 2 hours, `30 to 5%/year` = 5%/year).
        if [.frametime, .iso8601].contains(before.type) || [.frametime, .iso8601].contains(after.type) || before.type == .timespan && [.number, .unitExpression].contains(after.type)
            || before.type == .number && after.type == .timespan || (after.type == .rate) != (before.type == .rate) { return false }
        // A percentage and a bracket subtract too (`5% to (10)` = 995%, `(10) to 5%` is none).
        if Set(types) == [.percentage, .subexpression] { return true }
        return before.type == after.type || !typedValues.contains(before.type) && !typedValues.contains(after.type)
    }

    private static func isProductOfNumbers(_ tokens: [Token], _ significant: [Int], _ position: Int) -> Bool {
        let at = { (k: Int) in significant.indices.contains(k) ? tokens[significant[k]] : nil }
        guard at(position)?.type == .number, at(position + 1)?.is(.operator, .multiplicationOperator) == true, at(position + 2)?.type == .number else { return false }
        return at(position + 3)?.type != .unit && at(position + 3)?.is(.operator, .multiplicationOperator) != true
    }

    private static func isBareYear(_ token: Token?) -> Bool {
        if case .date(let stamp)? = token?.value, token?.type == .datestamp { return stamp.type == .nakedYear }
        return false
    }

    private static let typedValues: Set<TokenType> = [.percentage, .multiplier, .fraction, .boolean, .wordFunction]

    /// Brackets around two or more plain words (commas allowed) do not group: `(abc def) 5` = 5, while `(abc) 5`, `(abc bar)` and
    /// `(kg km)`, which hold units, stay subexpressions.
    private static func isWordList(_ children: [Token]) -> Bool {
        guard children.count > 2, children[0].is(.bracket, .openBracket), children[children.count - 1].is(.bracket, .closeBracket) else { return false }
        let inner = children[1..<(children.count - 1)].filter { !$0.isWhitespace }
        return inner.allSatisfy { ($0.type == .wordComment || $0.type == .comma) && $0.value?.unitValue == nil } && inner.filter { $0.type == .wordComment }.count >= 2
    }

    /// Operands after a glued `x` that keep it a multiplication; an ordinal or number cluster counts (`2x 1st` = 2 x 1st = 2), and
    /// so does a function name, even without an argument (`2x round` = 2, `9x round 2` = 18).
    static let multiplierFollowers: Set<TokenType> = [
        .number, .unit, .unitExpression, .subexpression, .functionExpression, .multiplier, .percentage, .variable, .fraction, .boolean, .ordinalNumber, .numberCluster,
    ]

    private func multipliers(_ tokens: [Token]) -> [Token] {
        var tokens = tokens
        var index = tokens.count - 1
        while index > 0 {
            defer { index -= 1 }
            let sign = tokens[index], number = tokens[index - 1]
            guard sign.is(.operator, .multiplicationOperator), sign.stringValue.lowercased() == "x", number.is(.number, .decimalNumber),
                  number.range.upperBound == sign.range.location else { continue }
            if let next = tokens[(index + 1)...].first(where: { !$0.isWhitespace }),
               Self.multiplierFollowers.contains(next.type) || next.type == .functionName { continue }
            tokens.replaceSubrange((index - 1)...index, with: [source.token(.multiplier, spanning: [number, sign])])
            index -= 1
        }
        return tokens
    }

    /// The lexer merges a sign into the next number unless a value precedes it. Values formed by later stages
    /// (units, dates, converters) are unknown to it, so the sign is split off again here.
    private static let laterValues: Set<TokenType> = [
        .unit, .unitExpression, .compoundUnitExpression, .unitRange, .rate, .datestamp, .datespan, .timespan, .laptime, .frametime,
        .pace, .iso8601, .unixTimestamp, .converter, .wordFunction,
    ]
    private static let valuelessWords: Set<TokenType> = [.wordComment, .numberWord, .numberCluster, .unidentified]
    private static let lookBackSkipped = valuelessWords.union([.whitespace, .prepositionWord, .conjunctionWord, .comma, .converterSymbol])
    private static let numberWords: Set<TokenType> = [.numberWord, .numberCluster]

    /// An amount whose number took the sign splits the same way (`Q4 - 1 week` = Q4 minus 1 week), and so does a compound span
    /// (`5pm PST - 1 day 2 hours` = 5pm PST minus 1 day 2 hours). A name before the sign keeps it, as in the lexer (`5 kg water - 3`
    /// = 5 kg and -3, `5 Paris - 1 day 2 hours`).
    private func splitSigns(_ tokens: [Token]) -> [Token] {
        var result = TokenRewrite(tokens)
        for index in tokens.indices {
            let isAfterSpan = result.built.last { !$0.isWhitespace }?.type == .datespan
            guard [.number, .unitExpression, .timespan].contains(tokens[index].type) || Self.isFormedPercentage(tokens[index]) || isAfterSpan && tokens[index].type == .percentage else {
                result.keep(index)
                continue
            }
            let token = tokens[index]
            let amount = token.type == .timespan ? Self.compoundParts(token)?.first : token.type == .percentage ? token.children.first : token
            let number = amount?.type == .unitExpression ? amount?.children.first : amount
            guard let amount, let number, number.type == .number, number.children.first?.type == .operator, let last = result.built.last(where: { !$0.isWhitespace }) else {
                result.keep(index)
                continue
            }
            let afterWord = Self.valuelessWords.contains(last.type)
            // A number word is the value the sign follows, so it keeps the sign (`5 km five - 3`, `5 km five abc - 3` = 5 km, 5 and -3).
            let value = afterWord ? result.built.last { !Self.lookBackSkipped.contains($0.type) || Self.numberWords.contains($0.type) } : last
            // Not after an amount whose number is a fold (`$5 five - 3` keeps `- 3`).
            let isFoldedAmount = value?.type == .unitExpression && value?.children.contains { $0.type == .number && $0.children.contains { $0.type == .number } } == true
            if let value, Self.laterValues.contains(value.type), value.children.last?.type != .percentageSymbol, !isFoldedAmount, !Self.isDaySpan(value),
               !Self.isBareMonth(value) || DateScanner.isDuration(token),
               !(value.type == .converter && Self.convertsPercentage(result.built)), !(afterWord && NamedWords(self).endsWithName(NamedWords.window(ending: result.built))) {
                if token.type == .number {
                    result.append(contentsOf: token.children)
                } else if token.type == .percentage, let digits = number.children.last {
                    result.append(contentsOf: number.children.dropLast() + [source.token(.percentage, spanning: [digits] + token.children.dropFirst())])
                } else if token.type == .unitExpression {
                    result.append(contentsOf: number.children.dropLast() + [unsigned(token, number)])
                } else if let span = unsignedSpan(token, unsigned(amount, number)) {
                    result.append(contentsOf: number.children.dropLast() + [span])
                } else {
                    result.keep(index)
                }
            } else {
                result.keep(index)
            }
        }
        return result.tokens
    }

    /// A percentage the percentages stage formed (`-4 %`, `-4percent`) was a number when signs split, so its sign splits like a number's
    /// (`Q1 foo -4 %` = Q1 less 4%); a `%` glued to the number is lexed with it and keeps it (`Q1 foo -4%` = -4%) unless it is right after
    /// a date span (`Q1 -4%` = Q1 less 4%).
    private static func isFormedPercentage(_ token: Token) -> Bool {
        guard token.type == .percentage, token.children.count >= 2, let number = token.children.first else { return false }
        let sign = token.children[1]
        return !(token.children.count == 2 && sign.type == .percentageSymbol && number.range.upperBound == sign.range.location)
    }

    /// After a converter of a percentage the sign stays merged (`50% as decimal -3` = 0.5; `0.5 as decimal -3` = -2.5).
    private static func convertsPercentage(_ result: ArraySlice<Token>) -> Bool {
        let significant = result.filter { !$0.isWhitespace }
        return significant.count >= 2 && significant[significant.count - 2].type == .percentage
    }

    /// A bare month is a word to a sign unless a duration moves it (`March -4 %` = -4%, `March -1 day` = February); after a quarter
    /// it is a date (`Q1 March - 1` = February).
    private static func isBareMonth(_ token: Token) -> Bool {
        guard token.type == .datestamp, token.children.count(where: { !$0.isWhitespace }) == 1, case .date(let stamp)? = token.value else { return false }
        return stamp.type == .nakedMonth
    }

    /// A contextual day range forms after signs split, so a sign merged after it stays (`twelve-twelve-3` keeps `-3` and gives -3).
    static func isDaySpan(_ token: Token) -> Bool {
        token.type == .datespan && token.children.allSatisfy { [.number, .numberWord, .operator, .whitespace].contains($0.type) }
    }

    /// The amounts and spaces of a compound span (`1 day 2 hours`).
    private static func compoundParts(_ span: Token) -> [Token]? {
        guard let compound = span.children.first, span.children.count == 1, compound.type == .compoundUnitExpression else { return nil }
        return compound.children
    }

    /// The span read again from its parts with the first amount unsigned, as the dates stage reads it.
    private func unsignedSpan(_ span: Token, _ first: Token) -> Token? {
        guard let parts = Self.compoundParts(span) else { return nil }
        let read = dates([first] + parts.dropFirst())
        guard read.count == 1, read[0].type == .timespan else { return nil }
        return read[0]
    }

    private func unsigned(_ amount: Token, _ number: Token) -> Token {
        guard case .unitExpression(let expression)? = amount.value, let digits = number.children.last else { return amount }
        let value = number.children.first?.subType == .subtractionOperator ? -expression.value : expression.value
        let unsigned = UnitExpression(value: value, unit: expression.unit, prefersCompoundUnitFormatting: expression.prefersCompoundUnitFormatting)
        return source.token(.unitExpression, spanning: [digits] + amount.children.dropFirst(), metadata: TokenMetadata(value: .unitExpression(unsigned)))
    }
}
