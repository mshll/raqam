import Foundation

/// Unit display: the unit's own symbol, singular or plural for the symbols in `plurals.json`, a declared unit's name plural only when
/// it is worth a length or a duration (`1 day = $32`: `3 day`; `1 day = 2 km`: `3 days`), glued to the number for `px`, `em`, `rem`, `°`,
/// `′`, `″`, and feet or pounds split into compound parts.
extension ResultFormatter {
    func unitName(_ unit: RaqamUnit, amount: Decimal) -> String {
        guard unit.unitDescription?.representsCustomUnit != true || [.length, .duration].contains(unit.identifier.unitType),
              let forms = UnitPlurals.current.units[unit.symbol] else { return unit.symbol }
        return forms[UnitPlurals.category(amount, locale)] ?? forms["other"] ?? unit.symbol
    }

    func unitExpressionText(_ expression: UnitExpression) -> String {
        if expression.prefersCompoundUnitFormatting, preferences.compoundImperialUnitFormatting,
           let parts = Self.compoundParts[expression.unit.identifier], expression.unit == expression.unit.identifier.unit {
            return compoundText(expression.value, parts)
        }
        return amountText(expression.value, expression.unit)
    }

    /// CSS units show POSIX numbers in every locale (`5000px`, `1.5px` in de_DE).
    func amountText(_ value: Decimal, _ unit: RaqamUnit) -> String {
        let rounded = value.rounded(35, .plain)
        var number = decimalText(value) ?? Self.infinityText
        if Self.cssUnits.contains(unit.identifier), !rounded.isNaN, style(of: rounded, currency: false) == .plain {
            let maximum = clamped(nil)
            number = NumberFormat(locale: "en_US_POSIX", grouping: false, roundingMode: .halfUp, maximumFractionDigits: maximum,
                                  minimumFractionDigits: min(max(preferences.alwaysShowAtLeastThisManyDP, 0), maximum)).string(rounded)
        }
        // The number as shown picks the plural (`1/3 cup * 3` = 1 cup).
        let shown = style(of: rounded, currency: false) == .plain ? value.rounded(clamped(nil), .plain) : value
        return number + (Self.gluedUnits.contains(unit.identifier) ? "" : " ") + unitName(unit, amount: shown)
    }

    private static let cssUnits: Set<UnitIdentifier> = [.pixel, .em, .rem]
    private static let gluedUnits: Set<UnitIdentifier> = cssUnits.union([.degrees, .arcMinutes, .arcSeconds])

    private struct CompoundParts {
        let major: UnitIdentifier
        let minor: UnitIdentifier
        let factor: Double
        let inMinor: Bool
    }

    private static let compoundParts: [UnitIdentifier: CompoundParts] = [
        .feet: CompoundParts(major: .feet, minor: .inches, factor: 12, inMinor: false), .inches: CompoundParts(major: .feet, minor: .inches, factor: 12, inMinor: true),
        .pounds: CompoundParts(major: .pounds, minor: .ounces, factor: 16, inMinor: false), .ounces: CompoundParts(major: .pounds, minor: .ounces, factor: 16, inMinor: true),
        .stones: CompoundParts(major: .stones, minor: .pounds, factor: 14, inMinor: false),
    ]

    /// `6.5 ft` = `6 feet 6 inches`, `20 in` = `1 foot 8 inches`, `30 oz` = `1 lb 14 oz`, `11.5 st` = `11 st 7 lb`, in binary floating point: the
    /// whole major part, then the rest in the minor unit; a zero rest is left out, and a zero whole part unless the
    /// amount is exactly zero (`0 ft` = `0 feet`, `0 in` = `0 inches`, `1e-13 ft` = `0 inches`). The parts are in the
    /// formatting locale's words (`6 Fuß 6 Zoll`, `1 lb 14 oz`), an exact zero in the vocabulary's.
    private func compoundText(_ value: Decimal, _ parts: CompoundParts) -> String {
        let number = value.parsedDouble
        let major = parts.inMinor ? number / parts.factor : number
        let whole = major.rounded(.towardZero)
        let rest = (major - whole) * parts.factor
        if value == 0 { return plainText(0) + " " + unitName((parts.inMinor ? parts.minor : parts.major).unit, amount: 0) }
        if whole == 0 { return measuredText(rest, parts.minor) }
        let restText = plainText(Decimal(rest))
        guard restText != "0", restText != "-0" else { return measuredText(whole, parts.major) }
        return measuredText(whole, parts.major) + " " + measuredText(rest, parts.minor)
    }

    private func measuredText(_ value: Double, _ unit: UnitIdentifier) -> String {
        let numbers = NumberFormatter()
        numbers.numberStyle = .decimal
        numbers.locale = locale
        numbers.usesGroupingSeparator = !preferences.thousandsSeparatorDisabled
        numbers.roundingMode = .halfUp
        numbers.maximumFractionDigits = clamped(nil)
        numbers.minimumFractionDigits = min(max(preferences.alwaysShowAtLeastThisManyDP, 0), clamped(nil))
        switch unit {
        case .feet, .inches:
            let formatter = LengthFormatter()
            formatter.numberFormatter = numbers
            formatter.unitStyle = .long
            return formatter.string(fromValue: value, unit: unit == .feet ? .foot : .inch)
        default:
            let formatter = MassFormatter()
            formatter.numberFormatter = numbers
            return formatter.string(fromValue: value, unit: unit == .stones ? .stone : unit == .pounds ? .pound : .ounce)
        }
    }

    /// A currency rate keeps its amount rounded as shown (`$4,166.67/month` is 4166.67 USD/month); an infinite rate shows no
    /// amount unit (`5 kg / 0 m` = Error: ∞/m).
    func unitRate(_ rate: UnitRate) -> (EvaluationResult, String) {
        let per = perUnitName(rate.perUnit)
        guard let unit = rate.ofUnit, decimalText(rate.value) != nil else { return (.unitRate(rate), (decimalText(rate.value) ?? Self.infinityText) + "/" + per) }
        guard CurrencyPrecision(unit) != nil, case (.unitExpression(let amount), let text) = format(.unitExpression(UnitExpression(value: rate.value, unit: unit))) else {
            return (.unitRate(rate), amountText(rate.value, unit) + "/" + per)
        }
        let rounded = UnitRate(value: amount.value, ofUnit: unit, perUnit: rate.perUnit, prefersCompoundUnitFormatting: rate.prefersCompoundUnitFormatting, resistsUnitCancellation: rate.resistsUnitCancellation)
        return (.unitRate(rounded), text + "/" + per)
    }

    func otherResultText(_ result: EvaluationResult) -> String {
        switch result {
        case .pitch(let pitch): Music.notation(pitch)
        case .degreesMinutesSeconds(let dms): sexagesimalText(dms)
        case .pace(let pace): PaceArithmetic.text(pace)
        case .unitRange(let range): (decimalText(range.lowerBound) ?? Self.infinityText) + " - " + amountText(range.upperBound, range.unit)
        default: ""
        }
    }

    /// `45° 30′ 15″`, `1h 14m 4.2s`; one sign in front stands for every part (`-0° 30′ 0″`).
    private func sexagesimalText(_ dms: DegreesMinutesSeconds) -> String {
        let symbols = dms.representation == .degrees ? ["°", "′", "″"] : ["h", "m", "s"]
        let parts = [dms.degrees, dms.minutes, dms.seconds]
        let isNegative = parts.contains { !$0.isNaN && $0.rounded(35, .plain) < 0 }
        let texts = parts.map { decimalText($0 < 0 ? -$0 : $0) ?? Self.infinityText }
        return (isNegative ? "-" : "") + zip(texts, symbols).map { $0 + $1 }.joined(separator: " ")
    }
}

/// Plural forms by unit symbol, English underneath. `spans` holds the words of written timespans.
struct UnitPlurals: Decodable, Sendable {
    let units: [String: [String: String]]
    let spans: [String: [String: String]]

    private static let merged = Mutex<[String: UnitPlurals]>([:])

    static var current: UnitPlurals {
        let language = StaticResources.vocabularyLanguage
        if let plurals = merged.withLock({ $0[language] }) { return plurals }
        let layers = StaticResources.layers(language).map { StaticResources.decode(UnitPlurals.self, "plurals", in: $0) }
        let plurals = UnitPlurals(units: layers.reduce(into: [:]) { $0.merge($1.units) { $1 } }, spans: layers.last!.spans)
        merged.withLock { $0[language] = plurals }
        return plurals
    }

    /// The plural rule: that of the formatting locale's language when it has words here, else English. A fraction is `other` (fr `1,5
    /// heures`), ja, ko and zh have only `other` (ja_JP `1 hours`), fr takes `one` for 0 and 1, ru `many` for 0, 5-9, 11-14 (ru_RU `5
    /// часов`, `21 час`; en_US `5 часа`).
    static func category(_ amount: Decimal, _ locale: Locale) -> String {
        guard amount.isInteger else { return "other" }
        let digits = "\(amount.magnitude)"
        let ones = Int(String(digits.suffix(1))) ?? 0, tens = Int(String(digits.suffix(2))) ?? 0
        switch locale.language.languageCode?.identifier {
        case "ja", "ko", "zh": return "other"
        case "fr": return digits == "0" || digits == "1" ? "one" : "other"
        case "ru":
            if ones == 1, tens != 11 { return "one" }
            return ones == 0 || (5...9).contains(ones) || (11...14).contains(tens) ? "many" : "few"
        default: return digits == "1" ? "one" : "other"
        }
    }
}
