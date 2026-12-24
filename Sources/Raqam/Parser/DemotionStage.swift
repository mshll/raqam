import Foundation

/// Tokens evaluation does not use become word comments. The stage is split around `evaluate`: `prepared` converts number words and predicts
/// unused operators lexically before evaluation; `demoted` rewrites converter parameters after it.
extension Engine {
    func prepared(_ tokens: [Token]) -> [Token] {
        let preserves = customization.featureFlags.preserveAllParsedTokenTypes
        let seeksDate = customization.featureFlags.dateParsingOptions.seeksDate
        let cadences = customization.featureFlags.cadenceParsing
        let keeping = { (token: Token) in cadences && Self.isCadenceRole(token) }
        let tokens = Conditionals.formed(Demotion.convertNumberWords(tokens)) { preserves ? $0 : Demotion.demote(WeakDates.demoted($0, seeksDate: seeksDate), keeping: { keeping($0) || $0.type == .conditionalKeyword }) }
        guard !preserves else { return WeakDates.demoted(tokens, seeksDate: seeksDate, preserving: true) }
        let demote = { (tokens: [Token]) in Demotion.demote(WeakDates.demoted(Self.mergingSuffixedWords(Self.splittingClusterLabels(tokens)), seeksDate: seeksDate), keeping: keeping) }
        var demoted = demote(tokens)
        if demoted.contains(where: { $0.type == .ordinalLabel }) {
            demoted = demoted.demotedBesideLabels(asWords: demote(tokens.map(Self.labelAsWords)))
        }
        demoted = demoted.labelTargetsAsWords.replacing { _, token in Self.holdsOrdinalLabel(token) ? Self.labelAsWords(token) : nil }
        return demoted
    }

    /// With `cadenceParsing` the roles the cadence prototypes read stay on the line even when unused: prepositions and
    /// articles (`foo until 3`, `the foo`), ordinals (`3rd foo`, `5 + 2nd` = 7) and weekdays (`monday foo`). A month stays a
    /// word (`jan foo 3`), and so does `of`, a word in every default view (`half of 10`).
    static func isCadenceRole(_ token: Token) -> Bool {
        [.prepositionWord, .grammarArticleWord, .ordinalNumber].contains(token.type) || token.is(.dateWord, .dateWordDayOfWeek)
    }

    /// In the default view a bare unit with a grammar suffix glued after it is two words (ko `미터를 + 1` = 1, `kg을` = `kg`, `을`,
    /// none); an amount keeps its suffix apart (`5 kg을` = 5 kg).
    private static func mergingSuffixedWords(_ tokens: [Token]) -> [Token] {
        var result = TokenRewrite(tokens)
        for (index, token) in tokens.enumerated() {
            // After a date a converter word glued at the end, with no target, is a word apart; a relative day before it is one
            // too (ja `今日として`, ko `오늘으로` are none; `3pm으로`, `Monday로` stay dates).
            if token.type == .converterSymbol, let last = result.built.last, last.type == .datestamp, last.range.upperBound == token.range.location,
               tokens[(index + 1)...].allSatisfy(\.isWhitespace) {
                if case .date(let stamp)? = last.value, [.today, .tomorrow, .yesterday, .now].contains(stamp.type) {
                    result.removeLast()
                    result.append(last.retyped(.wordComment, .notSpecified, children: last.children.map { $0.retyped(.wordComment, .notSpecified, keepChildren: false) }))
                }
                result.append(token.retyped(.wordComment, .notSpecified, keepChildren: false))
                continue
            }
            // A date keeps a glued grammar suffix apart and stays a date (`오늘는`, `today를`, `now에서` are dates).
            if token.type == .grammarSuffix && result.built.last?.type == .unit, let last = result.built.last, last.range.upperBound == token.range.location {
                result.removeLast()
                result.append(last.retyped(.wordComment, .notSpecified, keepChildren: false))
                result.append(token.retyped(.wordComment, .notSpecified, keepChildren: false))
                continue
            }
            if token.type == .subexpression {
                result.append(token.retyped(.subexpression, children: mergingSuffixedWords(token.children)))
            } else {
                result.keep(index)
            }
        }
        return result.tokens
    }

    /// In the default view a label on a cluster led by a number keeps the number out (`1abc:` = number `1`, label `abc:`;
    /// `2abc: * 3` = 6).
    private static func splittingClusterLabels(_ tokens: [Token]) -> [Token] {
        tokens.splicing { _, token in
            guard token.type == .label, let cluster = token.children.first, cluster.is(.numberCluster, .numberHeadCluster),
                  let number = cluster.children.first, number.type == .number, cluster.children.count > 1 else { return nil }
            let rest = Array(cluster.children.dropFirst()) + token.children.dropFirst()
            let start = rest[0].range.location
            let label = Token(type: .label, stringValue: rest.map(\.stringValue).joined(), range: Token.Range(location: start, length: token.range.upperBound - start),
                              subtokens: TokenList(tokens: rest))
            return [number, label]
        }
    }

    /// A sheet line starting with `#`s and a space is a heading: everything after the leading `hash` is a word comment.
    static func isHeading(_ expression: String) -> Bool {
        expression.first == "#" && expression.drop { $0 == "#" }.first == " "
    }

    /// A label inside the heading's first token is flattened into it (`# Rent: 10` holds `#`, ` `, `Rent`, `:`).
    static func heading(_ tokens: [Token]) -> [Token] {
        tokens.indices.map { index in
            let token = tokens[index]
            if index == 0 && token.type == .hash { return token }
            let flat = token.subtokens == nil ? token : token.retyped(token.type, children: token.children.flatMap { $0.type == .label ? $0.children : [$0] })
            return Demotion.wordComment(flat)
        }
    }

    /// An implicit converter shows as its unit in both views (`5h m` = `5h`, unit `m`).
    func demoted(_ tokens: [Token]) -> [Token] {
        let tokens = Self.splittingTimespansBeforeOverflows(tokens)
        return customization.featureFlags.preserveAllParsedTokenTypes ? Self.unwrappingImplicitConverters(tokens) : Self.withoutMergedSigns(Self.quarterWords(Self.unitsBeforeOtherAmounts(convertersDemoted(tokens))))
    }

    /// Every timespan before the last amount past Decimal shows its parts (`1 hour 30 minutes + 1e1631 kg`; not `1e1631 kg + 1 hour 30 minutes`
    /// or `1:30 hours`).
    private static func splittingTimespansBeforeOverflows(_ tokens: [Token], whole: Bool = false) -> [Token] {
        guard let last = whole ? tokens.indices.last : tokens.lastIndex(where: holdsOverflow) else { return tokens }
        return tokens[...last].flatMap { token in
            if token.type == .timespan, let parts = token.children.first, parts.type == .compoundUnitExpression { return parts.children }
            return token.type == .subexpression ? [token.retyped(.subexpression, children: splittingTimespansBeforeOverflows(token.children, whole: !holdsOverflow(token)))] : [token]
        } + tokens[(last + 1)...]
    }

    private static func holdsOverflow(_ token: Token) -> Bool {
        token.type == .unitExpression ? token.value?.unitExpressionValue?.value.isNaN == true : token.type == .subexpression && token.children.contains(where: holdsOverflow)
    }

    /// A bare unit before an amount it cannot convert to is a word (`kg 7 s`, `kg7s`, `USD 7 s`; `kg 7 g`, `m7s` as minutes, `kg (7 s)` keep it),
    /// unless a bracket comes before it or an amount it converts with (`(5h) km 1 kg`, `5h m1 kg` with `m` as minutes, `5 m km 1 g`;
    /// `5h km1 kg` is a word).
    private static func unitsBeforeOtherAmounts(_ tokens: [Token]) -> [Token] {
        let converts = { (unit: RaqamUnit, amount: RaqamUnit) in
            UnitConversion.areConvertible(UnitClash.target(unit, for: amount), amount) || UnitConversion.areConvertible(unit, UnitClash.target(amount, for: unit))
        }
        return tokens.replacing { index, token in
            guard token.type == .unit, let unit = token.value?.unitValue,
                  let next = tokens[(index + 1)...].first(where: { !$0.isWhitespace }), next.type == .unitExpression,
                  let amount = next.value?.unitExpressionValue?.unit, !converts(unit, amount) else { return nil }
            if let previous = tokens[..<index].last(where: { !$0.isWhitespace }) {
                if previous.type == .subexpression { return nil }
                if previous.type == .unitExpression, let before = previous.value?.unitExpressionValue?.unit, converts(unit, before) { return nil }
            }
            return Demotion.wordComment(token)
        }
    }

    /// A quarter before a signed value across words is a word (`Q1 foo -4%`, `Q1, - 4`; `Q1 foo - 4` keeps it, the sign its operator),
    /// and one that took an amount's number leaves its unit apart (`Q1 5 kg` = [Q1 5] [kg]).
    private static func quarterWords(_ tokens: [Token]) -> [Token] {
        // The first value or operator from the token on.
        var following = 0
        return tokens.splicing { index, token in
            if token.type == .wordComment, let first = token.children.first, DateScanner.isQuarterWord(first.stringValue), let last = token.children.last, [.number, .unitExpression].contains(last.type),
               case let pieces = token.children.dropLast() + (last.type == .number ? [last] : last.children), let end = pieces.lastIndex(where: { $0.type == .number }) {
                let words = pieces.map(Demotion.wordComment)
                let quarter = Token(type: .wordComment, stringValue: words[...end].map(\.stringValue).joined(),
                                    range: Token.Range(location: token.range.location, length: words[end].range.upperBound - token.range.location), subtokens: TokenList(tokens: Array(words[...end])))
                return [quarter] + pieces[(end + 1)...].map { $0.isWhitespace ? $0 : Demotion.wordComment($0) }
            }
            guard token.type == .datespan, token.value?.datespanValue?.type == .quarter else { return nil }
            following = max(following, index)
            while following < tokens.count, !signable.contains(tokens[following].type) { following += 1 }
            guard following < tokens.count, case let sign = tokens[following], sign.type != .operator, sign.stringValue.first.map({ "+-−".contains($0) }) == true else { return nil }
            return [token.retyped(.wordComment, .notSpecified, children: token.children.map(Demotion.wordComment))]
        }
    }

    private static let signable: TokenTypes = [.number, .percentage, .unitExpression, .operator]

    private static func unwrappingImplicitConverters(_ tokens: [Token]) -> [Token] {
        tokens.map { token in
            if token.type == .converter, token.children.count == 1, token.children[0].type == .unit { return token.children[0] }
            if token.type == .wordComment, case .unit? = token.value { return token.retyped(.unit, .notSpecified) }
            return holders.contains(token.type) ? token.retyped(token.type, children: unwrappingImplicitConverters(token.children)) : token
        }
    }

    /// After demotion an ordinal label is a word in the default view, so an operator beside it stays one (`Day 3 + Day 4`).
    private static func holdsOrdinalLabel(_ token: Token) -> Bool {
        token.type == .ordinalLabel || token.children.contains(where: holdsOrdinalLabel)
    }

    private static func labelAsWords(_ token: Token) -> Token {
        if token.type == .ordinalLabel { return Demotion.wordComment(token) }
        return token.subtokens == nil ? token : token.retyped(token.type, children: token.children.map(labelAsWords))
    }

    /// The evaluator reads a sign merged into a number from its children (`(3) minus 7` = -4); the output drops them.
    private static func withoutMergedSigns(_ tokens: [Token]) -> [Token] {
        tokens.replacing { _, token in
            if Demotion.isSignMerged(token) { return token.retyped(token.type, keepChildren: false) }
            guard holdsMergedSign(token) else { return nil }
            return token.retyped(token.type, children: withoutMergedSigns(token.children))
        }
    }

    private static func holdsMergedSign(_ token: Token) -> Bool {
        token.children.contains { Demotion.isSignMerged($0) || holdsMergedSign($0) }
    }

    private static let holders: TokenTypes = [.subexpression, .functionExpression, .legacyQuotationComment, .variableDeclaration]
    private static let keptConverterParts: TokenTypes = [.converterSymbol, .number, .numberWord, .percentageSymbol, .percentageWord, .ordinalNumber, .unit, .unitExpression, .rate,
                                                          .laptime, .timespan, .timespanWord, .timezone, .conjunctionWord, .countWord]

    /// A declaration shows the bare units a line makes words, unless a converter word with nothing to convert leads them
    /// (`x = foo km bar 5` holds two units; `x = foo in kg` none).
    private func showingBareUnits(_ tokens: [Token]) -> [Token] {
        guard customization.featureFlags.units, tokens.contains(where: Self.isDemotedUnit) else { return tokens }
        let vocabulary = Vocabulary.current(locale: customization.locale)
        return tokens.indices.map { index in
            guard Self.isDemotedUnit(tokens[index]),
                  tokens[..<index].last(where: { !$0.isWhitespace }).flatMap({ vocabulary.fixture($0.stringValue[...]) })?.type != .converterSymbol else { return tokens[index] }
            return tokens[index].retyped(.unit, .notSpecified)
        }
    }

    private static func isDemotedUnit(_ token: Token) -> Bool {
        guard token.type == .wordComment, case .unit? = token.value else { return false }
        return true
    }

    private func convertersDemoted(_ tokens: [Token]) -> [Token] {
        tokens.replacing { _, token in
            guard token.type == .converter else {
                guard Self.holders.contains(token.type) else { return nil }
                let children = convertersDemoted(token.children)
                return token.rebuilt(children: token.type == .variableDeclaration ? showingBareUnits(children) : children)
            }
            if token.children.count == 1, token.children[0].type == .unit { return token.children[0] }
            let months = DateWords.current(customization)
            return token.retyped(token.type, children: token.children.indices.map { index in
                let child = token.children[index]
                if child.type == .percentageWord, child.subtokens != nil { return child.retyped(child.type, children: child.children.map { $0.isWhitespace ? $0 : Demotion.wordComment($0) }) }
                if child.isWhitespace || Self.keptConverterParts.contains(child.type) || child.type == .operator && token.converterIdentifier == .toRate { return child }
                if child.type == .label { return child.retyped(.label, children: child.children.map { $0.type == .unidentified ? Demotion.wordComment($0) : $0 }) }
                if child.type == .fraction { return child.retyped(.fraction, children: child.children.flatMap { $0.type == .fraction ? $0.children : [$0] }) }
                if child.type == .numberCluster {
                    return child.retyped(child.type, children: child.children.map { $0.type == .number ? $0 : Demotion.wordComment($0) })
                }
                if child.type == .converter, child.children.count == 1, child.children[0].type == .unit { return child.children[0] }
                if Self.isDemotedUnit(child) { return child.retyped(.unit, .notSpecified) }
                if child.type == .operator, token.converterIdentifier == .toDateFormatWithTemplate || token.children[..<index].last(where: { !$0.isWhitespace })?.type == .number { return child }
                let word = Demotion.wordComment(child)
                // A month word is a date the converter turned down (`255 to oct`: [oct [oct]]).
                return child.subtokens != nil || months.month(child.stringValue) == nil ? word : word.retyped(.wordComment, .notSpecified, children: [word])
            })
        }
    }
}

private extension Array where Element == Token {
    /// A unit after a flattened converter word, with only words and an ordinal label before it, is a word too (`Day 3 in km` is words).
    var labelTargetsAsWords: [Token] {
        guard contains(where: { $0.type == .ordinalLabel }) else { return self }
        let significant = indices.filter { !self[$0].isWhitespace }
        var result = self
        for (position, index) in significant.enumerated() where self[index].type == .unit && position >= 2 {
            let before = significant[..<(position - 1)]
            guard self[significant[position - 1]].type == .wordComment, before.contains(where: { self[$0].type == .ordinalLabel }),
                  before.allSatisfy({ [.ordinalLabel, .wordComment].contains(self[$0].type) }) else { continue }
            result[index] = Demotion.wordComment(self[index])
        }
        return result
    }

    /// Operators and bare months beside a label are demoted as if the label were a word (`Day 3 + abc` and `Day 3 + (abc)` are
    /// none, `Day 3 + km` keeps its operator, `Mar '24` is none), except an operator right before a label (`Day 3 + Day 4`,
    /// `abc - Day 3`).
    func demotedBesideLabels(asWords words: [Token]) -> [Token] {
        let demoted = Dictionary(words.filter { $0.type == .wordComment }.map { ($0.range, $0) }) { first, _ in first }
        let significant = indices.filter { !self[$0].isWhitespace }
        var result = self
        for (position, index) in significant.enumerated() {
            let token = self[index]
            guard let word = demoted[token.range] else { continue }
            if token.type == .operator {
                if position + 1 < significant.count, self[significant[position + 1]].type == .ordinalLabel { continue }
            } else {
                // A relative day stays a date (`today Day 3` = today).
                guard token.type == .datestamp, case .date(let stamp)? = token.value, stamp.type == .nakedMonth else { continue }
            }
            result[index] = word
        }
        return result
    }
}
