import Foundation

/// The amount a savings plan starts with is part of the plan and earns its interest too: `$10000 plus $500 a month for 10 years at 7%`, `$10000 at
/// 7% for 10 years plus $500 a month`. The sign `+` adds the amount itself.
enum SavingsBalance {
    static func joined(_ tokens: [Token], _ source: Source) -> [Token] {
        guard let plan = tokens.firstIndex(where: { $0.type == .wordFunction && $0.wordFunction?.identifier == .compoundInterest }), let sequence = tokens[plan].wordFunction else { return tokens }
        let slots = tokens[plan].children
        let range: ClosedRange<Int>, prototypes: [TokenPrototype], children: [Token]
        if holdsPayment(slots) {
            guard let start = startingAmount(before: plan, in: tokens), slots.contains(where: { currency(of: $0) == currency(of: tokens[start]) }) else { return tokens }
            range = start...plan
            let link = Array(tokens[start + 1..<plan])
            prototypes = [.type(tokens[start].type)] + link.map(prototype) + sequence.prototypes
            children = [tokens[start]] + link + slots
        } else {
            guard let link = next(after: plan, in: tokens), joins(tokens[link]), let payment = next(after: link, in: tokens), isPayment(tokens[payment]),
                  slots.contains(where: { currency(of: $0) == currency(of: tokens[payment]) }) else { return tokens }
            range = plan...payment
            let between = Array(tokens[plan + 1..<payment])
            prototypes = sequence.prototypes + between.map(prototype) + [.type(.rate)]
            children = slots + between + [tokens[payment]]
        }
        guard sequence.prototypes.count == slots.count else { return tokens }
        let joined = PrototypeSequence(producer: sequence.producer, expression: sequence.expression, prototypes: prototypes)
        var result = tokens
        result.replaceSubrange(range, with: [source.token(.wordFunction, tokens[plan].subType, spanning: children, metadata: TokenMetadata(functionIdentifier: sequence.identifier, wordFunction: joined))])
        return result
    }

    /// The money at the start of a term, then `plus` or `and` and at most one word (`start with $10000 and save $500 a month …`).
    private static func startingAmount(before plan: Int, in tokens: [Token]) -> Int? {
        let earlier = tokens[..<plan].indices.reversed().lazy.filter { !tokens[$0].isWhitespace }
        guard let link = earlier.prefix(2).first(where: { joins(tokens[$0]) }), tokens[(link + 1)..<plan].allSatisfy({ $0.isWhitespace || $0.type == .wordComment }),
              let start = earlier.first(where: { $0 < link }), tokens[start].type != .rate, currency(of: tokens[start]) != nil else { return nil }
        let before = earlier.first { $0 < start }.map { tokens[$0].type }
        return before == nil || [.wordComment, .prepositionWord, .colon, .equals].contains(before!) ? start : nil
    }

    private static func joins(_ token: Token) -> Bool {
        token.is(.conjunctionWord, .conjunctionWordAnd) || token.is(.operator, .additionOperator) && token.stringValue.first?.isLetter == true
    }

    /// The currency of an amount, or of a payment's amount.
    private static func currency(of token: Token) -> UnitIdentifier? {
        let amount = switch token.type {
        case .unitExpression: token.value?.unitExpressionValue
        case .variable: token.variable?.definition?.unitExpressionValue
        case .rate: token.children.first?.value?.unitExpressionValue
        default: nil as UnitExpression?
        }
        return amount.flatMap { $0.unit.isCurrency ? $0.unit.identifier : nil }
    }

    private static func isPayment(_ token: Token) -> Bool {
        token.is(.rate, .unitRate) && currency(of: token) != nil && token.children.last?.value?.unitValue.map { Finance.unitsPerYear[$0.identifier] != nil } == true
    }

    /// A payment as a rate, or an amount beside its period (`monatlich 500 €`).
    private static func holdsPayment(_ slots: [Token]) -> Bool {
        slots.contains(where: isPayment) || slots.filter { !$0.isWhitespace }.prefix(3).contains { Finance.paymentsPerYear($0) != nil }
    }

    private static func prototype(_ token: Token) -> TokenPrototype {
        token.isWhitespace ? .whitespace : .literal(token.stringValue)
    }

    private static func next(after index: Int, in tokens: [Token]) -> Int? {
        tokens[(index + 1)...].firstIndex { !$0.isWhitespace }
    }
}
