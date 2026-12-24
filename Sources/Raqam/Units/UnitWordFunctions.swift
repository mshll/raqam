import Foundation

/// Unit word functions. A bare unit argument counts as one of it (`convert km into miles`, `cm in a m`).
extension WordFunctionHandler {
    static var units: [WordFunctionHandler] {
        [
            WordFunctionHandler([.unitConversion]) { call in UnitWordFunctions.converted(call[0], into: call[1]) },
            // The first argument names the unit, even an amount: zh `5 km 中有多少 cm` = 1 cm in km.
            WordFunctionHandler([.unitInUnitExpression]) { call in
                UnitWordFunctions.converted(call[1], into: call[0].unitExpressionValue.map { .unit($0.unit) } ?? call[0])
            },
            WordFunctionHandler([.rateUnitChange]) { call in UnitWordFunctions.rate(call[0], per: call[1]) },
            WordFunctionHandler([.rateForADuration, .speedForTime]) { call in
                Operation.binary(.multiplicationOperator, UnitWordFunctions.amount(call[0]), UnitWordFunctions.elapsed(call[1]), in: call.customization)
            },
            WordFunctionHandler([.powerAtRotation]) { call in
                Operation.binary(.divisionOperator, UnitWordFunctions.amount(call[0]), UnitWordFunctions.amount(call[1]), in: call.customization)
            },
            WordFunctionHandler([.tyreSpeed]) { call in UnitWordFunctions.tyreSpeed(call[0], call[1]) },
            WordFunctionHandler([.pixelsInLengthAtPPI]) { call in
                guard UnitWordFunctions.endsInDensity(call) else { return .none }
                return UnitWordFunctions.atDensity(call[0], into: UnitIdentifier.pixel.unit, call[1])
            },
            WordFunctionHandler([.lengthToPixelsAtPPI]) { call in
                guard UnitWordFunctions.endsInDensity(call) else { return .none }
                if let unit = call[1].unitValue { return UnitWordFunctions.atDensity(call[0], into: unit, call[2]) }
                guard let unit = call[1].unitExpressionValue?.unit, call[0].unitExpressionValue?.unit.identifier == .pixel,
                      case .unitExpression(let inches) = UnitWordFunctions.atDensity(call[0], into: UnitIdentifier.inches.unit, call[2]) else { return .none }
                return .unitExpression(UnitExpression(value: UnitConversion.value(inches.value, from: inches.unit, to: unit), unit: unit))
            },
            WordFunctionHandler([.substanceWeightToVolumeConversion]) { call in UnitWordFunctions.substance(call[0], call[1], into: call[2]) },
            // `12 ft by 14 ft` = 168 ft², `12 by 14 ft`: a side without a unit takes the last one's.
            WordFunctionHandler([.productOfSides]) { call in
                guard let unit = call.values.last?.unitExpressionValue?.unit else { return .none }
                let sides = call.values.map { side in side.unitExpressionValue == nil ? side.decimalValue.map { .unitExpression(UnitExpression(value: $0, unit: unit)) } ?? .none : side }
                return sides.dropFirst().reduce(sides[0]) { Operation.binary(.multiplicationOperator, $0, $1, in: call.customization) }
            },
            WordFunctionHandler([.densityOfSubstance]) { call in
                guard case .substance(let substance) = call[0] else { return .none }
                return .unitRate(UnitRate(value: substance.value, ofUnit: UnitIdentifier.grams.unit, perUnit: UnitIdentifier.cubicCentimeters.unit))
            },
        ]
    }
}

enum UnitWordFunctions {
    /// A duration filling a timespan slot counts in its smallest unit, a part of a second in seconds
    /// (`$5/hour * 1 min 1.5 s` = $0.09), an empty one as no seconds (`$5/hour for a 0 days 0 hours` = $0.00).
    static func amount(_ value: EvaluationResult, largest: Bool = false) -> EvaluationResult {
        switch value {
        case .unit(let unit): return .unitExpression(UnitExpression(value: 1, unit: unit))
        case .timespan(let timespan):
            let components = timespan.dateComponents
            let isSet = { (component: Calendar.Component) in (components.value(for: component) ?? 0) != 0 }
            guard Timespans.order.contains(where: isSet) else { return .unitExpression(UnitExpression(value: 0, unit: UnitIdentifier.seconds.unit)) }
            guard let set = largest ? Timespans.order.first(where: isSet) : Timespans.order.last(where: isSet) else { return value }
            return amount(components, in: set == .nanosecond ? .second : set) ?? value
        default: return value
        }
    }

    /// The time a rate runs for: a span in its largest unit (`60 mph for 10 min 30 s` = 10.5 mi), a part of a second in seconds
    /// (`60 mph for 500 ms` = 13.4112 m).
    static func elapsed(_ value: EvaluationResult) -> EvaluationResult {
        let amount = amount(value, largest: true), seconds = UnitIdentifier.seconds.unit
        guard case .unitExpression(let span) = amount, [.milliseconds, .microseconds, .nanoseconds, .picoseconds].contains(span.unit.identifier) else { return amount }
        return .unitExpression(UnitExpression(value: UnitConversion.value(span.value, from: span.unit, to: seconds), unit: seconds))
    }

    /// A timespan before money counts in its hours, else its days, else its largest unit (`1 day 2 hours * $5` = $130.00, `1 week 2 days * $5` =
    /// $45.00, `1 year 2 months / $5` = 0.2333333333 years/$).
    static func amountBesideMoney(_ value: EvaluationResult) -> EvaluationResult {
        guard case .timespan(let timespan) = value, let named = [Calendar.Component.hour, .day].first(where: { timespan.dateComponents.value(for: $0) != nil }) else { return amount(value, largest: true) }
        return amount(timespan.dateComponents, in: named) ?? value
    }

    private static func amount(_ components: DateComponents, in component: Calendar.Component) -> EvaluationResult? {
        guard let unit = Timespans.unit(component) else { return nil }
        return .unitExpression(UnitExpression(value: CurrencyArithmetic.ratio(Timespans.seconds(components), Timespans.seconds(of: component)), unit: unit.unit))
    }

    /// A mismatch is none (`convert 5 kg into km`).
    static func converted(_ value: EvaluationResult, into target: EvaluationResult) -> EvaluationResult {
        guard case .unit(let unit) = target else { return .none }
        let value = amount(value)
        if unit.isCurrency, case .unitExpression(let expression) = value, expression.unit.isCurrency { return .unitExpression(expression.converted(to: unit)) }
        guard let converted = ConverterHandler.converted(value, to: unit), converted.errorValue == nil else { return .none }
        return converted
    }

    /// A rate per another unit; money per money converts the money instead (`$100/month is how much per EUR` = €90.00/month).
    static func rate(_ value: EvaluationResult, per target: EvaluationResult) -> EvaluationResult {
        guard case .unit(let per) = target else { return .none }
        if case .percentageRate(let rate) = value { return RateArithmetic.converted(rate, per: per) }
        guard let rate = RateArithmetic.rate(value) else { return .none }
        if per.isCurrency, let of = rate.ofUnit, of.isCurrency {
            return .unitRate(UnitRate(value: UnitExpression(value: rate.value, unit: of).converted(to: per).value, ofUnit: per, perUnit: rate.perUnit))
        }
        guard let converted = RateArithmetic.converted(rate, of: rate.ofUnit, per: per) else { return .error(.UnitMismatch) }
        return .unitRate(UnitRate(value: converted, ofUnit: rate.ofUnit, perUnit: per))
    }

    /// v = d(in) × rpm × π × 60 / 63360 mph, whatever the units given.
    static func tyreSpeed(_ diameter: EvaluationResult, _ rotation: EvaluationResult) -> EvaluationResult {
        guard case .unitExpression(let diameter) = amount(diameter), case .unitExpression(let rotation) = amount(rotation),
              UnitConversion.areConvertible(diameter.unit, UnitIdentifier.inches.unit),
              UnitConversion.areConvertible(rotation.unit, UnitIdentifier.revolutionsPerMinute.unit) else { return .none }
        let inches = UnitConversion.value(diameter.value, from: diameter.unit, to: UnitIdentifier.inches.unit)
        let rpm = UnitConversion.value(rotation.value, from: rotation.unit, to: UnitIdentifier.revolutionsPerMinute.unit)
        return .unitExpression(UnitExpression(value: inches * rpm * pi * 60 / 63360, unit: UnitIdentifier.milesPerHour.unit))
    }

    /// The density must be the last token of the line's function: zh `cm to px 326 ppi 下` and ja/ko prototypes that end in words are none,
    /// while en, de and fr prototypes end in the density.
    static func endsInDensity(_ call: WordFunctionCall) -> Bool {
        guard let last = call.token.children.last(where: { !$0.isWhitespace })?.value else { return false }
        return (last.unitExpressionValue?.unit ?? last.unitValue)?.unitType == .screenDensity
    }

    /// Lengths and pixels at a density: px = inches × ppi (`1 inch in px at 326 ppi` = 326px, `100 px in cm at 96 ppi` = 2.6458333333 cm); no pixels is nothing (`5 km in cm at 326 ppi`).
    /// An amount target takes pixels only, converted as inches into the target's unit plainly (`100 px in 2 px at 300 ppi` = 32px,
    /// `1 inch in 5 px at 326 ppi` = none).
    static func atDensity(_ length: EvaluationResult, into unit: RaqamUnit, _ density: EvaluationResult) -> EvaluationResult {
        let inchUnit = UnitIdentifier.inches.unit
        guard case .unitExpression(let length) = amount(length), case .unitExpression(let density) = amount(density),
              UnitConversion.areConvertible(length.unit, inchUnit), UnitConversion.areConvertible(unit, inchUnit),
              [length.unit.identifier, unit.identifier].contains(.pixel) else { return .none }
        let ppi = UnitConversion.value(density.value, from: density.unit, to: UnitIdentifier.ppi.unit)
        let inches = length.unit.identifier == .pixel ? CurrencyArithmetic.ratio(length.value, ppi) : UnitConversion.value(length.value, from: length.unit, to: inchUnit)
        let value = unit.identifier == .pixel ? inches * ppi : UnitConversion.value(inches, from: inchUnit, to: unit)
        return .unitExpression(UnitExpression(value: value, unit: unit))
    }

    private static let pi = Decimal(string: "3.141592653589793238462643383279503")!

    /// Volume and mass convert through the density in g/cm³; amounts of one kind convert plainly (`1 cup honey in oz` = 8 fl oz, `$50 water
    /// in EUR` = €45.00).
    static func substance(_ amount: EvaluationResult, _ substance: EvaluationResult, into target: EvaluationResult) -> EvaluationResult {
        guard case .unitExpression(let expression) = amount, case .substance(let substance) = substance, case .unit(let target) = target else { return .none }
        let source = UnitClash.reread(expression, into: target)
        let unit = UnitClash.target(target, for: source.unit)
        if source.unit.isCurrency, unit.isCurrency { return .unitExpression(source.converted(to: unit)) }
        let (grams, cubicCentimeters) = (UnitIdentifier.grams.unit, UnitIdentifier.cubicCentimeters.unit)
        let base: UnitExpression
        switch (source.unit.unitType, unit.unitType) {
        case (.volume, .mass): base = UnitExpression(value: UnitConversion.value(source.value, from: source.unit, to: cubicCentimeters) * substance.value, unit: grams)
        case (.mass, .volume): base = UnitExpression(value: UnitConversion.value(source.value, from: source.unit, to: grams) / substance.value, unit: cubicCentimeters)
        case _ where UnitConversion.areConvertible(source.unit, unit): base = source
        default: return .none
        }
        guard case .unitExpression(let converted)? = ConverterHandler.converted(.unitExpression(base), to: unit) else { return .none }
        return .unitExpression(UnitExpression(value: converted.value, unit: converted.unit, prefersCompoundUnitFormatting: true))
    }

    /// densities.json: lowercase names, densities in g/cm³.
    static let substances: [String: Decimal] = StaticResources.decode([String: String].self, "densities").compactMapValues { Decimal(string: $0, locale: NumberSyntax.posix) }
    /// Words and hyphens of the longest name (`all-purpose flour` is four tokens).
    static let longestSubstance = substances.keys.map { $0.split(whereSeparator: { $0 == " " || $0 == "-" }).count * 2 - 1 }.max() ?? 1
    static let substanceNames = PhraseNames(substances.keys)

    /// Every prefix of a name's first word (`a`, `al`, `all` of `all-purpose flour`).
    static let substanceStarts = Set(substances.keys.flatMap { name in
        let head = name.prefix { $0 != " " && $0 != "-" }
        return (0...head.count).map { String(head.prefix($0)) }
    })
}

extension ParseContext {
    /// Bare units made words are units again while word functions match (`cm in a m`, `$20/hr for a week`); the ones no
    /// function takes become words again. Prepositions next to rates multiply afterwards.
    func withUnitWords(_ tokens: [Token], _ match: ([Token]) -> [Token]) -> [Token] {
        var words = Set<Int>()
        var substances: [Int: [Token]] = [:]
        func promoted(_ tokens: [Token]) -> [Token] {
            var result = TokenRewrite(tokens)
            var index = 0
            while index < tokens.count {
                let token = tokens[index]
                if let (substance, end) = substance(tokens, from: index) {
                    let span = Array(tokens[index...end])
                    substances[token.range.location] = span
                    result.append(source.token(.substance, spanning: span, keepChildren: false, metadata: TokenMetadata(value: .substance(substance))))
                    index = end + 1
                    continue
                }
                if token.type == .wordComment, case .unit? = token.value {
                    words.insert(token.range.location)
                    result.append(token.retyped(.unit, .notSpecified))
                } else if [.subexpression, .functionExpression].contains(token.type), let bracket = token.rebuilt(children: promoted(token.children)) {
                    result.append(bracket)
                } else {
                    result.keep(index)
                }
                index += 1
            }
            return result.tokens
        }
        func demoted(_ tokens: [Token]) -> [Token] {
            tokens.splicing { _, token in
                if token.type == .unit, words.contains(token.range.location) { return [token.retyped(.wordComment, .notSpecified)] }
                if token.type == .substance, let span = substances[token.range.location] { return span }
                return [.subexpression, .functionExpression].contains(token.type) ? token.rebuilt(children: demoted(token.children)).map { [$0] } : nil
            }
        }
        let candidates = promoted(timedConverters(paces(tokens)))
        var matched = match(candidates)
        if !words.isEmpty, Self.zoneFromWord(matched, words) {
            matched = match(candidates.map { $0.type == .unit && words.contains($0.range.location) ? $0.retyped(.wordComment, .notSpecified) : $0 })
            words = []
        }
        return multiplyingPrepositions(words.isEmpty && substances.isEmpty ? matched : demoted(matched), amounts: true)
    }

    /// A unit made a word names no zone (`time in EUR`, `time in kg` are words).
    private static func zoneFromWord(_ tokens: [Token], _ words: Set<Int>) -> Bool {
        tokens.contains { token in
            if [.timeInTimezone, .dateInTimezone].contains(token.functionIdentifier) {
                return token.children.contains { $0.type == .unit && words.contains($0.range.location) }
            }
            return zoneFromWord(token.children, words)
        }
    }

    /// The longest run of words from `index` that names a substance (`all purpose flour`, `brown sugar`). The run's text starts
    /// with the first word's, so that word's first piece starts a name's first word.
    private func substance(_ tokens: [Token], from index: Int) -> (Substance, end: Int)? {
        guard tokens[index].type == .wordComment,
              UnitWordFunctions.substanceStarts.contains(String(tokens[index].stringValue.lowercased().prefix { !$0.isWhitespace && $0 != "-" })) else { return nil }
        var longest: (Substance, end: Int)?
        var words = 0
        let start = tokens[index].range.location
        for end in index..<tokens.count {
            let token = tokens[end]
            if token.isWhitespace { continue }
            guard token.type == .wordComment || token.is(.operator, .subtractionOperator), words < UnitWordFunctions.longestSubstance else { break }
            words += 1
            let name = PhraseNames.normalized(source.string(Token.Range(location: start, length: token.range.upperBound - start)))
            guard UnitWordFunctions.substanceNames.hasName(startingWith: name) else { break }
            if let density = UnitWordFunctions.substances[name] { longest = (Substance(name: name, value: density), end) }
        }
        return longest
    }
}
