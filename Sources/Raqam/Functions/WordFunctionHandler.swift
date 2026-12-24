import Foundation

/// A slot of a matched word function and its evaluated value.
struct WordFunctionArgument {
    let matchedToken: Token
    let functionArgument: EvaluationResult

    /// A weekday after a span that gives no date leaves the function around it none: `now to 3pm in 2 days`, `5pm to
    /// noon in 1 week` and `3pm in 2 days to pt time` are none, `today in 2 days to time now` = 2 days.
    var isVoidWeekday: Bool {
        matchedToken.functionIdentifier == .weekdayAfterTimespan && functionArgument == .none
    }
}

/// A matched word function ready to evaluate. `arguments` holds one entry per argument slot of the matched prototype, in
/// prototype order: numbers and placeholders, not literal words, `__at`, `__word_comment`, `__converter_symbol` or `__times`.
struct WordFunctionCall {
    let identifier: FunctionIdentifier
    let prototypeExpression: String
    let arguments: [WordFunctionArgument]
    let token: Token
    let evaluator: Evaluator

    var values: [EvaluationResult] { arguments.map(\.functionArgument) }

    subscript(index: Int) -> EvaluationResult {
        index < arguments.count ? arguments[index].functionArgument : .none
    }
    var customization: EngineCustomization { evaluator.customization }
}

/// Evaluates the word functions it lists. Owners register from their own directory: delete the stub line in Evaluator/Hooks.swift and
/// define `extension WordFunctionHandler { static var <owner>: [WordFunctionHandler] }`. A function without a handler is never matched.
struct WordFunctionHandler: Sendable {
    let identifiers: [FunctionIdentifier]
    let evaluate: @Sendable (WordFunctionCall) -> EvaluationResult

    init(_ identifiers: [FunctionIdentifier], evaluate: @escaping @Sendable (WordFunctionCall) -> EvaluationResult) {
        self.identifiers = identifiers
        self.evaluate = evaluate
    }

    static let registry: [FunctionIdentifier: WordFunctionHandler] = {
        var registry: [FunctionIdentifier: WordFunctionHandler] = [:]
        for handler in builtIn + (units + datetime).map(\.refined) + places {
            for identifier in handler.identifiers {
                assert(registry[identifier] == nil, "two handlers for \(identifier)")
                registry[identifier] = registry[identifier] ?? handler
            }
        }
        return registry
    }()

    static var builtIn: [WordFunctionHandler] {
        (general + percentage).map(\.spanning) + statistics + financial + taxAndInflation + change + currency + cadences + literals
    }

    /// Lines that answer none although the unit, date and place handlers would compute them.
    var refined: WordFunctionHandler {
        let evaluate = evaluate
        guard identifiers.contains(where: { Self.refusals[$0] != nil }) else { return self }
        return WordFunctionHandler(identifiers) { call in
            Self.refusals[call.identifier]?(call) == true ? .none : evaluate(call)
        }
    }

    /// A relative day, in a bracket too (`hours in (today - 3 days)`).
    private static func holdsRelativeDay(_ token: Token) -> Bool {
        token.type == .datestamp ? token.children.contains { $0.type == .dateComponents } : token.type == .subexpression && token.children.contains(where: holdsRelativeDay)
    }

    /// moonPhase with a place (de `mondphase in Berlin`, fr `phase lunaire à Paris`; English `moon phase in London`
    /// leaves the place out of the match); the time in a unit (`time in HR`, `hr time`, `kg time`; `mi time` reads `mi`
    /// as a place); a negative span before `ago`, `in the past` or `before` (`-5 days ago`, `-5 days before now`); a unit in
    /// a relative day, a clock time or a holiday (`day in today`, `hours in tomorrow`, `day in noon`,
    /// `day in March 3 at noon`, `day in christmas`, `days in time in Paris`; `day in March 3` = 1 day); a length to a
    /// length at a density with no pixels on either side (`12 cm in mm at 96 ppi`; `100 px in cm at 96 ppi` and `px to cm @ 326 ppi` convert).
    private static let refusals: [FunctionIdentifier: @Sendable (WordFunctionCall) -> Bool] = {
        let place: @Sendable (WordFunctionCall) -> Bool = { call in call.arguments.contains { $0.matchedToken.value?.placeValue != nil } }
        let unit: @Sendable (WordFunctionCall) -> Bool = { call in call.arguments.contains { $0.matchedToken.type == .unit } }
        let negative: @Sendable (WordFunctionCall) -> Bool = { call in
            call.values.contains { value in
                switch value.resolved {
                case .unitExpression(let expression): expression.unit.unitType == .duration && !expression.value.isNaN && expression.value < 0
                case .timespan(let span): Timespans.seconds(span.dateComponents) < 0
                default: false
                }
            }
        }
        let unspanned: Set<Datestamp.DatestampType> = [.clockTime, .dayMonthYearWithClockTimeDownToMinutes, .specialDay, .specialDayWithYear, .nowInTimezone]
        let periods: Set<Datestamp.DatestampType> = [.thisWeek, .nextWeek, .lastWeek, .thisMonth, .nextMonth, .lastMonth, .thisYear, .nextYear, .lastYear]
        let relative: @Sendable (WordFunctionCall) -> Bool = { call in
            call.arguments.contains { argument in
                if let type = argument.functionArgument.resolved.datestampValue?.type, periods.contains(type) { return false }
                return holdsRelativeDay(argument.matchedToken)
                    || argument.functionArgument.resolved.datestampValue.map { unspanned.contains($0.type) } == true
            }
        }
        let pixelless: @Sendable (WordFunctionCall) -> Bool = { call in
            guard call.arguments.count > 1, case .unit(let unit) = call[1].resolved else { return false }
            return unit.identifier != .pixel && (call[0].unitExpressionValue?.unit ?? call[0].resolved.unitValue)?.identifier != .pixel
        }
        return [
            .moonPhase: place, .timeInTimezone: unit, .dateInTimezone: unit, .calendarUnitExpressionAgo: negative,
            .calendarUnitExpressionBeforeDate: negative, .calendarUnitInDate: relative, .lengthToPixelsAtPPI: pixelless,
        ]
    }()
}

extension TokenEvaluator {
    static var wordFunctions: [TokenEvaluator] {
        [TokenEvaluator(type: .wordFunction) { token, evaluator in evaluator.wordFunction(token) }]
    }
}

extension Evaluator {
    func wordFunction(_ token: Token) -> EvaluationResult {
        guard let sequence = token.wordFunction else { return .none }
        let arguments = zip(sequence.prototypes, token.children).compactMap { prototype, slot in
            prototype.isArgument ? WordFunctionArgument(matchedToken: slot, functionArgument: argument(slot)) : nil
        }
        // A boolean beside a number word is no argument pair (`one divided by false`, `false multiplied by one` are none;
        // `false divided by 2` = 0).
        let hasBoolean = arguments.contains { if case .boolean = $0.functionArgument { true } else { false } }
        if hasBoolean, arguments.contains(where: { $0.matchedToken.type == .numberWord }) { return .none }
        if arguments.contains(where: \.isVoidWeekday) { return .none }
        // So does a bracket without a value (units off, `half of (5h)`).
        if arguments.contains(where: { $0.matchedToken.type == .subexpression && $0.functionArgument == .none }) { return .none }
        if case .custom(let function) = sequence.producer {
            HostCalls.note()
            return function.handler(arguments.map(\.functionArgument).filter { if case .none = $0 { false } else { true } })
        }
        guard let identifier = sequence.identifier, let handler = WordFunctionHandler.registry[identifier] else { return .none }
        return handler.evaluate(WordFunctionCall(identifier: identifier, prototypeExpression: sequence.expression, arguments: arguments, token: token, evaluator: self))
    }

    /// Slot tokens that are not operands still carry a value for the function.
    private func argument(_ token: Token) -> EvaluationResult {
        switch token.type {
        case .statisticType: Statistics.types[token.subType].map(EvaluationResult.statisticType) ?? .none
        case .fraction: (value(of: token)?.decimalValue).map { .fraction(Fraction(decimalValue: $0)) } ?? .none
        case .resolution: token.value ?? .none
        case .list: .list(List(members: token.children.filter(WordFunctionMatcher.isListItem).map { value(of: $0) ?? .none }))
        default: value(of: token) ?? token.value ?? .none
        }
    }
}
