import Foundation

/// One slot of a compiled prototype expression. A slot matches exactly one token.
enum TokenPrototype: Hashable, Sendable {
    case literal(String)
    case arithmeticEntity
    case type(TokenType)
    case subType(TokenSubType)
    case unit(UnitType)
    case unitExpression(UnitType)
    case country
    case city
    case list
    case whitespace
    case custom(String)

    static let typePlaceholders: [String: TokenType] = [
        "__decimal": .number, "__percentage": .percentage, "__multiplier": .multiplier, "__fraction": .fraction, "__timespan": .timespan,
        "__laptime": .laptime, "__unit_expression": .unitExpression, "__unit": .unit, "__rate": .rate, "__datestamp": .datestamp, "__subexpression": .subexpression,
        "__datespan": .datespan, "__timestamp": .unixTimestamp, "__converter_symbol": .converterSymbol, "__literal": .literal,
        "__count_word": .countWord, "__ordinal_number": .ordinalNumber, "__timezone": .timezone, "__substance": .substance,
        "__tag": .hashtag, "__frametime": .frametime, "__resolution": .resolution, "__sales_tax": .salesTax,
        "__gpsCoordinates": .gpsCoordinates, "__statistic_type": .statisticType, "__any_word": .anyWord, "__word_comment": .wordComment,
        "__grammar_suffix": .grammarSuffix, "__dynamic_place": .dynamicPlace, "__period": .periodicity, "__ordinal_word": .ordinalWord,
    ]

    static let subTypePlaceholders: [String: TokenSubType] = [
        "__times": .multiplicationOperator, "__unit_rate": .unitRate, "__decimal_rate": .decimalRate, "__percentage_rate": .percentageRate,
        "__at": .prepositionWordAt, "__clockstamp": .clockstamp, "__weekday": .dateWordDayOfWeek,
    ]

    /// Lookup order: type table (with `__list`), places, subtypes, typed unit expressions, typed units, custom.
    init(placeholder: String) {
        if placeholder == "__list" {
            self = .list
        } else if let type = Self.typePlaceholders[placeholder] {
            self = .type(type)
        } else if placeholder == "__country" {
            self = .country
        } else if placeholder == "__city" {
            self = .city
        } else if let subType = Self.subTypePlaceholders[placeholder] {
            self = .subType(subType)
        } else if placeholder.hasSuffix("_expression"), let unitType = UnitType(rawValue: String(placeholder.dropFirst(2).dropLast("_expression".count))) {
            self = .unitExpression(unitType)
        } else if let unitType = UnitType(rawValue: String(placeholder.dropFirst(2))) {
            self = .unit(unitType)
        } else {
            self = .custom(placeholder)
        }
    }

    /// Slots that bind an argument; literals and grammar placeholders only shape the phrase.
    var isArgument: Bool {
        switch self {
        case .literal, .whitespace, .type(.wordComment), .type(.converterSymbol), .subType(.prepositionWordAt), .subType(.multiplicationOperator): false
        default: true
        }
    }

    static let arithmeticEntities: TokenTypes = [
        .number, .numberWord, .fraction, .percentage, .unitExpression, .timespan, .subexpression, .functionExpression, .wordFunction,
        .boolean, .rate,
    ]

    /// A typed unit slot takes an amount of its type as well as a bare unit (`speed of 26 inch tire at 200 rpm`). A
    /// duration amount counts as a time span: it fills neither `__duration` nor `__unit_expression` (`days in 2 weeks`
    /// is calendarUnitInTimespan, `kg in 2 weeks` a conversion), and `__duration_expression` takes compound durations
    /// (`60 mph for 2 hours 30 min`).
    /// A function that gives a date fills a date slot: the time or date in a place (`3 days from time in Paris` = March
    /// 21, 2026 at 4:30 PM, `days until time in Paris` = 0 days, `3pm to JFK time` = 30 min, ja `3 years 後の Paris の時刻`
    /// is weekdayAfterTimespan) and a span before or after a date (`3 days ago to 3pm` = 2 days 23 hours 30 min, `now
    /// to 3 days from now` = 3 days, `3pm in 2 days to pt time` and `3pm in 2 days to 5pm` are intervals, none).
    private static let dateFunctions: Set<FunctionIdentifier?> = [
        .timeInTimezone, .startOfPeriod, .endOfPeriod, .timespanFromNow, .timespanBeforeNow, .dateInTimezone, .calendarUnitExpressionAgo, .calendarUnitExpressionAfterDate, .calendarUnitExpressionBeforeDate, .weekdayAfterTimespan,
    ]

    /// The functions whose `FunctionIdentifier.returnType` is `.unitExpression` fill an amount slot: `5 USD as euros in dollars in GBP 7`
    /// nests two unitInUnitExpression calls (€7.88).
    private static let amountFunctions: Set<FunctionIdentifier?> = [
        .exchangeRateForCurrencyConversion, .differenceBetweenTimezones, .differenceBetweenHereAndTimezone, .wholeCalendarUnitBetweenDates,
        .calendarUnitBetweenDates, .inclusiveCalendarUnitBetweenDates, .calendarUnitToDate, .calendarUnitSinceDate, .calendarUnitInDate,
        .calendarUnitLeftInDate, .calendarUnitToDatespan, .calendarUnitSinceDatespan, .wholeCalendarUnitInDatespan, .calendarUnitInDatespan,
        .calendarUnitLeftInDatespan, .unitConversion, .unitInUnitExpression, .calendarUnitInTimespan, .substanceWeightToVolumeConversion, .densityOfSubstance,
    ]

    func matches(_ token: Token) -> Bool {
        switch self {
        case .literal(let text): token.type != .wordFunction && token.type != .variable && token.stringValue.lowercased() == text
        case .arithmeticEntity: Self.arithmeticEntities.contains(token.variableType ?? token.type)
        case .type(.wordComment): token.type == .wordComment && !PlaceWords.contains(token.stringValue)
        case .type(.timespan): token.type == .timespan || token.variableType == .timespan || token.isDurationExpression || token.isDurationVariable
        case .type(.percentage): token.type == .percentage || token.type == .fraction || token.variableType == .percentage
        case .type(.unitExpression):
            (token.type == .unitExpression || token.variableType == .unitExpression) && !token.isDurationExpression
                || token.type == .wordFunction && Self.amountFunctions.contains(token.functionIdentifier)
        case .type(.datestamp): token.type == .datestamp || token.variableType == .datestamp || token.type == .wordFunction && Self.dateFunctions.contains(token.functionIdentifier)
        case .type(let type): token.type == type || token.variableType == type
        case .subType(let subType): token.subType == subType || subType == .prepositionWordAt && ["at", "@"].contains(token.stringValue.lowercased())
        case .unit(let unitType):
            token.type == .unit && token.value?.unitValue?.unitType == unitType
                || unitType != .duration && token.type == .unitExpression && token.value?.unitExpressionValue?.unit.unitType == unitType
        case .unitExpression(let unitType):
            token.type == .unitExpression && token.value?.unitExpressionValue?.unit.unitType == unitType
                || token.type == .unit && token.value?.unitValue?.unitType == unitType
                || unitType == .duration && (token.isDurationExpression || token.type == .timespan)
        case .country: token.place.map { $0.isCountry || $0.countryCode != nil } == true
        case .city: token.place.map { $0.isCity || $0.isAirport } == true
        case .list: token.type == .list
        case .whitespace: token.isWhitespace
        case .custom(let name): token.type == .customType && token.stringValue == name
        }
    }

    /// A bracket of several parts fills a slot by what it gives: an arithmetic one by anything but a date or span (`10% of (March 3 + 1)`
    /// is March 4).
    func matches(_ bracket: BracketType) -> Bool {
        switch (self, bracket) {
        case (.arithmeticEntity, .date), (.arithmeticEntity, .datespan), (.arithmeticEntity, .month): false
        case (.arithmeticEntity, _): true
        case (.type(.datestamp), .date), (.type(.datespan), .datespan), (.type(.timespan), .timespan), (.type(.timespan), .duration), (.type(.unitExpression), .amount): true
        case (.unitExpression(.duration), .timespan), (.unitExpression(.duration), .duration): true
        case (.unitExpression(let unitType), .amount(let unit)): unit.unitType == unitType
        default: false
        }
    }
}

extension Token {
    /// `3 days` fills a `__timespan` slot and becomes a timespan inside a word function.
    var isDurationExpression: Bool {
        (type == .unitExpression || type == .compoundUnitExpression) && value?.unitExpressionValue?.unit.unitType == .duration
    }

    /// `t = 1 year` fills a `__timespan` slot too (`interest repayment on c for t at 150%`).
    var isDurationVariable: Bool {
        type == .variable && metadata?.variable?.definition?.resolved.unitExpressionValue?.unit.unitType == .duration
    }

    /// The token type a variable's value stands for, so `x = 20%` fills a `__percentage` slot; a variable without a
    /// value, with an error or with a multiplier fills no number slot (`v = abc`: `half of v` is none).
    var variableType: TokenType? {
        guard type == .variable, let definition = metadata?.variable?.definition?.resolved else { return nil }
        switch definition {
        case .decimal, .hex, .binary, .octal, .scientificNotation: return .number
        case .boolean: return .boolean
        case .unitRate, .decimalRate, .percentageRate: return .rate
        case .percentage: return .percentage
        case .unitExpression: return .unitExpression
        case .timespan: return .timespan
        case .date: return .datestamp
        case .datespan: return .datespan
        case .multiplier: return .multiplier
        case .rawString: return .literal
        case .salesTax: return .salesTax
        case .fraction: return .fraction
        case .place: return .timezone
        default: return nil
        }
    }
}

extension Place {
    var isCountry: Bool {
        if case .country = type { return true }
        return false
    }

    var isCity: Bool {
        if case .city = type { return true }
        return false
    }
}

/// A compiled prototype expression and what a match produces.
final class PrototypeSequence: Hashable, Sendable {
    enum Producer: Hashable, Sendable {
        case function(FunctionIdentifier)
        indirect case custom(CustomFunction)
    }

    let producer: Producer
    let expression: String
    let prototypes: [TokenPrototype]
    /// The distinct literal words.
    let words: [String]
    let isGreedy: Bool
    /// Kept here because the matcher asks at every position of a line.
    let readsZone: Bool
    let isGrowth: Bool
    let takesYearlyRate: Bool
    /// The literal words right before a slot that takes a number.
    var wordsBeforeNumbers: [String] {
        let parts = prototypes.filter { $0 != .whitespace }
        return zip(parts, parts.dropFirst()).compactMap { word, slot in
            guard case .literal(let text) = word, slot == .arithmeticEntity else { return nil }
            return text
        }
    }

    init(producer: Producer, expression: String, prototypes: [TokenPrototype]) {
        self.producer = producer
        self.expression = expression
        self.prototypes = prototypes
        words = prototypes.reduce(into: []) { words, prototype in
            if case .literal(let word) = prototype, !words.contains(word) { words.append(word) }
        }
        isGreedy = prototypes.contains(.list)
        let identifier: FunctionIdentifier? = if case .function(let identifier) = producer { identifier } else { nil }
        readsZone = WordFunctionMatcher.zoneFunctions.contains(identifier)
        isGrowth = WordFunctionMatcher.growthFunctions.contains(identifier)
        takesYearlyRate = WordFunctionMatcher.yearlyRateFunctions.contains(identifier)
    }

    var identifier: FunctionIdentifier? {
        if case .function(let identifier) = producer { return identifier }
        return nil
    }

    static func == (lhs: PrototypeSequence, rhs: PrototypeSequence) -> Bool { lhs === rhs }

    func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }

    /// The expression lexed like a line: placeholders lex as `customInternal` words, numbers stand for any arithmetic entity, every other
    /// token is a literal that a lowercased line word must equal, so a prototype word with an uppercase letter never matches (ru `НОД 20 и
    /// 30`). Nil for a prototype with a number glued to a word (ja `5を倍率として表すと`), which never matches. A host function's prototype, unlike
    /// a built-in one, lexes lowercased, so its words match in any case (`yy 5 FOO` matches `yy 5 foo` and `YY 5 FOO`, `yy 5Pst` matches
    /// `yy 5PST`), and reads a zone code glued to its number whatever the uppercase-zone flag says (`yy 5pst` matches `yy 5PST` with
    /// `requireUppercaseForAmbiguousTimezones`). A minus after a name stays an operator, so `qq 5 est - 3` matches only where the line
    /// keeps it one: where `est` names no zone.
    static func compile(_ expression: String, _ context: ParseContext) -> [TokenPrototype]? {
        var customization = context.customization
        customization.featureFlags.timeZoneParsingOptions.requireUppercaseForAmbiguousTimezones = false
        let context = ParseContext(source: context.source, customization: customization, variables: context.variables, commenting: .none, vocabulary: context.vocabulary)
        let expression = expression.lowercased()
        var setup = Lexer.Setup(lexing(expression, context))
        setup.signsAfterNames = false
        return compile(expression, context, setup)
    }

    /// `setup` is `Lexer.Setup(lexing(_:_:))` of any expression: it reads only the customization, vocabulary and empty variables.
    static func compile(_ expression: String, _ context: ParseContext, _ setup: Lexer.Setup) -> [TokenPrototype]? {
        let tokens = Lexer.lexicalTokens(lexing(expression, context), setup)
        guard !tokens.contains(where: { $0.type == .numberCluster }) else { return nil }
        return tokens.map { token in
            if token.isWhitespace { return .whitespace }
            if token.stringValue.hasPrefix("__") { return TokenPrototype(placeholder: token.stringValue) }
            if token.type == .number { return .arithmeticEntity }
            return .literal(token.stringValue)
        }
    }

    static func lexing(_ expression: String, _ context: ParseContext) -> ParseContext {
        ParseContext(source: Source(expression.trimmingCharacters(in: .whitespaces)), customization: context.customization, variables: VariableList(), commenting: .none, vocabulary: context.vocabulary)
    }
}

/// Words that name a place become `timezone` tokens, so they never fill a `__word_comment` slot: `20% tip of 100` is 100 because TIP is an
/// airport. Until the places stage types them, the slot checks the place names itself.
enum PlaceWords {
    private static let words: Set<String> = {
        let catalogue = PlaceCatalogue.current
        var words = Set(catalogue.cities.map(\.identifier))
        words.formUnion(catalogue.countries.map { $0.name.lowercased() })
        words.formUnion(catalogue.airports.map { $0.iata_code.lowercased() })
        words.formUnion(StaticResources.decode([String: String].self, "zones").keys.map { $0.lowercased() })
        return words
    }()

    static func contains(_ word: String) -> Bool {
        words.contains(word.lowercased())
    }
}
