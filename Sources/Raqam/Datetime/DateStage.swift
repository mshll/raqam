import Foundation

/// Parse stage 5: dates, clock times, time zones, quarters, ranges, timespans, laptimes, frametimes and unix timestamps. Glued `n/m`
/// fractions and signed numbers are read through: a date may consume them (`12/25/2024`, `Monday - 5pm`).
extension ParseContext {
    func dates(_ tokens: [Token]) -> [Token] {
        guard mayHoldDates(tokens) else { return tokens }
        let tokens = splittingMeridiems(tokens)
        let dated = scanningDates(tokens, impossible: !preservesAllTokenTypes)
        return restoringUnitTargets(pairYears(WeakDates.givesWayToValues(dated) ? scanningDates(tokens, impossible: false) : dated))
    }

    private func scanningDates(_ tokens: [Token], impossible: Bool) -> [Token] {
        var scanner = DateScanner(context: self, tokens: tokens, readsImpossibleDates: impossible)
        return scanner.run()
    }

    /// Between two stamps `intervalBetweenDates` takes clocks as dates, no bare clocks (`today to 5pm`, `5pm to March 4 2024`,
    /// `5pm to 6pm`); beside a function they keep their type (`3pm to JFK time`, `today to 3pm in 2 days`). So do a unit's functions
    /// of its dates (`days until 3pm`, `hours from 3pm to 5pm`; `2 days after 3pm` keeps the clock), and an inclusive interval (`3pm through 4pm`).
    static func datingClockArguments(_ identifier: FunctionIdentifier?, _ arguments: [Token]) -> [Token] {
        guard identifier.map([.calendarUnitToDate, .calendarUnitSinceDate, .calendarUnitBetweenDates, .inclusiveIntervalBetweenDates].contains) == true
            || identifier == .intervalBetweenDates && arguments.filter({ $0.type == .datestamp }).count >= 2 else { return arguments }
        return arguments.map { $0.is(.datestamp, .clockstamp) ? $0.retyped(.datestamp, .notSpecified) : $0 }
    }

    /// A quarter pair carries the year of a dated stamp before it, so it shows a year unless that one is this year
    /// (`2024 March Q1 Q2`, `March 4 2025 Q1 Q2` = January 1, 2026; `2026 March Q1 Q2` = January 1).
    private func pairYears(_ tokens: [Token]) -> [Token] {
        let dated: Set<Datestamp.DatestampType> = [.nakedYear, .monthAndYear, .dayMonthYear, .dayMonthYearAndWeekday]
        var year: Int?
        let calendar = customization.calendar
        return tokens.replacing { _, token in
            token.type == .datestamp ? Self.pairingYear(token, &year, dated: dated, calendar) : nil
        }
    }

    // Out of line: `Datestamp` and `Calendar` have no size fixed at compile time, and a closure holding them sizes its stack
    // frame at run time on every token.
    @inline(never)
    private static func pairingYear(_ token: Token, _ year: inout Int?, dated: Set<Datestamp.DatestampType>, _ calendar: Calendar) -> Token? {
        guard case .date(var stamp)? = token.value else { return nil }
        if stamp.type == .quarter, token.children.count(where: { $0.type == .dateWord }) > 1, let year, stamp.representedComponents?.year == nil {
            stamp.representedComponents = DateComponents(year: year)
            var token = token
            token.metadata?.value = .date(stamp)
            return token
        }
        if dated.contains(stamp.type) { year = stamp.representedComponents?.year ?? calendar.component(.year, from: stamp.date) }
        return nil
    }

    /// `Q1 in days` = 90 days: the units stage reads no value before `in` and makes the unit a word; after a datespan it
    /// is the converter's unit again.
    private func restoringUnitTargets(_ tokens: [Token]) -> [Token] {
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        var result = tokens
        for (position, index) in significant.enumerated() where tokens[index].type == .datespan && position + 2 < significant.count {
            let symbol = tokens[significant[position + 1]], target = tokens[significant[position + 2]]
            guard symbol.type == .converterSymbol, target.type == .wordComment, case .unit? = target.value else { continue }
            result[significant[position + 2]] = target.retyped(.unit, .notSpecified, keepChildren: false)
        }
        return result
    }

    /// Whether a number with a word glued to it is the day or year of a month before it, an article, preposition, comma or day between
    /// (`Mar 3abc` = March 3, `Mar the 3abc`, `March 2024abc`, `Mar 3 2024abc`; not `5 Mar 3abc` or `Mar foo 3abc`).
    func isDated(_ number: Token, before tokens: ArraySlice<Token>) -> Bool {
        let digits = number.stringValue
        guard customization.featureFlags.calendarCalculations, digits.allSatisfy(\.isASCIIDigit), let value = Int(digits) else { return false }
        let isYear = digits.count == 4 && value >= 1000
        guard isYear || digits.count <= 2 && (1...31).contains(value) else { return false }
        let previous = Array(tokens.lazy.reversed().filter { !$0.isWhitespace }.prefix(4))
        let words = DateWords.current(customization)
        guard let place = previous.prefix(2).firstIndex(where: { words.month($0.stringValue) != nil }) else { return false }
        // An ordinal and the number of an amount are days too (`5th May 5abc`, `$5 May 5abc`).
        let isDay = { (token: Token) in token.type == .ordinalNumber || [.number, .unitExpression].contains(token.type) && (token.children.last { $0.type == .number } ?? token).stringValue.count <= 2 }
        if place == 1, isDay(previous[0]) { return isYear }
        let isJoiner = { (token: Token) in [.grammarArticleWord, .prepositionWord, .grammarPossessiveWord, .comma].contains(token.type) }
        guard place == 0 || isJoiner(previous[0]) else { return false }
        return isYear || previous[(place + 1)...].first { !isJoiner($0) }.map(isDay) != true
    }

    /// `11a.m.`, `10:00P.M.`: the lexer glues the hour to `a.m`; read as the hour and the dotted meridiem. After `H:` the minutes leave any
    /// glued word (`5:00abc` = 5:00 AM, `5:00A.M.`), as does the day of `YYYY-MM-` (`2024-04-26の月相`).
    func splittingMeridiems(_ tokens: [Token]) -> [Token] {
        let vocabulary = Vocabulary.current(locale: customization.locale)
        let meridiem = { (word: String) in
            vocabulary.phrases[word]?.first { $0.lexemes == [word, "."] && [.dateWordAm, .dateWordPm].contains($0.fixture?.subType) }?.fixture?.subType
        }
        let isGlued = { (left: Token, right: Token) in left.range.upperBound == right.range.location }
        var result = TokenRewrite(tokens)
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            guard [.wordComment, .numberCluster].contains(token.type), token.children.count == 2,
                  token.children[0].stringValue.split(separator: ".", omittingEmptySubsequences: false).count <= 2,
                  token.children[0].stringValue.allSatisfy({ $0.isASCIIDigit || $0 == "." }), token.children[0].stringValue.first?.isASCIIDigit == true,
                  token.children[0].stringValue.last?.isASCIIDigit == true,
                  let value = Decimal(string: token.children[0].stringValue, locale: NumberSyntax.posix) else {
                result.keep(index)
                index += 1
                continue
            }
            let number = source.token(.number, .decimalNumber, spanning: [token.children[0]], keepChildren: false, metadata: TokenMetadata(value: .decimal(value)))
            if index + 1 < tokens.count, tokens[index + 1].stringValue == ".", isGlued(token, tokens[index + 1]), let subType = meridiem(token.children[1].stringValue) {
                result.append(contentsOf: [number, source.token(.dateWord, subType, spanning: [token.children[1], tokens[index + 1]])])
                index += 2
                continue
            }
            let afterClock = index >= 2 && tokens[index - 1].type == .colon && tokens[index - 2].type == .number
            let afterISO = index >= 4 && tokens[index - 1].is(.operator, .subtractionOperator) && tokens[index - 3].is(.operator, .subtractionOperator)
                && tokens[index - 2].stringValue.count == 2 && tokens[index - 4].stringValue.count == 4 && isGlued(tokens[index - 4], tokens[index - 3])
                && isGlued(tokens[index - 3], tokens[index - 2]) && token.children[0].stringValue.count == 2
            if (afterClock || afterISO) && isGlued(tokens[index - 1], token) && isGlued(tokens[index - 2], tokens[index - 1]) || isDated(token.children[0], before: tokens[..<index]) {
                result.append(contentsOf: [number, token.children[1].type == .unidentified ? token.children[1].retyped(.wordComment) : token.children[1]])
                index += 1
                continue
            }
            result.keep(index)
            index += 1
        }
        return result.tokens
    }
}

struct DateScanner {
    /// What a form reads: a finished token, or a date whose token is built only when the line keeps it (`dateLimit`).
    enum Reading {
        case token(Token)
        case date(UnbuiltDate)
    }

    final class UnbuiltDate {
        let subType: TokenSubType
        let run: DateRun
        let stamp: Datestamp

        init(_ subType: TokenSubType, _ run: DateRun, _ stamp: Datestamp) {
            self.subType = subType
            self.run = run
            self.stamp = stamp
        }
    }

    private typealias Replacement = (range: ClosedRange<Int>, token: Token, leading: [Token])

    let words: DateWords
    let environment: DateEnvironment
    let original: [Token]
    /// Top-level tokens with fractions and signed numbers opened into their leaves; `owner` maps each atom to its original token.
    let atoms: [Token]
    let owner: [Int]
    let sig: [Int]
    /// The plain integer of each significant token, read once: the forms ask it many times per token.
    private let integers: [(value: Int32, digits: Int8)]
    /// The readings of the scan so far; one that `dateLimit` later readings follow is unread, and gone from here.
    private var readings: [(range: ClosedRange<Int>, reading: Reading, leading: [Token])?] = []
    /// The month and weekday each significant token names, looked up once: the forms ask them many times per token.
    private var calendarNames: [(month: UInt8, weekday: UInt8)] = []
    /// Each replacement is its last token, after any it splits off before it (`2025-03-03T10:00`).
    private var replacements: [Replacement] = []
    /// What later forms ask of the last replacement while the scan runs.
    private var lastDate: LastDate?
    let memo: DateRunMemo
    let hasDateContext: Bool
    let lastLoneSignedAmount: Int?
    private let openedAmounts: Set<Int>
    private let yearAmounts: Set<Int>
    /// A `%` anywhere on the line keeps `5 km to 2000` an amount (`5 km to 2000 at 10%` = 1,995 km; `5 km to 2000 mod 3` = 2 km reads the year).
    let readsAmountYears: Bool
    let firstDuration: Int?
    let hasDurationUnit: Bool
    let hasTimeWord: Bool
    /// With `calendarCalculations` off there are no dates, only durations: lap times, frame times, compound timespans and `H:MM` (`June 6`
    /// = 6, `12:30` = 12 hours 30 min, `1 year 2 months` stays a timespan).
    let readsCalendar: Bool
    let readsMonthFirst: Bool
    /// Whether a date whose month lacks its day is a date without a value (`Feb 30 2024`) or the numbers it is written with.
    let readsImpossibleDates: Bool
    // Last: it has no size fixed at compile time, so the offset of a field after it is read at run time.
    let context: ParseContext

    init(context: ParseContext, tokens: [Token], readsImpossibleDates: Bool = false) {
        self.context = context
        self.readsImpossibleDates = readsImpossibleDates
        readsMonthFirst = context.customization.locale.prefersMonthFirst
        readsCalendar = context.customization.featureFlags.calendarCalculations
        words = DateWords.current(context.customization)
        environment = DateEnvironment(customization: context.customization, now: context.customization.clock())
        original = tokens
        var atoms: [Token] = []
        var owner: [Int] = []
        readsAmountYears = !tokens.contains { $0.type == .percentageSymbol }
        let yearAmounts = readsAmountYears ? Self.yearsAfterAmounts(tokens) : []
        let openedAmounts = Self.hoursBeforeAirports(tokens, context).union(Self.daysBeforeMonths(tokens, words: words))
            .union(Self.quartersInClusters(tokens))
            .union(Self.ordinalsAfterQuarters(tokens, words: words))
            .union(Self.secondsBeforeUnits(tokens))
            .union(yearAmounts)
        self.openedAmounts = openedAmounts
        self.yearAmounts = yearAmounts
        // With nothing to open the atoms are the tokens, in the same storage.
        let opens = !openedAmounts.isEmpty || tokens.contains { $0.type == .fraction || Self.isSigned($0) }
        if !opens {
            atoms = tokens
            owner = Array(tokens.indices)
        }
        for index in tokens.indices where opens {
            let token = tokens[index]
            guard openedAmounts.contains(index) || Self.isSigned(token) || token.type == .fraction else {
                atoms.append(token)
                owner.append(index)
                continue
            }
            for leaf in openedAmounts.contains(index) ? (token.type == .ordinalNumber ? Self.leaves(ordinal: token) : token.children) : Self.opened(token) {
                atoms.append(leaf)
                owner.append(index)
            }
        }
        self.atoms = atoms
        self.owner = owner
        let sig = atoms.indices.filter { !atoms[$0].isWhitespace }
        self.sig = sig
        memo = DateRunMemo(count: sig.count)
        integers = sig.map { Self.integer(atoms[$0]).map { (Int32($0.value), Int8($0.digits)) } ?? (0, 0) }
        lastLoneSignedAmount = SignedAmounts.last(atoms)
        hasDateContext = tokens.contains(where: Self.isDuration)
        let durations = sig.indices.filter { Self.isDuration(atoms[sig[$0]]) }
        firstDuration = durations.first
        hasTimeWord = sig.contains { atoms[$0].is(.dateWord, .dateWordTime) }
        hasDurationUnit = durations.contains { atoms[sig[$0]].type == .unit }
        calendarNames = sig.indices.map { k in calendarWord(k).map { (UInt8(words.month($0) ?? 0), UInt8(words.weekday($0) ?? 0)) } ?? (0, 0) }
    }

    /// `€20 LHR` is 8:00 PM: a prefixed amount of 13 to 23 before an airport in capitals opens, so the hour can be a clock.
    private static func hoursBeforeAirports(_ tokens: [Token], _ context: ParseContext) -> Set<Int> {
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        let token = { (k: Int) in k < significant.count ? tokens[significant[k]] : nil }
        var opened = Set<Int>()
        for (k, index) in significant.enumerated() {
            let parts = tokens[index].children
            guard tokens[index].type == .unitExpression, parts.map(\.type) == [.unit, .number], parts[1].stringValue.count == 2,
                  let hour = Int(parts[1].stringValue), (13...23).contains(hour),
                  let found = context.place(at: k + 1, token), case .airport = found.place.type,
                  (k + 1...k + found.length).allSatisfy({ token($0).map { $0.stringValue == $0.stringValue.uppercased() } == true }) else { continue }
            opened.insert(index)
        }
        return opened
    }

    /// `€13 JAN` = January 13, `$20 Jan` = January 20: a prefixed amount of a whole number before a month opens, so the number
    /// can be the day (`€32 Jan`, `€13.5 Jan` and `13€ Jan` stay amounts).
    private static func daysBeforeMonths(_ tokens: [Token], words: DateWords) -> Set<Int> {
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        var opened = Set<Int>()
        for (k, index) in significant.enumerated() where k + 1 < significant.count && tokens[index].type == .unitExpression {
            let parts = tokens[index].children.filter { !$0.isWhitespace }
            guard case .unitExpression(let money)? = tokens[index].value, money.unit.unitType == .currency,
                  parts.map(\.type) == [.unit, .number], parts[1].stringValue.count <= 2, parts[1].stringValue.allSatisfy(\.isASCIIDigit),
                  words.month(tokens[significant[k + 1]].stringValue) != nil else { continue }
            opened.insert(index)
        }
        return opened
    }

    /// `10:00:00 USD` is a lap time: an amount of the seconds after `h:mm:` opens, so the number ends the lap time and the
    /// unit is a word (`10:00 USD` stays $0.00).
    private static func secondsBeforeUnits(_ tokens: [Token]) -> Set<Int> {
        let glued = { (a: Token, b: Token) in a.range.location + a.range.length == b.range.location }
        return Set(tokens.indices.dropFirst(4).filter { index in
            guard tokens[index].type == .unitExpression else { return false }
            let parts = tokens[index].children.filter { !$0.isWhitespace }
            let run = tokens[(index - 4)..<index]
            guard parts.map(\.type) == [.number, .unit], parts[0].stringValue.count == 2,
                  parts[0].stringValue.allSatisfy(\.isASCIIDigit), run.map(\.type) == [.number, .colon, .number, .colon] else { return false }
            return zip(run, run.dropFirst() + [parts[0]]).allSatisfy(glued)
        })
    }

    /// `5Q3` = 5: a quarter glued after a number is a quarter, which then falls back to a word beside the number.
    private static func quartersInClusters(_ tokens: [Token]) -> Set<Int> {
        Set(tokens.indices.filter { index in
            let parts = tokens[index].children
            guard tokens[index].is(.numberCluster, .numberHeadCluster), parts.count == 2, parts[0].type == .number, parts[1].type == .unidentified else { return false }
            return isQuarterWord(parts[1].stringValue)
        })
    }

    /// `Q1 5th March` is words: a quarter takes the day number of an ordinal after it, alone or across one word that names no
    /// day (`Q1, 5th`, `Q1 until 5th`; `Q1 Jan 5th` = January 5), and leaves its suffix.
    private static func ordinalsAfterQuarters(_ tokens: [Token], words: DateWords) -> Set<Int> {
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        let between: Set<TokenType> = [.wordComment, .unidentified, .grammarArticleWord, .comma, .prepositionWord, .grammarPossessiveWord]
        let isQuarter = { (k: Int) in k >= 0 && isQuarterWord(tokens[significant[k]].stringValue) }
        let isBetween = { (token: Token) in
            between.contains(token.type) && words.month(token.stringValue) == nil && words.weekday(token.stringValue) == nil
        }
        return Set(significant.indices.compactMap { k -> Int? in
            let index = significant[k]
            guard tokens[index].type == .ordinalNumber, case .decimal(let value)? = tokens[index].value, value.isInteger, (1...31).contains(value),
                  isQuarter(k - 1) || k >= 1 && isBetween(tokens[significant[k - 1]]) && isQuarter(k - 2) else { return nil }
            return index
        })
    }

    static func isQuarterWord(_ text: String) -> Bool {
        text.count == 2 && (text.first == "Q" || text.first == "q") && Int(text.dropFirst()).map { (1...4).contains($0) } == true
    }

    static func leaves(ordinal token: Token) -> [Token] {
        let digits = token.stringValue.prefix { $0.isASCIIDigit }.count
        let number = Token(type: .number, subType: .decimalNumber, stringValue: String(token.stringValue.prefix(digits)), range: Token.Range(location: token.range.location, length: digits), metadata: token.metadata)
        let suffix = Token(type: .ordinalSuffix, stringValue: String(token.stringValue.dropFirst(digits)), range: Token.Range(location: token.range.location + digits, length: token.range.length - digits))
        return [number, suffix]
    }

    /// `5 kg to 2000 kg` = 5 kg: an amount of a year after a non-money amount and `to` opens, so the number can be the year and
    /// its unit a word.
    private static func yearsAfterAmounts(_ tokens: [Token]) -> Set<Int> {
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        var opened = Set<Int>()
        for k in significant.indices.dropFirst(2) where tokens[significant[k]].type == .unitExpression {
            let index = significant[k]
            guard holdsYear(tokens[index]),
                  tokens[significant[k - 1]].is(.converterSymbol, .converterSymbolTo) || tokens[significant[k - 1]].is(.operator, .reverseSubtractionOperator),
                  isYearAmount(tokens[significant[k - 2]]) else { continue }
            opened.insert(index)
        }
        return opened
    }

    static func holdsYear(_ amount: Token) -> Bool {
        let parts = amount.children.filter { !$0.isWhitespace }
        guard parts.map(\.type) == [.number, .unit], case .decimal(let value)? = parts[0].value else { return false }
        return value.isInteger && value >= 1000 && value <= 5000
    }

    static func isYearAmount(_ token: Token) -> Bool {
        switch token.value {
        case .unit?: token.type == .unit || token.type == .wordComment
        case .unitExpression(let expression)?: !expression.unit.identifier.isCurrency
        default: false
        }
    }

    private static func opened(_ token: Token) -> [Token] {
        if isSigned(token) { return token.children }
        guard token.type == .fraction else { return [token] }
        return token.children.flatMap(opened)
    }

    /// A number the lexer signed after a word (`Monday - 5pm`): its sign stays an operator when a date takes the number.
    private static func isSigned(_ token: Token) -> Bool {
        token.type == .number && token.children.first?.type == .operator && token.children.last?.type == .number
    }

    static func isDuration(_ token: Token) -> Bool {
        switch token.value {
        case .unitExpression(let expression)?: return expression.unit.identifier.unitType == .duration
        case .unit(let unit)?: return unit.identifier.unitType == .duration
        default: return token.children.contains(where: isDuration)
        }
    }

    mutating func run() -> [Token] {
        run(startingOn: Self.startTypes)
    }

    /// Tries the forms on tokens of `types`; for nil on every token, which the tests compare the skips with.
    @inline(__always)
    mutating func run(startingOn types: TokenTypes?) -> [Token] {
        var k = 0
        while k < sig.count {
            memo.forget(before: k)
            if let types, !mayStart(k, types) || isAmongPlainNumbers(k) {
                k += 1
                continue
            }
            if let (end, tokens) = timeAfterISODate(k) {
                replace(k, end, with: .token(tokens.last!), leading: Array(tokens.dropLast()))
                k = end
            } else if let (end, reading) = match(k) {
                replace(k, end, with: reading)
                k = end
            } else {
                k += 1
            }
        }
        for (range, reading, leading) in readings.suffix(Self.dateLimit).compactMap({ $0 }) {
            replacements.append((range, built(reading), leading))
        }
        failingOrdinalDays()
        datingClocks()
        return output()
    }

    // WARNING: exact only while every form starts on one of these types.
    static let startTypes: TokenTypes = [
        .ordinalWord,
        .number, .ordinalNumber, .numberWord, .unitExpression, .unit, .variable, .functionName, .wordComment, .unidentified, .dateWord, .timezone,
        .dateComponents, .dateQualifier, .converterSymbol,
    ]

    /// `the` starts a day (`the 4th of March`), any article a place, which only the time after a date reads here.
    private func mayStart(_ k: Int, _ types: TokenTypes) -> Bool {
        let atom = atoms[sig[k]]
        if atom.type == .grammarArticleWord { return atom.subType == .definiteGrammarArticleWord || lastDate.map { k > 0 && $0.end == sig[k - 1] } == true }
        return types.contains(atom.type)
    }

    // WARNING: exact only while no date form starts on a plain integer with plain integers alone within two significant tokens.
    private func isAmongPlainNumbers(_ k: Int) -> Bool {
        guard ((k - 2)...(k + 2)).allSatisfy({ $0 < 0 || $0 >= sig.count || integer($0) != nil }) else { return false }
        return lastDate.map { $0.end < sig[max(0, k - 2)] } ?? true
    }

    /// An ordinal day that cannot join the date beside it fails, and both become words: before a relative day (`1st today`), a day the
    /// month lacks on either side (`32nd March`, `March 32nd`, `Feb 29th` in 2026; `29th Feb 2025` = 2,025), a day past 31 after a quarter
    /// (`Q1 32nd`). The other orders keep the date (`today 1st`, `32nd Q1`).
    private mutating func failingOrdinalDays() {
        let relativeDays: Set<Datestamp.DatestampType> = [.today, .tomorrow, .yesterday, .now]
        // Preserved or with cadences, the ordinal stays a token of its own and a relative day after it stays a date (`2nd today`).
        let keepsRelativeDays = context.preservesAllTokenTypes || context.customization.featureFlags.cadenceParsing
        var replacements = self.replacements
        var failed = Set<Int>()
        // A failed relative day or quarter shows as a word over its own word (a month falls back to its atoms).
        let asWord = { (token: Token) in token.retyped(.wordComment, .notSpecified, children: token.children.map { $0.retyped(.wordComment, .notSpecified, keepChildren: false) }) }
        for (k, atom) in sig.enumerated() where atoms[atom].type == .ordinalNumber {
            guard case .decimal(let value)? = atoms[atom].value, value.isInteger, value > 0, !replacements.contains(where: { $0.range.contains(atom) }) else { continue }
            // A day past Int is no day, as 40 is not (`Q1 18446744073709551617th` = `Q1 40th`); Int.max is Foundation's undefined
            // day, which any month accepts.
            let day = min(value.checkedInt ?? .max, .max - 1)
            let before = k > 0 ? replacements.firstIndex { $0.range.upperBound == sig[k - 1] } : nil
            let after = k + 1 < sig.count ? replacements.firstIndex { $0.range.lowerBound == sig[k + 1] } : nil
            let stamp = { (index: Int) -> Datestamp? in
                replacements[index].token.type == .datestamp ? replacements[index].token.value?.datestampValue : nil
            }
            if let after, let date = stamp(after), relativeDays.contains(date.type), !keepsRelativeDays { replacements[after].token = asWord(replacements[after].token) }
            for index in [before, after].compactMap({ $0 }) {
                guard let date = stamp(index), date.type == .nakedMonth || date.type == .monthAndYear else { continue }
                let parts = environment.calendar.dateComponents([.year, .month], from: date.date)
                if !environment.isValid(year: parts.year ?? 0, month: parts.month ?? 0, day: day) { failed.insert(index) }
            }
            if let before, day > 31, !context.preservesAllTokenTypes, replacements[before].token.type == .datespan, replacements[before].token.value?.datespanValue?.type == .quarter {
                replacements[before].token = asWord(replacements[before].token)
            }
        }
        self.replacements = failed.isEmpty ? replacements : replacements.enumerated().filter { !failed.contains($0.offset) }.map(\.element)
    }

    /// A clock after a date and `-` is that date's time, no bare clock (`today - 5pm`, `March 4 2024 - 5pm`; `5pm - today`,
    /// `5pm - 3pm` and `today + 5pm` keep it). Across `to` see `ParseContext.datingClockArguments`.
    private mutating func datingClocks() {
        let (atoms, sig) = (self.atoms, self.sig)
        var start = 0
        for index in replacements.indices.dropFirst() where replacements[index].token.is(.datestamp, .clockstamp) {
            while start < sig.count, sig[start] < replacements[index].range.lowerBound { start += 1 }
            guard start >= 2, start < sig.count, sig[start] == replacements[index].range.lowerBound, atoms[sig[start - 1]].is(.operator, .subtractionOperator),
                  replacements[index - 1].range.upperBound == sig[start - 2], replacements[index - 1].token.is(.datestamp, .notSpecified) else { continue }
            replacements[index].token = replacements[index].token.retyped(.datestamp, .notSpecified)
        }
    }

    /// The date pieces of a line are read from the last, at most 200 times; an earlier date stays an unread `dateComponents` token and the
    /// rest of its span its pieces, a sign joining the number after it (`March 4 - 10` joined by ` to ` 201 times starts `March 4`, `- 10`,
    /// `to` and gives 0 days).
    static let dateLimit = 200

    private mutating func replaceUnread(_ range: ClosedRange<Int>, _ reading: Reading) {
        var last = range.upperBound
        if case .token(let token) = reading {
            let core = token.type == .datespan ? token.children.first ?? token : token
            guard let end = range.last(where: { atoms[$0].range.upperBound <= core.range.upperBound }) else { return }
            last = end
        }
        let start = atoms[range.lowerBound].range.lowerBound
        let head = context.source.token(.dateComponents, Token.Range(location: start, length: atoms[last].range.upperBound - start))
        replacements.append((range.lowerBound...last, head, []))
        guard last < range.upperBound, let sign = ((last + 1)...range.upperBound).first(where: { !atoms[$0].isWhitespace }), sign < range.upperBound,
              atoms[sign].is(.operator, .subtractionOperator) || atoms[sign].is(.operator, .additionOperator),
              let target = ((sign + 1)...range.upperBound).first(where: { !atoms[$0].isWhitespace }), atoms[target].type == .number,
              case .decimal(let value)? = atoms[target].value else { return }
        let signed = atoms[sign].subType == .subtractionOperator ? -value : value
        replacements.append((sign...target, context.source.token(.number, .decimalNumber, spanning: Array(atoms[sign...target]), metadata: TokenMetadata(value: .decimal(signed))), []))
    }

    func built(_ reading: Reading) -> Token {
        switch reading {
        case .token(let token): token
        case .date(let date): token(.datestamp, date.subType, date.run, value: .date(date.stamp))
        }
    }

    func reading(_ subType: TokenSubType, _ run: DateRun, _ stamp: Datestamp) -> Reading {
        // Only a line of more significant tokens than the limit can hold unread dates.
        let date = UnbuiltDate(subType, run, stamp)
        return sig.count > Self.dateLimit ? .date(date) : .token(built(.date(date)))
    }

    struct LastDate {
        fileprivate let end: Int
        let type: TokenType
        let subType: TokenSubType
        /// The type of a `.date` value, and whether that value has a zone.
        let stampType: Datestamp.DatestampType?
        let hasZone: Bool
        let isNakedMonth: Bool
        let isQuarter: Bool
        fileprivate let reading: Reading

        fileprivate init(_ reading: Reading, end: Int) {
            self.end = end
            self.reading = reading
            let stamp: Datestamp?
            switch reading {
            case .date(let date):
                type = .datestamp
                subType = date.subType
                stamp = date.stamp
                isNakedMonth = date.stamp.type == .nakedMonth
                isQuarter = false
            case .token(let token):
                type = token.type
                subType = token.subType
                let value = token.value
                if case .date(let date)? = value { stamp = date } else { stamp = nil }
                isNakedMonth = (stamp ?? value?.datestampValue)?.type == .nakedMonth
                isQuarter = value?.datespanValue?.type == .quarter
            }
            stampType = stamp?.type
            hasZone = stamp?.hasTimezone ?? false
        }
    }

    /// Whether `date` is a datestamp with a month word and no zone word.
    func namesMonth(_ date: LastDate) -> Bool {
        guard date.type == .datestamp else { return false }
        let children = built(date.reading).children
        return children.contains { $0.subType == .dateWordMonthOfYear } && !children.contains { $0.type == .timezone }
    }

    /// The last replacement when it ends at significant token `k`. Date runs read the replacements only through here, so the memo
    /// knows the earliest atom a run compared with the last replacement's end.
    func lastDate(endingAt k: Int) -> LastDate? {
        guard k >= 0, k < sig.count else { return nil }
        memo.earliest = min(memo.earliest, sig[k])
        guard let lastDate, lastDate.end == sig[k] else { return nil }
        return lastDate
    }

    /// How many readings the scan has made and the atom the last one ends at, which the memo's entries are checked against.
    var scanned: (count: Int, end: Int) { (readings.count, lastDate?.end ?? -1) }

    /// A day can take a clock across a word only when the next group does not (deep recursion along the line), so each run is
    /// read once per start. A stored run stays valid while no replacement was added, or while the last replacement ends before
    /// every atom the run compared it with, then and now.
    func dateRun(_ k: Int) -> DateRun? {
        let (count, end) = scanned
        if let entry = memo.runs[k], entry.isValid(count: count, end: end) {
            memo.earliest = min(memo.earliest, entry.earliest)
            return entry.run
        }
        let outer = memo.earliest
        memo.earliest = .max
        let run = uncachedDateRun(k)
        memo.runs[k] = DateRunMemo.Entry(run, count: count, end: end, earliest: memo.earliest)
        memo.earliest = min(outer, memo.earliest)
        return run
    }

    private mutating func replace(_ start: Int, _ end: Int, with reading: Reading, leading: [Token] = []) {
        readings.append((sig[start]...sig[end - 1], reading, leading))
        lastDate = LastDate(reading, end: sig[end - 1])
        let past = readings.count - Self.dateLimit - 1
        if past >= 0, let (range, unread, _) = readings[past] {
            replaceUnread(range, unread)
            readings[past] = nil
        }
    }

    /// New tokens replace their atoms; fractions and signed numbers none of whose atoms were consumed come back whole.
    private func output() -> [Token] {
        var isConsumed = Array(repeating: false, count: original.count)
        for replacement in replacements {
            for atom in replacement.range { isConsumed[owner[atom]] = true }
        }
        var result = TokenRewrite(original)
        var atom = 0
        var next = 0
        while atom < atoms.count {
            if next < replacements.count, replacements[next].range.lowerBound == atom {
                if !replacements[next].leading.isEmpty { result.append(contentsOf: replacements[next].leading) }
                result.append(replacements[next].token)
                atom = replacements[next].range.upperBound + 1
                next += 1
                continue
            }
            let index = owner[atom]
            let isOpened = original[index].type == .fraction || Self.isSigned(original[index]) || openedAmounts.contains(index)
            if isOpened, !isConsumed[index] {
                result.keep(index)
                while atom < atoms.count, owner[atom] == index { atom += 1 }
                continue
            }
            // The unit stays a converter's target (`$10 in EUR 1 Jan 2020`).
            if openedAmounts.contains(index), atoms[atom].type == .unit,
               original[..<index].last(where: { !$0.isWhitespace })?.type != .converterSymbol || yearAmounts.contains(index) {
                result.append(atoms[atom].retyped(.wordComment, .notSpecified))
            } else if context.preservesAllTokenTypes, atoms[atom].type == .wordComment, words.month(atoms[atom].stringValue) != nil {
                // Preserved, a month word no date took is still a month word (`March`, `32nd March`).
                result.append(atoms[atom].retyped(.dateWord, .dateWordMonthOfYear))
            } else if atoms[atom].type == .converterSymbol {
                result.append(withEnvironment(atoms[atom]))
            } else if isOpened {
                result.append(atoms[atom])
            } else {
                result.keep(index)
            }
            atom += 1
        }
        return result.tokens
    }

    /// Converters on numbers and durations need the calendar and the clock: the symbol carries an untyped stamp of now, which
    /// does not make the line time dependent (`1709573400 to date`).
    private func withEnvironment(_ symbol: Token) -> Token {
        var token = symbol
        var metadata = token.metadata ?? TokenMetadata()
        metadata.value = environment.clockValue
        token.metadata = metadata
        return token
    }

    func make(_ type: TokenType, _ start: Int, _ end: Int, subType: TokenSubType = .notSpecified, value: EvaluationResult) -> Token {
        token(type, subType, DateRun(start: start, end: end), value: value)
    }

    // MARK: Token access

    func token(_ k: Int) -> Token? {
        k >= 0 && k < sig.count ? atoms[sig[k]] : nil
    }

    func glued(_ k: Int) -> Bool {
        guard k >= 0, k + 1 < sig.count else { return false }
        return atoms[sig[k]].range.upperBound == atoms[sig[k + 1]].range.location
    }

    func integer(_ k: Int) -> (value: Int, digits: Int)? {
        guard k >= 0, k < sig.count, case let (value, digits) = integers[k], digits > 0 else { return nil }
        return (Int(value), Int(digits))
    }

    func monthNamed(_ k: Int) -> Int? {
        k >= 0 && k < sig.count && calendarNames[k].month > 0 ? Int(calendarNames[k].month) : nil
    }

    func weekday(_ k: Int) -> Int? {
        k >= 0 && k < sig.count && calendarNames[k].weekday > 0 ? Int(calendarNames[k].weekday) : nil
    }

    private static func integer(_ token: Token) -> (value: Int, digits: Int)? {
        guard token.is(.number, .decimalNumber), token.subtokens == nil else { return nil }
        let digits = token.stringValue.utf8
        guard !digits.isEmpty, digits.count <= 9, digits.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) else { return nil }
        return (digits.reduce(0) { $0 * 10 + Int($1 - UInt8(ascii: "0")) }, digits.count)
    }

    func word(_ k: Int) -> String? {
        guard k >= 0, k < sig.count, Self.wordTypes.contains(atoms[sig[k]].type) else { return nil }
        return atoms[sig[k]].stringValue
    }

    private static let wordTypes = TokenTypes(.wordComment, .unidentified, .dateWord, .timezone, .dateComponents)

    /// A unit the units stage made a word names no weekday or month (ja `until日` is none, not Sunday).
    func calendarWord(_ k: Int) -> String? {
        if k >= 0, k < sig.count, atoms[sig[k]].type == .wordComment, case .unit? = atoms[sig[k]].value { return nil }
        return word(k)
    }

    func isType(_ k: Int, _ type: TokenType, _ subType: TokenSubType? = nil) -> Bool {
        k >= 0 && k < sig.count && atoms[sig[k]].is(type, subType)
    }

    func isWord(_ k: Int, _ text: String) -> Bool {
        token(k)?.stringValue.lowercased() == text
    }
}

final class DateRunMemo {
    final class Entry {
        let run: DateRun?
        let count: Int
        let end: Int
        let earliest: Int

        init(_ run: DateRun?, count: Int = 0, end: Int = -1, earliest: Int = .max) {
            self.run = run
            self.count = count
            self.end = end
            self.earliest = earliest
        }

        func isValid(count: Int, end: Int) -> Bool {
            DateRunMemo.isValid(self.count, self.end, earliest, count: count, end: end)
        }
    }

    /// Whether the quarter at a significant token pairs with the next one, kept as a run is.
    struct QuarterPair {
        let pairs: Bool
        let count: Int
        let end: Int
        let earliest: Int

        func isValid(count: Int, end: Int) -> Bool {
            DateRunMemo.isValid(self.count, self.end, earliest, count: count, end: end)
        }
    }

    /// What was read with `storedCount` readings, the last ending at `storedEnd`, holds with `count` ending at `end`.
    @inline(__always)
    private static func isValid(_ storedCount: Int, _ storedEnd: Int, _ earliest: Int, count: Int, end: Int) -> Bool {
        storedCount == count || storedEnd < earliest && end < earliest
    }

    /// Entries by the significant token a run starts at.
    struct Runs {
        private var entries: [Entry?]
        private var forgotten = 0

        fileprivate init(count: Int) {
            entries = Array(repeating: nil, count: count)
        }

        subscript(k: Int) -> Entry? {
            get { entries.indices.contains(k) ? entries[k] : nil }
            set { if entries.indices.contains(k) { entries[k] = newValue } }
        }

        mutating func forget(before k: Int) {
            while forgotten < k {
                entries[forgotten] = nil
                forgotten += 1
            }
        }
    }

    var runs: Runs
    /// Calendar dates that compared nothing with the last replacement.
    var calendarDates: Runs
    var earliest = Int.max
    var quarterPairs: [Int: QuarterPair] = [:]
    /// `iso8601(k)` per significant token: `timeAfterISODate` and `match` both ask it.
    var iso: [Int: (Int, Token)?] = [:]

    init(count: Int) {
        runs = Runs(count: count)
        calendarDates = Runs(count: count)
    }

    /// The scan has passed every token before `k`; what it still reads there it reads again.
    func forget(before k: Int) {
        runs.forget(before: k)
        calendarDates.forget(before: k)
    }
}
