import Foundation

/// Currency word functions.
extension WordFunctionHandler {
    static var currency: [WordFunctionHandler] {
        [
            WordFunctionHandler([.exchangeRateForCurrencyConversion]) { call in
                guard call.arguments.count == 2, let from = amount(call.arguments[0]), let to = amount(call.arguments[1]) else { return .none }
                return .unitRate(UnitRate(value: to.value / from.value, ofUnit: to.unit, perUnit: from.unit))
            },
            // Under historicalCurrencyQueries the date is the function's: with no rates for past days the amount converts at
            // today's rate (`$50 in EUR 2025-03-03` = €45.00), and into a fractional currency it waits for rates
            // (`$5 in cents 2025-03-03` is pending). In the background the dated fetch has no answer: none, which the rest of
            // the line skips (`$50 in EUR 2025-03-03 + $5` = $5).
            WordFunctionHandler([.historicalCurrencyConversion]) { call in
                if call.evaluator.fetchesInBackground { return .none }
                guard let amount = call.arguments.first.flatMap(amount), let target = call.arguments.dropFirst().first?.matchedToken.value?.unitValue, target.isCurrency else { return .none }
                if FractionalCurrency.all.contains(where: { $0.identifier == target.identifier }) { return .pending }
                return .unitExpression(amount.converted(to: target))
            },
        ]
    }

    /// A currency slot's amount; a bare currency stands for one unit.
    private static func amount(_ argument: WordFunctionArgument) -> UnitExpression? {
        switch argument.matchedToken.value {
        case .unitExpression(let expression) where expression.unit.isCurrency: expression
        case .unit(let unit) where unit.isCurrency: UnitExpression(value: 1, unit: unit)
        default: nil
        }
    }
}
