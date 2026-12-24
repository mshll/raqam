import Foundation

public struct UnitSymbolReplacement: Hashable, Codable, Sendable {
    public enum UnitSymbolReplacementPosition: String, CaseIterable, Hashable, Codable, Sendable {
        case before
        case beforeWithSpace
        case after
        case afterWithSpace
    }

    public let originalSymbol: String
    public let replacementSymbol: String
    public let position: UnitSymbolReplacementPosition

    public init(original: String, replacement: String, position: UnitSymbolReplacementPosition = .before) {
        originalSymbol = original
        replacementSymbol = replacement
        self.position = position
    }
}

public struct ResourceBundle: Hashable, Sendable {
    public struct ResourcesBundleVersion: Codable, Hashable, Sendable {
        public let version: String
        public let build: String
    }

    public enum ResourcesBundleLocation: Hashable, Sendable {
        case mainBundle
        case externalBundle(URL)
    }

    let location: ResourcesBundleLocation
    let version: ResourcesBundleVersion

    static let main = ResourceBundle(location: .mainBundle, version: ResourcesBundleVersion(version: "1.1.0", build: "20"))
}

public struct EngineCustomization: @unchecked Sendable {
    public enum CurrencySymbolSettings: Hashable, Sendable {
        case automatic
        case manualWith(symbols: [UnitSymbolReplacement])
    }

    enum CurrencySet: Hashable, Sendable {
        case none
        case forTesting
        case realWorldPlusCrypto
    }

    public private(set) var locale: Locale
    public private(set) var calendar: Calendar
    public var customUnits: [CustomUnit] = []
    public var currencyRateProvider: (any CurrencyRateProvider)?
    public var inflationDataProvider: (any InflationDataProvider)?
    public var weatherDataProvider: (any WeatherDataProvider)?
    public var placeDataProvider: (any PlaceDataProvider)?
    public var currencySymbolSettings = CurrencySymbolSettings.automatic
    public var customPlaces: [Place] = []
    public var customFunctions: [CustomFunction] = []
    public var holidays: [Holiday] = []
    public var hoursPerWorkday: Decimal = 8
    public var unitSystem = UnitMeasurementSystem.customaryUS
    public var baseFontSize: Decimal = 16
    public var featureFlags = EngineFeatureFlags()
    var currencySet = CurrencySet.none
    let bundle: ResourceBundle

    /// Source of "now" for every date calculation.
    public var clock: @Sendable () -> Date = { Date() }

    public var timeZone: TimeZone { calendar.timeZone }

    /// The machine zone; tests set it, nil reads `TimeZone.current`.
    var machineTimeZoneOverride: TimeZone?

    /// The machine locale (its calendar and first weekday); tests set it, nil reads `Locale.current`.
    var machineLocaleOverride: Locale?

    /// `Calendar.current` in the machine zone: the only place Raqam reads the machine calendar, locale or zone.
    var machineCalendar: Calendar {
        var calendar = machineLocaleOverride?.calendar ?? Calendar.current
        calendar.timeZone = machineTimeZoneOverride ?? TimeZone.current
        return calendar
    }

    public init(locale: Locale, calendar: Calendar? = nil) {
        self.init(resourcesBundle: .main, locale: locale, calendar: calendar)
    }

    public init(resourcesBundle: ResourceBundle, locale: Locale, calendar: Calendar? = nil) {
        self.locale = locale
        self.calendar = calendar ?? Self.defaultCalendar(for: locale)
        bundle = resourcesBundle
    }

    public static func standardWith(locale: Locale, calendar: Calendar? = nil) -> EngineCustomization {
        var customization = EngineCustomization(locale: locale, calendar: calendar)
        customization.currencySet = .realWorldPlusCrypto
        return customization
    }

    public static var standard: EngineCustomization {
        standardWith(locale: .current)
    }

    public static var notepad: EngineCustomization {
        var customization = standard
        customization.featureFlags.variableDeclarations = true
        return customization
    }

    public func convertTo(locale newLocale: Locale) -> EngineCustomization {
        if newLocale.identifier == locale.identifier && newLocale != Locale.autoupdatingCurrent {
            return self
        }
        var converted = self
        converted.locale = newLocale
        if calendar == Self.defaultCalendar(for: locale) {
            converted.calendar = Self.defaultCalendar(for: newLocale)
        }
        return converted
    }

    private static func defaultCalendar(for locale: Locale) -> Calendar {
        locale == Locale.autoupdatingCurrent ? Calendar.autoupdatingCurrent : locale.calendar
    }

    private struct ResourceLanguages {
        var override: String?
        var current: (identifier: String, language: String)?
    }

    private static let resourceLanguages = Mutex(ResourceLanguages())

    public static func setResourceLocaleOverride(_ locale: Locale?) {
        let language = locale.map(StaticResources.language(of:))
        resourceLanguages.withLock { $0.override = language }
    }

    /// `StaticResources.language(of:)` of the override, else of `Locale.current`, which a long-lived process may see change.
    static var resourceLanguage: String {
        resourceLanguages.withLock { languages in
            if let override = languages.override { return override }
            let locale = Locale.current
            if let current = languages.current, current.identifier == locale.identifier { return current.language }
            let language = StaticResources.language(of: locale)
            languages.current = (locale.identifier, language)
            return language
        }
    }
}

extension EngineCustomization: Hashable {
    public static func == (lhs: EngineCustomization, rhs: EngineCustomization) -> Bool {
        lhs.locale == rhs.locale && lhs.calendar == rhs.calendar && lhs.customUnits == rhs.customUnits
            && lhs.currencyRateProvider === rhs.currencyRateProvider && lhs.inflationDataProvider === rhs.inflationDataProvider
            && lhs.weatherDataProvider === rhs.weatherDataProvider && lhs.placeDataProvider === rhs.placeDataProvider
            && lhs.currencySymbolSettings == rhs.currencySymbolSettings && lhs.customPlaces == rhs.customPlaces
            && lhs.customFunctions == rhs.customFunctions && lhs.holidays == rhs.holidays
            && lhs.hoursPerWorkday == rhs.hoursPerWorkday && lhs.unitSystem == rhs.unitSystem
            && lhs.baseFontSize == rhs.baseFontSize && lhs.featureFlags == rhs.featureFlags
            && lhs.currencySet == rhs.currencySet && lhs.bundle == rhs.bundle
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(locale)
        hasher.combine(calendar)
        hasher.combine(featureFlags)
        hasher.combine(unitSystem)
        hasher.combine(hoursPerWorkday)
    }
}
