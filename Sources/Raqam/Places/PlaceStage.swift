import Foundation

/// Parse stage 5, places, after dates: words that name a place become a `timezone` token carrying the place and its zone. The date stage
/// asks `place(at:_:)` for a zone beside a time (`5pm London`).
extension ParseContext {
    func places(_ input: [Token]) -> [Token] {
        var tokens = input
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        let token = { (k: Int) in k >= 0 && k < significant.count ? tokens[significant[k]] : nil }
        var result: [Token] = []
        var next = 0
        var k = 0
        var dated = false
        let words = PlaceWords(customization)
        // The units stage makes a bare unit after a bracket a conversion; in a time slot it names the place (`(5) mi time` is
        // the time in Michigan, `(5) mi` = 5 mi, `(5) mi time in km` = 8.04672 km).
        for k in significant.indices where tokens[significant[k]].type == .converter && Self.isTimeSlot(k, token) {
            let saved = tokens[significant[k]]
            let parts = saved.children.filter { !$0.isWhitespace }
            guard parts.count == 1, parts[0].type == .unit, !significant[(k + 1)...].contains(where: { [.converter, .converterSymbol].contains(tokens[$0].type) }) else { continue }
            tokens[significant[k]] = parts[0]
            if place(at: k, token, unitWords: true, words) == nil { tokens[significant[k]] = saved }
        }
        while k < significant.count {
            guard Self.placeStarts.contains(tokens[significant[k]].type) || Self.placeRelated.contains(tokens[significant[k]].type) || tokens[significant[k]].subtokens != nil else {
                k += 1
                continue
            }
            let start = tokens[significant[k]]
            let isUnit = start.type == .unit || start.value?.unitValue != nil
            let found = Self.placeStarts.contains(start.type) ? place(at: k, token, unitWords: isUnit && Self.isTimeSlot(k, token), words) : nil
            guard let (place, named) = found, !unitClaimsTime(k + named, token) else {
                // A zone code in a time slot dates the line like a place there (`time in PST to London`).
                dated = dated || Self.isDate(tokens[significant[k]]) || tokens[significant[k]].type == .timezone && Self.isTimeSlot(k, token)
                // A unit naming no place after `time in` converts nothing (`time in kg in g`, `time in EUR in USD` are words;
                // `time at kg to g`, `date in kg to g` and `(5) time in kg in g` = 1,000 g, 1,000 g and 5,000 g); durations stay
                // for the time functions (`time in hours`).
                let current = tokens[significant[k]]
                // Preserved, a unit whose `time` a unit after it claims stays a unit (`5 - ct time g` = Error: incompatible units).
                let keepsUnit = found != nil && preservesAllTokenTypes && current.type == .unit
                if !keepsUnit, found != nil || current.type == .timezone && unitClaimsTime(k + 1, token) {
                    tokens[significant[k]] = current.retyped(.wordComment, .notSpecified, keepChildren: false)
                } else if !keepsUnit, current.type == .unit, current.children.isEmpty, Self.isTimeSlot(k, token),
                          // Not before `in` and an amount, the unit-in-amount function there (`time @ pt in 2 km` = 5.6692913386M pt).
                          !(token(k + 1)?.type == .converterSymbol && token(k + 2)?.type == .unitExpression),
                          let named = TimeZones.named(current.stringValue, followedBy: nil, options: customization.featureFlags.timeZoneParsingOptions), named.words == 1 {
                    // A unit that is a zone code is the zone in a time slot, before a converter too (`time CT in 2 hours` is
                    // none, `time in CT to x` = 10:30 AM).
                    tokens[significant[k]] = source.token(.timezone, spanning: [current], keepChildren: false, metadata: TokenMetadata(timeZone: named.zone))
                } else if !keepsUnit, current.type == .unit, current.children.isEmpty, current.value?.unitValue?.unitType != .duration, token(k + 1)?.type == .converterSymbol,
                   token(k - 1)?.stringValue.lowercased() == "in", token(k - 2)?.stringValue.lowercased() == "time",
                   token(k - 3).map({ $0.type == .number || $0.type == .unitExpression || $0.is(.bracket, .closeBracket) }) != true,
                   PlaceCatalogue.current.place(word: current.stringValue) == nil {
                    tokens[significant[k]] = current.retyped(.wordComment, keepChildren: false)
                }
                if let variable = placeVariable(tokens[significant[k]]) {
                    result += tokens[next..<significant[k]]
                    var named = tokens[significant[k]]
                    named.metadata = named.metadata ?? TokenMetadata()
                    named.metadata?.variable = variable
                    result.append(named)
                    next = significant[k] + 1
                }
                k += 1
                continue
            }
            let target = token(k - 1)?.type == .converterSymbol
            let timed = token(k + named)?.is(.dateWord, .dateWordTime) == true
            let mode = timed ? timeMode(place, at: k, named: named, token) : .leaves
            // A date right after the place serves too (`$5 in Nashville now`, `5 in London time now`).
            let dateAfter = token(k + named).map(Self.isDate) == true || timed && token(k + named + 1).map(Self.isDate) == true
            let converts = target && (dated || dateAfter) && mode != .function
            let length = named + (target && timed && mode == .takes ? 1 : 0)
            let first = significant[k], last = significant[k + length - 1]
            if next == 0 { result.reserveCapacity(tokens.count) }
            result += tokens[next..<first]
            var placeToken = source.token(.timezone, spanning: Array(tokens[first...last]), keepChildren: false, metadata: words.metadata(for: place))
            if target, !converts { placeToken.metadata?.timeZone = nil }
            // A unit word the place took leaves the unit after it stray, also when the units stage read the pair as a
            // conversion (`mi km`): `time in MN kg` is the time in Minnesota and a word.
            if tokens[first].value?.unitValue != nil, let after = token(k + length), let index = significant.dropFirst(k + length).first,
               after.type == .unit && after.children.isEmpty || after.type == .converter && !after.children.contains(where: { $0.type == .converterSymbol }) {
                tokens[index] = after.retyped(.wordComment, keepChildren: false)
            }
            dated = dated || Self.isTimeSlot(k, token)
            result.append(placeToken)
            next = last + 1
            k += length
        }
        guard next > 0 else { return zoneUnitWords(unitTargets(tokens)) }
        result += tokens[next...]
        return zoneUnitWords(unitTargets(result))
    }

    /// An amount whose unit is also a zone code reads as a time in that zone before a zone or place target, so the unit is
    /// a word and the target converts nothing: `5 ct in JST`, `5 pt in est`, `5 ct in London` = 5 (`5 kg in JST` = 5 kg).
    private func zoneUnitWords(_ tokens: [Token]) -> [Token] {
        var tokens = tokens
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        for (k, index) in significant.enumerated() where k + 2 < significant.count {
            // A bare unit before a period the date stage refused is a word (`kg next week + 1` = 1).
            if tokens[index].type == .unit, tokens[index].children.isEmpty, tokens[significant[k + 1]].type == .dateQualifier,
               ["week", "month", "year"].contains(tokens[significant[k + 2]].stringValue.lowercased()) {
                tokens[index] = tokens[index].retyped(.wordComment, .notSpecified, keepChildren: false)
                continue
            }
            // A bare unit after a word and before a place is a word too (`5 kg foo week to London + 1` = 6 kg).
            if k > 0, tokens[index].type == .unit, tokens[index].children.isEmpty, [.wordComment, .dateQualifier, .unidentified].contains(tokens[significant[k - 1]].type),
               tokens[significant[k + 1]].type == .converterSymbol, tokens[significant[k + 2]].value?.placeValue != nil {
                tokens[index] = tokens[index].retyped(.wordComment, .notSpecified, keepChildren: false)
                continue
            }
            let amount = tokens[index], parts = amount.children.filter { !$0.isWhitespace }
            guard amount.type == .unitExpression, parts.map(\.type) == [.number, .unit], tokens[significant[k + 1]].type == .converterSymbol,
                  tokens[significant[k + 2]].type == .timezone,
                  let named = TimeZones.named(parts[1].stringValue, followedBy: nil, options: customization.featureFlags.timeZoneParsingOptions), named.words == 1
            else { continue }
            tokens.replaceSubrange(index...index, with: amount.children.map { $0.type == .unit ? $0.retyped(.wordComment, .notSpecified, keepChildren: false) : $0 })
            return zoneUnitWords(tokens)
        }
        return tokens
    }

    /// A converter target that is both a zone code and a unit is a zone only on a line with a date or a zone or place whose
    /// name is no unit (`now to CT`, `5 kg to CT 3pm`, `London time to CT`, `time in TX to CT`); otherwise it is the unit
    /// (`MO time to CT`, `1 g in ct` = 5 ct, `$5 in pt` is incompatible units, `ct time to pt`). A place the place stage named
    /// and a slot are no target (`time in ct`). Runs after the dates, which the units stage cannot see (`5 kg in pt now` = 5 kg).
    private func unitTargets(_ tokens: [Token]) -> [Token] {
        let units = UnitList.current(customization)
        guard !tokens.contains(where: { Self.isDate($0) || $0.type == .timezone && units.unit($0.stringValue) == nil }) else { return tokens }
        var tokens = tokens
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        let word = { (k: Int) in significant.indices.contains(k) ? tokens[significant[k]].stringValue.lowercased() : nil }
        for (k, index) in significant.enumerated() where k > 0 {
            let token = tokens[index]
            guard token.type == .timezone, token.value?.placeValue == nil, tokens[significant[k - 1]].type == .converterSymbol else { continue }
            // A slot is no target: `time in ct when it is 3pm`, and a zone before its time word names an `X time` function
            // (`3 days ago in pt time`, `5 in CT date`).
            let slot = ["time", "date"].contains(word(k - 2)) && word(k - 1) == "in" || ["time", "date"].contains(word(k + 1)) || word(k + 1) == "local" && word(k + 2) == "time"
            guard !slot, let unit = units.unit(token.stringValue) else { continue }
            tokens[index] = token.retyped(.unit, .notSpecified, keepChildren: false)
            tokens[index].metadata = TokenMetadata(value: .unit(unit))
        }
        return tokens
    }

    /// Matching runs from the end, so a unit naming no place after `time` or `time in` takes the `time` from a place or zone before it, and
    /// both fail: `mo time kg`, `London time days`, `JFK time min`, `CT time in days` are words (`kg time London` is the time in London).
    private func unitClaimsTime(_ k: Int, _ token: (Int) -> Token?) -> Bool {
        guard token(k)?.is(.dateWord, .dateWordTime) == true else { return false }
        let at = token(k + 1)?.stringValue.lowercased() == "in" ? k + 2 : k + 1
        guard let unit = token(at), unit.children.isEmpty, unit.value?.unitValue != nil else { return false }
        return PlaceCatalogue.current.place(word: unit.stringValue) == nil
    }

    /// A variable set to a place carries it from here, so a converter can take it (`3pm Tokyo to x` with `x = Paris`).
    private func placeVariable(_ token: Token) -> Variable? {
        token.type == .variable && token.variable == nil ? placeVariable(named: token.stringValue) : nil
    }

    // Out of line: a `Variable` has no size fixed at compile time, and most tokens are none.
    @inline(never)
    private func placeVariable(named name: String) -> Variable? {
        guard let variable = variables.allVariables().first(where: { $0.name == name }), case .place? = variable.definition?.resolved else { return nil }
        return variable
    }

    /// The token types `place(at:)` can start a place at.
    static let placeStarts = TokenTypes(.wordComment, .unidentified, .grammarArticleWord, .functionName, .unit)
    /// The other childless tokens the stage reads: zones, variables that may hold a place, and dates.
    private static let placeRelated = TokenTypes(.timezone, .variable, .datestamp, .datespan, .unixTimestamp, .iso8601)

    /// A unit word names a place only where a time or date of a place is asked: `time in mi`, `date in mi`, `time at mi`,
    /// `time @ mi`, fr `date à mi`, `mi time`, `time mi`, `mi date`, `mi local time`, `time in mi when it is 3pm` (`now in nm`,
    /// `sunrise in pt`, `PT income tax on $100k` keep the unit). `mi time now` is no slot: the `time` is `time now`'s
    /// (`today in MI time now` converts to miles).
    private static func isTimeSlot(_ k: Int, _ token: (Int) -> Token?) -> Bool {
        func word(_ k: Int) -> String? { token(k)?.stringValue.lowercased() }
        let before = token(k - 1)
        let wordBefore = before?.stringValue.lowercased()
        if wordBefore == "time" || wordBefore == "date" { return true }
        let wordAfter = word(k + 1)
        if wordAfter == "time" || wordAfter == "date", word(k + 2) != "now" { return true }
        if wordAfter == "local", word(k + 2) == "time" { return true }
        guard wordBefore == "in" || wordBefore == "at" || wordBefore == "@" || before?.subType == .prepositionWordAt else { return false }
        let wordTwoBefore = word(k - 2)
        return wordTwoBefore == "time" || wordTwoBefore == "date"
    }

    /// What a converter target before `time` does with it.
    private enum TimeMode {
        /// The target takes the `time` (`3pm London in Heathrow time`).
        case takes
        /// The target is converted to and the `time` is left (`today in CDG time now`, where `time now` is a function).
        case leaves
        /// No converter: the place names an `X time` function (`3pm London in JFK time`).
        case function
    }

    /// A unit word or airport code before `time` names the zone of an `X time` function, not a converter target: `3pm London
    /// in JFK time` and `9am in mi time` are the time in JFK and in Michigan now. Right after `now`, `in` takes an airport
    /// code with its `time` (`now in JFK time`; a zoneless clock does so in the date stage, `3pm in JFK time`), `as` does not
    /// (`now as CDG time`). Before `time now` the code is converted to and leaves the `time` (`today in CDG time now`). A name
    /// always takes the `time` (`3pm London in Heathrow time`, `5 in London time now`).
    private func timeMode(_ place: Place, at k: Int, named: Int, _ token: (Int) -> Token?) -> TimeMode {
        guard let first = token(k) else { return .takes }
        // After a unit `mo in mi time` is none; the converter gives the same value.
        if let unit = token(k - 2), unit.type == .unit, unit.value?.unitValue?.unitType == .duration { return .takes }
        if first.value?.unitValue != nil { return .function }
        guard place.isAirport, place.aliases?.contains(where: { $0.lowercased() == first.stringValue.lowercased() }) == true else { return .takes }
        if token(k + named + 1)?.stringValue.lowercased() == "now" { return .leaves }
        let afterNow = token(k - 1)?.is(.converterSymbol, .converterSymbolIn) == true && token(k - 2).map { $0.type == .datestamp && $0.stringValue.lowercased() == "now" } == true
        return afterNow ? .takes : .function
    }

    /// A converter to a place's zone takes a date before it (`now in Tokyo`, `3 days from now in Tokyo`), and a `time` after
    /// the place (`9am New York in London time`); after anything else `in <place>` is two words (`$5 in Nashville`, `in Paris-Nord`).
    private static func isDate(_ token: Token) -> Bool {
        [.datestamp, .datespan, .unixTimestamp, .iso8601].contains(token.type) || token.children.contains(where: isDate)
    }

    /// The place named from the `k`th significant token on, and how many significant tokens its name takes. A name of several pieces
    /// matches consecutive tokens, whitespace ignored (`New York`, `Port - au - Prince`); `and`, an article or a converter word after the
    /// first piece ends it (`Bosnia and Herzegovina`, `Republic of the Congo`), and a longer name never starts with a unit word (`Stone
    /// Town`; `John F Kennedy` and one-word `time in mi` are places). A zone code beats a one-word place (`IST` is India, not Istanbul),
    /// and a one-word place loses to vocabulary (`per`, `nd`). The US zone names are city aliases (`pacific time` is San Francisco). A unit
    /// the units stage kept is a place in a time slot too (`mo time`), but not before a conversion to an amount of its kind (`time in mo in
    /// 2 hours` converts months).
    func place(at k: Int, _ token: (Int) -> Token?, unitWords: Bool = false, _ words: PlaceWords? = nil) -> (place: Place, length: Int)? {
        // A function name after a converter word with nothing to take is a word too (`5pm in sin`, `time in sin` are Singapore's
        // airport SIN; `sin = 4`, `sin*2` keep the name).
        guard let first = token(k) else { return nil }
        let bareFunction = first.type == .functionName && token(k - 1)?.type == .converterSymbol && token(k + 1).map { ![.number, .subexpression, .bracket, .unitExpression, .variable].contains($0.type) } != false
        guard [.wordComment, .unidentified, .grammarArticleWord].contains(first.type) || bareFunction || unitWords && first.type == .unit && !convertsAmount(k, token), first.children.isEmpty,
              unitWords || first.value?.unitValue == nil else { return nil }
        let text = first.stringValue
        if let custom = customPlace(at: k, token) { return custom }
        let catalogue = words?.catalogue ?? PlaceCatalogue.current
        let names = first.value?.unitValue == nil ? catalogue.names(startingWith: text) : []
        let single = catalogue.place(word: text)
        guard !names.isEmpty || single != nil else { return nil }
        // A zone code starts no place, however long (`3:30pm to west virginia` is in WEST, `West Virginia` the state).
        guard TimeZones.abbreviation(text, options: customization.featureFlags.timeZoneParsingOptions) == nil else { return nil }
        for name in names {
            let matches = (1..<name.pieces.count).allSatisfy { offset in
                guard let next = token(k + offset) else { return false }
                return Self.continuesPlace(next) && next.stringValue.lowercased() == name.pieces[offset]
            }
            if matches { return (name.place, name.pieces.count) }
        }
        // A month word is never a one-word place, even where the date stage left it a word (`Jan time`, `today in Jan time now`
        // are not Jackson's airport JAN).
        guard let place = single, vocabulary.fixture(text[...]) == nil,
              (words?.dateWords ?? DateWords.current(customization)).month(text) == nil else { return nil }
        return (place, 1)
    }

    /// A unit word in a time slot stays a unit only before a conversion to an amount of its kind (`time in mo in 2 hours` =
    /// 0.002737907 months, `time in mi in 2 km` = 1.2427423845 mi); before a bare unit or another kind it names the place
    /// (`time in mi to minutes` = 690 min, `time ct in g` is none, `time at mi in 2 hours` is weekdayAfterTimespan).
    private func convertsAmount(_ k: Int, _ token: (Int) -> Token?) -> Bool {
        guard token(k + 1)?.type == .converterSymbol, !namesZone(k + 2, token), let kind = token(k)?.value?.unitValue?.unitType,
              let target = token(k + 2) else { return false }
        if target.type == .timespan { return kind == .duration }
        return target.type == .unitExpression && target.value?.unitExpressionValue?.unit.unitType == kind
    }

    /// A converter target that leaves the unit word a place: a zone (`time in mi to London`), a bare unit (`time in mi to
    /// km` is none) or a zone code that is also a unit, which `unitTargets` makes the unit (`time mo to ct` is none); not an
    /// amount (`time in mo in 2 hours` converts months).
    private func namesZone(_ k: Int, _ token: (Int) -> Token?) -> Bool {
        guard let target = token(k) else { return false }
        if target.type == .timezone || target.type == .unit && target.children.isEmpty { return true }
        return place(at: k, token) != nil
    }

    /// The catalogues `place(at:)` reads, fetched once by a stage that asks at every token, and only when a token needs them.
    final class PlaceWords {
        private let customization: EngineCustomization
        lazy var catalogue = PlaceCatalogue.current
        lazy var dateWords = DateWords.current(customization)
        /// Tokens of one place share its value and zone.
        private var known: [String: (place: Place, metadata: TokenMetadata)] = [:]

        init(_ customization: EngineCustomization) {
            self.customization = customization
        }

        func metadata(for place: Place) -> TokenMetadata {
            if let known = known[place.name], known.place == place { return known.metadata }
            let metadata = TokenMetadata(value: .place(place), timeZone: place.timeZone)
            known[place.name] = (place, metadata)
            return metadata
        }
    }

    private func customPlace(at k: Int, _ token: (Int) -> Token?) -> (place: Place, length: Int)? {
        for place in customization.customPlaces {
            for name in [place.name] + (place.aliases ?? []) {
                let pieces = PlaceCatalogue.pieces(name.lowercased())
                if !pieces.isEmpty, pieces.indices.allSatisfy({ token(k + $0)?.stringValue.lowercased() == pieces[$0] }) { return (place, pieces.count) }
            }
        }
        return nil
    }

    private static func continuesPlace(_ token: Token) -> Bool {
        ![.conjunctionWord, .grammarArticleWord, .converterSymbol, .unit, .unitExpression].contains(token.type)
            && (token.children.isEmpty || token.children.map(\.stringValue) == [token.stringValue])
    }
}
