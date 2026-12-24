import Foundation

/// A unit typed as a clashing symbol (`m`, `oz`; not `meters`, `ounces`), which another reading can replace.
final class ClashingUnit: RaqamUnit, @unchecked Sendable {
    let alternative: UnitIdentifier

    init(_ unit: RaqamUnit, alternative: UnitIdentifier) {
        self.alternative = alternative
        super.init(identifier: unit.identifier, symbol: unit.symbol, unitDescription: unit.unitDescription, converter: unit.converter)
    }
}

/// Clash re-reading: `m` is minutes next to a duration and `oz` fluid ounces next to a volume, for one operation at a time. `m` re-reads
/// for `+`, `-`, comparisons, conversions, `*` unless the partner is minutes, and on the right of `/` (`1 hour / 5 m` = 12, `5 m / 1 min` =
/// 5 m/min); `oz` for everything but `*`.
enum UnitClash {
    private static let symbols: [String: (UnitIdentifier, UnitIdentifier)] = ["m": (.meters, .minutes), "oz": (.ounces, .fluidOunces)]

    static func unit(_ unit: RaqamUnit, text: String) -> RaqamUnit {
        guard let (identifier, alternative) = symbols[text], unit.identifier == identifier, !(unit is ClashingUnit) else { return unit }
        return ClashingUnit(unit, alternative: alternative)
    }

    /// An `m` amount that can still be minutes.
    static func isMinutes(_ unit: RaqamUnit) -> Bool {
        (unit as? ClashingUnit)?.alternative == .minutes
    }

    /// An `m` amount over a number keeps its first reading only (`15m / 10 in hours` is a mismatch, `15m * 2 in hours` = 0.5 hours,
    /// `15 oz / 2 in ml` = 221.8 mL).
    static func settled(_ unit: RaqamUnit) -> RaqamUnit {
        isMinutes(unit) ? RaqamUnit(identifier: unit.identifier, symbol: unit.symbol, unitDescription: unit.unitDescription, converter: unit.converter) : unit
    }

    /// The pair with a clashing side read the other way, or nil when neither side re-reads.
    static func reread(_ operation: TokenSubType, _ lhs: UnitExpression, _ rhs: UnitExpression) -> (UnitExpression, UnitExpression)? {
        if let left = reread(lhs, partner: rhs.unit, operation: operation, isLeft: true) { return (left, rhs) }
        if let right = reread(rhs, partner: lhs.unit, operation: operation, isLeft: false) { return (lhs, right) }
        return nil
    }

    /// `5 m in hours` = 0.0833 hours, `5 oz in ml` = 147.87 mL.
    static func reread(_ expression: UnitExpression, into target: RaqamUnit) -> UnitExpression {
        reread(expression, partner: target, operation: nil, isLeft: true) ?? expression
    }

    /// A clashing target re-reads for its source: `1 cup in oz` = 8 fl oz, `2 hours in m` = 120 min.
    static func target(_ unit: RaqamUnit, for source: RaqamUnit) -> RaqamUnit {
        guard let clashing = unit as? ClashingUnit, source.unitType == clashing.alternative.unitType, !(source is ClashingUnit) else { return unit }
        return clashing.alternative.unit
    }

    private static func reread(_ expression: UnitExpression, partner: RaqamUnit, operation: TokenSubType?, isLeft: Bool) -> UnitExpression? {
        guard let clashing = expression.unit as? ClashingUnit, partner.unitType == clashing.alternative.unitType, !(partner is ClashingUnit) else { return nil }
        switch operation {
        case .multiplicationOperator?:
            guard clashing.alternative == .minutes, partner.identifier != .minutes else { return nil }
        case .divisionOperator?, .rateFormingDivisionOperator?:
            guard clashing.alternative == .fluidOunces || !isLeft else { return nil }
        default:
            break
        }
        return UnitExpression(value: expression.value, unit: clashing.alternative.unit, prefersCompoundUnitFormatting: expression.prefersCompoundUnitFormatting, label: expression.label)
    }
}

extension ParseContext {
    /// An `m` amount before `/` is metres, beside a duration too (`2h 15m / 10` = 1.5 m, while `1h 30m - 1 hour` = 0.5 hours), and so is
    /// every one on a line with another length (`1h30m + 5 km` = 5.03 km, `5 km / 1h30m` = 5 km/hour, `1h30m in km` = 0.03 km).
    func settlingMetres(_ tokens: [Token]) -> [Token] {
        guard tokens.contains(where: Self.isMinutesAmount) else { return tokens }
        let hasLength = holdsLength(tokens)
        return tokens.replacing { index, token in
            guard Self.isMinutesAmount(token), let amount = token.value?.unitExpressionValue,
                  hasLength || tokens[(index + 1)...].first(where: { !$0.isWhitespace }).map({ $0.is(.operator, .divisionOperator) && $0.stringValue == "/" }) == true
            else { return nil }
            var settled = token
            settled.metadata = TokenMetadata(value: .unitExpression(UnitExpression(value: amount.value, unit: UnitClash.settled(amount.unit),
                                                                                    prefersCompoundUnitFormatting: amount.prefersCompoundUnitFormatting, label: amount.label)))
            return settled
        }
    }

    /// `in m` is minutes on a line with a duration and no length, whatever the value (`2 h 30 min in m` = 150 min, `90 min / 45 s in m` =
    /// 120 min, `$20 / 2 hours in m` = $0.17/min, not `$20/hour in m`, whose hour has no number). With a length, a speed too, it stays
    /// metres (`60 km/h * 2 hours in m` = 120k m).
    func readingMinuteTargets(_ tokens: [Token]) -> [Token] {
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        let targets = significant.indices.filter { position in
            position > 0 && tokens[significant[position - 1]].type == .converterSymbol && tokens[significant[position]].type == .unit
                && tokens[significant[position]].value?.unitValue.map(UnitClash.isMinutes) == true
        }.map { significant[$0] }
        guard let first = targets.first, holdsDuration(tokens[..<first]),
              !holdsUnit(tokens, where: { !UnitClash.isMinutes($0) && ($0.unitType == .length || $0.unitType == .speed) }) else { return tokens }
        var result = tokens
        for index in targets { result[index].metadata = TokenMetadata(value: .unit(UnitIdentifier.minutes.unit)) }
        return result
    }

    private func holdsDuration(_ tokens: some Sequence<Token>) -> Bool {
        tokens.contains { $0.type == .unitExpression && holdsUnit($0.children) { $0.unitType == .duration } || $0.subtokens != nil && holdsDuration($0.children) }
    }

    private func holdsUnit(_ tokens: [Token], where matches: (RaqamUnit) -> Bool) -> Bool {
        tokens.contains { $0.type == .unit ? $0.value?.unitValue.map(matches) == true : $0.subtokens != nil && holdsUnit($0.children, where: matches) }
    }

    static func isMinutesAmount(_ token: Token) -> Bool {
        token.type == .unitExpression && token.value?.unitExpressionValue.map { UnitClash.isMinutes($0.unit) } == true
    }

    /// A length not spelled `m`, a bare one too, or a variable that holds any length. One in a rate does not count (`1h30m * $5/km` =
    /// $7.50/km, `1h30m per ft` = 1.5 hours/foot).
    private func holdsLength(_ tokens: [Token]) -> Bool {
        func holds(_ tokens: [Token]) -> Bool {
            tokens.indices.contains { index in
                let token = tokens[index]
                guard token.type == .unit else { return token.subtokens != nil && token.type != .rate && holds(token.children) }
                return token.stringValue != "m" && token.value?.unitValue?.unitType == .length
                    && tokens[..<index].last(where: { !$0.isWhitespace })?.is(.operator, .divisionOperator) != true
            }
        }
        if holds(tokens) { return true }
        let names = variables.allVariables().filter { $0.definition?.resolved.unitExpressionValue?.unit.unitType == .length }.map(\.name)
        guard !names.isEmpty else { return false }
        let line = " " + tokens.filter { !$0.isWhitespace }.map(\.stringValue).joined(separator: " ") + " "
        return names.contains { line.contains(" \($0) ") }
    }

    /// A `pound` amount or target is sterling on a line with money (`CHF 8 pound` = £8.00, `$261 + 19.7 pound` = £228.50, `8 pounds
    /// in EUR`, `$60 in pound` = £48.00; a declared `pound` too, whatever it is worth: `1 pound = 2 miles`, then `1 pound in USD` =
    /// $1.25); `lb`, a bare `pound` (`$5/pound`, `EUR in pounds`) and `pound of force` stay. Once one does, a rate's `pound` is
    /// sterling too, whoever made it (`$5/pound * 3 pounds` = £12.00, as `$5/GBP * £3`; `5 kg/pound * 3 pounds $1` is a mismatch, as `5 kg/GBP * £3 $1`;
    /// `$5/pound * £3` = £15.00 keeps lb).
    func sterlingPounds(_ tokens: [Token]) -> [Token] {
        guard tokens.contains(where: { Self.isPoundWord($0.stringValue) || $0.type == .unitExpression && $0.children.contains { Self.isPoundWord($0.stringValue) } }),
              Self.hasMoney(tokens), let factor = CurrencyRates(customization: customization).factor(.currencyGBP, form: .word) else { return tokens }
        let sterling = RaqamUnit.currency(.currencyGBP, factor: factor)
        var madeSterling = tokens.contains(where: Self.isSterlingPoundAmount)
        let result = tokens.replacing { index, token in
            let replaced = sterlingPound(tokens, index, token, sterling)
            madeSterling = madeSterling || replaced != nil
            return replaced
        }
        guard madeSterling else { return result }
        return result.replacing { _, token in
            guard token.type == .rate, let per = token.children.last, per.type == .unit, Self.isPoundWord(per.stringValue),
                  per.value?.unitValue?.identifier == .pounds else { return nil }
            var unit = per
            unit.metadata = TokenMetadata(value: .unit(sterling))
            var rate = token.retyped(.rate, children: token.children.dropLast() + [unit])
            switch token.value {
            case .unitRate(let value)?: rate.metadata = TokenMetadata(value: .unitRate(UnitRate(value: value.value, ofUnit: value.ofUnit, perUnit: sterling)))
            case .decimalRate(let value)?: rate.metadata = TokenMetadata(value: .decimalRate(DecimalRate(value: value.value, perUnit: sterling)))
            default: break
            }
            return rate
        }
    }

    private func sterlingPound(_ tokens: [Token], _ index: Int, _ token: Token, _ sterling: RaqamUnit) -> Token? {
        let isWord = Self.isPoundWord(token.stringValue)
        let before = tokens[..<index].lazy.filter { !$0.isWhitespace }.suffix(2)
        if token.type == .unit, isWord, token.value?.unitValue?.identifier == .pounds, before.last?.type == .converterSymbol, before.first?.type != .unit {
            var target = token
            target.metadata = TokenMetadata(value: .unit(sterling))
            return target
        }
        guard token.type == .unitExpression, let word = token.children.last(where: { [.unit, .variable].contains($0.type) }),
              Self.isPoundWord(word.stringValue), let amount = token.value?.unitExpressionValue,
              amount.unit.identifier == .pounds || amount.unit.unitDescription?.representsCustomUnit == true else { return nil }
        var result = token
        result.metadata = TokenMetadata(value: .unitExpression(UnitExpression(value: amount.value, unit: sterling)))
        return result
    }

    /// A `pound` amount an earlier stage already made sterling (`3 pounds $1`, before a symbol amount).
    private static func isSterlingPoundAmount(_ token: Token) -> Bool {
        token.type == .unitExpression && token.value?.unitExpressionValue?.unit.identifier == .currencyGBP
            && token.children.last(where: { $0.type == .unit }).map { isPoundWord($0.stringValue) } == true
    }

    // Only ASCII letters lowercase to `pound` or `pounds` (no other scalar lowercases to p, o, u, n, d or s), so a longer or
    // shorter text is none; the length and first letter spare a lowercased copy of nearly every token.
    private static func isPoundWord(_ text: String) -> Bool {
        guard (5...6).contains(text.utf8.count), let first = text.utf8.first, first | 0x20 == UInt8(ascii: "p") else { return false }
        let word = text.lowercased()
        return word == "pound" || word == "pounds"
    }

    /// A divisor written currency first is not money (`3 pounds / CHF 8` = 0.375 lb/CHF; `58 pounds / 5 USD` = 14.5).
    private static func hasMoney(_ tokens: [Token]) -> Bool {
        tokens.indices.contains { index in
            guard tokens[..<index].last(where: { !$0.isWhitespace })?.subType != .divisionOperator || !leadsWithUnit(tokens[index]) else { return false }
            return (tokens[index].value?.unitExpressionValue?.unit ?? tokens[index].value?.unitValue)?.isCurrency == true || hasMoney(tokens[index].children)
        }
    }

    private static func leadsWithUnit(_ token: Token) -> Bool {
        token.type == .unit || token.children.first { !$0.isWhitespace }.map(leadsWithUnit) == true
    }
}
