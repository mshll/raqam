import Foundation

public typealias ScalarSymbol = String

public enum ScalarSystem: String, Codable, Hashable, Sendable {
    case standard
    case russian
    case chinese
    case currencyUppercase
    case currencyLowercase
    case currencyBritish
}

public enum SIThreshold: String, Hashable, Sendable {
    case pentillion = "1000000000000000000000000000"
    case septillion = "1000000000000000000000000"
    case sextillion = "1000000000000000000000"
    case quintillion = "1000000000000000000"
    case quadrillion = "1000000000000000"
    case trillion = "1000000000000"
    case billion = "1000000000"
    case million = "1000000"
    case hundredThousand = "100000"
    case thousand = "1000"
}

public struct CurrencyFormattingPreferences: Hashable, Codable, Sendable {
    public var useCurrencySymbols = true
    public var roundResults = true
    public var showTrailingZeros = true
    public var preferredScalarSystem: ScalarSystem?

    public static let standard = CurrencyFormattingPreferences()
    public static let disabled = CurrencyFormattingPreferences(useCurrencySymbols: false, roundResults: false, showTrailingZeros: false)
}

public struct NotationPreferences: Hashable, Sendable {
    public enum NotationStyle: Hashable, Sendable {
        case auto
        case on
        case off
    }

    public var notationStyle: NotationStyle
    public var upperNotationThreshold: SIThreshold

    public init(notationStyle: NotationStyle, upperNotationThreshold: SIThreshold = .trillion) {
        self.notationStyle = notationStyle
        self.upperNotationThreshold = upperNotationThreshold
    }

    public static var off: NotationPreferences {
        NotationPreferences(notationStyle: .off)
    }
}

public enum TripDurationUnit: String, Codable, Hashable, Sendable {
    case nights
    case days
}

public enum TimespanDisplayStyle: String, Codable, Hashable, Sendable {
    case automatic
    case monthsAndDays
    case weeksAndDays
    case days
}

public struct TimespanFormattingPreferences: Hashable, Codable, Sendable {
    public var displayStyle = TimespanDisplayStyle.automatic

    public static let standard = TimespanFormattingPreferences()

    public init() {}
}

public enum ResultConversionRule: Hashable, Sendable {
    case tokenOf(type: TokenType, convertToType: TokenType)
    case tokenWith(subType: TokenSubType, convertToType: TokenType)
    case unitExpressionOf(unitType: UnitType, convertToUnit: UnitIdentifier)
    case unitExpressionWith(identifier: UnitIdentifier, convertToUnit: UnitIdentifier)
    case convertToTimespanUnitExpressionWith(identifier: UnitIdentifier)
    case convertToFeetAndInchesUnitExpressionWith(identifier: UnitIdentifier)
    case convertToRelativeDateUnitExpressionWith(identifier: UnitIdentifier)
    case timeWithTimezone(convertToTimezone: TimeZone)
}

public enum ResultConversionBehavior: Hashable, Sendable {
    case none
    case automatic
    case customRules([ResultConversionRule])
}

public struct FormattingPreferences: Hashable, Sendable {
    public static let maximumDp = 15

    public var dp = 10
    public var thousandsSeparatorDisabled = false
    public var currencyFormattingPreferences = CurrencyFormattingPreferences.standard
    public var notationPreferences = NotationPreferences(notationStyle: .auto, upperNotationThreshold: .hundredThousand)
    public var referencesTakeFormattedValue = false
    public var resultConversionBehavior = ResultConversionBehavior.none
    public var timespanFormattingPreferences = TimespanFormattingPreferences.standard
    public var compoundImperialUnitFormatting = true
    public var tripDurationUnit = TripDurationUnit.nights
    public var disableFormatting = false
    var alwaysShowAtLeastThisManyDP = 0

    public init() {}

    public static var unformatted: FormattingPreferences {
        var preferences = FormattingPreferences()
        preferences.dp = 15
        preferences.thousandsSeparatorDisabled = true
        preferences.currencyFormattingPreferences = .disabled
        preferences.notationPreferences.notationStyle = .off
        return preferences
    }
}
