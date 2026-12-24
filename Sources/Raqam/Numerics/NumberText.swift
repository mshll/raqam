import Foundation

enum NumberStyle {
    case plain
    case scalar
    case currencyScalar
    case scientific
}

struct NumberFormat: Hashable {
    var style = NumberFormatter.Style.decimal
    var locale: String
    var grouping: Bool?
    var roundingMode: NumberFormatter.RoundingMode?
    var maximumFractionDigits: Int
    var minimumFractionDigits: Int?

    private static let cache = Mutex(GenerationalCache<NumberFormat, NumberFormatter>(capacity: DateFormatting.cacheLimit))

    func string(_ value: Decimal) -> String {
        Self.cache.withLock { cache in
            let formatter = cache[self] ?? cache.insert(makeFormatter(), for: self)
            return formatter.string(from: NSDecimalNumber(decimal: value)) ?? ""
        }
    }

    private func makeFormatter() -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = style
        formatter.locale = Locale(identifier: locale)
        if let grouping { formatter.usesGroupingSeparator = grouping }
        if let roundingMode { formatter.roundingMode = roundingMode }
        formatter.maximumFractionDigits = maximumFractionDigits
        if let minimumFractionDigits { formatter.minimumFractionDigits = minimumFractionDigits }
        return formatter
    }
}

private struct ScalarsResource: Decodable {
    struct ScalarSet: Decodable {
        let system: ScalarSystem
        let scalars: [String: Symbol]
    }

    struct Symbol: Decodable {
        let symbol: String
    }

    let sets: [ScalarSet]
}

extension ResultFormatter {
    private static let scientificAbove = Decimal(string: "1e17", locale: Locale(identifier: "en_US"))!
    private static let scientificBelow = Decimal(string: "1e-6", locale: Locale(identifier: "en_US"))!
    private static let alwaysScientificAbove = Decimal(sign: .plus, exponent: 37, significand: 1)
    private static let alwaysScientificBelow = Decimal(sign: .plus, exponent: -14, significand: 1)
    private static let scalarMagnitudes: [(name: String, scale: Decimal)] = [
        ("quadrillion", 1_000_000_000_000_000), ("trillion", 1_000_000_000_000), ("billion", 1_000_000_000), ("million", 1_000_000), ("thousand", 1000),
    ]
    private static let scalarSymbols: [ScalarSystem: [String: String]] = Dictionary(
        uniqueKeysWithValues: StaticResources.decode(ScalarsResource.self, "scalars").sets.map { set in (set.system, set.scalars.mapValues(\.symbol)) }
    )

    func clamped(_ dp: Int?) -> Int {
        min(max(dp ?? preferences.dp, 0), FormattingPreferences.maximumDp)
    }

    func decimalText(_ value: Decimal, currencyScalars: ScalarSystem? = nil, scientific: Bool = false, dp: Int? = nil, minimumFractionDigits: Int? = nil) -> String? {
        let rounded = value.rounded(35, .plain)
        if rounded.isNaN { return nil }
        if let namedScale { return scalarText(rounded, system: currencyScalars ?? scalarSystem(currency: false), fractionDigits: 3, scale: namedScale) }
        switch scientific ? .scientific : style(of: rounded, currency: currencyScalars != nil) {
        case .plain: return plainText(rounded, dp: dp, minimumFractionDigits: minimumFractionDigits)
        case .scalar: return scalarText(rounded, system: scalarSystem(currency: false), fractionDigits: preferences.dp)
        case .currencyScalar: return scalarText(rounded, system: currencyScalars ?? .standard, fractionDigits: 3)
        case .scientific: return scientificText(rounded, dp: dp)
        }
    }

    func style(of value: Decimal, currency: Bool) -> NumberStyle {
        let magnitude = value.magnitude
        if preferences.notationPreferences.notationStyle != .off {
            if value != 0 && (Self.scientificAbove < magnitude || magnitude < Self.scientificBelow) { return .scientific }
            if value != 0 && magnitude >= Decimal(string: preferences.notationPreferences.upperNotationThreshold.rawValue)! {
                return currency ? .currencyScalar : .scalar
            }
        }
        if Self.alwaysScientificAbove < magnitude { return .scientific }
        if value != 0 && magnitude < Self.alwaysScientificBelow { return .scientific }
        return .plain
    }

    func plainText(_ value: Decimal, dp: Int? = nil, minimumFractionDigits: Int? = nil) -> String {
        let maximum = clamped(dp)
        let minimum = min(max(minimumFractionDigits ?? preferences.alwaysShowAtLeastThisManyDP, 0), maximum)
        return NumberFormat(locale: locale.identifier, grouping: !preferences.thousandsSeparatorDisabled, roundingMode: .halfUp, maximumFractionDigits: maximum, minimumFractionDigits: minimum).string(value)
    }

    /// The scale a line ends in after a conversion word, for a number or money (`$1.2bn in millions` = $1,200M).
    func namedScale(of result: EvaluationResult) -> Decimal? {
        switch result {
        case .decimal: break
        case .unitExpression(let expression) where expression.unit.isCurrency: break
        default: return nil
        }
        guard let tokens = tokens?.tokens, let last = tokens.lastIndex(where: { !$0.isWhitespace }), tokens[last].type == .wordComment,
              let link = tokens[..<last].last(where: { !$0.isWhitespace }), link.type == .wordComment else { return nil }
        let vocabulary = Vocabulary.current(locale: locale)
        guard vocabulary.fixture(link.stringValue[...])?.type == .converterSymbol, let scale = vocabulary.scale(tokens[last].stringValue) else { return nil }
        return Self.scalarMagnitudes.contains { $0.scale == scale } ? scale : nil
    }

    func scalarText(_ value: Decimal, system: ScalarSystem, fractionDigits: Int, scale: Decimal? = nil) -> String {
        let (name, scale) = Self.scalarMagnitudes.first { magnitude in scale.map { $0 == magnitude.scale } ?? (value.magnitude >= magnitude.scale) } ?? ("thousand", 1000)
        return NumberFormat(locale: locale.identifier, maximumFractionDigits: fractionDigits).string(value / scale) + (Self.scalarSymbols[system]?[name] ?? "")
    }

    func scientificText(_ value: Decimal, dp: Int? = nil) -> String {
        let format = NumberFormat(style: .scientific, locale: locale.identifier, grouping: false, roundingMode: .halfUp, maximumFractionDigits: clamped(dp), minimumFractionDigits: 0)
        return format.string(value).replacingOccurrences(of: "E", with: "e")
    }

    func percentageText(_ value: Decimal) -> String? {
        var compact = value
        NSDecimalCompact(&compact)
        let points = compact * 100
        if points.isNaN { return nil }
        if style(of: points, currency: false) == .scalar {
            return scalarText(points, system: .standard, fractionDigits: preferences.dp) + "%"
        }
        let maximum = clamped(nil)
        let minimum = min(max(preferences.alwaysShowAtLeastThisManyDP, 0), maximum)
        return NumberFormat(style: .percent, locale: locale.identifier, grouping: true, roundingMode: .halfUp, maximumFractionDigits: maximum, minimumFractionDigits: minimum).string(value)
    }

    func scalarSystem(currency: Bool) -> ScalarSystem {
        let identifier = locale.identifier
        if currency {
            if let preferred = preferences.currencyFormattingPreferences.preferredScalarSystem { return preferred }
            if identifier.hasPrefix("en_AU") || identifier.hasPrefix("en_NZ") { return .currencyLowercase }
            if identifier.hasSuffix("GB") { return .currencyBritish }
            if identifier.hasPrefix("en") { return .currencyUppercase }
        }
        if identifier.hasPrefix("ru") { return .russian }
        if identifier.hasPrefix("zh") { return .chinese }
        return currency ? .currencyUppercase : .standard
    }
}
