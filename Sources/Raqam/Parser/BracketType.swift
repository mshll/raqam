import Foundation

/// What a bracket of several parts gives, read from the types of its parts without evaluating them. Word functions match on it (`days in
/// (Q1 - 1 year)` = -275 days, `days in (March 3 - 5 days)` = 1 day, `days in (2 + 3 weeks)` = 35 days), so what it types differs from the
/// value in places: a span beside a number is untyped (`days in (Q1 * 2)` = 180 days) and a duration scaled by a percentage is a timespan.
enum BracketType {
    case number, percentage, multiplier
    /// An amount, money included; `isTime` for a duration written alone, which fills a timespan slot.
    case amount(RaqamUnit), duration(RaqamUnit)
    case timespan, date, datespan
    /// A month alone, a date only once a time moves it (`days in (March - 3 days)` = 28 days, `days in (March)` is none).
    case month
    case other

    /// The type of a bracket token's contents, nil for one part (which stands for itself), and for values without an operator
    /// between them.
    init?(bracket token: Token) {
        guard token.type == .subexpression else { return nil }
        let parts = token.children.filter { !$0.isWhitespace && $0.type != .bracket }
        guard parts.count > 1, let type = Self.folded(parts[...]) else { return nil }
        self = type
    }

    private init(operand token: Token) {
        switch token.type {
        case .number, .numberWord, .functionExpression: self = .number
        case .percentage: self = .percentage
        case .multiplier: self = .multiplier
        case .timespan: self = .timespan
        case .datestamp: self = token.value?.datestampValue?.type == .nakedMonth ? .month : .date
        case .datespan: self = .datespan
        case .unitExpression, .compoundUnitExpression:
            guard let unit = token.value?.unitExpressionValue?.unit else { self = .other; return }
            self = unit.unitType == .duration ? .duration(unit) : .amount(unit)
        case .subexpression:
            let parts = token.children.filter { !$0.isWhitespace && $0.type != .bracket }
            self = parts.count == 1 ? Self(operand: parts[0]) : Self(bracket: token) ?? .other
        default: self = .other
        }
    }

    /// Words drop out and operators fold by level. An operator with no value after it leaves the value, as `+` with none before
    /// it does, and `-` takes the value from nothing. A sign merged into an amount after a value subtracts it, but after a
    /// bracket the amount stands alone (`(5) - 3 days`), as does any value beside a bracket without an operator. A function call
    /// beside a value leaves it untyped (`12.5% off (5 sqrt(4))` = 8.75, `days in (5 kg sqrt(4))` = 10 kg), and a function's name alone
    /// is a word (`12.5% off (sqrt 4)` = 3.5).
    private static func folded(_ parts: ArraySlice<Token>) -> BracketType? {
        var values: [BracketType] = [], operations: [TokenSubType] = []
        var pending: TokenSubType?
        var isAfterBracket = false, isAfterCall = false
        func fold() {
            let rhs = values.removeLast(), lhs = values.removeLast()
            values.append(combined(lhs, operations.removeLast(), rhs))
        }
        for (index, part) in zip(parts.indices, parts) {
            if part.type == .operator, part.subType != .reverseSubtractionOperator {
                guard level(part.subType) != nil else { return nil }
                pending = part.subType
                continue
            }
            if part.type == .operator || words.contains(part.type) { continue }
            let value = BracketType(operand: part)
            if part.type == .unit || value.isMonth, pending == nil, index + 1 == parts.endIndex || parts[index + 1].type != .operator && mergedSign(parts[index + 1]) == nil { continue }
            if part.type == .unit { return nil }
            if values.isEmpty {
                guard pending == nil || pending == .additionOperator || pending == .subtractionOperator else { return nil }
                values = [pending == .subtractionOperator ? combined(.number, .subtractionOperator, value) : value]
            } else if let operation = pending ?? (isAfterBracket ? nil : mergedSign(part)) {
                while let last = operations.last, level(last)! <= level(operation)! { fold() }
                values.append(value)
                operations.append(operation)
            } else if isAfterCall || calls.contains(part.type) {
                values[values.count - 1] = .other
            } else {
                guard isAfterBracket, operations.isEmpty else { return nil }
                values = [value]
            }
            pending = nil
            isAfterBracket = part.type == .subexpression
            isAfterCall = calls.contains(part.type)
        }
        while !operations.isEmpty { fold() }
        return values.first
    }

    private static func mergedSign(_ token: Token) -> TokenSubType? {
        guard let first = token.children.first else { return nil }
        if first.type == .operator { return token.type == .number ? first.subType : nil }
        return [.unitExpression, .timespan, .compoundUnitExpression].contains(token.type) ? mergedSign(first) : nil
    }

    private var isMonth: Bool { if case .month = self { true } else { false } }

    private static let words: TokenTypes = [.wordComment, .unidentified, .converterSymbol, .converter, .functionName]
    private static let calls: TokenTypes = [.functionExpression, .wordFunction]

    private static func level(_ operation: TokenSubType) -> Int? {
        switch operation {
        case .powerOperator: 1
        case .multiplicationOperator, .divisionOperator, .modOperator: 2
        case .additionOperator, .subtractionOperator: 3
        default: nil
        }
    }

    private static func combined(_ lhs: BracketType, _ operation: TokenSubType, _ rhs: BracketType) -> BracketType {
        switch operation {
        case .additionOperator, .subtractionOperator: sum(lhs, operation, rhs)
        case .multiplicationOperator: product(lhs, rhs)
        case .divisionOperator: quotient(lhs, rhs)
        case .modOperator: remainder(lhs, rhs)
        default: power(lhs, rhs)
        }
    }

    private static func sum(_ lhs: BracketType, _ operation: TokenSubType, _ rhs: BracketType) -> BracketType {
        switch (lhs, rhs) {
        case (.number, .number): .number
        case (.percentage, .percentage), (.number, .percentage), (.percentage, .number): .percentage
        case (.number, .amount), (.percentage, .amount), (.multiplier, .amount), (.date, .amount), (.number, .timespan), (.percentage, .timespan): rhs
        case (.number, .duration(let unit)): .amount(unit)
        case (.multiplier, .duration(let unit)) where operation == .subtractionOperator: .amount(unit)
        case (.percentage, .duration), (.duration, .percentage), (.duration, .datespan): .timespan
        case (.amount(let a), .amount(let b)): a.unitType != b.unitType ? .other : a.unitType == .duration ? .timespan : lhs
        case (.amount(let unit), .duration), (.amount(let unit), .timespan): unit.unitType == .duration ? .timespan : .other
        case (.amount, .number), (.amount, .percentage), (.amount, .date), (.amount, .multiplier): lhs
        case (.duration(let unit), .number): .amount(unit)
        case (.duration, .amount(let unit)): unit.unitType == .duration ? .timespan : .other
        case (.duration, .duration), (.duration, .timespan): .timespan
        case (.timespan, .number), (.timespan, .percentage), (.timespan, .duration), (.timespan, .timespan), (.timespan, .datespan): lhs
        case (.date, .number), (.date, .duration), (.date, .timespan), (.date, .datespan): lhs
        case (.datespan, .duration), (.datespan, .timespan): lhs
        case (.month, .duration), (.month, .timespan): .date
        default: .other
        }
    }

    private static func product(_ lhs: BracketType, _ rhs: BracketType) -> BracketType {
        switch (lhs, rhs) {
        case (.number, .number): .number
        case (.percentage, .percentage), (.number, .percentage), (.percentage, .number): .percentage
        case (.amount(let a), .amount(let b)): a.unitType == .currency ? lhs : b.unitType == .currency ? rhs : .other
        case (.duration, .amount(let unit)), (.timespan, .amount(let unit)), (.datespan, .amount(let unit)): unit.unitType == .currency ? rhs : .other
        case (.amount(let unit), .duration), (.amount(let unit), .timespan), (.amount(let unit), .datespan): unit.unitType == .currency ? lhs : .other
        case (.amount, .number), (.amount, .percentage), (.amount, .date), (.amount, .multiplier): lhs
        case (.number, .amount), (.percentage, .amount), (.multiplier, .amount), (.date, .amount): rhs
        case (.number, .duration(let unit)), (.duration(let unit), .number): .amount(unit)
        case (.duration, .percentage), (.percentage, .duration), (.multiplier, .duration), (.duration, .multiplier), (.duration, .datespan): .timespan
        case (.timespan, .number), (.timespan, .percentage), (.timespan, .datespan): lhs
        case (.number, .timespan), (.percentage, .timespan): rhs
        default: .other
        }
    }

    private static func quotient(_ lhs: BracketType, _ rhs: BracketType) -> BracketType {
        switch (lhs, rhs) {
        case (.number, .number): .number
        case (.amount(let a), .amount(let b)) where a.unitType == b.unitType: .number
        case (.duration, .duration): .number
        case (.amount, .number), (.amount, .percentage), (.amount, .date), (.amount, .multiplier): lhs
        case (.duration, .number), (.duration, .percentage), (.timespan, .number), (.timespan, .percentage): .timespan
        case (.date, .amount): rhs
        default: .other
        }
    }

    private static func remainder(_ lhs: BracketType, _ rhs: BracketType) -> BracketType {
        switch (lhs, rhs) {
        case (.number, .number): .number
        case (.number, .amount), (.date, .amount), (.multiplier, .amount): rhs
        case (.amount(let a), .amount(let b)): a.unitType == b.unitType ? lhs : .other
        case (.amount, .number), (.amount, .date), (.amount, .multiplier): lhs
        case (.number, .duration(let unit)), (.duration(let unit), .number): .amount(unit)
        case (.number, .timespan): .amount(UnitIdentifier.hours.unit)
        case (.duration, .duration), (.duration, .timespan), (.timespan, .duration), (.timespan, .timespan), (.timespan, .number): .timespan
        default: .other
        }
    }

    private static func power(_ lhs: BracketType, _ rhs: BracketType) -> BracketType {
        switch (lhs, rhs) {
        case (.number, .number): .number
        case (.number, .amount), (.multiplier, .amount), (.date, .amount), (.number, .timespan): rhs
        case (.number, .duration(let unit)): .amount(unit)
        case (.amount, .date): lhs
        default: .other
        }
    }
}
