import Foundation

/// Parse stage 4: currency words, then catalogue units, become `unit` tokens; units join adjacent numbers into `unitExpression` tokens.
extension ParseContext {
    func units(_ tokens: [Token]) -> [Token] {
        guard customization.featureFlags.units else { return unitless(preservesAllTokenTypes ? pitches(tokens) : tokens) }
        let catalogue = CurrencyCatalogue.current(customization)
        let rates = CurrencyRates(customization: customization)
        // The tokens of one name share its unit.
        var known: [String: RaqamUnit?] = [:]
        let currencies = scalingCurrencyAmounts(recognizingUnits(pitches(splittingUnitScalars(tokens))) { text in
            if let unit = known[text] { return unit }
            let unit = catalogue.match(text).flatMap { match in rates.factor(match.identifier, form: match.form).map { RaqamUnit.currency(match.identifier, factor: $0) } }
            known[text] = .some(unit)
            return unit
        })
        let recognized = currencyPair(readingProductWords(readingPerArticles(minutesAfterHours(amperes(inches(recognizingCatalogueUnits(currencies)))))))
        let amounts = moneyBeforeMultipliers(unitExpressions(unmergingSigns(recognized)))
        let runs = preservesAllTokenTypes ? amounts : Self.demotingUnitRuns(amounts)
        return sterlingPounds(rateTokens(unitRanges(demotingBareUnits(settlingMetres(readingMinuteTargets(implicitConverters(feetAndInches(compoundUnitExpressions(sexagesimals(signedUnitExpressions(yieldingDates(runs))))))))))))
    }

    /// A line of two currencies is the price of the first in the second (`EUR/USD` = $1.08).
    private func currencyPair(_ tokens: [Token]) -> [Token] {
        let parts = tokens.indices.filter { !tokens[$0].isWhitespace }
        guard parts.count == 3, tokens[parts[1]].is(.operator, .divisionOperator), [parts[0], parts[2]].allSatisfy({ tokens[$0].value?.unitValue?.isCurrency == true }) else { return tokens }
        return tokens.replacing { index, token in index == parts[1] ? token.retyped(.converterSymbol, .converterSymbolTo) : nil }
    }

    /// With units off a unit is a word, and so is an unsigned number the lexer split from a lettered unit name before it (`m2 + 1` = 1,
    /// `kg5 + 1` = 1, `m2.5 + 1` = 1); a spaced or signed number, one that starts a glued `/`, or one after a symbol stays (`m 2 + 1` = 3,
    /// `m-2 + 1` = -1, `m2/3 + 1` = 1.6666666667, `°24 + 1` = 25). Glued to a number, more is read:
    /// - a one-character scalar then a unit or currency name, the name not taken whole, is an amount (`5kg` = 5,000 g, `5mm` = 5M m,
    /// `5Kft2` = 5,000 ft², `5BUSD` = $5B, `5km/h` = 5,000 m; `5g`, `5ft` are words);
    /// - a unit name then more digits leaves the number before the words (`5kg2` = 5, `5h60` = 5, `10h30m` = 10), the hour in `h` with its
    /// minutes being a clock where the dates stage reads one (`5h30` = 5:30 AM, `24h00` = 24);
    /// - a sign after a statistic word is binary, as with units on (`count -2` = -2);
    /// - a mixed fraction takes a glued amount's number (`1 1/2kg` = 1.5, `1 1/2h30` = 1.5).
    private func unitless(_ tokens: [Token]) -> [Token] {
        let units = UnitList.current(customization)
        let catalogue = CurrencyCatalogue.current(customization)
        let rates = CurrencyRates(customization: customization)
        let currency = { (text: String) in
            catalogue.match(text).flatMap { match in rates.factor(match.identifier, form: match.form).map { RaqamUnit.currency(match.identifier, factor: $0) } }
        }
        let isGlued = { (index: Int) in
            index > 0 && index < tokens.count && !tokens[index - 1].isWhitespace && !tokens[index].isWhitespace && tokens[index].range.location == tokens[index - 1].range.upperBound
        }
        let isGluedNumber = { (index: Int) in isGlued(index) && tokens[index].type == .number && tokens[index].scalarSymbol == nil }
        let isAfterWord = { (index: Int) in isGlued(index) && tokens[index - 1].stringValue.last.map { $0.isLetter || $0.isNumber } == true }
        // The denominator of a mixed fraction (`1 1/2kg`): a number, a space, a number and a glued `/` before it.
        let isMixedDenominator = { (index: Int) in
            index >= 4 && tokens[index - 1].is(.operator, .divisionOperator) && isGlued(index) && isGlued(index - 1)
                && tokens[index - 2].type == .number && tokens[index - 3].isWhitespace && tokens[index - 4].type == .number
        }
        // In a declaration's value glued unit names read otherwise (`x = 5h60 + 1` = 61); those lines keep the plain rules.
        let declaration = tokens.firstIndex { $0.type == .equals } ?? tokens.count
        var result: [Token] = []
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            index += 1
            if token.is(.numberCluster, .numberHeadCluster), token.children.count == 2, !isAfterWord(index - 1), let number = token.children.first, number.type == .number,
               let rest = token.children.last {
                // A mixed fraction takes the number and leaves the name a word (`1 1/2kg` = 1.5, `1 1/2USD + 1` = 2.5).
                if isMixedDenominator(index - 1) {
                    result += [number, units.unit(rest.stringValue).map { Self.unitWord(rest, $0) } ?? rest.retyped(.wordComment, .notSpecified)]
                    continue
                }
                if isGluedNumber(index), index < declaration, let unit = units.unit(rest.stringValue) {
                    result += [number, Self.unitWord(rest, unit)]
                    continue
                }
                if isDated(number, before: tokens[..<(index - 1)]) {
                    result.append(token)
                    continue
                }
                if !isGluedNumber(index), let scaled = scaledAmount(number, rest, currency) ?? scaledUnit(number, rest, [rest], units, catalogue.firstWords)?.tokens {
                    result += unitExpressions(scaled)
                    continue
                }
            }
            if token.type == .wordComment, isGluedNumber(index), isGlued(index - 1), !isAfterWord(index - 2), let number = result.last, number.type == .number,
               let unit = units.unit(token.stringValue), case let isClock = unit.identifier == .hours && token.stringValue == "h" && !isGlued(index + 1)
                && !isMixedDenominator(index - 2)
                && DateScanner.hourClock(hour: number.stringValue, minutes: tokens[index].stringValue) != nil, isClock || index < declaration {
                if isClock {
                    result.removeLast()
                    result += unitExpressions([number, unitToken([token], unit)])
                } else {
                    result.append(Self.unitWord(token, unit))
                }
                result.append(tokens[index])
                index += 1
                continue
            }
            result.append(Self.unitless(tokens, index - 1, units))
        }
        return unmergingSigns(result)
    }

    private static func unitless(_ tokens: [Token], _ index: Int, _ units: UnitList) -> Token {
        let token = tokens[index]
        if token.type == .unit { return token.retyped(.wordComment, .notSpecified) }
        guard token.type == .number, token.stringValue.first?.isASCIIDigit == true, index > 0, case let name = tokens[index - 1],
              [.wordComment, .unidentified].contains(name.type), name.range.upperBound == token.range.location,
              name.stringValue.allSatisfy(\.isLetter), units.unit(name.stringValue) != nil else { return token }
        if index + 1 < tokens.count, tokens[index + 1].is(.operator, .divisionOperator), tokens[index + 1].range.location == token.range.upperBound { return token }
        // The hour of a clock stays (`T10:00` = 10 hours).
        if index + 2 < tokens.count, tokens[index + 1].type == .colon, tokens[index + 2].type == .number, tokens[index + 1].range.location == token.range.upperBound { return token }
        return token.retyped(.wordComment, .notSpecified)
    }

    /// A unit name that stays a word, keeping its unit for the demotion stage (`5h60` = 5: the number before it stays).
    private static func unitWord(_ token: Token, _ unit: RaqamUnit) -> Token {
        Token(type: .wordComment, stringValue: token.stringValue, range: token.range, metadata: TokenMetadata(value: .unit(unit)))
    }

    /// A number a date takes is the date's, and its unit a word (`March 4 days` = March 4, `4 March 2024 day of week`,
    /// `2025-03-03 days`); a month and year does not (`March 2024 day of week` = 2,024 days), nor a currency amount with a spaced year (`March 3 2025 dollars` = $2,025; `March 3 USD` = March 3,
    /// `03/03/2025 USD`),
    /// nor a number no date takes (`March 32 days`), nor one after a spaced operator (`March 4 - 3 days` = March 1); after a
    /// glued `-` or `/` only a date with a year takes it (`12/25/2024 days` = December 25, 2024, but `1/2 hour` = 0.5 hours). A unit
    /// converted into a unit stays one (`March 4 km in m` = 0.001 km). After `in` with something before it a year takes any
    /// amount's number, money too (`$5 in 2020 USD` = $5.00, `$100 in 1990 dollars` for the inflation function; `in 12 dollars` = $12.00).
    private func yieldingDates(_ tokens: [Token]) -> [Token] {
        var candidates: [Int: Bool] = [:]
        for index in tokens.indices {
            let parts = tokens[index].children
            guard tokens[index].type == .unitExpression, parts.first?.type == .number, parts.last?.type == .unit,
                  parts.count == 2 || parts.count == 3 && parts[1].isWhitespace, let symbol = tokens[..<index].lastIndex(where: { !$0.isWhitespace }) else { continue }
            let previous = tokens[symbol]
            if previous.is(.converterSymbol, .converterSymbolIn), tokens[..<symbol].contains(where: { !$0.isWhitespace }) {
                candidates[index] = false
                continue
            }
            let isCurrency = parts.last?.value?.unitValue?.isCurrency == true
            // A glued amount after a word is a date's too (`Mar 3'` = March 3, `Mar 3kg`).
            guard parts.count == 3 || isCurrency || previous.type == .operator || [.dateWord, .wordComment, .unidentified].contains(previous.type) else { continue }
            // Money keeps a spaced year (`March 3 2025 dollars` = $2,025, `3 March 2025 USD + 1` = $2,026).
            // An ISO date's money is the units stage's own (years 1900 to 3000 only: `0001-01-01 EUR` = -€1).
            if isCurrency, previous.type != .operator && parts[0].stringValue.count == 4 || previous.is(.operator, .subtractionOperator) { continue }
            if previous.type == .operator {
                guard [.subtractionOperator, .divisionOperator].contains(previous.subType), previous.range.upperBound == tokens[index].range.location else { continue }
                candidates[index] = true
            } else if [.number, .dateWord, .wordComment, .unidentified].contains(previous.type) {
                candidates[index] = false
            }
        }
        guard !candidates.isEmpty else { return tokens }
        let opened = tokens.indices.flatMap { candidates[$0] != nil ? tokens[$0].children : [tokens[$0]] }
        let dated = dates(opened).filter { ![.number, .unitExpression, .unit, .operator].contains($0.type) && !$0.isWhitespace }
        let yearless: [Datestamp.DatestampType?] = [.monthAndYear, .dayAndMonth, .nakedDayOfMonth, .nakedMonth]
        var cursor = dated.startIndex
        return tokens.indices.flatMap { index -> [Token] in
            guard let needsYear = candidates[index] else { return [tokens[index]] }
            let parts = tokens[index].children
            while cursor < dated.endIndex, dated[cursor].range.upperBound <= parts[0].range.location { cursor += 1 }
            guard cursor < dated.endIndex, dated[cursor].range.contains(parts[0].range) else { return [tokens[index]] }
            let type = dated[cursor].value?.datestampValue?.type
            guard type != .monthAndYear, !(needsYear && yearless.contains(type)) else { return [tokens[index]] }
            let next = Array(tokens[(index + 1)...].lazy.filter { !$0.isWhitespace }.prefix(2).map(\.type))
            // Before any converter it stays a bare unit (`March 3 USD in EUR` = €0.90, `March 3 kg in hex` is none).
            let unit = parts[parts.count - 1]
            let keepsUnit = next.first == .converterSymbol
            return parts.dropLast() + [keepsUnit ? unit : unit.retyped(.wordComment, .notSpecified)]
        }
    }

    /// A unit after a value converts everything before it, as `in` does: `5 EUR USD` = $5.56, `5 + 5 EUR USD` = $11.11,
    /// `(5) EUR` = €5, `EUR USD` = $1.11. After a word or an operator it is not a converter (`abc EUR`, `5 * EUR`), nor
    /// after an amount, conversion target or bare unit of another kind (`$3 m` = $3, `5 km kg` = 5 km, `5 km in m kg` = 5,000 m,
    /// `km h / min` = Error: incompatible units).
    private func implicitConverters(_ tokens: [Token]) -> [Token] {
        var result = TokenRewrite(tokens)
        for (index, token) in tokens.enumerated() {
            guard token.type == .unit else {
                result.keep(index)
                continue
            }
            if token.value?.unitValue?.isCurrency == true, startsVariable(tokens[(index + 1)...]) {
                result.keep(index)
                continue
            }
            if let previous = result.built.last(where: { !$0.isWhitespace }), let amount = previous.value?.unitExpressionValue,
               previous.type == .unitExpression, let unit = token.value?.unitValue, !UnitConversion.areConvertible(UnitClash.reread(amount, into: unit).unit, UnitClash.target(unit, for: amount.unit)) {
                result.append(token.retyped(.wordComment, .notSpecified))
                continue
            }
            if let last = result.built.lastIndex(where: { !$0.isWhitespace }), result.built[last].type == .unit, let target = result.built[last].value?.unitValue,
               result.built[..<last].last(where: { !$0.isWhitespace })?.type == .converterSymbol, let unit = token.value?.unitValue, !UnitConversion.areConvertible(target, unit) {
                result.append(token.retyped(.wordComment, .notSpecified))
                continue
            }
            if let last = result.built.lastIndex(where: { !$0.isWhitespace }), result.built[last].type == .converter,
               result.built[last].converterIdentifier == .toUnit, result.built[last].children.count == 1, let target = result.built[last].children[0].value?.unitValue {
                if castsValue(result.built[..<last]) || token.value?.unitValue.map({ UnitConversion.areConvertible(target, $0) }) == false {
                    result.keep(index)
                } else {
                    result.append(conversion(to: token))
                }
                continue
            }
            // Units the lexer split one letter at a time stay units side by side (`GBP1.5k` = units `G`, `B`, word `P`, 1,500).
            if let previous = result.built.last, previous.type == .unit, previous.range.upperBound == token.range.location,
               previous.range.length == 1, token.range.length == 1 {
                result.keep(index)
                continue
            }
            if result.built.last(where: { !$0.isWhitespace })?.type == .unit, isCastRun(result.built) {
                result.keep(index)
                continue
            }
            if let previous = result.built.last(where: { !$0.isWhitespace }), previous.type == .unit, let target = previous.value?.unitValue,
               let unit = token.value?.unitValue, !UnitConversion.areConvertible(target, unit) {
                result.keep(index)
                continue
            }
            guard let previous = result.built.last(where: { !$0.isWhitespace }), previous.type != .boolean || !Self.isBeforeConversion(tokens[(index + 1)...]),
                  Self.convertedTypes.contains(previous.type) || previous.is(.bracket, .closeBracket) && Self.hasValue(bracketed: result.built) || endsWithVariable(result.built) else {
                result.keep(index)
                continue
            }
            result.append(conversion(to: token))
        }
        return result.tokens
    }

    private static let toUnit = Token(type: .converter, stringValue: "", range: .zero, metadata: TokenMetadata(converterIdentifier: .toUnit))

    private func conversion(to unit: Token) -> Token {
        Token(type: .converter, subType: .notSpecified, stringValue: source.string(unit.range), range: unit.range, subtokens: TokenList(tokens: [unit]), metadataOf: Self.toUnit)
    }

    /// Units then `in`, `to`, `as`, `*` or `/`, or two or more units then any operator but `&`: after a boolean they are units as
    /// after a word (`true kg in g` = 0.001 kg, `true kg g in lb` = 2.2046226218 lb, `true kg / g`, `true kg g + 2` = Error:
    /// incompatible units; `true kg g` = true, `true kg + 2` = 3, `true kg g & 2` = 2).
    private static func isBeforeConversion(_ rest: ArraySlice<Token>) -> Bool {
        guard let index = rest.firstIndex(where: { !$0.isWhitespace && $0.type != .unit }) else { return false }
        return keepsUnitsAfterBoolean(next: rest[index], isRun: rest[..<index].contains { $0.type == .unit })
    }

    private static func keepsUnitsAfterBoolean(next: Token, isRun: Bool) -> Bool {
        next.type == .converterSymbol || next.type == .operator && (isRun && next.stringValue != "&" || productOperators.contains(next.subType))
    }

    /// Whether the brackets closing at the end hold more than words: `(5) EUR` = €5, `(abc) EUR` = nothing.
    private static func hasValue(bracketed tokens: some BidirectionalCollection<Token>) -> Bool {
        var depth = 0
        for token in tokens.reversed().drop(while: \.isWhitespace) {
            if token.is(.bracket, .closeBracket) { depth += 1 } else if token.is(.bracket, .openBracket) { depth -= 1 }
            if depth == 0 { return false }
            if !token.isWhitespace, token.type != .bracket, !wordLike.contains(token.type), token.type != .operator { return true }
        }
        return false
    }

    /// Whether the brackets closing at the end hold two or more words and commas only, which read as plain words
    /// (`(abc def) kg + 1` = 1, while `(abc) kg + 1` keeps the unit).
    private static func isWordList(bracketed tokens: some BidirectionalCollection<Token>) -> Bool {
        let inner = tokens.reversed().drop(while: \.isWhitespace).dropFirst().prefix { !$0.is(.bracket, .openBracket) }.filter { !$0.isWhitespace }
        return inner.allSatisfy { $0.type == .wordComment || $0.type == .comma } && inner.filter { $0.type == .wordComment }.count >= 2
    }

    private static let productOperators: Set<TokenSubType> = [.multiplicationOperator, .divisionOperator, .rateFormingDivisionOperator]

    private static let convertedTypes: TokenTypes = [.unitExpression, .unit, .converter, .variable, .percentageSymbol, .boolean, .degreesMinutesSeconds]

    func endsWithVariable(_ tokens: some BidirectionalCollection<Token>) -> Bool {
        endingVariable(tokens) != nil
    }

    private func endingVariable(_ tokens: some BidirectionalCollection<Token>) -> Variable? {
        let variables = variables.allVariables()
        guard !variables.isEmpty else { return nil }
        let words = tokens.reversed().prefix { $0.isWhitespace || Self.wordTypes.contains($0.type) }.reversed().map(\.stringValue).joined()
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !words.isEmpty else { return nil }
        return variables.first { variable in
            let name = variable.name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return !name.isEmpty && (words == name || words.hasSuffix(" " + name))
        }
    }

    /// A unit after a bracket, `%` or a variable holding no number casts that value rather than converting an amount, and a
    /// unit after the cast starts a value of its own (`(5) kg g`, `(5) kg USD` and `y g lb` with `y = 5 kg` are none; `5 kg g lb`
    /// and `x kg g` with `x = 5` convert twice).
    /// Bare units in a row after a cast all stay bare (`(5) kg USD km` is none).
    private func isCastRun(_ tokens: some BidirectionalCollection<Token>) -> Bool {
        let before = tokens.reversed().drop { $0.isWhitespace || $0.type == .unit }
        if before.count < tokens.count, before.first?.is(.bracket, .closeBracket) == true { return !Self.hasValue(bracketed: tokens.prefix(before.count)) }
        guard before.count < tokens.count, let converter = before.first, converter.type == .converter, converter.converterIdentifier == .toUnit else { return false }
        return castsValue(tokens.prefix(before.count - 1))
    }

    private func castsValue(_ tokens: some BidirectionalCollection<Token>) -> Bool {
        guard let previous = tokens.last(where: { !$0.isWhitespace }) else { return false }
        if previous.is(.bracket, .closeBracket) || previous.type == .percentageSymbol { return true }
        let variable = previous.type == .variable ? variables.allVariables().first { $0.name == previous.stringValue } : endingVariable(tokens)
        guard let variable else { return false }
        if case .decimal? = variable.definition { return false }
        return true
    }

    /// A currency before a variable, signed or not, is its amount, never a word or a converter (`x = 1.5`: `-$x` = -$1.50, `$-x` = -$1.50, `5 - $x` = $3.50,
    /// `5 kg $x` = $1.50, `5 kg in g $x` = 5,000 g).
    private func startsVariable(_ tokens: ArraySlice<Token>) -> Bool {
        var rest = tokens.drop { $0.isWhitespace }
        if rest.first?.is(.operator, .subtractionOperator) == true { rest = rest.dropFirst() }
        guard let name = rest.first, !name.isWhitespace else { return false }
        return variables.allVariables().contains { $0.name == name.stringValue }
    }

    /// After variables are read, a currency beside a number variable is one amount token: before it, spaced or signed
    /// (`x = 1.5`: `$x`, `USD x`, `$-x`, `$ -x`), or glued after it (`x$`, `x€`), with a leading sign (`-$x`, `-x$`, `2 * -$x`;
    /// not `5 -$x`). Beside a money variable the tokens stay `unit` and `variable` (`y = $2`: `$y`). A currency converter
    /// after a value is not touched (`$50 EUR -y` = €48.20).
    func currencyVariableAmounts(_ tokens: [Token]) -> [Token] {
        // Brackets and function arguments hold amounts too (`($x)`, `sqrt($x)`, `hex $x`).
        let tokens = tokens.replacing { _, token in
            [.subexpression, .functionExpression].contains(token.type) ? token.rebuilt(children: currencyVariableAmounts(token.children)) : nil
        }
        guard tokens.contains(where: { $0.type == .variable }) else { return tokens }
        let isNumberVariable = { (token: Token) in
            token.type == .variable && variables.allVariables().first(where: { $0.name == token.stringValue }).map { CurrencyArithmetic.isNumber($0.definition ?? .none) } == true
        }
        let isCurrency = { (token: Token) in token.type == .unit && token.value?.unitValue?.isCurrency == true }
        var result = TokenRewrite(tokens)
        var index = 0
        while index < tokens.count {
            var end: Int?
            // A money converter takes a number variable after it as its amount (`x = 4`: `$5 in EUR x` = €1.13, as `in EUR 4`).
            if let target = Self.amountTarget(tokens, index, isNumberVariable) {
                result.append(target)
                index += 3
                continue
            }
            if isCurrency(tokens[index]) {
                var named = index + 1 < tokens.count && tokens[index + 1].isWhitespace ? index + 2 : index + 1
                if named + 1 < tokens.count, tokens[named].is(.operator, .subtractionOperator), tokens[named + 1].type == .variable { named += 1 }
                if named < tokens.count, isNumberVariable(tokens[named]) { end = named }
                // Before a negated variable that is no number it is a word (`y = $2`: `$-y` = -$2.00, `$50 into EUR -y` = $48.00).
                if end == nil, named < tokens.count, tokens[named].type == .variable, tokens[named - 1].is(.operator, .subtractionOperator) {
                    result.append(tokens[index].retyped(.wordComment, .notSpecified))
                    index += 1
                    continue
                }
            } else if index + 1 < tokens.count, isNumberVariable(tokens[index]), tokens[index].range.upperBound == tokens[index + 1].range.location,
                      let unit = isCurrency(tokens[index + 1]) ? tokens[index + 1] : Self.implicitUnit(tokens[index + 1]), isCurrency(unit) {
                // After a variable the units stage made the unit a converter; the amount takes the unit back.
                let sign = Self.leadingSign(&result, before: tokens[index])
                result.append(source.token(.unitExpression, spanning: sign + [tokens[index], unit]))
                index += 2
                continue
            }
            guard let end else {
                result.keep(index)
                index += 1
                continue
            }
            // A sign before it wraps the amount (`-$x` is `-` and `$x`).
            let sign = Self.leadingSign(&result, before: tokens[index])
            let amount = source.token(.unitExpression, spanning: Array(tokens[index...end]))
            result.append(sign.isEmpty ? amount : source.token(.unitExpression, spanning: sign + [amount]))
            index = end + 1
        }
        return result.tokens
    }

    /// `in EUR` with a spaced number variable after it, as one `toUnitExpression` converter.
    private static func amountTarget(_ tokens: [Token], _ index: Int, _ isNumberVariable: (Token) -> Bool) -> Token? {
        let converter = tokens[index]
        guard converter.type == .converter, converter.converterIdentifier == .toUnit, let unit = converter.children.last, unit.type == .unit,
              case .unit(let currency)? = unit.value, currency.isCurrency, index + 2 < tokens.count, tokens[index + 1].isWhitespace,
              isNumberVariable(tokens[index + 2]), case .variable(let variable)? = tokens[index + 2].value ?? tokens[index + 2].variable.map(EvaluationResult.variable),
              let number = variable.definition?.decimalValue else { return nil }
        let parts = [unit, tokens[index + 1], tokens[index + 2]]
        let amount = Token(type: .unitExpression, stringValue: parts.map(\.stringValue).joined(),
                           range: Token.Range(location: unit.range.location, length: tokens[index + 2].range.upperBound - unit.range.location),
                           subtokens: TokenList(tokens: parts), metadata: TokenMetadata(value: .unitExpression(UnitExpression(value: number, unit: currency))))
        let children = Array(converter.children.dropLast()) + [amount]
        return Token(type: .converter, stringValue: children.map(\.stringValue).joined(),
                     range: Token.Range(location: converter.range.location, length: amount.range.upperBound - converter.range.location),
                     subtokens: TokenList(tokens: children), metadata: TokenMetadata(converterIdentifier: .toUnitExpression))
    }

    /// A `-` glued before the amount at the start, after an operator or after an open bracket is the amount's (`-$x`, `2 * -$x`;
    /// not `5 -$x`); it is taken off `result`.
    private static func leadingSign(_ result: inout TokenRewrite, before token: Token) -> [Token] {
        let before = result.built.dropLast().last { !$0.isWhitespace }
        guard let last = result.built.last, last.is(.operator, .subtractionOperator), last.range.upperBound == token.range.location,
              before == nil || before?.type == .operator || before?.is(.bracket, .openBracket) == true else { return [] }
        result.removeLast()
        return [last]
    }

    /// The unit of an implicit `toUnit` converter that is only a unit (`$` in `x$`).
    private static func implicitUnit(_ token: Token) -> Token? {
        guard token.type == .converter, token.converterIdentifier == .toUnit, token.children.count == 1, token.children[0].type == .unit else { return nil }
        return token.children[0]
    }

    private static let unitOperators: Set<TokenSubType> = [.multiplicationOperator, .divisionOperator, .rateFormingDivisionOperator]

    /// `to` before an amount subtracts after an operand (`$5 to €2` = -€2.50), else is a word. A bare unit is a word
    /// next to operators other than `*` and `/` (`EUR + 5` = 5), glued to a word, next to a word or time word (`kg time`) unless a converter
    /// follows (`1 u.s. dollar` = 1, `abc EUR in USD` = $1.11), and as a converter target with no value before it, unless
    /// another converter follows: then the first converter word is a word (`in TRY in EUR` = €0.03). A unit after a clock word
    /// is a word unless a converter follows (`5pm kg` = 5:00 PM, `5pm kg in g` = 0.001 kg).
    /// Only bare units are words when one is written as a number scalar (`m`, `cm mm`, `kg t`, `GB B`) or they are all a
    /// bracket holds (`(kg lb)`); `kg lb` converts.
    private static func demotingUnitRuns(_ tokens: [Token]) -> [Token] {
        var result = tokens
        let line = tokens.indices.prefix { tokens[$0].type != .hash }.filter { !tokens[$0].isWhitespace }
        if line.allSatisfy({ tokens[$0].type == .unit }), line.contains(where: { scalarSymbols.contains(tokens[$0].stringValue) }) {
            for index in line { result[index] = tokens[index].retyped(.wordComment, .notSpecified) }
        }
        var open: Int?
        for (index, token) in tokens.enumerated() {
            if token.is(.bracket, .openBracket) {
                open = index
            } else if token.is(.bracket, .closeBracket), let start = open {
                let inside = (start + 1..<index).filter { !tokens[$0].isWhitespace }
                if !inside.isEmpty, inside.allSatisfy({ tokens[$0].type == .unit }) {
                    for index in inside { result[index] = tokens[index].retyped(.wordComment, .notSpecified) }
                }
                open = nil
            } else if !token.isWhitespace, token.type != .unit {
                open = nil
            }
        }
        return result
    }

    /// A month is a date to convert right before the converter or with an ordinal or glued day, up to two articles or prepositions between
    /// (`foo March in g`, `May 5th in km`, `5th of May in km`, `May of the 3rd in km` and `May 5abc in km` are none; `May foo in km` words).
    private func holdsDatedMonth(_ tokens: ArraySlice<Token>) -> Bool {
        guard customization.featureFlags.calendarCalculations else { return false }
        let significant = tokens.filter { !$0.isWhitespace }
        let words = DateWords.current(customization)
        let isMonth = { (token: Token?) in token.map { $0.type == .wordComment && words.month($0.stringValue) != nil } ?? false }
        let isJoiner = { (token: Token) in [.grammarArticleWord, .prepositionWord, .grammarPossessiveWord, .comma].contains(token.type) }
        if isMonth(significant.last) { return true }
        return significant.indices.contains { index in
            let (before, token, after) = (significant[..<index], significant[index], significant[(index + 1)...])
            if token.type == .numberCluster, let number = token.children.first { return isDated(number, before: before) }
            guard token.type == .ordinalNumber, let day = token.value?.decimalValue, day <= 31 else { return false }
            return isMonth(after.dropFirst(min(2, after.prefix(while: isJoiner).count)).first)
                || isMonth(before.dropLast(min(2, before.reversed().prefix(while: isJoiner).count)).last)
        }
    }

    /// A line led by `*` or `x` alone keeps the converter, so the line is the leading-operator error (`x in EUR`, `* in km`).
    private static func isLeadingMultiplication(_ tokens: ArraySlice<Token>) -> Bool {
        let significant = tokens.filter { !$0.isWhitespace }
        return significant.count == 1 && significant[0].is(.operator, .multiplicationOperator)
    }

    private struct ScalarSets: Decodable {
        struct Set: Decodable { let scalars: [String: Description] }
        struct Description: Decodable { let symbol: String; let aliases: [String] }
        let sets: [Set]
    }

    private static let scalarSymbols = Set(StaticResources.decode(ScalarSets.self, "scalars").sets.flatMap(\.scalars.values).flatMap { [$0.symbol] + $0.aliases })

    private static let bareUnitTypes: TokenTypes = [.unit, .converter, .converterSymbol]

    /// A bare unit and the unit converting it are words before a number or after a count word (`kg g 5` = 5, `twice kg g` is none).
    /// Units opening a line or bracket before a converter into no unit nor converter word are words (`days in summer 2024`, `(kg lb in
    /// EST)%`; `kg lb in sci` = 2.2046226218 lb).
    private func demotingBareUnits(_ input: [Token]) -> [Token] {
        guard input.contains(where: { Self.bareUnitTypes.contains($0.type) }) else { return input }
        let converts = customization.featureFlags.converters
        // With converters off a converter symbol is a plain word to bare units (`5 + kg in g` = 5, `5 + abc in kg g` = Error:
        // incompatible units); it stays a symbol for the stages after.
        let tokens = converts ? input : input.map { $0.type == .converterSymbol ? $0.retyped(.wordComment, .notSpecified) : $0 }
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        let converterList = ConverterList.current(self)
        let (targetWords, converterWords) = converterWordSets(converterList)
        var result = tokens
        let dates = Self.isoDateNumbers(tokens)
        // The first position from which only words, date words and units follow, and the first token that is none of those,
        // a number or a bracket. A unit spelled across an operator counts as one.
        lazy var bounds = {
            var bounds = (wordsAndUnitsFrom: 0, firstOther: significant.count)
            for (position, index) in significant.enumerated() where !Self.wordLike.contains(tokens[index].type) {
                let token = tokens[index]
                let plain = Self.plainLineTypes.contains(token.type) && !Self.spansOperator(token.type == .converter ? token.children.first ?? token : token)
                if !plain || !Self.trailingRunTypes.contains(token.type) { bounds.wordsAndUnitsFrom = position + 1 }
                if !plain { bounds.firstOther = min(bounds.firstOther, position) }
            }
            return bounds
        }()
        /// Whether the converter word at `position` has a target after it.
        func targets(_ tokens: [Token], _ significant: [Int], _ position: Int) -> Bool {
            guard position + 1 < significant.count else { return false }
            let target = tokens[significant[position + 1]]
            return ConverterTarget.all.contains { $0.matches(target) } || targetWords.contains(target.stringValue.lowercased())
                || startsConverter(tokens, significant, at: position, converterList)
        }
        lazy var hasOperator = tokens.contains { $0.type == .operator || $0.children.first?.type == .operator }
        // The last token before `position` that is neither a unit nor a word, and where the run of units at `position` ends.
        var opener: Int?
        var runEnd = 0
        for (position, index) in significant.enumerated() {
            let token = tokens[index]
            let isUnit = Self.isUnit(token)
            defer { if !isUnit, !Self.wordLike.contains(token.type) { opener = index } }
            let previous = position > 0 ? tokens[significant[position - 1]] : nil
            let next = position + 1 < significant.count ? tokens[significant[position + 1]] : nil
            if isUnit, runEnd <= position { runEnd = significant[position...].firstIndex { !Self.isUnit(tokens[$0]) } ?? significant.count }
            let isInRun = isUnit && (runEnd > position + 1 || previous.map(Self.isUnit) == true)
            if token.type == .unit, token.value?.unitValue?.isCurrency == true, startsVariable(tokens[(index + 1)...]) {
                continue
            }
            // Two or more units after an operator, words between or not, are units and convert nothing (`5 - kg g` = Error: incompatible
            // units, `5 * kg g` = 5 kg, `5 + abc kg g`; not after `/`).
            if isInRun, let opener, tokens[opener].type == .operator,
               ![.divisionOperator, .rateFormingDivisionOperator, .reverseSubtractionOperator].contains(tokens[opener].subType) {
                result[index] = token.children.first { $0.type == .unit } ?? token
                continue
            }
            // So are two or more before a converter word with no target when the line has a sign or an operator, else they are words
            // (`foo kg km in -4` = -4 and `kg km in 4 + 1` = 5 keep the units; `foo kg km in 5` is words).
            if isInRun, opener == nil, runEnd < significant.count, tokens[significant[runEnd]].type == .converterSymbol, !targets(tokens, significant, runEnd) {
                let unit = token.children.first { $0.type == .unit } ?? token
                result[index] = hasOperator ? unit : unit.retyped(.wordComment, .notSpecified)
                continue
            }
            let beforePrevious = position > 1 ? tokens[significant[position - 2]] : nil
            // In the default view a converting unit glued to the number after it is a word, and the number with it (`5h m1` = 5 hours,
            // `5t g1#` = 5 t; `5h m 1` = 300 min); a clashing amount before it keeps the reading the unit gave it (`5 m h1` = 5 min).
            if !preservesAllTokenTypes, token.type == .converter, token.children.count == 1, token.children[0].type == .unit, let next,
               next.type == .number, next.range.location == token.range.upperBound {
                result[index] = token.children[0].retyped(.wordComment, .notSpecified)
                if let previous, previous.type == .unitExpression, let amount = previous.value?.unitExpressionValue, let unit = token.children[0].value?.unitValue {
                    result[significant[position - 1]].metadata = TokenMetadata(value: .unitExpression(UnitClash.reread(amount, into: unit)))
                }
                continue
            }
            // Bare units in a row before a word are words, with nothing or words before them (`kg g abc 5` = 5, `H K D 1.5k` = 1,500).
            // When only words and units follow, so are bare units at the line end after a word, and a date word counts as a word on
            // either side (`foo kg mo`, `time kg mo`, `today kg mo` = March 18, `5 foo kg mo`), unless an operator comes anywhere
            // on the line or a run unit is spelled across one (`today kg mo foo in g`, `a / b kg mo`, `today km/h min` keep the
            // units). So are bare units after a boolean unless a converter, `*` or `/` follows, or any operator but `&` follows two or
            // more (`true km`, `true EUR USD`, `true kg + 1` = 2, `true kg g & 2` = 2; `true kg / g`, `true kg g + 2` = Error:
            // incompatible units).
            if [.unit, .converter].contains(token.type), ![.unit, .converter, .converterSymbol].contains(next?.type) {
                let run = significant[..<position].reversed().prefix { [.unit, .converter].contains(tokens[$0].type) }
                // A bracket opening before them is a line start (`(kg g abc)`).
                let opener = position > run.count ? tokens[significant[position - run.count - 1]] : nil
                let startsRun = opener?.is(.bracket, .openBracket) ?? true
                let isWord = { (token: Token) in Self.wordLike.contains(token.type) }
                let isWordOrDate = { (token: Token) in isWord(token) || token.type == .dateWord }
                let afterWords = !run.isEmpty && (next.map(isWord) == true && (startsRun || opener.map(isWord) == true)
                    || (next.map(isWordOrDate) ?? (opener != nil)) && (opener.map(isWordOrDate) ?? true) && position >= bounds.wordsAndUnitsFrom && position < bounds.firstOther)
                if afterWords || opener?.type == .boolean && !(next.map { Self.keepsUnitsAfterBoolean(next: $0, isRun: !run.isEmpty) } ?? false),
                   (run + [index]).allSatisfy({ tokens[$0].type == .unit || tokens[$0].children.count == 1 && tokens[$0].children[0].type == .unit }) {
                    for unit in run + [index] { result[unit] = (tokens[unit].children.first ?? tokens[unit]).retyped(.wordComment, .notSpecified) }
                    continue
                }
            }
            // A unit the implicit converters kept beside one of another kind goes the same way (`ng yard 5` = 5).
            if token.type == .converter && token.children.count == 1 && token.children[0].type == .unit || token.type == .unit, let previous, previous.type == .unit,
               [.number, .numberWord].contains(next?.type) || beforePrevious?.type == .countWord,
               // A conversion target's unit then an ISO date convert on (`$50 in EUR USD 2025-03-03` = $44.00).
               !(position > 2 && beforePrevious?.type == .converterSymbol && next.map { dates.contains($0.range.location) } == true) {
                result[significant[position - 1]] = previous.retyped(.wordComment, .notSpecified)
                result[index] = (token.children.first ?? token).retyped(.wordComment, .notSpecified)
            } else if token.type == .unit, previous?.type == .countWord, next == nil {
                result[index] = token.retyped(.wordComment, .notSpecified)
            } else if token.is(.converterSymbol, .converterSymbolTo), next?.type == .unitExpression {
                // The per unit of a rate ends an operand too (`$15/hour to $20/hour` = $5.00/hour).
                let endsRate = previous?.type == .unit && beforePrevious?.is(.operator, .divisionOperator) == true
                let isOperator = endsRate || previous.map { Self.operandTypes.contains($0.type) || $0.is(.bracket, .closeBracket) } ?? false
                // Not before a converter (`kg to 3 kg dp` is none).
                if previous?.type == .unit, beforePrevious.map({ Self.wordLike.contains($0.type) }) ?? true, !startsConverter(tokens, significant, at: position, converterList) {
                    // A bare unit takes a year the dates stage reads out of the amount (`km to 1920 kg` = 1920); else it is a word
                    // (`km to 5 kg` = 5 kg).
                    if customization.featureFlags.calendarCalculations, let next, DateScanner.holdsYear(next) { continue }
                    result[significant[position - 1]] = tokens[significant[position - 1]].retyped(.wordComment, .notSpecified)
                }
                result[index] = isOperator ? token.retyped(.operator, .reverseSubtractionOperator) : token.retyped(.wordComment, .notSpecified)
            } else if token.type == .converterSymbol, next?.type == .unitExpression, !(previous.map { Self.convertibleTypes.contains($0.type) } ?? false) {
                result[index] = token.retyped(.wordComment, .notSpecified)
            } else if token.type == .unit, let previous, previous.type == .converterSymbol {
                let before = tokens[..<significant[position - 1]]
                // `time` right before the converter is a value only after an operator (`true + time in kg in g`, `time at Tokyo in g`
                // convert to none; `time in kg` is words). A bracket comment counts (`(note) in km` is an error).
                let isTimeValue = beforePrevious?.is(.dateWord, .dateWordTime) != true || before.contains { $0.type == .operator }
                if !before.contains(where: { Self.valueTypes.contains($0.type) || $0.is(.bracket, .closeBracket) || $0.type == .bracketComment || $0.type == .dateWord && (isTimeValue || $0.subType != .dateWordTime)
                    || $0.type == .wordComment && DateWords.current(customization).weekday($0.stringValue) != nil }), !holdsDatedMonth(before), !endsWithVariable(before),
                   !Self.isLeadingMultiplication(before) {
                    if next?.type == .converterSymbol, position + 2 < significant.count {
                        result[significant[position - 1]] = previous.retyped(.wordComment, .notSpecified)
                    } else {
                        result[index] = token.retyped(.wordComment, .notSpecified)
                    }
                }
            } else if token.type == .unit, let previous, previous.type == .dateWord, [.dateWordPm, .dateWordAm, .dateWordMidday, .dateWordMidnight].contains(previous.subType),
                      // Before `*` or `/` it stays a unit (`3pm kg * 2`, ko `3pm도 * 2`).
                      next?.type != .converterSymbol, !Self.isUnitOperator(next) {
                result[index] = token.retyped(.wordComment, .notSpecified)
            } else if token.type == .unit, let previous, [.wordComment, .unidentified].contains(previous.type), previous.range.upperBound == token.range.location, !wideCuts.contains(token.range.location),
                      // A glued month or weekday is identified apart, so the unit is read as after a spaced one (ko `Monday도 * 2`).
                      !isDateName(previous) {
                result[index] = token.retyped(.wordComment, .notSpecified)
            } else if token.type == .unit, let next, [.wordComment, .unidentified].contains(next.type), token.range.upperBound == next.range.location, !wideCuts.contains(next.range.location) {
                // A split suffix glued after it makes it a word too (ko `kg을`).
                result[index] = token.retyped(.wordComment, .notSpecified)
            } else if token.type == .unit, [.prepositionWord, .grammarPossessiveWord, .grammarSuffix].contains(previous?.type), next.map({ Self.wordLike.contains($0.type) }) ?? true {
                // After a preposition or particle at a line end or before words it is a word (`5 km x until m` = 5 km, ko `5 km x의의 m`).
                result[index] = token.retyped(.wordComment, .notSpecified)
            } else if token.type == .unit, position == 1, previous?.type == .operator, token.value?.unitValue?.isCurrency == true,
                      next?.type == .unitExpression, next?.value?.unitExpressionValue?.unit.isCurrency == true {
                // After a sign opening the line, a currency before a money amount stays a unit (`-EUR 9 USD 5`, `-euro cents5`; `-AUD 9 km` is a word).
                continue
            } else if token.type == .unit, previous?.type == .converter, previous?.converterIdentifier == .toUnit, castsValue(tokens[..<significant[position - 1]]) {
                continue
            } else if token.type == .unit, previous.map({ !converterWords.contains($0.stringValue.lowercased()) }) ?? true, !Self.endsRateTarget(significant[max(0, position - 3)..<position].map { tokens[$0] }),
                      Self.isStray(previous: previous, next: next) && (previous?.is(.bracket, .closeBracket) != true || Self.isWordList(bracketed: tokens[..<index])),
                      previous?.type != .unit, !startsConverter(tokens, significant, at: position + 1, converterList) {
                result[index] = token.retyped(.wordComment, .notSpecified)
            } else if token.type == .unit, Self.isBare(token, previous: previous, next: next) {
                result[index] = token.retyped(.wordComment, .notSpecified)
            } else if [.unit, .converter].contains(token.type), next?.type == .converterSymbol, !targets(tokens, significant, position + 1) {
                let run = significant[..<position].reversed().prefix { [.unit, .converter].contains(tokens[$0].type) }
                let opener = position > run.count ? tokens[significant[position - run.count - 1]] : nil
                // A lone unit after words, a date word or qualifier, or an operator is a word too (`foo kg in -4` = -4, `5 + kg in -4` = 1, `this
                // week in -4` with calendar calculations off); after `*` it stays a unit (`5 * kg in -4`), and so does a run (`foo kg km in -4`).
                let isLoneAfterWords = run.isEmpty && opener.map { Self.wordLike.contains($0.type) || [.dateWord, .dateQualifier].contains($0.type) || $0.type == .operator && !Self.isUnitOperator($0) } == true
                guard opener?.is(.bracket, .openBracket) ?? true || isLoneAfterWords else { continue }
                for unit in run + [index] {
                    result[unit] = (tokens[unit].children.first { $0.type == .unit } ?? tokens[unit]).retyped(.wordComment, .notSpecified)
                }
            }
        }
        let demoted = preservesAllTokenTypes ? Self.keepingUnits(tokens, result) : result
        return converts ? demoted : zip(input, demoted).map { $0.type == .converterSymbol ? $0 : $1 }
    }

    /// With every parsed type preserved, demotion leaves bare units alone (`km − 9,221` = incompatible units).
    private static func keepingUnits(_ tokens: [Token], _ result: [Token]) -> [Token] {
        zip(tokens, result).map { $0.type == .unit && $1.type == .wordComment ? $0 : $1 }
    }

    /// Whether a converter of the descriptions starts at `position`: a bare unit before it stays a unit (`kg to nearest 10` = 0 kg,
    /// `(kg rounded) + 1` = Error: incompatible units). Not for a time unit before a converter ending in a numeric date
    /// (`hours to nearest 1/4` = 0.25, `days to nearest 2/30`; `hours to nearest 1/40` = 0 hours, `hours to nearest 1/4 kg` = 0 hours/kg).
    private func startsConverter(_ tokens: [Token], _ significant: [Int], at position: Int, _ list: ConverterList) -> Bool {
        let flags = customization.featureFlags
        guard flags.converters, position < significant.count else { return false }
        let disabled = flags.disabledConverters ?? []
        let first = tokens[significant[position]]
        let isTimeUnit = position > 0 && tokens[significant[position - 1]].value?.unitValue?.unitType == .duration
        return list.containsDescribed(startingWith: first.stringValue.lowercased(), first.type) { prototype in
            let elements = prototype.elements
            guard position + elements.count <= significant.count, !disabled.contains(prototype.identifier) else { return false }
            let matches = elements.indices.allSatisfy { offset in
                let token = tokens[significant[position + offset]]
                return elements[offset].matches(token, lowercased: token.stringValue.lowercased())
            }
            return matches && !(isTimeUnit && endsInNumericDate(tokens, significant, at: position + elements.count - 1))
        }
    }

    /// A glued `n/m` from the number at `position` that the dates stage reads as a yearless date, with no unit or number after it.
    private func endsInNumericDate(_ tokens: [Token], _ significant: [Int], at position: Int) -> Bool {
        guard position + 2 < significant.count else { return false }
        let (numerator, slash, denominator) = (tokens[significant[position]], tokens[significant[position + 1]], tokens[significant[position + 2]])
        guard slash.is(.operator, .divisionOperator), slash.stringValue == "/", numerator.range.upperBound == slash.range.location,
              slash.range.upperBound == denominator.range.location, numerator.type == .number, denominator.type == .number,
              let first = Int(numerator.stringValue), let second = Int(denominator.stringValue) else { return false }
        if position + 3 < significant.count, [.unit, .unitExpression, .number].contains(tokens[significant[position + 3]].type) { return false }
        return DateEnvironment(customization: customization, now: customization.clock()).yearlessDate(first, second) != nil
    }

    /// Each entry keeps its ConverterList alive, so the ObjectIdentifier in its key is never reused.
    private static let converterWords = Mutex(LRUCache<ObjectIdentifier, (list: ConverterList, targets: Set<String>, units: Set<String>)>(capacity: FunctionList.compileCacheCapacity))

    private func converterWordSets(_ list: ConverterList) -> (targets: Set<String>, units: Set<String>) {
        if let entry = Self.converterWords.withLock({ $0[ObjectIdentifier(list)] }) { return (entry.targets, entry.units) }
        let described = list.described
        let targets = Set(described.compactMap { prototype -> String? in
            guard prototype.elements.count > 1, case .type(.converterSymbol) = prototype.elements[0], case .literal(let word) = prototype.elements[1] else { return nil }
            return word
        })
        let units = Set(described.flatMap { prototype in
            zip(prototype.elements, prototype.elements.dropFirst()).compactMap { element, next -> String? in
                guard case .literal(let word) = element, case .type(.unit) = next else { return nil }
                return word
            }
        })
        _ = Self.converterWords.withLock { $0.insert((list, targets, units), for: ObjectIdentifier(list)) }
        return (targets, units)
    }

    /// A unit is a word alone in brackets (`(km)`, `(EUR)`) and, unless it is a currency, before a plain number (`kg 5` = 5,
    /// but `5 * km 3` = 5 km).
    private static func isUnitOperator(_ token: Token?) -> Bool {
        token.map { $0.type == .operator && unitOperators.contains($0.subType) } ?? false
    }

    private func isDateName(_ token: Token) -> Bool {
        let words = DateWords.current(customization)
        return words.month(token.stringValue) != nil || words.weekday(token.stringValue) != nil
    }

    /// A bare unit, or one an implicit converter holds.
    private static func isUnit(_ token: Token) -> Bool {
        token.type == .unit || token.type == .converter && token.children.count == 1 && token.children[0].type == .unit
    }

    private static func isBare(_ token: Token, previous: Token?, next: Token?) -> Bool {
        if previous?.is(.bracket, .openBracket) == true, next?.is(.bracket, .closeBracket) == true { return true }
        guard token.value?.unitValue?.isCurrency == false, let next, [.number, .numberWord].contains(next.type) else { return false }
        return previous.map { $0.type != .operator || !unitOperators.contains($0.subType) } ?? true
    }

    /// `in km + h`: the second unit of a rate target after any operator stays a unit.
    private static func endsRateTarget(_ before: [Token]) -> Bool {
        guard before.count >= 3 else { return false }
        let tail = Array(before.suffix(3))
        return tail[0].type == .converterSymbol && tail[1].type == .unit && tail[2].type == .operator
    }

    private static func isStray(previous: Token?, next: Token?) -> Bool {
        let operators = [previous, next].compactMap { $0?.type == .operator ? $0?.subType : nil }
        guard operators.isEmpty else { return next?.type != .converterSymbol && !operators.contains(where: unitOperators.contains) }
        // A date qualifier before it, left as a word, counts as one (`this kg`, `this week` with calendar calculations off); one
        // after it opens a date (`kg next week` keeps the unit, so the date is not read).
        return next?.type != .converterSymbol && ([previous, next].contains { $0.map { wordLike.contains($0.type) || $0.is(.dateWord, .dateWordTime) } == true }
            || previous?.type == .dateQualifier
            || [.prepositionWord, .grammarPossessiveWord].contains(next?.type))
    }

    /// Tokens that give a converter something to convert; with none before it, its unit is a word (`time in EUR`). Date words
    /// but `time` count too (`now in mi`), and weekday words (`friday in km` is nothing).
    private static let valueTypes: TokenTypes = [
        .number, .numberWord, .constantWord, .unit, .unitExpression, .compoundUnitExpression, .variable, .boolean, .fraction, .percentageSymbol, .percentageWord,
        .datestamp, .unixTimestamp, .iso8601, .timespan, .datespan, .specialDay, .pitch, .degreesMinutesSeconds,
    ]

    /// What `in` or `as` converts into an amount (`$11 in EUR 23` = €0.43); after a plain number or a bracket it is a word (`5 in €23` =
    /// €23, `($10) in EUR 2` = €2.00).
    private static let convertibleTypes: TokenTypes = [.unitExpression, .compoundUnitExpression, .unit, .converter, .variable, .degreesMinutesSeconds]

    private static let wordLike: TokenTypes = [.wordComment, .unidentified, .comma, .dot, .label, .conjunctionWord, .grammarArticleWord]

    /// Whether a unit's text holds an operator the lexer splits off (`km/h`, `m^2`, `m²`, `miles per hour`). A bare run holding one stays
    /// units.
    private static func spansOperator(_ unit: Token) -> Bool {
        let text = unit.stringValue
        var nonASCII = false, spaced = false
        for byte in text.utf8 {
            if byte == UInt8(ascii: "/") || byte == UInt8(ascii: "^") || byte == UInt8(ascii: "*") { return true }
            nonASCII = nonASCII || byte >= 0x80
            spaced = spaced || byte == UInt8(ascii: " ")
        }
        return nonASCII && text.unicodeScalars.contains { operatorScalars.contains($0) } || spaced && text.split(separator: " ").contains { $0.lowercased() == "per" }
    }

    private static let operatorScalars = Set("·×⁻⁰¹²³⁴⁵⁶⁷⁸⁹".unicodeScalars)
    private static let trailingRunTypes = TokenTypes(.dateWord, .unit, .converter)
    private static let plainLineTypes = TokenTypes(.dateWord, .unit, .converter, .number, .bracket)

    /// Word tokens, glued runs (`A$`), phrases (`pound sterling`) and the word or cluster halves of a glued amount
    /// (`EUR10`, `10EUR`) that name a unit. `unitWord` names only catalogue words and symbols.
    private func recognizingUnits(_ tokens: [Token], unitWord: (String) -> RaqamUnit?) -> [Token] {
        let catalogue = CurrencyCatalogue.current(customization)
        let unitFirstWords = UnitList.current(customization).firstWords
        let firstWords = { (word: String) in unitFirstWords.contains(word) || catalogue.firstWords.contains(word) }
        guard Self.mayHoldUnitWords(tokens, firstWords, catalogue) else { return tokens }
        var result = TokenRewrite(tokens)
        var last: (word: String, unit: Token)?
        var index = 0
        while index < tokens.count {
            if let (end, unit) = unitRun(tokens, from: index, firstWords, catalogue, unitWord) {
                result.append(unitToken(Array(tokens[index...end]), unit))
                index = end + 1
                continue
            }
            if let (end, split) = clusterPhrase(tokens, from: index, firstWords, catalogue, unitWord) {
                result.append(contentsOf: split)
                index = end + 1
                continue
            }
            let token = tokens[index]
            if Self.wordTypes.contains(token.type), let last, last.word == token.stringValue {
                result.append(Token(type: .unit, subType: .notSpecified, stringValue: source.string(token.range), range: token.range, subtokens: nil, metadataOf: last.unit))
            } else if Self.wordTypes.contains(token.type), let unit = unitWord(token.stringValue) {
                let made = unitToken([token], unit)
                last = (token.stringValue, made)
                result.append(made)
            } else if let split = gluedAmount(token, longest: catalogue.longestGlued, unitWord) {
                result.append(contentsOf: split)
            } else {
                result.keep(index)
            }
            index += 1
        }
        return result.tokens
    }

    private static let wordTypes: TokenTypes = [.wordComment, .unidentified]

    /// Whether `recognizingUnits` can change the tokens: a number cluster, a run start that is a first word, or a word that is
    /// a catalogue word or symbol or holds an ASCII digit (a glued amount).
    private static func mayHoldUnitWords(_ tokens: [Token], _ firstWords: (String) -> Bool, _ catalogue: CurrencyCatalogue) -> Bool {
        var known: [String: (first: Bool, word: Bool)] = [:]
        for token in tokens where !token.isWhitespace {
            if token.type == .numberCluster { return true }
            let starts = runStarts.contains(token.type) && token.subtokens == nil, isWord = token.type == .wordComment || token.type == .unidentified
            guard starts || isWord else { continue }
            let text = token.stringValue
            let facts = known[text] ?? (firstWords(text) || firstWords(text.lowercased()),
                                        catalogue.match(text) != nil || text.utf8.contains { (0x30...0x39).contains($0) })
            known[text] = facts
            if starts && facts.first || isWord && facts.word { return true }
        }
        return false
    }

    func unitToken(_ parts: [Token], _ unit: RaqamUnit) -> Token {
        source.token(.unit, spanning: parts, keepChildren: false, metadata: TokenMetadata(value: .unit(unit)))
    }

    /// From a token of a dispatch type whose text, or lowercased text, is a first word of a multi-lexeme unit name, the runs over the
    /// following run-type tokens (whitespace stays inside, at most four steps) are tried longest first as one unit name. So `m` `s` = `ms`
    /// and `m` `in` = `min`, while `k` `m`, `k` `g` and `l` `b` stay apart (`k`, `l` are no first words); `australian dollar`; `A` `$`. A
    /// run that starts with an article is a word, never a table symbol (`A$5` is AUD in en, `A` and $5 in fr).
    private func unitRun(_ tokens: [Token], from index: Int, _ firstWords: (String) -> Bool, _ catalogue: CurrencyCatalogue, _ unitWord: (String) -> RaqamUnit?) -> (Int, RaqamUnit)? {
        let start = tokens[index]
        guard Self.runStarts.contains(start.type), start.subtokens == nil,
              firstWords(start.stringValue) || firstWords(start.stringValue.lowercased()) else { return nil }
        var ends: [Int] = []
        var last = index
        while ends.count < Self.runSteps {
            var next = last + 1
            while next < tokens.count, tokens[next].isWhitespace { next += 1 }
            guard next < tokens.count, Self.runParts.contains(tokens[next].type), tokens[next].subtokens == nil else { break }
            ends.append(next)
            last = next
        }
        for end in ends.reversed() {
            let text = tokens[index...end].map(\.stringValue).joined()
            if start.type == .grammarArticleWord, catalogue.match(text)?.form == .symbol { continue }
            if let unit = unitWord(text) { return (end, unit) }
        }
        return nil
    }

    /// The token types a run starts on, and those it runs over.
    private static let runStarts = TokenTypes(.wordComment, .unidentified, .timezone, .ordinalSuffix, .converterSymbol, .grammarArticleWord, .operator, .statisticType)
    private static let runParts: TokenTypes = [.wordComment, .unidentified, .operator, .number, .converterSymbol, .statisticType, .prepositionWord, .grammarPossessiveWord, .ordinalSuffix, .periodicity]
    private static let runSteps = 4

    /// A number glued to the first word of a phrase (`80000mexican pesos`); only the run's reach is copied, so long lines stay linear.
    private func clusterPhrase(_ tokens: [Token], from index: Int, _ firstWords: (String) -> Bool, _ catalogue: CurrencyCatalogue, _ unitWord: (String) -> RaqamUnit?) -> (Int, [Token])? {
        let token = tokens[index]
        guard token.is(.numberCluster, .numberHeadCluster), token.children.count == 2, Self.wordTypes.contains(token.children[1].type) else { return nil }
        let words = [token.children[1]] + tokens[(index + 1)..<min(tokens.count, index + 1 + (Self.runSteps + 1) * 2)]
        guard let (end, unit) = unitRun(words, from: 0, firstWords, catalogue, unitWord) else { return nil }
        return (index + end, [token.children[0], unitToken(Array(words[...end]), unit)])
    }

    /// `EUR10` and `$AUD1,000` split into a unit and a number; a number cluster `10EUR` or `10EUR5` splits after its number.
    /// The unit part is at most `longest` UTF-16 units, which keeps long digit runs linear.
    private func gluedAmount(_ token: Token, longest: Int, _ unitWord: (String) -> RaqamUnit?) -> [Token]? {
        if token.is(.numberCluster, .numberHeadCluster), token.children.count == 2, let rest = token.children.last {
            if let unit = unitWord(rest.stringValue) { return [token.children[0], unitToken([rest], unit)] }
            if let split = unitBeforeSymbol(token.children[0], rest, unitWord) ?? scaledAmount(token.children[0], rest, unitWord) { return split }
            return gluedAmount(rest, longest: longest, unitWord).map { [token.children[0]] + $0 }
        }
        // Both splits below need an ASCII digit in the word.
        guard Self.wordTypes.contains(token.type), token.subtokens == nil, token.stringValue.utf8.contains(where: { (0x30...0x39).contains($0) }) else { return nil }
        let text = token.stringValue
        var splits: [(String.Index, Int)] = []
        var length = 0
        for split in text.indices.dropFirst() {
            length += text[text.index(before: split)].utf16.count
            guard length <= longest else { break }
            if text[split].isASCIIDigit { splits.append((split, length)) }
        }
        for (split, length) in splits.reversed() {
            guard let unit = unitWord(String(text[..<split])) else { continue }
            let word = Token(type: .unit, stringValue: String(text[..<split]), range: Token.Range(location: token.range.location, length: length), metadata: TokenMetadata(value: .unit(unit)))
            if let number = number(String(text[split...]), at: token.range.location + length), !Self.rejectsScalar(number) { return [word, number] }
            let tail = Lexer.tokens(relexing(String(text[split...]))).map { $0.shifted(by: token.range.location + length) }
            if tail.count == 2, tail[0].is(.number, .decimalNumber), Self.isTimesSign(tail[1]) { return [word] + tail }
        }
        return trailingLetter(token, unitWord)
    }

    private static func isTimesSign(_ token: Token) -> Bool {
        token.is(.operator, .multiplicationOperator) && token.stringValue.lowercased() == "x"
    }

    /// Money whose number a glued `x` makes a multiplier is no amount: the currency is a word (`$5x` = 5x, `USD5x + 1` = 6x;
    /// `$5x3` = $15.00). After a converter word the currency stays the target (`100 USD in EUR 2x` = €90.00).
    func moneyBeforeMultipliers(_ tokens: [Token]) -> [Token] {
        tokens.splicing { index, token in
            guard token.type == .unitExpression, token.value?.unitExpressionValue?.unit.isCurrency == true, let number = token.children.last, number.type == .number,
                  index + 1 < tokens.count, Self.isTimesSign(tokens[index + 1]), tokens[index + 1].range.location == token.range.upperBound else { return nil }
            let next = tokens[(index + 2)...].first { !$0.isWhitespace }
            guard next == nil || next?.type == .operator && !Self.isTimesSign(next!) else { return nil }
            if tokens[..<index].last(where: { !$0.isWhitespace })?.type == .converterSymbol { return token.children }
            return token.children.map { $0.type == .unit ? $0.retyped(.wordComment, .notSpecified) : $0 }
        }
    }

    /// A letter that is a unit as well as a scalar keeps the unit before a currency symbol (`5m$` = 5 m, `5m$5` = $5.00,
    /// `5B€` = 5 B; `5mUSD` = $5M, `5k$` = $5,000).
    private func unitBeforeSymbol(_ head: Token, _ rest: Token, _ unitWord: (String) -> RaqamUnit?) -> [Token]? {
        guard let letter = rest.stringValue.first, ["B", "m", "t"].contains(letter), vocabulary.scalars[String(letter)] == nil,
              let symbol = rest.stringValue.dropFirst().first, !symbol.isLetter, let currency = unitWord(String(rest.stringValue.dropFirst())),
              let unit = UnitList.current(customization).unit(String(letter)) else { return nil }
        let length = String(letter).utf16.count
        let letterToken = Token(type: rest.type, stringValue: String(letter), range: Token.Range(location: rest.range.location, length: length))
        let symbolToken = Token(type: rest.type, stringValue: String(rest.stringValue.dropFirst()), range: Token.Range(location: rest.range.location + length, length: rest.range.length - length))
        return [head, unitToken([letterToken], unit), unitToken([symbolToken], currency)]
    }

    /// The text as one number token placed at `location`, or nil when it lexes as anything else.
    func number(_ text: String, at location: Int) -> Token? {
        let lexed = Lexer.tokens(relexing(text))
        guard lexed.count == 1, lexed[0].type == .number, lexed[0].range.length == text.utf16.count else { return nil }
        return lexed[0].shifted(by: location)
    }
}

extension Token {
    func shifted(by offset: Int) -> Token {
        Token(type: type, subType: subType, stringValue: stringValue, range: Range(location: range.location + offset, length: range.length),
              subtokens: subtokens.map { TokenList(tokens: $0.tokens.map { $0.shifted(by: offset) }) }, metadataOf: self)
    }
}

extension RaqamUnit {
    static func currency(_ identifier: UnitIdentifier, factor: Decimal) -> RaqamUnit {
        RaqamUnit(identifier: identifier, symbol: identifier.currencySymbol, converter: RaqamUnitConverterLinear(coefficient: factor))
    }
}
