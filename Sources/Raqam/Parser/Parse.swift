import Foundation

struct ParseContext {
    let source: Source
    let customization: EngineCustomization
    let variables: VariableList
    let commenting: CommentingOptions
    let vocabulary: Vocabulary
    let names = ReferenceNames()
    /// UTF-16 offsets where the CJK suffix splitter cut a word; a variable never starts or ends there.
    let suffixCuts = WordCuts()
    let wideCuts = WordCuts()

    var preservesAllTokenTypes: Bool { customization.featureFlags.preserveAllParsedTokenTypes }
}

enum ParseStage: CaseIterable {
    case lexing
    case comments
    case units
    case fractions
    case dates
    case places
    case brackets
    case converters
    case wordFunctions
    case variables
    case operators

    var runsInsideQuotations: Bool {
        switch self {
        case .units, .dates, .places, .converters: true
        default: false
        }
    }

    func run(_ tokens: [Token], _ context: ParseContext) -> [Token] {
        switch self {
        case .lexing: Lexer.lexicalTokens(context)
        case .comments: ParseContext.reopeningBracketComments(Comments.apply(tokens, context))
        case .units: context.units(tokens)
        case .fractions: context.fractions(tokens)
        case .dates: context.hidingClockNumbers(context.datesAfterLeadingYear(context.octAsMonth(tokens)))
        case .places: context.places(tokens)
        case .brackets: context.brackets(context.contextualDatespans(tokens))
        case .converters: context.converters(tokens)
        case .wordFunctions: context.convertingDistances(context.unixTimestamps(context.reopeningCommentArguments(tokens) { context.withUnitWords($0, context.wordFunctions) }))
        case .variables: context.currencyVariableAmounts(context.unitDeclarations(context.variables(tokens)))
        case .operators: context.ordinalLabels(context.cadenceTokens(context.restoringClockNumbers(context.sharingDimensions(context.operators(tokens)))))
        }
    }

    func runInsideQuotations(_ tokens: [Token], _ context: ParseContext) -> [Token] {
        guard tokens.contains(where: { $0.type == .legacyQuotationComment || $0.type == .bracketComment }) else { return tokens }
        return tokens.replacing { _, token in
            guard [.legacyQuotationComment, .bracketComment].contains(token.type), token.children.count > 2 else { return nil }
            let children = token.children
            // The brackets of a comment are neighbours to what they hold (`(kg)` and `(Monday)` hold words).
            if token.type == .bracketComment { return token.retyped(token.type, children: run(children, context)) }
            let inner = run(Array(children[1..<(children.count - 1)]), context)
            return token.retyped(token.type, children: [children[0]] + inner + [children[children.count - 1]])
        }
    }
}

extension Engine {
    /// `isSheet` is false for `Calculator.calculate(_:with:)`, which reads fewer declared names containing `π` as variables.
    func parse(_ expression: String, variables: VariableList, commenting: CommentingOptions, isSheet: Bool = true) -> TokenList {
        guard !expression.isEmpty else { return TokenList(tokens: []) }
        let vocabulary = Vocabulary.current(locale: customization.locale, seeksDate: customization.featureFlags.dateParsingOptions.seeksDate)
        let variables = Self.readableVariables(variables, isSheet: isSheet, customization: parsingCustomization, vocabulary: vocabulary)
        let numbers = NumberSyntax(locale: customization.locale, policy: customization.featureFlags.misplacedThousandsSeparatorBehavior)
        let context = ParseContext(source: Source(numbers.readable(expression)), customization: parsingCustomization, variables: variables, commenting: commenting, vocabulary: vocabulary)
        var tokens: [Token] = []
        for stage in ParseStage.allCases {
            ContentCache.shared.noteReaching(stage, tokens, customization)
            tokens = stage.run(tokens, context)
            if stage.runsInsideQuotations {
                tokens = stage.runInsideQuotations(tokens, context)
            }
        }
        return TokenList(tokens: tokens)
    }

    /// The lexer splits `π` off a name it does not read as one word (`π2`, `2π`, `πa`, `ππ`, `aπ2` come apart; `aπ`, `aπb`, `πé`
    /// do not), and such a name is no variable. A sheet keeps one with a character other than a letter (`π2`, `π_2`, `2π`),
    /// though `πa` and `ππ` still come apart there.
    private static func readableVariables(_ variables: VariableList, isSheet: Bool, customization: EngineCustomization, vocabulary: Vocabulary) -> VariableList {
        let all = variables.allVariables()
        guard all.contains(where: { !$0.name.isASCIIText && $0.name.contains("π") }) else { return variables }
        let readable = all.filter { variable in
            let name = variable.name
            guard name.contains("π"), !(isSheet && name.contains(where: { !$0.isLetter })) else { return true }
            let lexed = ParseContext(source: Source(name), customization: customization, variables: VariableList(), commenting: .none, vocabulary: vocabulary)
            return Lexer.lexicalTokens(lexed).count == 1
        }
        return readable.count == all.count ? variables : VariableList(variables: readable)
    }
}
