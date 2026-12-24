import Foundation

extension ParseContext {
    /// Sides that share the last one's unit when the answer is asked for as an area or volume (`12 x 14 ft in sq ft`, `3 x 4 x 5 m in litres`): each
    /// takes the unit. Without that target the first number is a count (`2 x 3 m` = 6 m).
    func sharingDimensions(_ tokens: [Token]) -> [Token] {
        guard let converter = tokens.lastIndex(where: { $0.type == .converter && $0.converterIdentifier == .toUnit }),
              let target = tokens[converter].children.last?.value?.unitValue, let sides = [UnitType.area: 2, .volume: 3][target.unitType],
              let last = tokens[..<converter].lastIndex(where: { !$0.isWhitespace }), let length = tokens[last].value?.unitExpressionValue?.unit, length.unitType == .length else { return tokens }
        var numbers: [Int] = []
        var index = last
        while let sign = tokens[..<index].lastIndex(where: { !$0.isWhitespace }), tokens[sign].is(.operator, .multiplicationOperator),
              let number = tokens[..<sign].lastIndex(where: { !$0.isWhitespace }), tokens[number].type == .number {
            numbers.append(number)
            index = number
        }
        guard numbers.count == sides - 1, tokens[..<index].last(where: { !$0.isWhitespace })?.type != .operator else { return tokens }
        var result = tokens
        for number in numbers {
            guard let value = tokens[number].value?.decimalValue else { return tokens }
            result[number] = source.token(.unitExpression, spanning: [tokens[number]], metadata: TokenMetadata(value: .unitExpression(UnitExpression(value: value, unit: length))))
        }
        return result
    }
}
