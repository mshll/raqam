import Foundation

public class EvaluationResultFormatter {
    private let engine: Engine
    private let formattingPreferences: FormattingPreferences?

    public init(customization: EngineCustomization, formattingPreferences: FormattingPreferences?) {
        engine = Engine(customization: customization)
        self.formattingPreferences = formattingPreferences
    }

    public func format(result: EvaluationResult) -> CalculationResult {
        engine.format(Self.reevaluated(result), tokens: nil, preferences: formattingPreferences)
    }

    private static func reevaluated(_ result: EvaluationResult) -> EvaluationResult {
        switch result {
        case .scientificNotation(let value): .decimal(value)
        case .fraction(let fraction) where fraction.unitValue == nil: .decimal(fraction.decimalValue)
        case .percentage(let percentage) where percentage.decimalValue.isNaN: .none
        case .variable(let variable): reevaluated(variable.definition ?? .none)
        case .addingContext(_, .hex), .addingContext(_, .binary), .addingContext(_, .octal): .none
        case .addingContext(_, .unitExpression(let expression)) where !expression.unit.isCurrency: result
        case .addingContext(_, let inner): reevaluated(inner)
        default: result
        }
    }
}
