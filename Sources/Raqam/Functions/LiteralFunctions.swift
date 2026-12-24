import Foundation

/// `__literal` slots hold variables defined as raw strings.
extension WordFunctionHandler {
    static var literals: [WordFunctionHandler] {
        [
            WordFunctionHandler([.countOfLiteral]) { call in
                text(call[0]).map { .decimal(Decimal($0.count)) } ?? .none
            },
            WordFunctionHandler([.extractLiteralPrefix]) { call in
                guard let count = length(call[0]), let text = text(call[1]) else { return .none }
                return .rawString(String(text.prefix(count)))
            },
            WordFunctionHandler([.extractLiteralSuffix]) { call in
                guard let count = length(call[0]), let text = text(call[1]) else { return .none }
                return .rawString(String(text.suffix(count)))
            },
            WordFunctionHandler([.parseLiteral]) { call in
                guard let text = text(call[0]) else { return .none }
                let engine = Engine(customization: call.customization)
                return engine.run(text, variables: call.evaluator.variables, commenting: call.customization.featureFlags.commentingOptions, mode: .synchronous).result
            },
        ]
    }

    static func text(_ value: EvaluationResult) -> String? {
        if case .rawString(let text) = value.resolved { return text }
        return nil
    }

    private static func length(_ value: EvaluationResult) -> Int? {
        value.decimalValue?.rounded(0, .plain).roundedInt.map { max($0, 0) }
    }
}
