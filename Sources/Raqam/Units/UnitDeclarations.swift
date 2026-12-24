import Foundation

/// Sheet unit declarations (`unitDeclarations` on): `1 widget = $5` declares the unit `widget` worth $5 to the lines below,
/// up to a divider. The name is a variable whose value is the unit, so `2 widget` is an amount, `widget` alone is nothing
/// and `widget * 4` is 4. A count other than one divides (`2 widgets = $10` makes a widget $5); a declared unit worth a
/// declared unit is worth its count of the base unit (`1 pallet = 10 crate` with `1 crate = 3 kg`: `2 pallet` = 20 kg). Money keeps
/// its rate (`1 slice = €19`: `11 slice as EUR` = €209.00).
/// Only an amount declares: `1 gizmo = 2.5` and `one widget = $5` are variables, and a name already a variable is reassigned
/// (`1 jar = 8`, then `1 jar = 2 days`). A unit rate declares nothing under a name that is not a catalogue unit, a declared one
/// included (`1 box = $10/hour` and `1 crate = 3 kg/day` are the rate; `1 kg = $8/hour`, `1 dollar = $8/hour`, `1 slice = 50% / day`
/// and `1 box = 10 per day` are variables).
extension ParseContext {
    func unitDeclarations(_ tokens: [Token]) -> [Token] {
        let amounts = sterlingPounds(unitVariableDivisors(unitVariableAmounts(tokens)))
        let tokens = intoUnitVariables(amounts.count == tokens.count && !amounts.contains { $0.type == .unit && $0.variable != nil } ? amounts : rateTokens(amounts))
        guard customization.featureFlags.additionalOptions.unitDeclarations else { return tokens }
        return tokens.splicing { _, token in
            guard token.type == .variableDeclaration else { return nil }
            return declaring(token)
        }
    }

    /// A number then a variable holding a unit is an amount (`x = km`: `5 x` = 5 km).
    private func unitVariableAmounts(_ tokens: [Token]) -> [Token] {
        guard tokens.contains(where: { $0.type == .variable || $0.type == .variableDeclaration }) else { return tokens }
        var result = tokens
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        for (position, index) in significant.enumerated().reversed() where position > 0 {
            let number = tokens[significant[position - 1]], name = tokens[index]
            guard number.type == .number, name.type == .variable, case .unit(let unit)? = name.variable?.definition,
                  let value = TokenEvaluator.numberValue(number)?.decimalValue else { continue }
            let amount = source.token(.unitExpression, spanning: Array(tokens[significant[position - 1]...index]),
                                      metadata: TokenMetadata(value: .unitExpression(UnitExpression(value: value, unit: unit))))
            result.replaceSubrange(significant[position - 1]...index, with: [amount])
        }
        return result.replacing { _, token in
            token.type == .variableDeclaration ? token.retyped(token.type, children: unitVariableAmounts(token.children)) : nil
        }
    }

    /// A declared unit after a division is the unit, so an amount over it is a rate (`1 box = 5 kg`: `19 kg / box` = 3.8, `$5 / box`
    /// = $5.00/box, `19 / box` = 19/box, a word or variable over it too (`one lap = 10 crate`: `0.5 lap / crate` = 0.5/crate); not a bracket, unit or variable holding more than a number (`(19 kg) / box` = 19 kg, `pt / pound` is none).
    private func unitVariableDivisors(_ tokens: [Token]) -> [Token] {
        tokens.replacing { index, token in
            guard token.type == .variable, case .unit(let unit)? = token.variable?.definition, unit.unitDescription?.representsCustomUnit == true,
                  case let before = tokens[..<index].lazy.filter({ !$0.isWhitespace }).suffix(2), before.count == 2, before.last?.is(.operator, .divisionOperator) == true, let dividend = before.first, dividend.type != .subexpression,
                  dividend.type != .unit, dividend.type != .variable || dividend.variable?.definition.map({ if case .decimal = $0 { true } else { false } }) == true else { return nil }
            var divisor = token.retyped(.unit, .notSpecified)
            divisor.metadata?.value = .unit(unit)
            return divisor
        }
    }

    /// `in`, `to` or `as` before a declared unit at the end converts into it (`$20 in widget`).
    private func intoUnitVariables(_ tokens: [Token]) -> [Token] {
        if let last = tokens.lastIndex(where: { !$0.isWhitespace }), tokens[last].type == .converter, let target = tokens[last].children.last,
           target.type == .wordComment, let variable = declaredUnits.first(where: { $0.name == target.stringValue }) {
            var reference = target.retyped(.variable, .notSpecified)
            reference.metadata = TokenMetadata(variable: variable)
            var result = tokens
            result[last] = tokens[last].retyped(.converter, children: Array(tokens[last].children.dropLast()) + [reference])
            return result
        }
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        guard significant.count >= 3, let target = significant.last,
              tokens[target].variable?.definition?.unitValue?.unitDescription?.representsCustomUnit == true else { return tokens }
        let word = tokens[significant[significant.count - 2]]
        guard [.wordComment, .converterSymbol].contains(word.type), let symbol = Self.converterSymbols[word.stringValue.lowercased()] else { return tokens }
        let start = significant[significant.count - 2]
        let parts = [word.retyped(.converterSymbol, symbol)] + tokens[(start + 1)...target]
        return Array(tokens[..<start]) + [source.token(.converter, spanning: parts, metadata: TokenMetadata(converterIdentifier: .toUnit))] + tokens[(target + 1)...]
    }

    private var declaredUnits: [Variable] {
        variables.allVariables().filter { $0.definition?.unitValue?.unitDescription?.representsCustomUnit == true }
    }

    private func addsLastWord(_ count: Substring) -> Bool {
        let words = count.split(whereSeparator: \.isWhitespace).compactMap { vocabulary.numberWord($0) }
        guard words.count >= 2, let last = words.last, let head = words.dropLast().dropFirst().reduce(words.first, { total, word in total.map { $0 > word ? $0 + word : $0 * word } }) else { return false }
        return head > last
    }

    private static let converterSymbols: [String: TokenSubType] = ["in": .converterSymbolIn, "to": .converterSymbolTo, "as": .converterSymbolAs]

    private func declaring(_ declaration: Token) -> [Token]? {
        let children = declaration.children
        guard let declared = children.first, declared.type == .declaredVariable,
              let assignment = children.firstIndex(where: { $0.type == .variableAssignmentOperator }) else { return nil }
        let text = declared.stringValue
        guard !variables.allVariables().contains(where: { $0.name == text }) else { return nil }
        let isUnitName = { (name: Substring) in
            UnitList.current(customization).unit(String(name)) != nil || CurrencyCatalogue.current(customization).match(String(name)) != nil
                || declaredUnits.contains { $0.name == name }
        }
        // A spelled count declares only a unit name (`one pound = $5`, `two m = 7 USD`; `one apple = $5` is a variable).
        let spelledCount = declared.value?.decimalValue
        let spelledName = spelledCount == nil ? nil : text.indices.dropFirst().first {
            text[text.index(before: $0)].isWhitespace && !text[$0].isWhitespace && isUnitName(text[$0...])
        }
        let digits = spelledName.map { start in
            let head = text[..<start]
            return head[..<(head.lastIndex { !$0.isWhitespace }.map(head.index(after:)) ?? head.startIndex)]
        } ?? text.prefix { $0.isASCIIDigit || $0 == "." }
        let rest = text[digits.endIndex...]
        let name = rest.drop { $0.isWhitespace }
        let count = spelledName == nil ? Decimal(string: String(digits)) : spelledCount
        guard !digits.isEmpty, rest.first?.isWhitespace == true, !name.isEmpty, name.first?.isASCIIDigit == false, let count, count > 0 else { return nil }
        let value = children[(assignment + 1)...]
        let isAmount = value.contains { $0.type == .unitExpression || $0.variable?.definition?.unitExpressionValue != nil }
        let isUnitRate = value.contains { if $0.type == .rate, case .unitRate? = $0.value { true } else { false } }
        let isCatalogueName = UnitList.current(customization).unit(String(name)) != nil || CurrencyCatalogue.current(customization).match(String(name)) != nil
        guard isAmount || isUnitRate && !isCatalogueName && spelledName == nil else { return nil }
        // A spelled count is a variable when a bracket is in its value (`two qt = (3 days)`), or a date and the name is also a
        // zone (`one pt = today + 3 days` = March 21, `one ct = today`; `one gal = today + 3 days` and `1 pt = …` declare), unless
        // its last word adds (`twenty five pt = today + 3 days` declares; `twenty pt` and `one hundred pt` stay variables).
        if spelledName != nil, value.contains(where: { $0.type == .subexpression })
            || value.contains(where: { $0.type == .datestamp }) && !addsLastWord(digits)
            && TimeZones.named(String(name), followedBy: nil, options: customization.featureFlags.timeZoneParsingOptions) != nil { return nil }
        let start = declared.range.location
        let number = Token(type: .number, subType: .decimalNumber, stringValue: String(digits),
                           range: Token.Range(location: start, length: digits.utf16.count), metadata: TokenMetadata(value: .decimal(count)))
        let nameStart = start + text.utf16.count - name.utf16.count
        var unit = Token(type: .declaredUnit, stringValue: String(name), range: Token.Range(location: nameStart, length: name.utf16.count))
        unit.metadata = TokenMetadata(value: .decimal(count))
        let gap = Token(type: .whitespace, stringValue: String(rest.prefix { $0.isWhitespace }), range: Token.Range(location: number.range.upperBound, length: nameStart - number.range.upperBound))
        return [number, gap, source.token(.unitDeclaration, spanning: [unit] + children.dropFirst())]
    }
}

enum UnitDeclarations {
    /// The variable a declaration line gives the lines below: the declared name holding a unit worth the line's amount over
    /// its count.
    static func variable(_ tokens: [Token], _ result: EvaluationResult) -> Variable? {
        guard let declaration = tokens.first(where: { $0.type == .unitDeclaration }), let name = declaration.children.first,
              case .unitExpression(let amount) = result, let count = name.value?.decimalValue else { return nil }
        let custom = CustomUnit(name: name.stringValue, definition: amount.value / count, equivalentUnit: amount.unit.identifier)
        var variable = Variable(name: name.stringValue, value: "", type: .local)
        variable.definition = .unit(UnitList.customUnit(custom, base: amount.unit.isCurrency && amount.unit.unitDescription?.representsCustomUnit != true ? amount.unit : nil))
        variable.isPhrase = name.stringValue.contains { $0.isWhitespace }
        return variable
    }
}

extension ConverterHandler {
    /// Nothing converts into a declared unit (`$20 in widget` is incompatible units).
    static var unitDeclarations: [ConverterHandler] {
        [ConverterHandler(identifier: .toUnit) { _, token, customization in
            token.children.contains { $0.type == .variable && $0.variable?.definition?.unitValue?.unitDescription?.representsCustomUnit == true }
                ? .error(.UnitMismatch) : nil
        }]
    }
}

extension TokenEvaluator {
    /// A declaration is worth its last amount or rate (`1 widget = $5 + $3` is $3, `1 widget = p`).
    static var unitDeclarations: [TokenEvaluator] {
        [TokenEvaluator(type: .unitDeclaration) { token, evaluator in
            token.children.last { [.unitExpression, .variable, .rate].contains($0.type) }.flatMap { evaluator.value(of: $0) }
        }]
    }
}
