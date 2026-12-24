import Foundation

/// Rates: an amount over a bare unit is one `rate` token (`$5/kg`, `10 kg per day`, `5 / EUR`, `10%/year`).
extension ParseContext {
    /// A rate starts on a number or an amount, a division word becomes a word only after a converter symbol, and a
    /// preposition multiplies only beside a rate.
    func rateTokens(_ tokens: [Token]) -> [Token] {
        guard TokenTypes(tokens).containsAny(of: TokenTypes(.number, .unitExpression, .converterSymbol, .rate)) else { return tokens }
        var result = TokenRewrite(tokens)
        var index = 0
        while index < tokens.count {
            if let (end, rate) = rate(tokens, at: index) {
                result.append(rate)
                index = end + 1
                continue
            }
            let token = tokens[index]
            // A division word between a converter symbol and a unit is a word (`30 km/h as per cm`); before a number or an amount
            // it still divides (`5 to per 2` = 2.5, `10 kg to per 2 s` = 5 kg/s).
            if token.is(.operator, .divisionOperator), token.stringValue.first?.isLetter == true, result.built.last(where: { !$0.isWhitespace })?.type == .converterSymbol,
               tokens[(index + 1)...].first(where: { !$0.isWhitespace })?.type == .unit {
                result.append(token.retyped(.wordComment, .notSpecified))
            } else {
                result.keep(index)
            }
            index += 1
        }
        return multiplyingPrepositions(result.tokens, amounts: false)
    }

    /// `$5/kg at 3 kg`, `$10/hour for 3 days`, `3 for $10/hour`, `60 km/h for 3`: `at`, `@` and `for` next to a rate, or
    /// to an amount of a rate-like unit, multiply or divide (`5 kg for 3 kg` = 8 kg stays a word). Next to rates this happens before
    /// word functions match, unless the rate is the interest of an amount, next to amounts after, inside matched functions too
    /// (`100 W at 3000 rpm`); after a unit made a word it stays a word (`km at 5:23/km` = 05:23/km).
    func multiplyingPrepositions(_ tokens: [Token], amounts: Bool, inFunction: Bool = false) -> [Token] {
        var result = tokens.replacing { _, token in
            guard amounts, [.subexpression, .functionExpression, .wordFunction].contains(token.type) else { return nil }
            return token.rebuilt(children: multiplyingPrepositions(token.children, amounts: true, inFunction: inFunction || token.type == .wordFunction))
        }
        let isInterest = !amounts && Self.isInterest(tokens)
        for index in tokens.indices where isMultiplyingPreposition(tokens[index], inFunction: inFunction) {
            let neighbours = [tokens[..<index].last { !$0.isWhitespace }, tokens[(index + 1)...].first { !$0.isWhitespace }]
            if neighbours[0]?.type == .wordComment, case .unit? = neighbours[0]?.value { continue }
            if isInterest { continue }
            if amounts && (Self.runs(neighbours[0], for: neighbours[1]) || Self.runs(neighbours[1], for: neighbours[0]) || Self.isPower(neighbours)) || neighbours.contains(where: { $0?.type == .rate || amounts && $0?.type == .pace || amounts && $0?.type == .unitExpression && $0?.value?.unitExpressionValue.map { Self.rateLikeTypes.contains($0.unit.unitType) } == true }) {
                var operation = tokens[index].retyped(.operator, Self.operation(neighbours[0], neighbours[1]))
                operation.metadata = TokenMetadata(isPrepositionOperator: true)
                result[index] = operation
            }
        }
        return result
    }

    /// `$500 at 7% per year for 10 years`, `$500 for 10 years at 7% per year`: a percentage's rate and a time after other words.
    private static func isInterest(_ tokens: [Token]) -> Bool {
        let words = tokens.filter { !$0.isWhitespace }
        guard let rate = words.firstIndex(where: { $0.is(.rate, .percentageRate) }), rate > 0, !words[rate - 1].isArithmeticOperator else { return false }
        return words.contains { $0.type == .timespan || $0.value?.unitExpressionValue?.unit.unitType == .duration }
    }

    private static func operation(_ lhs: Token?, _ rhs: Token?) -> TokenSubType {
        if divides(lhs, rhs) { return .divisionOperator }
        // `25 mpg for 300 miles` = 12 gal.
        let economy = lhs?.value?.unitExpressionValue?.unit.unitType == .fuelEconomy
        return economy && rhs?.value?.unitExpressionValue?.unit.unitType == .length ? .reverseDivisionOperator : .multiplicationOperator
    }

    /// `5 A at 12 V` = 60 W, `5000 mAh at 3.7 V` = 18.5 Wh.
    private static func isPower(_ sides: [Token?]) -> Bool {
        let types = sides.map { $0?.type == .unitExpression ? $0?.value?.unitExpressionValue?.unit.unitType : nil }
        return types.contains(.electricPotential) && types.contains { $0 == .electricCurrent || $0 == .electricCharge }
    }

    /// An amount at a rate of its own kind divides (`10 km at 5 km/h` = 2 hours, `100 lbf at 12 psi` = 8.3333333333 in², `120 GB at
    /// 674 MB/s` = 178.0415430267 s).
    private static func divides(_ lhs: Token?, _ rhs: Token?) -> Bool {
        guard let amount = lhs?.value?.unitExpressionValue, lhs?.type == .unitExpression else { return false }
        if rhs?.type == .rate, case .unitRate(let rate)? = rhs?.value { return rate.ofUnit.map { $0.unitType == amount.unit.unitType && !RateArithmetic.isShare($0, rate.perUnit) } ?? false }
        guard let rate = rhs?.value?.unitExpressionValue, rhs?.type == .unitExpression, let (numerator, _) = UnitRelations.parts(rate.unit.identifier) else { return false }
        return numerator.unit.unitType == amount.unit.unitType
    }

    /// Electricity runs for a time (`100 W for 3 hours`, `3 hours at 100 W` = 300 Wh).
    private static func runs(_ amount: Token?, for time: Token?) -> Bool {
        guard let unit = amount?.value?.unitExpressionValue?.unit, [.power, .electricCurrent].contains(unit.unitType) else { return false }
        return time?.type == .timespan || time?.type == .laptime || time?.value?.unitExpressionValue?.unit.unitType == .duration
    }

    /// A matched function leaves its prepositions as words.
    private func isMultiplyingPreposition(_ token: Token, inFunction: Bool) -> Bool {
        let fixture = token.type == .prepositionWord ? Fixture(token.type, token.subType) : inFunction && token.type == .wordComment ? vocabulary.fixture(Substring(token.stringValue)) : nil
        return fixture?.type == .prepositionWord && [.prepositionWordAt, .prepositionWordFor].contains(fixture?.subType)
    }

    private static let rateLikeTypes: Set<UnitType> = [
        .speed, .dataTransfer, .frequency, .angularVelocity, .fuelConsumption, .fuelEconomy, .pressure, .acceleration, .frameRate,
        .electricResistance, .electricConductance, .electricalCapacitance, .magneticFluxDensity,
    ]

    /// Falling durations before a division are one amount of the first unit (`2 hours 15 minutes a day` = 2.25 hours/day, `1h30m per day` = 1.5 hours/day,
    /// `1 min 30 s per km` = 1.5 min/km); an `m` before `/` is metres and ends them (`1h30m / day` = 1 hour).
    private func compoundDuration(_ tokens: [Token], from index: Int) -> (Int, Token)? {
        guard let first = tokens[index].value?.unitExpressionValue, first.unit.unitType == .duration else { return nil }
        var (last, value, previous) = (index, first.value, first)
        while let next = tokens[(last + 1)...].firstIndex(where: { !$0.isWhitespace }) {
            var part = tokens[next]
            if Self.isMinutesAmount(part), let amount = part.value?.unitExpressionValue {
                part.metadata = TokenMetadata(value: .unitExpression(UnitExpression(value: amount.value, unit: UnitIdentifier.minutes.unit)))
            }
            guard Timespans.continues(previous, with: part), let amount = part.value?.unitExpressionValue else { break }
            value += UnitConversion.value(amount.value, from: amount.unit, to: first.unit)
            (last, previous) = (next, amount)
        }
        guard last > index else { return nil }
        let compound = source.token(.compoundUnitExpression, spanning: Array(tokens[index...last]))
        return (last, source.token(.timespan, spanning: [compound], metadata: TokenMetadata(value: .unitExpression(UnitExpression(value: value, unit: first.unit)))))
    }

    /// `7% annually`, `7 % jährlich`: the unit each word stands for.
    private static let periodUnits: [TokenSubType: UnitIdentifier] = [
        .periodWordHourly: .hours, .periodWordDaily: .days, .periodWordWeekly: .weeks, .periodWordMonthly: .months, .periodWordYearly: .years,
    ]

    /// Whether no noun follows that the word before it describes (`7% annual return`); a word before a number is a preposition (`7%
    /// annuo in 10 anni`).
    private static func endsRate(_ rest: ArraySlice<Token>) -> Bool {
        let next = rest.filter { !$0.isWhitespace }.prefix(2)
        return next.isEmpty || [.prepositionWord, .operator, .comma, .bracket].contains(next[0].type) || next.count == 2 && [.number, .unitExpression, .timespan].contains(next[1].type)
    }

    private func rate(_ tokens: [Token], at index: Int) -> (Int, Token)? {
        if index > 0, tokens[index - 1].type == .colon, tokens[index - 1].range.upperBound == tokens[index].range.location { return nil }
        var amount = tokens[index]
        var last = index
        let subType: TokenSubType
        switch amount.type {
        case .unitExpression:
            subType = .unitRate
            if let (end, duration) = compoundDuration(tokens, from: index) { (last, amount) = (end, duration) }
        case .number:
            if let symbol = tokens[(index + 1)...].firstIndex(where: { !$0.isWhitespace }), tokens[symbol].type == .percentageSymbol {
                last = symbol
                amount = source.token(.percentage, spanning: Array(tokens[index...symbol]))
                subType = .percentageRate
            } else {
                subType = .decimalRate
            }
        default:
            return nil
        }
        guard let next = (last + 1..<tokens.count).first(where: { !tokens[$0].isWhitespace }) else { return nil }
        if subType == .percentageRate, let unit = Self.periodUnits[tokens[next].subType], Self.endsRate(tokens[(next + 1)...]) {
            var period = tokens[next]
            period.metadata = TokenMetadata(value: .unit(unit.unit))
            return (next, source.token(.rate, subType, spanning: [amount] + tokens[(last + 1)..<next] + [period]))
        }
        guard tokens[next].is(.operator, .divisionOperator) || subType == .decimalRate && tokens[next].stringValue.lowercased() == "times" else { return nil }
        // A count takes `times` before the division word (`3 times per week` = 3/week, one rate token).
        var significant = Array((last + 1..<tokens.count).lazy.filter { !tokens[$0].isWhitespace }.prefix(3))
        if subType == .decimalRate, significant.count == 3, tokens[significant[0]].stringValue.lowercased() == "times" {
            significant.removeFirst()
        } else {
            significant = Array(significant.prefix(2))
        }
        guard significant.count == 2, tokens[significant[significant.startIndex]].is(.operator, .divisionOperator),
              let unit = significant.last, tokens[unit].type == .unit else { return nil }
        let children = [amount] + tokens[(last + 1)...unit]
        guard let per = tokens[unit].value?.unitValue else { return (unit, source.token(.rate, subType, spanning: children)) }
        let value: EvaluationResult? = switch amount.value {
        case .unitExpression(let expression)?: .unitRate(UnitRate(value: expression.value, ofUnit: expression.unit, perUnit: per))
        case .decimal(let number)?: .decimalRate(DecimalRate(value: number, perUnit: per))
        default: nil
        }
        return (unit, source.token(.rate, subType, spanning: children, metadata: value.map { TokenMetadata(value: $0) }))
    }
}

extension TokenEvaluator {
    static var units: [TokenEvaluator] {
        unitDeclarations + [
            TokenEvaluator(type: .pitch) { token, _ in token.value },
            TokenEvaluator(type: .pace) { token, _ in token.value },
            TokenEvaluator(type: .compoundUnitExpression) { token, _ in token.value },
            TokenEvaluator(type: .unitRange) { token, _ in token.value },
            TokenEvaluator(type: .degreesMinutesSeconds) { token, _ in token.value },
            TokenEvaluator(type: .rate) { token, evaluator in
                guard let amount = token.children.first, let unit = token.children.last?.value?.unitValue else { return nil }
                // A duration of several parts keeps the amount `compoundDuration` summed.
                let value = amount.type == .timespan ? amount.value : evaluator.value(of: amount)
                switch value {
                case .unitExpression(let expression)? where expression.unit.identifier == .pixel && unit.unitType == .length && unit.identifier != .inches,
                     .unitExpression(let expression)? where expression.unit.unitType == .duration && unit.unitType == .duration
                        && (expression.unit.identifier != unit.identifier || expression.unit != unit && unit.unitDescription?.representsCustomUnit == true):
                    return .unitRate(UnitRate(value: expression.value, ofUnit: expression.unit, perUnit: unit))
                case .unitExpression(let expression)? where RateArithmetic.isShare(expression.unit, unit):
                    return .unitRate(UnitRate(value: expression.value, ofUnit: expression.unit, perUnit: unit))
                case .unitExpression(let expression)? where UnitConversion.areConvertible(expression.unit, unit):
                    return .decimal(UnitConversion.value(expression.value, from: expression.unit, to: unit))
                case .unitExpression(let expression)?: return UnitRelations.quotient(expression, UnitExpression(value: 1, unit: unit), base: true)
                case .percentage(let percentage)?: return .percentageRate(PercentageRate(percentage: percentage, perUnit: unit))
                default: return value?.decimalValue.map { .decimalRate(DecimalRate(value: $0, perUnit: unit)) }
                }
            },
        ]
    }
}

/// Rate arithmetic. Numbers scale a rate (`$5/kg * 3` = $15.00/kg); a number first subtracts from or divides into it (`2 / $10/hour` = 0.2
/// hours/$). Percentages apply to the rate (`$10/hour + 10%` = $11.00/hour). An amount in the per unit cancels it (`$10/hour * 30 min` =
/// $5.00), any other amount multiplies the rate's amount (`10 m/day * 3 m` = 30 m²/day) when the units have a product (`$10/hour * 2 kg` is
/// an error); amounts add in the rate's own unit or as a rate of the same kinds. A bare unit is one of it. Rates add in the larger per unit
/// and subtract in the right one (`$10/hour + $5/day` = $245.00/day), and `to` between rates of one kind counts from the first to the
/// second (`$15/hour to $20/hour` = $5.00/hour). A rate over one of the same amount per something else leaves the two per units
/// (`$1200/month / $3/kg` = 400 kg/month).
enum RateArithmetic {
    /// A small unit per a larger one of its kind is a dose or a slope (`5 mg/kg * 70 kg` = 350 mg, `10 m/km * 5 km` = 50 m); the other way round
    /// it is a number (`1 mile/km`).
    static func isShare(_ of: RaqamUnit, _ per: RaqamUnit) -> Bool {
        [.mass, .volume, .length].contains(of.unitType) && per.unitDescription?.representsCustomUnit != true && UnitConversion.areConvertible(of, per) && of.baseUnitValue < per.baseUnitValue
    }

    static func rate(_ result: EvaluationResult) -> UnitRate? {
        switch result {
        case .unitRate(let rate): rate
        case .decimalRate(let rate): UnitRate(value: rate.value, ofUnit: nil, perUnit: rate.perUnit)
        default: nil
        }
    }

    static func apply(_ operation: TokenSubType, _ lhs: EvaluationResult, _ rhs: EvaluationResult) -> EvaluationResult? {
        switch (lhs, rhs) {
        case (.percentageRate(let a), .percentageRate(let b)): return percentageRates(operation, a, b)
        case (.percentageRate(let a), _): return percentageRate(operation, a, rhs, rateFirst: true)
        case (_, .percentageRate(let b)): return percentageRate(operation, b, lhs, rateFirst: false)
        default: break
        }
        switch (rate(lhs), rate(rhs)) {
        case (let a?, let b?): return rates(operation, a, b, decimal: (OperandKind(lhs) == .decimalRate, OperandKind(rhs) == .decimalRate))
        case (let a?, nil): return withOperand(operation, a, rhs, rateFirst: true, decimal: OperandKind(lhs) == .decimalRate)
        case (nil, let b?): return withOperand(operation, b, lhs, rateFirst: false, decimal: OperandKind(rhs) == .decimalRate)
        default: return nil
        }
    }

    private static func withOperand(_ operation: TokenSubType, _ rate: UnitRate, _ other: EvaluationResult, rateFirst: Bool, decimal: Bool) -> EvaluationResult? {
        switch other {
        case .percentage(let percentage):
            guard let value = percent(operation, rate.value, percentage.decimalValue) else { return EvaluationResult.none }
            return decimal ? .decimalRate(DecimalRate(value: value, perUnit: rate.perUnit)) : .unitRate(UnitRate(value: value, ofUnit: rate.ofUnit, perUnit: rate.perUnit))
        case .unitExpression(let amount):
            switch operation {
            case .additionOperator, .subtractionOperator:
                guard amount.unit == rate.ofUnit else { return perTimeAmount(operation, rate, amount, rateFirst: rateFirst) ?? .error(.UnitMismatch) }
                return scaled(rate, Numeric.arithmetic(operation, rateFirst ? rate.value : amount.value, rateFirst ? amount.value : rate.value))
            case .multiplicationOperator: return product(rate, amount)
            case .divisionOperator, .rateFormingDivisionOperator: return rateFirst ? quotient(rate, amount) : quotient(amount, rate)
            default: return .error(.UnitMismatch)
            }
        case .laptime(let laptime) where operation == .multiplicationOperator:
            return withOperand(operation, rate, .unitExpression(Laptimes.amount(laptime)), rateFirst: rateFirst, decimal: decimal)
        case .unit(let unit):
            switch operation {
            case .multiplicationOperator: return product(rate, UnitExpression(value: 1, unit: unit))
            case .divisionOperator, .rateFormingDivisionOperator: return perUnit(rate, unit)
            default: return nil
            }
        default:
            guard CurrencyArithmetic.isNumber(other), let number = other.decimalValue else { return nil }
            return rateFirst ? withNumber(operation, rate, number) : withNumber(operation, number, rate)
        }
    }

    /// A rate and a unit of the same two kinds of part (`Mbps`, `km/h`) add as amounts when the rate's parts name a unit (`100 Mbps +
    /// 20 MB/s` = 32.5 MBps), else as two rates (`60 km/h + 1 km/minute` = 120 km/hour, `5 GB/hour + 100 Mbps` = 50 GB/hour).
    private static func perTimeAmount(_ operation: TokenSubType, _ rate: UnitRate, _ amount: UnitExpression, rateFirst: Bool) -> EvaluationResult? {
        guard let unit = rate.ofUnit, let (numerator, per) = UnitRelations.parts(amount.unit.identifier),
              UnitConversion.areConvertible(numerator.unit, unit), UnitConversion.areConvertible(per.unit, rate.perUnit) else { return nil }
        if let composed = UnitRelations.composed(unit.identifier, rate.perUnit.identifier) {
            let named = UnitExpression(value: rate.value, unit: composed.unit)
            let (lhs, rhs) = rateFirst ? (named, amount) : (amount, named)
            return operation == .additionOperator ? UnitArithmetic.sum(lhs, rhs) : UnitArithmetic.difference(lhs, rhs)
        }
        let parts = UnitRate(value: amount.value, ofUnit: numerator.unit, perUnit: per.unit)
        return rates(operation, rateFirst ? rate : parts, rateFirst ? parts : rate, decimal: (false, false))
    }

    private static func withNumber(_ operation: TokenSubType, _ rate: UnitRate, _ number: Decimal) -> EvaluationResult? {
        switch operation {
        case .additionOperator, .subtractionOperator, .multiplicationOperator, .divisionOperator, .rateFormingDivisionOperator:
            return scaled(rate, Numeric.arithmetic(operation, rate.value, number))
        case .powerOperator: return .error(.UnsupportedRate)
        default: return nil
        }
    }

    /// `2 - $10/hour` = -$8.00/hour, `10 to 20 at 2 per day` = 30/day, `2 / 5/kg` = 0.4 kg; other operators leave the rate.
    private static func withNumber(_ operation: TokenSubType, _ number: Decimal, _ rate: UnitRate) -> EvaluationResult? {
        switch operation {
        case .additionOperator, .subtractionOperator, .multiplicationOperator:
            return scaled(rate, Numeric.arithmetic(operation, number, rate.value))
        case .reverseSubtractionOperator:
            return scaled(rate, Numeric.arithmetic(.subtractionOperator, rate.value, number))
        case .divisionOperator, .rateFormingDivisionOperator:
            guard let unit = rate.ofUnit else { return UnitArithmetic.amount(Numeric.arithmetic(operation, number, rate.value), rate.perUnit) }
            return scaled(UnitRate(value: 0, ofUnit: rate.perUnit, perUnit: unit), Numeric.arithmetic(operation, number, rate.value))
        default:
            return .unitRate(rate)
        }
    }

    /// An overflow keeps the rate's units (`$10/hour / 10^400` = Error: ∞/hour).
    private static func scaled(_ rate: UnitRate, _ result: EvaluationResult?) -> EvaluationResult? {
        guard case .decimal(let value) = result == .error(.Infinity) ? .decimal(.nan) : result else { return result }
        return .unitRate(UnitRate(value: value, ofUnit: rate.ofUnit, perUnit: rate.perUnit))
    }

    private static func percent(_ operation: TokenSubType, _ value: Decimal, _ percentage: Decimal) -> Decimal? {
        switch operation {
        case .additionOperator: value * (1 + percentage)
        case .subtractionOperator: value * (1 - percentage)
        case .multiplicationOperator: value * percentage
        case .divisionOperator, .rateFormingDivisionOperator: CurrencyArithmetic.ratio(value, percentage)
        default: nil
        }
    }

    private static func of(_ rate: UnitRate, _ value: Decimal) -> EvaluationResult? {
        guard let unit = rate.ofUnit else { return Arithmetic.result(value) }
        return UnitArithmetic.amount(Arithmetic.result(value), unit)
    }

    /// A currency amount answers in itself (`10 kg/day * $4` = $40.00); a bare-number rate takes the amount's unit
    /// (`5/kg * 3 m` = 15 m/kg) but not a duration's. A rate unit whose numerator cancels the per unit leaves a rate per
    /// its denominator (`5 kg/km * 3 mph` = 24.14016 kg/hour), and an amount that is a part of the per unit leaves a rate per the other
    /// (`$5/kWh * 3 kW` = $15.00/hour, `$5/m² * 3 m` = $15.00/m).
    private static func product(_ rate: UnitRate, _ amount: UnitExpression) -> EvaluationResult? {
        if UnitConversion.areConvertible(amount.unit, rate.perUnit) {
            return of(rate, rate.value * UnitConversion.value(amount.value, from: amount.unit, to: rate.perUnit))
        }
        if let (numerator, denominator) = UnitRelations.parts(amount.unit.identifier), UnitConversion.areConvertible(numerator.unit, rate.perUnit) {
            let value = rate.value * amount.value * UnitConversion.value(1, from: numerator.unit, to: rate.perUnit)
            return .unitRate(UnitRate(value: value, ofUnit: rate.ofUnit, perUnit: denominator.unit))
        }
        if let per = UnitRelations.remainder(of: rate.perUnit, over: amount.unit) {
            let value = CurrencyArithmetic.ratio(rate.value * UnitArithmetic.base(amount), UnitConversion.base(1, rate.perUnit)) * per.converter.coefficient
            return .unitRate(UnitRate(value: value, ofUnit: rate.ofUnit, perUnit: per))
        }
        guard let unit = rate.ofUnit else {
            if amount.unit.unitType == .duration || UnitRelations.parts(amount.unit.identifier) != nil { return .error(.UnsupportedUnitMultiplication) }
            if rate.perUnit.unitType != .duration,
               case .unitExpression(let result)? = UnitRelations.quotient(UnitExpression(value: rate.value * amount.value, unit: amount.unit), UnitExpression(value: 1, unit: rate.perUnit)) {
                return .unitExpression(result)
            }
            return .unitRate(UnitRate(value: rate.value * amount.value, ofUnit: amount.unit, perUnit: rate.perUnit))
        }
        if amount.unit.isCurrency { return .unitExpression(UnitExpression(value: rate.value * amount.value, unit: amount.unit)) }
        if unit.unitType == .duration, amount.unit.unitType == .duration { return .error(.UnsupportedUnitMultiplication) }
        switch UnitRelations.product(UnitExpression(value: rate.value, unit: unit), amount) {
        case .unitExpression(let result)?: return .unitRate(UnitRate(value: result.value, ofUnit: result.unit, perUnit: rate.perUnit))
        case .decimal(let value)?: return .unitRate(UnitRate(value: value, ofUnit: nil, perUnit: rate.perUnit))
        case .error(let error)?: return .error(error)
        default: return .error(.UnsupportedUnitMultiplication)
        }
    }

    /// `$5/kg / 2 lb` = $2.50/lb, `40 hours/week / 8 hours` = 5/week, `20 MB/s / 2 weeks` = 10 MBps/week, `10 kg/day / 5 lb` = 4.41/day, `$10/hour / 2 kg` = $5.00/hour; a rate naming the amount's kind
    /// gives a number (`0.5 per hour / 11.1 kHz` = 1.2512512513e-8), and a speed over a length or a data rate over data hertz (`10 km/hour / 5 km` = 0.0005555556 Hz).
    private static func quotient(_ rate: UnitRate, _ amount: UnitExpression) -> EvaluationResult? {
        if UnitConversion.areConvertible(amount.unit, rate.perUnit) {
            if let unit = rate.ofUnit, UnitConversion.areConvertible(amount.unit, unit) {
                return .unitRate(UnitRate(value: CurrencyArithmetic.ratio(rate.value, UnitConversion.value(amount.value, from: amount.unit, to: unit)), ofUnit: nil, perUnit: rate.perUnit))
            }
            let composed = rate.ofUnit.flatMap { UnitRelations.composed($0.identifier, rate.perUnit.identifier) }
            return .unitRate(UnitRate(value: CurrencyArithmetic.ratio(rate.value, amount.value), ofUnit: composed?.unit ?? rate.ofUnit, perUnit: amount.unit))
        }
        if let unit = rate.ofUnit, UnitConversion.areConvertible(amount.unit, unit) {
            let value = CurrencyArithmetic.ratio(rate.value, UnitConversion.value(amount.value, from: amount.unit, to: unit))
            if [.length, .dataStorage].contains(unit.unitType), rate.perUnit.unitType == .duration {
                return .unitExpression(UnitExpression(value: CurrencyArithmetic.ratio(value, UnitConversion.base(1, rate.perUnit)), unit: UnitIdentifier.hertz.unit))
            }
            return .unitRate(UnitRate(value: value, ofUnit: nil, perUnit: rate.perUnit))
        }
        if let named = named(rate) {
            if UnitConversion.areConvertible(named.unit, amount.unit) { return .decimal(CurrencyArithmetic.ratio(named.value, UnitConversion.value(amount.value, from: amount.unit, to: named.unit))) }
            return .unitRate(UnitRate(value: CurrencyArithmetic.ratio(named.value, amount.value), ofUnit: named.unit, perUnit: amount.unit))
        }
        return .unitRate(UnitRate(value: CurrencyArithmetic.ratio(rate.value, amount.value), ofUnit: rate.ofUnit, perUnit: rate.perUnit))
    }

    /// A rate whose parts name a unit divides an amount of another kind as that unit: `1000 MB/s / 50.16 dm^3` = 19.9362041467
    /// MBps/dm³, `5 km/s / 2 kg` = 2,500 m/s/kg, `36 per day / 100 amp hour` = 0.0000041667 Hz/Ah; `$5/hour / 2 kg` = $2.50/hour.
    private static func named(_ rate: UnitRate) -> UnitExpression? {
        guard let unit = rate.ofUnit else {
            guard rate.perUnit.unitType == .duration else { return nil }
            return UnitExpression(value: CurrencyArithmetic.ratio(rate.value, UnitConversion.base(1, rate.perUnit)), unit: UnitIdentifier.hertz.unit)
        }
        let (amount, per) = (UnitExpression(value: rate.value, unit: unit), UnitExpression(value: 1, unit: rate.perUnit))
        if case .unitExpression(let named)? = UnitRelations.quotient(amount, per) { return named }
        if let composed = UnitRelations.composed(unit.identifier, rate.perUnit.identifier) { return UnitExpression(value: rate.value, unit: composed.unit) }
        guard let composed = UnitRelations.composed(unit.baseIdentifier, rate.perUnit.baseIdentifier) else { return nil }
        let value = CurrencyArithmetic.ratio(UnitConversion.base(rate.value, unit), UnitConversion.base(1, rate.perUnit))
        return UnitExpression(value: CurrencyArithmetic.ratio(value, composed.unit.baseUnitValue), unit: composed.unit)
    }

    /// `$15 / $5/kg` = 3 kg, `2 kg / 5/kg` = 0.4, `$4 / 5/kg` = $0.80/kg; an amount of another unit does not divide a rate.
    private static func quotient(_ amount: UnitExpression, _ rate: UnitRate) -> EvaluationResult? {
        if let unit = rate.ofUnit {
            guard UnitConversion.areConvertible(amount.unit, unit) else { return .error(.UnitMismatch) }
            return UnitArithmetic.amount(.decimal(CurrencyArithmetic.ratio(UnitConversion.value(amount.value, from: amount.unit, to: unit), rate.value)), rate.perUnit)
        }
        if UnitConversion.areConvertible(amount.unit, rate.perUnit) {
            return Arithmetic.result(CurrencyArithmetic.ratio(UnitConversion.value(amount.value, from: amount.unit, to: rate.perUnit), rate.value))
        }
        return .unitRate(UnitRate(value: CurrencyArithmetic.ratio(amount.value, rate.value), ofUnit: amount.unit, perUnit: rate.perUnit))
    }

    /// Division by a bare unit, either way round: `hour / $10/hour` = $10.00, `lb / 5/kg` = 2.27, `5/kg / hour` = 5 hours/kg.
    private static func perUnit(_ rate: UnitRate, _ unit: RaqamUnit) -> EvaluationResult? {
        if UnitConversion.areConvertible(unit, rate.perUnit) {
            guard rate.ofUnit != nil else { return Arithmetic.result(CurrencyArithmetic.ratio(rate.value, UnitConversion.value(1, from: rate.perUnit, to: unit))) }
            return of(rate, rate.value * UnitConversion.value(1, from: unit, to: rate.perUnit))
        }
        guard rate.ofUnit == nil else { return .error(.UnsupportedRate) }
        return .unitRate(UnitRate(value: rate.value, ofUnit: unit, perUnit: rate.perUnit))
    }

    private static func rates(_ operation: TokenSubType, _ a: UnitRate, _ b: UnitRate, decimal: (Bool, Bool)) -> EvaluationResult? {
        switch operation {
        case .additionOperator, .subtractionOperator:
            let a = decimal.0 && !decimal.1 ? UnitRate(value: a.value, ofUnit: b.ofUnit, perUnit: a.perUnit) : a
            guard UnitConversion.areConvertible(a.perUnit, b.perUnit) else { return nil }
            let leftBased = operation == .additionOperator && UnitConversion.value(1, from: a.perUnit, to: b.perUnit) > 1
            let (base, other) = leftBased ? (a, b) : (b, a)
            let converted = other.value * factor(other.ofUnit, base.ofUnit) * UnitConversion.value(1, from: base.perUnit, to: other.perUnit)
            guard case .decimal(let value)? = Numeric.arithmetic(operation, leftBased ? base.value : converted, leftBased ? converted : base.value) else { return nil }
            if decimal == (true, true) { return .decimalRate(DecimalRate(value: value, perUnit: base.perUnit)) }
            return .unitRate(UnitRate(value: value, ofUnit: base.ofUnit, perUnit: base.perUnit))
        case .reverseSubtractionOperator:
            if let x = a.ofUnit, let y = b.ofUnit, !UnitConversion.areConvertible(x, y) { return .unitRate(b) }
            return rates(.subtractionOperator, b, a, decimal: (false, false))
        case .multiplicationOperator:
            if let unit = b.ofUnit, UnitConversion.areConvertible(a.perUnit, unit) {
                return .unitRate(UnitRate(value: a.value * UnitConversion.value(b.value, from: unit, to: a.perUnit), ofUnit: a.ofUnit, perUnit: b.perUnit))
            }
            guard let unit = a.ofUnit, unit == b.perUnit else { return .error(.UnsupportedUnitMultiplication) }
            return .unitRate(UnitRate(value: a.value * b.value, ofUnit: b.ofUnit, perUnit: a.perUnit))
        case .divisionOperator, .rateFormingDivisionOperator:
            guard UnitConversion.areConvertible(a.perUnit, b.perUnit) else {
                guard let x = a.ofUnit, let y = b.ofUnit, UnitConversion.areConvertible(x, y) else { return .error(.UnsupportedRate) }
                return .unitRate(UnitRate(value: CurrencyArithmetic.ratio(a.value * UnitConversion.value(1, from: x, to: y), b.value), ofUnit: b.perUnit, perUnit: a.perUnit))
            }
            let value = CurrencyArithmetic.ratio(a.value * UnitConversion.value(1, from: b.perUnit, to: a.perUnit), b.value)
            switch (a.ofUnit, b.ofUnit) {
            case (nil, nil): return Arithmetic.result(value)
            case (let x?, let y?) where UnitConversion.areConvertible(x, y): return Arithmetic.result(value * UnitConversion.value(1, from: x, to: y))
            case (let x?, nil): return UnitArithmetic.amount(Arithmetic.result(value), x)
            case (let x, let y?): return .unitRate(UnitRate(value: value, ofUnit: x, perUnit: y))
            }
        case _ where Numeric.comparisons.contains(operation):
            guard a.ofUnit == b.ofUnit, a.perUnit == b.perUnit else { return .boolean(false) }
            return .boolean(Numeric.compare(operation, a.value, b.value))
        default:
            return nil
        }
    }

    private static func factor(_ from: RaqamUnit?, _ to: RaqamUnit?) -> Decimal {
        guard let from, let to, UnitConversion.areConvertible(from, to) else { return 1 }
        return UnitConversion.value(1, from: from, to: to)
    }

    /// `10%/year * 2` = 20%/year, `7%/year * 10 years` = 70%, `$500 * 7%/year` = $35.00/year. Under other operations a number first
    /// and an amount stay (`2 + 10%/year` = 2), a bare unit is one of it.
    private static func percentageRate(_ operation: TokenSubType, _ rate: PercentageRate, _ other: EvaluationResult, rateFirst: Bool) -> EvaluationResult? {
        let percentage = rate.percentage.decimalValue
        switch other {
        case .unitExpression(let amount) where operation == .multiplicationOperator:
            guard !UnitConversion.areConvertible(amount.unit, rate.perUnit) else { return .percentage(Percentage(decimalValue: percentage * UnitConversion.value(amount.value, from: amount.unit, to: rate.perUnit))) }
            return .unitRate(UnitRate(value: amount.value * percentage, ofUnit: amount.unit, perUnit: rate.perUnit))
        case .unitRate, .decimalRate:
            return EvaluationResult.none
        case .percentage(let operand):
            guard let value = percent(operation, percentage, operand.decimalValue) else { return EvaluationResult.none }
            return .percentageRate(PercentageRate(percentage: Percentage(decimalValue: value), perUnit: rate.perUnit))
        case .unitExpression:
            return other
        case .unit(let unit):
            return operation == .multiplicationOperator ? .unitExpression(UnitExpression(value: 1, unit: unit)) : nil
        default:
            guard CurrencyArithmetic.isNumber(other), let number = other.decimalValue else { return nil }
            guard rateFirst else { return operation == .multiplicationOperator ? .decimalRate(DecimalRate(value: number * percentage, perUnit: rate.perUnit)) : other }
            let operations: [TokenSubType] = [.additionOperator, .subtractionOperator, .multiplicationOperator, .divisionOperator, .powerOperator]
            let result = operations.contains(operation) ? Numeric.arithmetic(operation, percentage, number) : .decimal(0)
            guard case .decimal(let value)? = result else { return result }
            return .percentageRate(PercentageRate(percentage: Percentage(decimalValue: value), perUnit: rate.perUnit))
        }
    }

    /// `10%/year + 5%/month` = 70%/year: both through the base per unit, answered in the larger one.
    private static func percentageRates(_ operation: TokenSubType, _ a: PercentageRate, _ b: PercentageRate) -> EvaluationResult? {
        guard [.additionOperator, .subtractionOperator].contains(operation), UnitConversion.areConvertible(a.perUnit, b.perUnit) else { return EvaluationResult.none }
        if a.perUnit == b.perUnit {
            guard case .decimal(let value)? = Numeric.arithmetic(operation, a.percentage.decimalValue, b.percentage.decimalValue) else { return nil }
            return .percentageRate(PercentageRate(percentage: Percentage(decimalValue: value), perUnit: a.perUnit))
        }
        let per = UnitConversion.value(1, from: a.perUnit, to: b.perUnit) > 1 ? a.perUnit : b.perUnit
        let x = CurrencyArithmetic.ratio(a.percentage.decimalValue, UnitConversion.base(1, a.perUnit))
        let y = CurrencyArithmetic.ratio(b.percentage.decimalValue, UnitConversion.base(1, b.perUnit))
        guard case .decimal(let value)? = Numeric.arithmetic(operation, x, y) else { return nil }
        return .percentageRate(PercentageRate(percentage: Percentage(decimalValue: value * UnitConversion.base(1, per)), perUnit: per))
    }

    /// The rate's value in other units: `$5/kg` per lb is 2.27, `30 mi/gal` in L/km is 0.0784 (the reciprocal). The amount
    /// is scaled before the division, so an exact result stays exact (`$10 per week in $ per year` is 521.775, $521.78).
    static func converted(_ rate: UnitRate, of target: RaqamUnit?, per: RaqamUnit) -> Decimal? {
        let amount = { (from: RaqamUnit?, to: RaqamUnit?) -> Decimal? in
            switch (from, to) {
            case (nil, nil): rate.value
            case (let from?, let to?) where UnitConversion.areConvertible(from, to): UnitConversion.value(rate.value, from: from, to: to)
            default: nil
            }
        }
        if let amount = amount(rate.ofUnit, target), UnitConversion.areConvertible(rate.perUnit, per) {
            return CurrencyArithmetic.ratio(amount * UnitConversion.base(1, per), UnitConversion.base(1, rate.perUnit))
        }
        guard let of = rate.ofUnit, let target, UnitConversion.areConvertible(of, per), UnitConversion.areConvertible(rate.perUnit, target) else { return nil }
        return CurrencyArithmetic.ratio(UnitConversion.value(1, from: rate.perUnit, to: target), rate.value * UnitConversion.value(1, from: of, to: per))
    }

    /// A rate in a unit whose base is a rate (`10 m/min in km/h` = 0.6 km/h, `60 per minute in Hz` = 1 Hz).
    static func converted(_ rate: PercentageRate, per: RaqamUnit) -> EvaluationResult {
        guard UnitConversion.areConvertible(rate.perUnit, per) else { return .error(.UnitMismatch) }
        let percentage = CurrencyArithmetic.ratio(rate.percentage.decimalValue, UnitConversion.base(1, rate.perUnit)) * UnitConversion.base(1, per)
        return .percentageRate(PercentageRate(percentage: Percentage(decimalValue: percentage), perUnit: per))
    }

    /// A rate into a plain unit converts its per unit, else its of unit; a bare-number rate takes the unit as its of unit
    /// (`5/km in m` = 0.005/m, `$5/km in €` = €4.50/km, `5/km in kg` = 5 kg/km, `$5/km in kg` is a mismatch).
    /// A rate of a length, data or frames over a time with no unit of its own goes through the base rate first
    /// (`7 km per week in yd` = 0.0126575613 yd/s; `7 mi per hour in km` = 11.265408 km/hour keeps mph's parts).
    static func retargeted(_ rate: UnitRate, _ unit: RaqamUnit) -> EvaluationResult {
        if let of = rate.ofUnit, rate.perUnit.unitType == .duration, !UnitRelations.isNamed(of.identifier, rate.perUnit.identifier),
           let parts = [UnitType.length: (UnitIdentifier.meters, UnitIdentifier.seconds), .dataStorage: (.bytes, .seconds), .frames: (.frames, .seconds)][of.unitType],
           let value = converted(rate, of: parts.0.unit, per: parts.1.unit) {
            return retargeted(UnitRate(value: value, ofUnit: parts.0.unit, perUnit: parts.1.unit), unit)
        }
        if UnitConversion.areConvertible(rate.perUnit, unit), let value = converted(rate, of: rate.ofUnit, per: unit) {
            return .unitRate(UnitRate(value: value, ofUnit: rate.ofUnit, perUnit: unit))
        }
        guard let ofUnit = rate.ofUnit else { return .unitRate(UnitRate(value: rate.value, ofUnit: unit, perUnit: rate.perUnit)) }
        let of = UnitClash.reread(UnitExpression(value: rate.value, unit: ofUnit), into: unit).unit
        let unit = UnitClash.target(unit, for: of)
        let rate = UnitRate(value: rate.value, ofUnit: of, perUnit: rate.perUnit)
        if let reciprocal = UnitConversion.reciprocal(UnitExpression(value: rate.value, unit: of), to: unit) {
            return .unitRate(UnitRate(value: reciprocal.value, ofUnit: unit, perUnit: rate.perUnit))
        }
        guard UnitConversion.areConvertible(of, unit), let value = converted(rate, of: unit, per: rate.perUnit) else { return .error(.UnitMismatch) }
        return .unitRate(UnitRate(value: value, ofUnit: unit, perUnit: rate.perUnit))
    }

    /// Fuel and paces turn over (`5 L per 100 km in mpg` = 47.04 MPG, `5 min/km in km/h` = 12 km/h).
    static func inUnit(_ rate: UnitRate, _ unit: RaqamUnit) -> EvaluationResult? {
        if unit.unitType == .speed, rate.perUnit.unitType == .length, let time = rate.ofUnit, time.unitType == .duration {
            return .unitExpression(UnitExpression(value: UnitConversion.fromBase(CurrencyArithmetic.ratio(UnitConversion.base(1, rate.perUnit), UnitConversion.base(rate.value, time)), unit), unit: unit))
        }
        guard let parts = baseParts[unit.unitType], [.fuelEconomy, .fuelConsumption].contains(unit.unitType) || UnitConversion.areConvertible(rate.perUnit, parts.1.unit),
              let value = converted(rate, of: parts.0?.unit, per: parts.1.unit) else { return nil }
        return .unitExpression(UnitExpression(value: UnitConversion.fromBase(value, unit), unit: unit))
    }

    /// An amount of a rate unit as a rate of its base parts (`100 Mbps` = 12,500,000 B/s); fuel units keep their own
    /// parts (`30 mpg in L/km` = 3.785411784 L / 48.28032 km).
    static func rate(of expression: UnitExpression) -> UnitRate? {
        if let (of, per) = fuelParts[expression.unit.identifier] { return UnitRate(value: expression.value, ofUnit: of.unit, perUnit: per.unit) }
        guard let parts = baseParts[expression.unit.unitType] else { return nil }
        return UnitRate(value: UnitArithmetic.base(expression), ofUnit: parts.0?.unit, perUnit: parts.1.unit)
    }

    /// A rate of fuel parts into a fuel unit goes through its own fuel unit (`5 mi/gal in L/100km` = 5 mpg in L/100km).
    static func fuelAmount(_ rate: UnitRate, into unit: RaqamUnit) -> UnitExpression? {
        guard [.fuelEconomy, .fuelConsumption].contains(unit.unitType),
              let identifier = fuelParts.first(where: { $0.value.0.unit == rate.ofUnit && $0.value.1.unit == rate.perUnit })?.key else { return nil }
        return UnitExpression(value: rate.value, unit: identifier.unit)
    }

    private static let fuelParts: [UnitIdentifier: (UnitIdentifier, UnitIdentifier)] = [
        .milesPerGallon: (.miles, .gallons), .milesPerImperialGallon: (.miles, .imperialGallons), .kilometersPerLiter: (.kilometers, .liters),
        .litersPerKilometer: (.liters, .kilometers),
    ]

    private static let baseParts: [UnitType: (UnitIdentifier?, UnitIdentifier)] = [
        .speed: (.meters, .seconds), .dataTransfer: (.bytes, .seconds), .frequency: (nil, .seconds), .fuelConsumption: (.liters, .kilometers),
        .fuelEconomy: (.kilometers, .liters), .frameRate: (.frames, .seconds), .angularVelocity: (.radians, .seconds),
    ]
}

extension ConverterPrototype {
    /// `in $/lb`, `in $ per hour`, `in per lb`, `in /m`, `in %/month`, with any division word of the vocabulary (`as ÷ cm`,
    /// de `als pro cm`), also with any operator (`in km * h` = km/h) or `&` (`in km & h` keeps the amount's unit): not in
    /// `converters.json`.
    static func rates(divisions: [String]) -> [ConverterPrototype] {
        divisions.flatMap { operation in
            [
                ConverterPrototype(elements: [.type(.converterSymbol), .type(.unit), .literal(operation), .type(.unit)], identifier: .toRate),
                ConverterPrototype(elements: [.type(.converterSymbol), .type(.percentageSymbol), .literal(operation), .type(.unit)], identifier: .toRate),
                ConverterPrototype(elements: [.type(.converterSymbol), .literal(operation), .type(.unit)], identifier: .toRate),
            ]
        } + unitOperatorRates
    }

    private static let unitOperatorRates = [
        ConverterPrototype(elements: [.type(.converterSymbol), .type(.unit), .type(.operator), .type(.unit)], identifier: .toRate),
        ConverterPrototype(elements: [.type(.converterSymbol), .type(.unit), .literal("&"), .type(.unit)], identifier: .toRate),
    ]
}

extension ConverterHandler {
    /// A rate target converts an amount through its own parts (`5 mph in per min` = 0.0833333333 mi/min, `10 rpm in per s` =
    /// 0.1666666667 rev/s); a target of another numerator converts only the per unit (`5 mph in kg/s` = 0.0013888889 mi/s). A number or
    /// percentage stays as it is (`20% to / month` = 20%).
    static var rates: [ConverterHandler] {
        [
            ConverterHandler(identifier: .toRate) { value, token, customization in
                let units = token.children.compactMap { $0.type == .unit ? $0.value?.unitValue : nil }
                guard let per = units.last else { return nil }
                if case .percentageRate(let rate) = value { return RateArithmetic.converted(rate, per: per) }
                if case .pace(let pace) = value {
                    guard units.count > 1 else { return PaceArithmetic.pace(pace, per: per, now: customization.clock()) }
                    guard let converted = RateArithmetic.converted(PaceArithmetic.rate(pace), of: units.first, per: per) else { return .error(.UnitMismatch) }
                    return .unitRate(UnitRate(value: converted, ofUnit: units.first, perUnit: per))
                }
                if units.count == 1, case .unitExpression(let speed) = value, speed.unit.unitType == .speed, per.unitType == .length {
                    return PaceArithmetic.pace(speed: speed, per: per, now: customization.clock())
                }
                let own = value.unitExpressionValue.flatMap { amount in UnitRelations.parts(amount.unit.identifier).map { UnitRate(value: amount.value, ofUnit: $0.0.unit, perUnit: $0.1.unit) } }
                guard let source = RateArithmetic.rate(value) ?? own ?? value.unitExpressionValue.flatMap(RateArithmetic.rate(of:)) else {
                    if case .unitExpression = value { return .error(.UnitMismatch) }
                    if case .percentage = value { return value }
                    return CurrencyArithmetic.isNumber(value) ? value : nil
                }
                let target = units.count > 1 && !token.children.contains(where: { $0.stringValue == "&" }) ? units.first : source.ofUnit
                let of = target.flatMap { target in source.ofUnit.map { UnitClash.target(target, for: $0) } } ?? target
                if let converted = RateArithmetic.converted(source, of: of, per: per) { return .unitRate(UnitRate(value: converted, ofUnit: of, perUnit: per)) }
                guard units.count > 1, let converted = RateArithmetic.converted(source, of: source.ofUnit, per: per) else { return .error(.UnitMismatch) }
                return .unitRate(UnitRate(value: converted, ofUnit: source.ofUnit, perUnit: per))
            },
        ]
    }
}
