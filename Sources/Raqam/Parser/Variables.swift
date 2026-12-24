import Foundation

extension ParseContext {
    func variables(_ tokens: [Token]) -> [Token] {
        guard let assignment = tokens.firstIndex(where: { $0.type == .equals }) else { return references(tokens) }
        guard customization.featureFlags.variableDeclarations else {
            return tokens.map { Demotion.wordComment($0) }
        }
        var assignmentToken = tokens[assignment].retyped(.variableAssignmentOperator, .regularVariableAssignment)
        let afterLabel = tokens[..<assignment].lastIndex { $0.type == .label || $0.type == .labelExpression }.map { $0 + 1 } ?? 0
        guard let nameStart = tokens[afterLabel..<assignment].firstIndex(where: { !$0.isWhitespace }),
              tokens[..<assignment].last(where: { !$0.isWhitespace })?.type != .conditionalKeyword else {
            return references(Array(tokens[..<assignment])) + [assignmentToken] + references(Array(tokens[(assignment + 1)...]))
        }
        var name = references(Array(tokens[nameStart..<assignment]))
        let referencesVariable = name.contains { $0.type == .variable }
        // A variable named like the operator is redeclared, not compounded (`- = 5`, then `- = 6`).
        if referencesVariable, let last = name.lastIndex(where: { !$0.isWhitespace }), name[..<last].contains(where: { !$0.isWhitespace }),
           let compound = Self.compoundAssignments[name[last].stringValue] {
            assignmentToken = source.token(.variableAssignmentOperator, compound, spanning: Array(name[last...]) + [tokens[assignment]], keepChildren: false)
            name.removeSubrange(last...)
        }
        let nameEnd = name.lastIndex { !$0.isWhitespace }!
        var declared = source.token(.declaredVariable, spanning: Array(name[...nameEnd]), keepChildren: referencesVariable)
        var variable = Variable(name: declared.stringValue, value: "", type: .local)
        let parts = Demotion.leaves(Array(name[...nameEnd])).filter { !$0.isWhitespace }
        variable.isPhrase = Self.isPhrase(parts) || declared.stringValue.contains(where: \.isWhitespace) || parts.contains { $0.variable.map { $0.isPhrase ?? $0.name.contains(where: \.isWhitespace) } == true }
        declared.metadata = TokenMetadata(variable: variable)
        // A spelled count before a unit keeps its value, so the line can declare that unit (`one pound = $5`; UnitDeclarations).
        if parts.count > 1, let count = parts.first, [.number, .numberWord].contains(count.type), count.stringValue.first?.isLetter == true {
            // Several number words fold like the lexer folds them (`twenty five kg = $50` counts 25).
            let words = parts.prefix { [.number, .numberWord].contains($0.type) && $0.stringValue.first?.isLetter == true }.compactMap(\.value?.decimalValue)
            declared.metadata?.value = words.dropFirst().reduce(words.first) { total, word in total.map { $0 > word ? $0 + word : $0 * word } }.map(EvaluationResult.decimal)
        }
        let value = references(Array(tokens[(assignment + 1)...]).map { $0.type == .equals ? $0.retyped(.variableAssignmentOperator, .regularVariableAssignment) : $0 }, nested: true)
        let head = Array(tokens[..<nameStart]) + [declared] + name[(nameEnd + 1)...] + [assignmentToken]
        guard value.contains(where: { !$0.isWhitespace }) else { return head + value }
        // A superscript ends the declaration: its exponent and the rest are a line of their own (`area = 3²` = 2, `x = 2³ + 1` = 4).
        let valueEnd = Self.superscriptEnd(value) ?? value.lastIndex { !$0.isWhitespace }!
        let declaration = source.token(.variableDeclaration, spanning: Array(head[nameStart...]) + value[...valueEnd])
        return Array(head[..<nameStart]) + [declaration] + value[(valueEnd + 1)...]
    }

    static func superscriptEnd(_ value: [Token]) -> Int? {
        value.indices.dropLast().first { index in
            value[index].is(.operator, .powerOperator) && value[index].stringValue.first.map { "⁰¹²³⁴⁵⁶⁷⁸⁹⁻".contains($0) } == true
                && value[index + 1].type == .number && value[index + 1].range.length == 0
        }
    }

    /// A name of more than one lexical token is a phrase (`my var`, `5a`, `$x`, `my-var`, `3ab`, `abs x`, `r!`). A word glued to digits
    /// (`x3`, `pi2`) is not a phrase. A number with letters is one (`1e3`, `0xff`, `1st`, `5k` are phrases; `2.5`, `1,000` are not).
    private static func isPhrase(_ parts: [Token]) -> Bool {
        if parts.count == 1, let text = parts.first?.stringValue, text.first?.isASCIIDigit == true, text.contains(where: \.isLetter) {
            return true
        }
        // A word with `!` in it is one token but counts as several (`r!`, `ab!c`, `!!`); `!` alone is one.
        if parts.count == 1, parts[0].stringValue.contains("!"), parts[0].stringValue != "!" { return true }
        // Letters and integers glued in turn are one word (`x3`, `kg7kg7kg`).
        if parts.count >= 2, parts[0].stringValue.first?.isLetter == true, zip(parts, parts.dropFirst()).allSatisfy({ $0.range.upperBound == $1.range.location }),
           parts.allSatisfy({ $0.stringValue.allSatisfy(\.isLetter) || $0.type == .number && $0.stringValue.allSatisfy(\.isASCIIDigit) }) {
            return false
        }
        return parts.count > 1
    }

    private static let compoundAssignments: [String: TokenSubType] = [
        "+": .additiveVariableAssignment, "-": .subtractiveVariableAssignment, "*": .multiplicativeVariableAssignment,
        "×": .multiplicativeVariableAssignment, "/": .diviziveVariableAssignment, "÷": .diviziveVariableAssignment,
    ]

    private func references(_ tokens: [Token], nested: Bool = false) -> [Token] {
        let names = names.list {
            let tags = customization.featureFlags.additionalOptions.generateTagVariablesFromLabels
            let named = variables.allVariables().filter { !$0.name.isEmpty && ($0.type != .tag || tags) && !Self.isNumeral($0.name) }
            let lengths = named.map(\.name.characterCount)
            return named.indices.sorted { lengths[$0] > lengths[$1] }.map { named[$0] }
        }
        guard !names.all.isEmpty else { return tokens }
        return referencing(tokens, names, nested: nested)
    }

    private func referencing(_ tokens: [Token], _ variables: ReferenceNames.List, nested: Bool) -> [Token] {
        let tokens = tokens.splicing { _, token in Self.splittingGluedReferences(token) }
        var expanded = tokens.splicing { index, token in unclustering(token, before: tokens[(index + 1)...], variables) }.replacing { _, token in
            guard [.subexpression, .functionExpression].contains(token.type) else { return nil }
            let children = referencing(token.children, variables, nested: true)
            if token.type == .functionExpression, children.count == 1, children[0].type == .variable { return children[0] }
            return token.retyped(token.type, children: children)
        }
        var index = 0
        while index < expanded.count {
            if expanded[index].isWhitespace || expanded[index].type == .subexpression || expanded[index].type == .functionExpression {
                index += 1
                continue
            }
            let match = variables.starting(expanded[index].stringValue).firstMap { candidate in
                span(expanded, from: index, matching: candidate.name).flatMap { end in
                    suffixCuts.splits(expanded[index].range.location, expanded[end].range.upperBound) ? nil : (end, candidate.variable)
                }
            }
            guard let (end, variable) = match else {
                index += 1
                continue
            }
            var reference = source.token(.variable, spanning: Array(expanded[index...end]), keepChildren: false)
            reference.metadata = TokenMetadata(variable: variable)
            expanded.replaceSubrange(index...end, with: [reference])
            index += 1
        }
        let folded = foldingVariableAmounts(foldingPhraseVariables(expanded))
        return callingVariables(nested ? gluingLineReferences(folded) : folded)
    }

    /// A variable holding a number and the bare unit after it are one amount (`k = 2`: `k days` = 2 days, `10 / k kg` = 5/kg),
    /// where the converters stage had made the unit a conversion of the line.
    private func foldingVariableAmounts(_ tokens: [Token]) -> [Token] {
        var tokens = tokens
        for index in tokens.indices.reversed() where index < tokens.count && tokens[index].type == .variable {
            guard let definition = tokens[index].variable?.definition,
                  let next = tokens.indices[(index + 1)...].first(where: { !tokens[$0].isWhitespace }), next > index + 1,
                  tokens[next].type == .converter, tokens[next].converterIdentifier == .toUnit else { continue }
            let parts = tokens[next].children.filter { !$0.isWhitespace }
            guard parts.count == 1, parts[0].type == .unit, case .unit(let unit)? = parts[0].value else { continue }
            switch definition {
            case .decimal(let number):
                let amount = source.token(.unitExpression, spanning: Array(tokens[index..<next]) + [parts[0]],
                                          metadata: TokenMetadata(value: .unitExpression(UnitExpression(value: number, unit: unit))))
                tokens.replaceSubrange(index...next, with: [amount])
            // An amount converts into the unit and moves a date like the variable alone (`k = 2 days`: `March 1 + k days` = March 3,
            // `March 1 + k kg` = Error: incompatible units); a number before it multiplies the variable instead (`2 k days` = 4 days).
            case .unitExpression:
                if let previous = tokens[..<index].last(where: { !$0.isWhitespace }), [.number, .numberWord].contains(previous.type) { continue }
                let converted = ConverterHandler.convert(definition, tokens[next], in: customization)
                guard OperandKind(converted) == .unitExpression || converted == .error(.UnitMismatch) else { continue }
                let amount = source.token(.unitExpression, spanning: Array(tokens[index..<next]) + [parts[0]], keepChildren: false,
                                          metadata: TokenMetadata(value: converted, variable: tokens[index].variable))
                tokens.replaceSubrange(index...next, with: [amount])
            default: continue
            }
        }
        return tokens
    }

    /// A name of several words folds with the number word after it like a one-word name does in the lexer (`tax rate = 3`:
    /// `tax rate two` = 5, `tax rate twenty` = 60).
    private func foldingPhraseVariables(_ tokens: [Token]) -> [Token] {
        let significant = tokens.filter { !$0.isWhitespace }
        let isPhraseBeforeWord = zip(significant, significant.dropFirst()).contains { left, right in
            left.type == .variable && left.stringValue.contains(where: \.isWhitespace) && right.type == .numberWord
        }
        return isPhraseBeforeWord ? Lexer.foldNumberWords(tokens, source, variables: variables) : tokens
    }

    /// Only the top level of a line reads a number glued to a line reference as a product (`2line1` = 2 × line1); in a
    /// bracket, call or declaration value the pair is a word (`(3 + 2line1)` = 3, `a = 2line1` is nothing), while other
    /// names still split (`(2my var)` = 6).
    private func gluingLineReferences(_ tokens: [Token]) -> [Token] {
        var tokens = tokens
        for index in tokens.indices.dropFirst().reversed() where index < tokens.count {
            guard tokens[index].type == .variable, tokens[index].variable?.type == .lineReference,
                  tokens[index - 1].type == .number, tokens[index - 1].range.upperBound == tokens[index].range.location,
                  tokens[index - 1].stringValue.allSatisfy(\.isASCIIDigit) else { continue }
            tokens.replaceSubrange((index - 1)...index, with: [source.token(.wordComment, spanning: Array(tokens[(index - 1)...index]), keepChildren: false)])
        }
        return tokens
    }

    /// A function name without brackets takes a variable the brackets stage could not see, with the variables glued to it
    /// (`↑ = 16`: `sqrt ↑↑` = 16; `tax rate = 4`: `sqrt tax rate` = 2), unless a converter follows (`sqrt tax rate in hex` = 0x4).
    private func callingVariables(_ tokens: [Token]) -> [Token] {
        guard !customization.featureFlags.functionsRequireParentheses else { return tokens }
        var tokens = tokens
        for index in tokens.indices.reversed() where index < tokens.count && tokens[index].type == .functionName
            && MathFunction.named(tokens[index].stringValue[...]) != nil && tokens[index].stringValue != "oct" {
            guard let first = tokens[(index + 1)...].firstIndex(where: { !$0.isWhitespace }), tokens[first].type == .variable else { continue }
            var end = first
            while end + 1 < tokens.count, tokens[end + 1].type == .variable, tokens[end + 1].range.location == tokens[end].range.upperBound {
                end += 1
            }
            if let after = tokens[(end + 1)...].first(where: { !$0.isWhitespace }),
               Self.argumentBlockers.contains(after.type) || after.type == .converter { continue }
            let argument = source.token(.subexpression, spanning: Array(tokens[first...end]))
            tokens.replaceSubrange(index...end, with: [source.token(.functionExpression, spanning: Array(tokens[index..<first]) + [argument])])
        }
        return tokens
    }

    /// A name that is one number to the number scanner is never read (`1,000`, `½`, `.5`, `1_000`); a sign, exponent, hex prefix or
    /// trailing dot keeps it a name (`-5`, `1e3`, `0x10`, `5.`, `٣`).
    private static func isNumeral(_ name: String) -> Bool {
        if name.isASCIIText {
            let bytes = Array(name.utf8)
            let isDigit = { (byte: UInt8) in (0x30...0x39).contains(byte) }
            return bytes.contains(where: isDigit) && bytes.indices.allSatisfy { index in
                switch bytes[index] {
                case UInt8(ascii: ","), UInt8(ascii: "_"): true
                case UInt8(ascii: "."): index + 1 < bytes.count && isDigit(bytes[index + 1])
                default: isDigit(bytes[index])
                }
            }
        }
        let characters = Array(name)
        let isDigit = { (character: Character) in
            character.isASCII ? character.isNumber : character.unicodeScalars.first?.properties.name?.hasPrefix("VULGAR FRACTION") == true
        }
        return characters.contains(where: isDigit) && characters.indices.allSatisfy { index in
            switch characters[index] {
            case ",", "_": true
            case ".": index + 1 < characters.count && isDigit(characters[index + 1])
            default: isDigit(characters[index])
            }
        }
    }

    /// A run of `↑` or line-reference UIDs lexes as one word (`↑↑`) and splits into one reference each; other glued
    /// one-letter names stay one word (`ab` is not `a b`).
    private static func splittingGluedReferences(_ token: Token) -> [Token]? {
        guard token.type == .wordComment || token.type == .unidentified, token.stringValue.count > 1,
              token.stringValue.allSatisfy({ String($0) == RelativeVariables.arrow || SingleCharacterUIDGenerator.isUID(symbol: String($0)) }) else { return nil }
        var location = token.range.location
        return token.stringValue.map { character in
            defer { location += character.utf16.count }
            return Token(type: .wordComment, stringValue: String(character), range: Token.Range(location: location, length: character.utf16.count))
        }
    }

    /// An integer glued to a word lexes as a number cluster; it splits into the number and the word when a variable starts
    /// at the word (`2my var`, `3↑↑`).
    private func unclustering(_ token: Token, before following: ArraySlice<Token>, _ variables: ReferenceNames.List) -> [Token]? {
        guard token.is(.numberCluster, .numberHeadCluster), token.children.count == 2 else { return nil }
        let word = token.children[1].retyped(.wordComment)
        let tail = Self.splittingGluedReferences(word) ?? [word]
        let candidate = tail + following
        guard variables.all.contains(where: { span(candidate, from: 0, matching: $0.name) != nil }) else { return nil }
        return [token.children[0]] + tail
    }

    /// Whitespace runs match any whitespace run (`my var` refers to `my var`): `name` has single spaces.
    func span(_ tokens: [Token], from start: Int, matching name: String) -> Int? {
        var text = ""
        for end in start..<tokens.count {
            text += tokens[end].isWhitespace ? " " : tokens[end].stringValue
            // A name the lexer split is not read when a `#` is glued after it (`x3#` stays `x`, `3`, `#`; `b#` reads `b`).
            if text == name, end > start, end + 1 < tokens.count, tokens[end + 1].type == .hash,
               tokens[end + 1].range.location == tokens[end].range.upperBound { return nil }
            if text == name { return end }
            if text.count >= name.count || !name.hasPrefix(text) { return nil }
        }
        return nil
    }
}

/// The variables a parse can refer to, longest name first, worked out once per parse. A name matches from a token only when
/// it starts with the token's text, so the candidates for a token are the names with its first character.
final class ReferenceNames {
    struct Candidate {
        let variable: Variable
        /// The name with each whitespace run as one space.
        let name: String
    }

    struct List {
        let all: [Candidate]
        let byFirst: [Character: [Candidate]]
        /// Names that are empty once their whitespace is gone go with every token.
        let blank: Bool

        func starting(_ text: String) -> [Candidate] {
            guard let first = text.first, !blank else { return all }
            return byFirst[first] ?? []
        }
    }

    private var cached: List?

    func list(_ variables: () -> [Variable]) -> List {
        if let cached { return cached }
        let all = variables().map { variable in
            let name = variable.name
            return Candidate(variable: variable, name: name.containsWhitespace ? name.split(whereSeparator: \.isWhitespace).joined(separator: " ") : name)
        }
        var byFirst: [Character: [Candidate]] = [:]
        for candidate in all {
            if let first = candidate.name.first { byFirst[first, default: []].append(candidate) }
        }
        let list = List(all: all, byFirst: byFirst, blank: all.contains { $0.name.isEmpty })
        cached = list
        return list
    }
}

extension String {
    var isASCIIText: Bool {
        utf8.allSatisfy { $0 < 0x80 }
    }

    /// `contains(where: \.isWhitespace)`, by bytes when the text is ASCII (variable names, read in every parse).
    var containsWhitespace: Bool {
        guard isASCIIText else { return contains(where: \.isWhitespace) }
        return utf8.contains { $0 == 0x20 || (0x09...0x0D).contains($0) }
    }

    /// `count`, by bytes when the text is ASCII without a CR LF pair.
    var characterCount: Int {
        isASCIIText && !utf8.contains(0x0D) ? utf8.count : count
    }
}
