import Foundation

public struct CalculationResult: Hashable, Sendable {
    public let stringValue: String
    public let evaluationResult: EvaluationResult
    public let parsedExpression: TokenList?

    public init(evaluationResult: EvaluationResult, stringValue: String, parsedExpression: TokenList? = nil) {
        self.evaluationResult = evaluationResult
        self.stringValue = stringValue
        self.parsedExpression = parsedExpression
    }

    public var isEmptyResult: Bool {
        switch evaluationResult {
        case .none: stringValue.isEmpty
        case .variable(let variable): variable.definition == EvaluationResult.none && stringValue.isEmpty
        case .error(.SilentError): true
        default: false
        }
    }

    public var isPendingResult: Bool {
        switch evaluationResult {
        case .pending: true
        case .variable(let variable): variable.definition == .pending
        default: false
        }
    }

    public var isFailedResult: Bool {
        switch evaluationResult {
        case .failed: true
        case .variable(let variable): variable.definition == .failed
        default: false
        }
    }
}

public var EmptyResult: CalculationResult {
    CalculationResult(evaluationResult: .none, stringValue: "")
}

public final class Calculator: @unchecked Sendable {
    private let engine: Engine
    private let preferences = Mutex<FormattingPreferences?>(nil)

    public final var formattingPreferences: FormattingPreferences? {
        get { preferences.withLock { $0 } }
        set { preferences.withLock { $0 = newValue } }
    }

    public init(customization: EngineCustomization) {
        engine = Engine(customization: customization)
    }

    public final var customization: EngineCustomization { engine.customization }

    public static var basic: Calculator {
        Calculator(customization: EngineCustomization(locale: .current))
    }

    public final func calculate(_ expression: RawExpression, with variableList: VariableList? = nil) -> CalculationResult {
        let variables = variableList ?? VariableList()
        let (tokens, result) = engine.run(expression, variables: variables, commenting: customization.featureFlags.commentingOptions, mode: .synchronous)
        return engine.format(result, tokens: tokens, preferences: formattingPreferences)
    }

    public final func calculateInBackground(_ expression: RawExpression, with variableList: VariableList? = nil) async -> CalculationResult {
        let variables = variableList ?? VariableList()
        let (tokens, result) = await engine.runInBackground(expression, variables: variables, commenting: customization.featureFlags.commentingOptions)
        return engine.format(result, tokens: tokens, preferences: formattingPreferences)
    }
}
