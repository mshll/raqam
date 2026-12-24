import Foundation

extension FormattingPreferences {
    public var currencyFormattingDisabled: Bool {
        get { !currencyFormattingPreferences.roundResults }
        set { currencyFormattingPreferences.roundResults = !newValue }
    }

    public var fractionizeWherePossible: Bool {
        get { false }
        set {}
    }
}

extension FormattingPreferences: Codable {
    private enum CodingKeys: String, CodingKey {
        case precision
        case disableThousandsSeparator
        case disableNotation
        case referencesTakeFormattedValue
        case currencyFormattingPreferences
        case timespanFormattingPreferences
        case compoundImperialUnitFormatting
        case tripDurationUnit
        case disableCurrenciesFormatting
    }

    public init(from decoder: any Decoder) throws {
        self.init()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        dp = try container.decodeIfPresent(Int.self, forKey: .precision) ?? dp
        thousandsSeparatorDisabled = try container.decodeIfPresent(Bool.self, forKey: .disableThousandsSeparator) ?? false
        if try container.decodeIfPresent(Bool.self, forKey: .disableNotation) == true { notationPreferences.notationStyle = .off }
        referencesTakeFormattedValue = try container.decodeIfPresent(Bool.self, forKey: .referencesTakeFormattedValue) ?? false
        if let currency = try? container.decodeIfPresent(CurrencyFormattingPreferences.self, forKey: .currencyFormattingPreferences) {
            currencyFormattingPreferences = currency
        } else if try container.decodeIfPresent(Bool.self, forKey: .disableCurrenciesFormatting) == true {
            currencyFormattingDisabled = true
        }
        if container.contains(.timespanFormattingPreferences) {
            timespanFormattingPreferences = (try? container.decode(TimespanFormattingPreferences.self, forKey: .timespanFormattingPreferences)) ?? .standard
        }
        compoundImperialUnitFormatting = try container.decodeIfPresent(Bool.self, forKey: .compoundImperialUnitFormatting) ?? true
        tripDurationUnit = try container.decodeIfPresent(TripDurationUnit.self, forKey: .tripDurationUnit) ?? .nights
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if dp != FormattingPreferences().dp { try container.encode(dp, forKey: .precision) }
        if thousandsSeparatorDisabled { try container.encode(true, forKey: .disableThousandsSeparator) }
        if notationPreferences.notationStyle == .off { try container.encode(true, forKey: .disableNotation) }
        if referencesTakeFormattedValue { try container.encode(true, forKey: .referencesTakeFormattedValue) }
        if currencyFormattingPreferences != .standard { try container.encode(currencyFormattingPreferences, forKey: .currencyFormattingPreferences) }
        if timespanFormattingPreferences != .standard { try container.encode(timespanFormattingPreferences, forKey: .timespanFormattingPreferences) }
        if !compoundImperialUnitFormatting { try container.encode(false, forKey: .compoundImperialUnitFormatting) }
        if tripDurationUnit != .nights { try container.encode(tripDurationUnit, forKey: .tripDurationUnit) }
    }
}
