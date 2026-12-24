import Foundation

/// Joins `unit` tokens with adjacent amounts, in this order: unit glued before a number (`10 $10` is 10 and $10), number then spaced unit
/// (`10 EUR 5`), unit then spaced number (`10$ 5` is 10 and $ 5), number glued before a unit. Every join and later rewrite needs a number,
/// a number word or an amount.
extension ParseContext {
    func unitExpressions(_ tokens: [Token]) -> [Token] {
        guard TokenTypes(tokens).containsAny(of: TokenTypes(.number, .numberWord, .unitExpression)) else { return tokens }
        let fractions = mixedFractionNumbers(tokens)
        let dates = Self.isoDateNumbers(tokens)
        let joined = [(true, false), (false, true), (true, true), (false, false)].reduce(tokens) { tokens, pass in
            joining(tokens, prefix: pass.0, spaced: pass.1, fractions: fractions, dates: dates)
        }
        return adoptingUnits(prefixingSymbols(replacingSymbols(sterling(demotingFractionNeighbours(Self.demotingDateNeighbours(joined, dates), fractions)))))
    }

    /// A currency beside a `YYYY-MM-DD` is a word unless a converter takes it (`EUR 2025-03-03` and `2025-03-03$` are the date).
    private static func demotingDateNeighbours(_ tokens: [Token], _ dates: Set<Int>) -> [Token] {
        guard !dates.isEmpty else { return tokens }
        let isDate = { (index: Int) in tokens.indices.contains(index) && tokens[index].type == .number && dates.contains(tokens[index].range.location) }
        return tokens.replacing { index, token in
            guard token.type == .unit, token.value?.unitValue?.isCurrency == true else { return nil }
            let before = tokens[..<index].last { !$0.isWhitespace }
            let next = index + 1 < tokens.count && tokens[index + 1].isWhitespace ? index + 2 : index + 1
            let previous = index > 0 && tokens[index - 1].isWhitespace ? index - 2 : index - 1
            // After the date a converter keeps it a bare unit (`2025-03-03 USD in EUR` = €0.90, `2025-03-03 USD in hex` is none).
            let after = tokens[(index + 1)...].first { !$0.isWhitespace }
            guard isDate(next) || isDate(previous), before?.type != .converterSymbol, !(isDate(previous) && after?.type == .converterSymbol) else { return nil }
            // Before the date, after a money amount or a percentage it stays a unit (`$50 EUR 2025-03-03` groups,
            // `5 USD EUR 2025-03-03` = -€1.50, `50% EUR 2025-03-03` = -550%); after a word, an operator or `5 km` it is a word.
            if isDate(next), !isDate(previous), let before, keepsUnitBeforeDate(after: before) || Self.isConverterTarget(before, tokens[..<index]) { return nil }
            return token.retyped(.wordComment, .notSpecified)
        }
    }

    /// A currency right after `in`, `to` or `as` (`EUR` in `$50 in EUR USD 2025-03-03`).
    private static func isConverterTarget(_ before: Token, _ head: ArraySlice<Token>) -> Bool {
        guard before.type == .unit, before.value?.unitValue?.isCurrency == true, let at = head.lastIndex(where: { !$0.isWhitespace }) else { return false }
        return head[..<at].last { !$0.isWhitespace }?.type == .converterSymbol
    }

    private static func keepsUnitBeforeDate(after before: Token) -> Bool {
        switch before.type {
        case .unitExpression: before.value?.unitValue?.isCurrency == true || before.children.contains { $0.type == .unit && $0.value?.unitValue?.isCurrency == true }
        case .percentageSymbol, .percentage: true
        default: false
        }
    }

    private func joining(_ tokens: [Token], prefix: Bool, spaced: Bool, fractions: Set<Int>, dates: Set<Int>) -> [Token] {
        let width = spaced ? 3 : 2
        var result = TokenRewrite(tokens)
        var index = 0
        while index < tokens.count {
            if index + width <= tokens.count, tokens[prefix ? index : index + width - 1].type == .unit {
                let (first, last) = (tokens[index], tokens[index + width - 1])
                let (unit, amount) = prefix ? (first, last) : (last, first)
                let isJoined = spaced ? tokens[index + 1].isWhitespace : first.range.upperBound == tokens[index + 1].range.location
                // A spaced currency after a variable converts it, so the number after stays apart (`qty = 3`: `qty USD 5` = $3.00).
                let isFree = (!prefix && spaced || !fractions.contains(amount.range.location)) && !(dates.contains(amount.range.location) && unit.value?.unitValue?.isCurrency == true)
                    && !(prefix && spaced && (result.built.last { !$0.isWhitespace }?.type == .variable || endsWithVariable(result.built)))
                let startsAmount = !prefix && index + width < tokens.count && gluesNumberVariable(unit, tokens[index + width])
                if isJoined, isFree, !startsAmount, unit.type == .unit, !prefix || unit.value?.unitValue?.isCurrency == true, Self.isAmount(amount), let expression = unitExpression(Array(tokens[index..<(index + width)]), unit: unit, amount: amount, prefix: prefix) {
                    result.append(contentsOf: !prefix && spaced ? mixedFraction(&result, expression) : [expression])
                    index += width
                    continue
                }
            }
            result.keep(index)
            index += 1
        }
        return result.tokens
    }

    /// A currency glued before a number variable is its amount, not the unit of a number before it (`x = 4`: `5 $x` = $4 as
    /// 5 and `$x`); before a money variable it stays the number's unit (`y = $2`: `5 $y` = $10).
    private func gluesNumberVariable(_ unit: Token, _ next: Token) -> Bool {
        guard unit.value?.unitValue?.isCurrency == true, unit.range.upperBound == next.range.location,
              let variable = variables.allVariables().first(where: { $0.name == next.stringValue }) else { return false }
        return OperandKind(variable.definition ?? .none) != .currency
    }

    private static func isAmount(_ token: Token) -> Bool {
        token.type == .number || token.type == .numberWord
    }

    private func unitExpression(_ window: [Token], unit: Token, amount: Token, prefix: Bool) -> Token? {
        guard case .unit(let scUnit)? = unit.value, let value = TokenEvaluator.numberValue(amount)?.decimalValue else { return nil }
        let number = amount.type == .numberWord ? amount.retyped(.number) : amount
        let isSigned = prefix && number.children.first?.type == .operator
        let children = window.flatMap { $0.range == amount.range ? (isSigned ? number.children : [number]) : [$0] }
        return source.token(.unitExpression, spanning: children, metadata: TokenMetadata(value: .unitExpression(UnitExpression(value: value, unit: scUnit, prefersCompoundUnitFormatting: true))))
    }

    /// A currency amount whose unit is a one-character symbol takes a spaced currency unit left after it, which
    /// replaces the symbol: `$5 EUR` = €5, `5 $ EUR` = €5, `$5 € 3` = $5 and € 3; `US$5 EUR` and `EUR10 USD` keep their unit.
    private func replacingSymbols(_ tokens: [Token]) -> [Token] {
        var result = TokenRewrite(tokens)
        for (index, token) in tokens.enumerated() {
            if let unit = Self.currencyUnit(token), let pair = Self.spacedPair(result.built), Self.hasSymbol(pair[0]) {
                let amount = nested(pair + [token], amount: pair[0], unit: unit)
                result.removeLast(2)
                result.append(amount)
                continue
            }
            result.keep(index)
        }
        return result.tokens
    }

    /// `pound` after a money amount, or before a symbol amount, is sterling (`€389 pound` = £389.00, `5 EUR pound` = £4.44,
    /// `pound $5` = £5.00 as `GBP $5`, `2 pound $5` = £7.00 as `2 GBP $5`).
    private func sterling(_ tokens: [Token]) -> [Token] {
        var result = tokens
        for index in tokens.indices {
            let token = tokens[index]
            let afterMoney = index >= 2 && tokens[index - 1].isWhitespace && tokens[index - 2].type == .unitExpression
                && tokens[index - 2].value?.unitExpressionValue?.unit.isCurrency == true
            let beforeSymbol = index + 2 < tokens.count && tokens[index + 1].isWhitespace && Self.hasSymbol(tokens[index + 2])
            if token.type == .unitExpression, beforeSymbol, let word = token.children.last, Self.isPoundWord(word),
               let amount = token.value?.unitExpressionValue, let sterling = sterlingUnit() {
                var unit = word
                unit.metadata = TokenMetadata(value: .unit(sterling))
                result[index] = token.retyped(.unitExpression, children: token.children.dropLast() + [unit])
                result[index].metadata = TokenMetadata(value: .unitExpression(UnitExpression(value: amount.value, unit: sterling)))
                continue
            }
            guard token.type == .unit, Self.isPoundWord(token), afterMoney || beforeSymbol, let sterling = sterlingUnit() else { continue }
            result[index].metadata = TokenMetadata(value: .unit(sterling))
        }
        return result
    }

    private static func isPoundWord(_ token: Token) -> Bool {
        token.type == .unit && token.value?.unitValue?.identifier == .pounds && ["pound", "pounds"].contains(token.stringValue.lowercased())
    }

    private func sterlingUnit() -> RaqamUnit? {
        guard let match = CurrencyCatalogue.current(customization).match("pound sterling"),
              let factor = CurrencyRates(customization: customization).factor(match.identifier, form: match.form) else { return nil }
        return RaqamUnit.currency(match.identifier, factor: factor)
    }

    /// The same before the amount: `CAD $100` = C$100, `AUD 9 $` = A$9, `€ $5` = €5; `CAD S$100` keeps S$.
    private func prefixingSymbols(_ tokens: [Token]) -> [Token] {
        var result = TokenRewrite(tokens)
        for (index, token) in tokens.enumerated() {
            if Self.hasSymbol(token), let pair = Self.spacedPair(result.built), let unit = Self.currencyUnit(pair[0]) {
                let amount = nested(pair + [token], amount: token, unit: unit)
                result.removeLast(2)
                result.append(amount)
                continue
            }
            result.keep(index)
        }
        return result.tokens
    }

    /// An amount ending in a currency code, word or longer symbol gives its unit to a spaced `$3`-style amount after it:
    /// `5 EUR $3` = €8, `5 A$ $3` = A$8, but `5 € $3`, `USD5 €3`, `5 EUR $ 3` and `5 EUR 3$` keep the symbol. The other
    /// way round, an amount with a spaced one-character symbol takes the unit of a spaced amount led by a code, word or
    /// longer symbol: `5 $ EUR 3` = €8, `5 $ A$ 3` = A$8, but `5 $ € 3` and `5 $ EUR3` keep theirs.
    private func adoptingUnits(_ tokens: [Token]) -> [Token] {
        var result = tokens
        for index in tokens.indices.dropFirst(2) where tokens[index - 1].isWhitespace && Self.hasSymbol(tokens[index]) && tokens[index].children.first?.type == .unit {
            guard tokens[index - 2].type == .unitExpression, let last = tokens[index - 2].children.last, let unit = Self.currencyUnit(last), last.stringValue.count > 1,
                  let amount = tokens[index].value?.unitExpressionValue, !tokens[index].children.contains(where: \.isWhitespace) else { continue }
            result[index].metadata?.value = .unitExpression(UnitExpression(value: amount.value, unit: unit, prefersCompoundUnitFormatting: true))
        }
        for index in tokens.indices.dropFirst(2) where tokens[index - 1].isWhitespace && tokens[index - 2].type == .unitExpression && tokens[index].type == .unitExpression {
            let symbolAmount = tokens[index - 2].children, next = tokens[index].children
            guard symbolAmount.count == 3, symbolAmount[1].isWhitespace, Self.currencyUnit(symbolAmount[2]) != nil, symbolAmount[2].stringValue.count == 1,
                  next.count == 3, next[1].isWhitespace, let unit = Self.currencyUnit(next[0]), next[0].stringValue.count > 1,
                  let amount = tokens[index - 2].value?.unitExpressionValue else { continue }
            result[index - 2].metadata?.value = .unitExpression(UnitExpression(value: amount.value, unit: unit, prefersCompoundUnitFormatting: true))
        }
        return result
    }

    /// The last two tokens when the second is whitespace.
    private static func spacedPair(_ tokens: ArraySlice<Token>) -> [Token]? {
        guard tokens.count >= 2, tokens[tokens.endIndex - 1].isWhitespace else { return nil }
        return Array(tokens.suffix(2))
    }

    private func nested(_ children: [Token], amount: Token, unit: RaqamUnit) -> Token {
        let value = amount.value?.unitExpressionValue?.value ?? 0
        return source.token(.unitExpression, spanning: children, metadata: TokenMetadata(value: .unitExpression(UnitExpression(value: value, unit: unit, prefersCompoundUnitFormatting: true))))
    }

    private static func currencyUnit(_ token: Token) -> RaqamUnit? {
        guard token.type == .unit, case .unit(let unit)? = token.value, unit.isCurrency else { return nil }
        return unit
    }

    /// Whether the amount's own unit, first or last child, is a one-character currency symbol (`$5`, `5 €`, `R5` in en_ZA).
    private static func hasSymbol(_ token: Token) -> Bool {
        guard token.type == .unitExpression, let symbol = [token.children.first, token.children.last].compactMap({ $0 }).first(where: { $0.type == .unit }) else { return false }
        return symbol.stringValue.count == 1 && currencyUnit(symbol) != nil
    }

    /// The whole number and denominator of a mixed fraction (`1 1/2`) take no glued or leading unit; only a spaced
    /// unit after it joins (`1 1/2 $`). A unit left beside a bare mixed fraction is a word: `$1 1/2` = 1.5.
    /// The numbers of a valid `YYYY-MM-DD` from 1900 to 3000: a currency beside one takes no number of it, so the date stays
    /// (`$50 to EUR 2025-03-03`, `EUR 2025-03-03` and `2025-03-03 EUR` are dates; `EUR 2025-02-30` is €2,025 and two numbers,
    /// `EUR 0001-01-01` is -€1.00 and `EUR 9999-12-31` €9,956.00).
    static func isoDateNumbers(_ tokens: [Token]) -> Set<Int> {
        var numbers: Set<Int> = []
        for index in tokens.indices.dropLast(4) where tokens[index + 1].is(.operator, .subtractionOperator) && tokens[index + 3].is(.operator, .subtractionOperator) {
            let run = Array(tokens[index...(index + 4)])
            let digits = [4, 2, 2]
            guard zip(run, run.dropFirst()).allSatisfy({ $0.range.upperBound == $1.range.location }),
                  run[1].is(.operator, .subtractionOperator), run[3].is(.operator, .subtractionOperator),
                  zip([run[0], run[2], leadingNumber(run[4])], digits).allSatisfy({ $0.type == .number && $0.stringValue.count == $1 && $0.stringValue.allSatisfy(\.isASCIIDigit) }),
                  let year = Int(run[0].stringValue), (1900...3000).contains(year), let month = Int(run[2].stringValue), let day = Int(leadingNumber(run[4]).stringValue),
                  DateComponents(calendar: Calendar(identifier: .gregorian), year: year, month: month, day: day).isValidDate else { continue }
            numbers.formUnion([run[0].range.location, run[2].range.location, run[4].range.location])
        }
        return numbers
    }

    /// The day of `2025-03-03T10:00` lexes inside the label `03T10:`.
    private static func leadingNumber(_ token: Token) -> Token {
        [.label, .numberCluster].contains(token.type) ? token.children.first.map(leadingNumber) ?? token : token
    }

    private func mixedFractionNumbers(_ tokens: [Token]) -> Set<Int> {
        var numbers: Set<Int> = []
        for index in tokens.indices.dropLast(4) {
            let (whole, space, numerator, slash, denominator) = (tokens[index], tokens[index + 1], tokens[index + 2], tokens[index + 3], tokens[index + 4])
            guard whole.type == .number, space.isWhitespace, numerator.type == .number, denominator.type == .number, slash.is(.operator, .divisionOperator),
                  slash.stringValue == "/", numerator.range.upperBound == slash.range.location, slash.range.upperBound == denominator.range.location else { continue }
            numbers.formUnion([whole.range.location, denominator.range.location])
        }
        return numbers
    }

    private func demotingFractionNeighbours(_ tokens: [Token], _ fractions: Set<Int>) -> [Token] {
        let isFraction = { (index: Int) in tokens.indices.contains(index) && tokens[index].type == .number && fractions.contains(tokens[index].range.location) }
        var result = TokenRewrite(tokens)
        for (index, token) in tokens.enumerated() {
            guard token.type == .unit else {
                result.keep(index)
                continue
            }
            let next = index + 1 < tokens.count && tokens[index + 1].isWhitespace ? index + 2 : index + 1
            let isGlued = isFraction(index - 1) && tokens[index - 1].range.upperBound == token.range.location
            if isGlued, case let following = Array(tokens[(index + 1)...].lazy.filter { !$0.isWhitespace }.prefix(2)), following.map(\.type) == [.converterSymbol, .unit] || following.first.map(Self.isScaling) == true, let amount = gluedMixedFraction(Array(result.built.suffix(5)), token) {
                result.removeLast(5)
                result.append(amount)
            } else if isFraction(next) || isGlued {
                result.append(token.retyped(.wordComment, .notSpecified))
            } else {
                result.keep(index)
            }
        }
        return result.tokens
    }

    /// A unit glued to a mixed fraction before a converter into a unit or a product or quotient makes it one amount
    /// (`1 1/2kg in g` = 1,500 g, `1 1/2kg * 2` = 3 kg, `1 1/2kg per 2` = 0.75 kg; `2 3/8KB as nibbles` = 2.375, `1 1/2kg + 1` = 2.5).
    private static func isScaling(_ token: Token) -> Bool {
        token.is(.operator, .multiplicationOperator) || token.is(.operator, .divisionOperator) || ["x", "per"].contains(token.stringValue.lowercased())
    }

    private func gluedMixedFraction(_ parts: [Token], _ unit: Token) -> Token? {
        guard parts.count == 5, case .unit(let scUnit)? = unit.value, let whole = TokenEvaluator.numberValue(parts[0])?.decimalValue,
              let top = TokenEvaluator.numberValue(parts[2])?.decimalValue, let bottom = TokenEvaluator.numberValue(parts[4])?.decimalValue, bottom != 0 else { return nil }
        let fraction = CurrencyArithmetic.ratio(top, bottom)
        let value = UnitExpression(value: whole.isSignMinus ? whole - fraction : whole + fraction, unit: scUnit, prefersCompoundUnitFormatting: true)
        return source.token(.unitExpression, spanning: parts + [unit], metadata: TokenMetadata(value: .unitExpression(value)))
    }

    /// `1 1/2 USD` is one amount of 1.5; a sign on the whole number wraps it later (`-1 1/2 USD`).
    private func mixedFraction(_ result: inout TokenRewrite, _ expression: Token) -> [Token] {
        let tail = Array(result.built.suffix(4))
        guard tail.count == 4, case .unitExpression(let amount)? = expression.value else { return [expression] }
        let (whole, space, numerator, slash) = (tail[0], tail[1], tail[2], tail[3])
        guard whole.type == .number, space.isWhitespace, numerator.is(.number, .decimalNumber), slash.is(.operator, .divisionOperator), slash.stringValue == "/",
              numerator.range.upperBound == slash.range.location, slash.range.upperBound == expression.range.location,
              let bare = whole.children.last ?? Optional(whole), let base = TokenEvaluator.numberValue(bare)?.decimalValue,
              let top = TokenEvaluator.numberValue(numerator)?.decimalValue, !amount.value.isSignMinus else { return [expression] }
        result.removeLast(4)
        let value = base + CurrencyArithmetic.ratio(top, amount.value)
        let fraction = source.token(.unitExpression, spanning: [bare, space, numerator, slash] + expression.children, metadata: TokenMetadata(value: .unitExpression(UnitExpression(value: value, unit: amount.unit, prefersCompoundUnitFormatting: true))))
        return whole.children.dropLast() + [fraction]
    }

    /// The lexer merges a sign into a number after words only; an amount split from a glued word, a closing bracket or a
    /// variable before it makes the sign binary (`10EUR -5`, `(5) - 53 INR` = ₹ -48). After a currency a glued minus is a
    /// sign unless the currency follows an amount or another unit follows the number (`EUR -10` = -€10, `$-ten` = -$10, `€-0` = €0,
    /// but `5 EUR-7` = -€2 and `AUD -2₿` = -₿2); after another unit it stays an operator (`km -3` is `km` `-` `3`). A number-word fold before the sign keeps it (`twenty one - 5 m` = 16 m).
    /// After a statistic word the sign is binary, so no list follows (`min -2` = -2 with `min` a word; `average of -2, -3` lists).
    /// A name before the sign keeps it, as in the lexer (`5 Paris - 3 km` = 5 and -3 km).
    func unmergingSigns(_ tokens: [Token]) -> [Token] {
        var result = TokenRewrite(tokens)
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            index += 1
            let isSigned = token.type == .number && token.children.first?.type == .operator
            guard isSigned || token.is(.operator, .subtractionOperator), let last = result.built.lastIndex(where: { !$0.isWhitespace }) else {
                result.keep(index - 1)
                continue
            }
            if isSigned {
                let isBinary = isBinarySign(token, after: result.built, last, before: tokens[index...])
                result.append(contentsOf: isBinary ? token.children : [token.retyped(.number, children: token.children.map(Self.numberWordAsNumber))])
            } else if Self.isCurrencyBeforeSign(result.built, last), index < tokens.count,
                      Self.isAmount(tokens[index]), tokens[index].range.location == token.range.upperBound, let value = TokenEvaluator.numberValue(tokens[index])?.decimalValue {
                result.append(source.token(.number, .decimalNumber, spanning: [token, Self.numberWordAsNumber(tokens[index])], metadata: TokenMetadata(value: .decimal(-value))))
                index += 1
            } else {
                result.keep(index - 1)
            }
        }
        return result.tokens
    }

    private func isBinarySign(_ token: Token, after result: ArraySlice<Token>, _ last: Int, before rest: ArraySlice<Token>) -> Bool {
        switch result[last].type {
        case .unit: result[last].value?.unitValue?.isCurrency != true || token.children.dropFirst().first?.isWhitespace == true || Self.endsAmount(result[..<last])
            || rest.first { !$0.isWhitespace }?.type == .unit
        case _ where Self.valuelessWords.contains(result[last].type):
            result.last { !Self.lookBackSkipped.contains($0.type) || [.numberWord, .numberCluster].contains($0.type) }.map(Self.isNumeral) == true && !NamedWords(self).endsWithName(NamedWords.window(ending: result))
                || endsWithVariable(result)
        default: result[last].type == .number && result[last].subtokens == nil || [.variable, .statisticType].contains(result[last].type)
        }
    }

    /// A number in digits; a number word, also one ending a fold (`3 seven abc - 3` = 21 and -3), keeps the sign after the words.
    private static func isNumeral(_ token: Token) -> Bool {
        token.type == .number && !(token.children.count > 1 && token.children.last?.stringValue.first?.isLetter == true)
    }

    private static func isCurrencyBeforeSign(_ result: ArraySlice<Token>, _ last: Int) -> Bool {
        result[last].type == .unit && result[last].value?.unitValue?.isCurrency == true && !endsAmount(result[..<last])
    }

    /// A number word signed after a unit shows as a number (`$-ten`, `EUR -ten`).
    private static func numberWordAsNumber(_ token: Token) -> Token {
        token.type == .numberWord ? token.retyped(.number) : token
    }

    /// Whether the tokens end with a number, or a unit right after one (`5 USD` in `5 USD EUR-7`).
    private static func endsAmount(_ tokens: ArraySlice<Token>) -> Bool {
        guard let index = tokens.lastIndex(where: { !$0.isWhitespace }) else { return false }
        if tokens[index].type == .number { return true }
        return tokens[index].type == .unit && tokens[..<index].last { !$0.isWhitespace }?.type == .number
    }

    /// Lengths, masses or angles in falling units, spaced or glued, are one compound amount, summed in the first unit (`1 m 20 cm 5 mm` =
    /// 1.205 m, `1kg200g`, `5 kg 3 lb`), and a compound takes no further amount: `5 kg 3 lb 5 kg` = 5 kg. One that ends in `in` stays a
    /// plain amount, which functions and a unit after it take (`10% of 5 ft 6 in` = 6.6 inches, `5 ft 6 in cm` = 167.64 cm; `10% of 5 ft 6
    /// inches` = 5 feet 6 inches).
    func compoundUnitExpressions(_ tokens: [Token]) -> [Token] {
        guard TokenTypes(tokens).contains(.unitExpression) else { return tokens }
        var result = TokenRewrite(tokens)
        var run = 0..<0
        func closeRun() {
            let trailing = tokens[run].reversed().prefix { $0.isWhitespace }.count
            let parts = run.lowerBound..<(run.upperBound - trailing)
            if parts.count > 1, let value = Self.compoundValue(tokens[parts].filter { !$0.isWhitespace }) {
                let type: TokenType = tokens[parts].last?.children.last?.stringValue == "in" ? .unitExpression : .compoundUnitExpression
                result.append(source.token(type, spanning: Array(tokens[parts]), metadata: TokenMetadata(value: .unitExpression(value))))
            } else {
                result.keep(parts)
            }
            result.keep(parts.upperBound..<run.upperBound)
            run = run.upperBound..<run.upperBound
        }
        for index in tokens.indices {
            if tokens[index].isWhitespace, !run.isEmpty {
                run = run.lowerBound..<(index + 1)
                continue
            }
            let amount = Self.compoundPart(tokens[index])
            if let amount, let last = tokens[run].last(where: { !$0.isWhitespace }), let previous = Self.compoundPart(last),
               previous.unit.unitType == amount.unit.unitType, previous.unit.baseUnitValue > amount.unit.baseUnitValue {
                run = run.lowerBound..<(index + 1)
                continue
            }
            closeRun()
            if amount != nil { run = index..<(index + 1) } else { result.keep(index) }
        }
        closeRun()
        return result.tokens
    }

    /// A bare number after feet is inches when no other number, unit or percent follows (`1'5` = 1 foot 5 inches,
    /// `-1'5` = -1 foot -5 inches, `1 ft five`); `1 ft 5 6` and `1'5 m` are not. After stones and pounds a whole number of parts is pounds
    /// and ounces (`11 stone 4` = 11 st 4 lb, `7 lb 8` = 7 lb 8 oz).
    func feetAndInches(_ tokens: [Token]) -> [Token] {
        var result = tokens
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        for (position, index) in significant.enumerated().reversed() where position + 1 < significant.count {
            let feet = tokens[index], number = tokens[significant[position + 1]]
            guard feet.type == .unitExpression, case .unitExpression(let amount)? = feet.value, let small = Self.parts[amount.unit.identifier],
                  !feet.isFeetAndInches,
                  [.number, .numberWord].contains(number.type), let count = TokenEvaluator.numberValue(number)?.decimalValue,
                  amount.unit.identifier == .feet || amount.value.isInteger && count.isInteger && 0 < count && count < small.most else { continue }
            if position + 2 < significant.count, [.number, .numberWord, .unit, .unitExpression, .percentageSymbol, .percentageWord].contains(tokens[significant[position + 2]].type) { continue }
            let part = UnitExpression(value: count, unit: small.unit.unit)
            guard case .unitExpression(let value)? = UnitArithmetic.expressions(Self.partOperation(after: amount), amount, part) else { continue }
            let child = source.token(.unitExpression, spanning: [number], keepChildren: false, metadata: TokenMetadata(value: .unitExpression(part)))
            let compound = source.token(.compoundUnitExpression, spanning: [feet] + Array(tokens[index + 1..<significant[position + 1]]) + [child], metadata: TokenMetadata(value: .unitExpression(value)))
            result.replaceSubrange(index...significant[position + 1], with: [compound])
        }
        return result
    }

    private static let parts: [UnitIdentifier: (unit: UnitIdentifier, most: Decimal)] = [.feet: (.inches, 12), .stones: (.pounds, 14), .pounds: (.ounces, 16)]

    /// A number, `-` or `to`, then a larger amount of a unit other than money, with only words or brackets around, is a range
    /// (`5-10 kg`, `5 to 10 km`, `(-5-10 kg)`, `x = 5-10 kg`, `5-10 kg 3 kg` = 3 kg) and converts to itself (`5-10 kg in lb`);
    /// `5-10 kg * 2`, `10-5 kg` and a compound after (`5-10 kg 3 lb`, `5-10 ft 3 in`, `0 - 1 day 3 hours`) subtract; a month word before is a date
    /// (`Dec 25 - 40 hr`).
    func unitRanges(_ tokens: [Token]) -> [Token] {
        guard tokens.contains(where: { $0.type == .unitExpression }) else { return tokens }
        var result = tokens
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        let lone = SignedAmounts.last(tokens) ?? -1
        for (position, index) in significant.enumerated().reversed() where position + 2 < significant.count {
            let first = tokens[index], dash = tokens[significant[position + 1]], amount = tokens[significant[position + 2]]
            guard first.type == .number, dash.type == .operator, [.subtractionOperator, .reverseSubtractionOperator].contains(dash.subType),
                  amount.type == .unitExpression, !amount.isFeetAndInches, case .unitExpression(let upper)? = amount.value, !upper.unit.isCurrency,
                  let lower = TokenEvaluator.numberValue(first)?.decimalValue, lower < upper.value else { continue }
            let before = position > 0 ? tokens[significant[position - 1]] : nil
            let after = position + 3 < significant.count ? tokens[significant[position + 3]] : nil
            guard before.map({ (Self.rangeEdges.contains($0.type) && DateWords.current(customization).month($0.stringValue) == nil)
                    || $0.is(.bracket, .openBracket) || $0.type == .variableAssignmentOperator }) ?? true,
                  after?.type != .operator, !Timespans.continues(upper, with: after) || lone > position + 3 else { continue }
            let range = source.token(.unitRange, spanning: Array(tokens[index...significant[position + 2]]), keepChildren: false,
                                     metadata: TokenMetadata(value: .unitRange(UnitRange(lowerBound: lower, upperBound: upper.value, unit: upper.unit))))
            result.replaceSubrange(index...significant[position + 2], with: [range])
        }
        return result
    }

    private static let rangeEdges: Set<TokenType> = [.wordComment, .unidentified, .hash]

    private static func compoundPart(_ token: Token) -> UnitExpression? {
        guard token.type == .unitExpression, let number = token.children.first, number.type == .number,
              let unit = token.children.last, unit.type == .unit, case .unitExpression(let amount)? = token.value,
              [.length, .mass, .angle].contains(amount.unit.unitType) else { return nil }
        return amount
    }

    private static func compoundValue(_ parts: [Token]) -> UnitExpression? {
        var total = parts.first.flatMap(compoundPart)
        let operation = total.map(partOperation) ?? .additionOperator
        for part in parts.dropFirst() {
            guard let sum = total, let amount = compoundPart(part), case .unitExpression(let next)? = UnitArithmetic.expressions(operation, sum, amount) else { return nil }
            total = next
        }
        return total
    }

    /// A sign on the first part covers the others (`-5 ft 6 in` = -5 feet -6 inches, `-5 lb 4 oz` = -5 lb -4 oz).
    private static func partOperation(after first: UnitExpression) -> TokenSubType {
        !first.value.isNaN && first.value < 0 ? .subtractionOperator : .additionOperator
    }

    /// A zero amount keeps its sign as an operator (`-$0`, `$5 + -0 EUR`), as the lexer does for `-0`.
    func signedUnitExpressions(_ tokens: [Token]) -> [Token] {
        guard TokenTypes(tokens).contains(.unitExpression) else { return tokens }
        var result = TokenRewrite(tokens)
        for (index, token) in tokens.enumerated() {
            if token.type == .unitExpression, let sign = result.built.last, sign.type == .operator, sign.range.upperBound == token.range.location,
               sign.subType == .subtractionOperator || sign.subType == .additionOperator && result.built.dropLast().allSatisfy(\.isWhitespace),
               Self.isSignPosition(result.built.dropLast()), case .unitExpression(let expression)? = token.value, expression.value != 0 {
                let value = sign.subType == .subtractionOperator ? -expression.value : expression.value
                result.removeLast()
                result.append(source.token(.unitExpression, spanning: [sign, token], metadata: TokenMetadata(value: .unitExpression(UnitExpression(value: value, unit: expression.unit, prefersCompoundUnitFormatting: true)))))
                continue
            }
            result.keep(index)
        }
        return result.tokens
    }

    private static let values: Set<TokenType> = [.number, .unit, .unitExpression, .boolean, .dateWord, .datestamp, .datespan, .timespan, .fraction, .wordFunction, .functionExpression, .percentage]
    private static let valuelessWords: Set<TokenType> = [.wordComment, .numberWord, .numberCluster, .unidentified]

    private static let lookBackSkipped = valuelessWords.union([.whitespace, .prepositionWord, .conjunctionWord, .comma, .converterSymbol])

    /// A glued sign before an amount is a sign unless a value comes right before it: `5 abc -3 EUR` = -€3 while
    /// `5 abc -7` = -2 (lexer), and `$5 -$3` = $2. After a statistic word it is binary (`max -5 kg` = -5 kg with `max` a word).
    private static func isSignPosition(_ previous: ArraySlice<Token>) -> Bool {
        guard let last = previous.last(where: { !$0.isWhitespace }) else { return true }
        return !values.contains(last.type) && ![.subexpression, .ordinalSuffix, .statisticType].contains(last.type) && !last.is(.bracket, .closeBracket)
    }
}

enum SignedAmounts {
    /// The position among the non-space tokens of the last negative amount standing alone: a signed one, or a minus right after a bracket
    /// (`(1 day 2 hours / 10) - 1 hour`, `1 day 2 hours + -1 hour`); a compound before it stays its amounts. One that starts a compound
    /// (`+ -1 hour 30 min`; `-7 hours 6 days` does not start one) or is zero (`(1 day 2 hours) - 0 days`, a minus kept as an
    /// operator) does not count.
    static func last(_ tokens: [Token]) -> Int? {
        let startsSpan = { (amount: Int, next: Int?) in tokens[amount].value?.unitExpressionValue.map { Timespans.continues($0, with: next.map { tokens[$0] }) } ?? false }
        // The two non-space tokens after `index`.
        var next: Int?, second: Int?
        for index in tokens.indices.reversed() where !tokens[index].isWhitespace {
            if isNegative(tokens, index, next, second, startsSpan) { return tokens[..<index].count { !$0.isWhitespace } }
            (next, second) = (index, next)
        }
        return nil
    }

    private static func isNegative(_ tokens: [Token], _ index: Int, _ next: Int?, _ second: Int?, _ startsSpan: (Int, Int?) -> Bool) -> Bool {
        switch tokens[index].type {
        case .unitExpression:
            guard let first = tokens[index].children.first, first.type == .number, first.stringValue.hasPrefix("-") || first.stringValue.hasPrefix("−") else { return false }
            return !startsSpan(index, next)
        case .operator where tokens[index].subType == .subtractionOperator:
            guard let next, tokens[next].type == .unitExpression, tokens[..<index].last(where: { !$0.isWhitespace })?.is(.bracket, .closeBracket) == true,
                  tokens[next].value?.unitExpressionValue?.value != 0 else { return false }
            return !startsSpan(next, second)
        default:
            return false
        }
    }
}

extension Token {
    /// Whether the token is the plain amount `compoundUnitExpressions` makes of a run that ends in `in` (`5 ft 6 in`).
    var isFeetAndInches: Bool { type == .unitExpression && children.first?.type == .unitExpression }
}
