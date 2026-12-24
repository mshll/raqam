import Foundation

public struct CommentingOptions: Hashable, Sendable {
    public var bracketComments: Bool
    public var quotationMarkComments: Bool
    public var trailingComments: Bool
    public var labelComments: Bool
    public var hashTags: Bool

    public init(bracketComments: Bool = true, quotationMarkComments: Bool = true, trailingComments: Bool = true, labelComments: Bool = true, hashTags: Bool = true) {
        self.bracketComments = bracketComments
        self.quotationMarkComments = quotationMarkComments
        self.trailingComments = trailingComments
        self.labelComments = labelComments
        self.hashTags = hashTags
    }

    public static var all: CommentingOptions { CommentingOptions() }
    public static var none: CommentingOptions {
        CommentingOptions(bracketComments: false, quotationMarkComments: false, trailingComments: false, labelComments: false, hashTags: false)
    }
}

public struct DateParsingOptions: Hashable, Sendable {
    public enum DefaultTimeForDate: Hashable, Sendable {
        case startOfDay
        case noon
    }

    public enum ClockTimeInterpretationBehavior: Hashable, Sendable {
        case literal24Hour
        case preferDaytimeForAmbiguous12HourTimes
    }

    public var defaultTimeForSingleDate: DefaultTimeForDate
    public var defaultTimeForDateRange: DefaultTimeForDate
    public var clockTimeInterpretationBehavior: ClockTimeInterpretationBehavior
    public var preferFutureForAmbiguousDates: Bool
    public var seeksDate: Bool
    public var leadingYearParsing: Bool

    public init(defaultTimeForSingleDate: DefaultTimeForDate = .noon, defaultTimeForDateRange: DefaultTimeForDate = .startOfDay, clockTimeInterpretationBehavior: ClockTimeInterpretationBehavior = .literal24Hour, preferFutureForAmbiguousDates: Bool = false, seeksDate: Bool = false, leadingYearParsing: Bool = false) {
        self.defaultTimeForSingleDate = defaultTimeForSingleDate
        self.defaultTimeForDateRange = defaultTimeForDateRange
        self.clockTimeInterpretationBehavior = clockTimeInterpretationBehavior
        self.preferFutureForAmbiguousDates = preferFutureForAmbiguousDates
        self.seeksDate = seeksDate
        self.leadingYearParsing = leadingYearParsing
    }

    public static let futureDateSeeking = DateParsingOptions(preferFutureForAmbiguousDates: true, seeksDate: true)

    public var seeksFutureDate: Bool {
        get { seeksDate && preferFutureForAmbiguousDates }
        set {
            seeksDate = newValue
            preferFutureForAmbiguousDates = newValue
        }
    }
}

public enum MisplacedThousandsSeparatorBehavior: Hashable, Sendable {
    case allow
    case disallow
    case interpretAsDecimalPoint
}

public enum TimezoneCodeCorrectionBehavior: Hashable, Sendable {
    case automatic
    case onlyNonSummerCodes
    case never
}

public struct TimeZoneParsingOptions: Hashable, Sendable {
    public var timezoneCodeCorrectionBehavior: TimezoneCodeCorrectionBehavior
    public var requireUppercaseForAmbiguousTimezones: Bool

    public init(timezoneCodeCorrectionBehavior: TimezoneCodeCorrectionBehavior = .automatic, requireUppercaseForAmbiguousTimezones: Bool = false) {
        self.timezoneCodeCorrectionBehavior = timezoneCodeCorrectionBehavior
        self.requireUppercaseForAmbiguousTimezones = requireUppercaseForAmbiguousTimezones
    }
}

struct AdditionalOptions: Hashable, Sendable {
    var includeVariableReferencingPreviousLine = false
    var includeVariablesReferencingLineNumbers = false
    var rawStringVariableDefinitions = false
    var unitDeclarations = false
    var remoteQueries = false
    var tripPlanning = false
    var generateTagVariablesFromLabels = false
    var contextualDatespans = false
}

public struct EngineFeatureFlags: Hashable, Sendable {
    public var units = true
    public var calendarCalculations = true
    public var wordFunctions = true
    public var converters = true
    public var urlDetection = true
    public var variableDeclarations = false
    public var dividersResetVariableScope = true
    public var skipFunctionVariants = false
    public var disabledFunctions: Set<FunctionIdentifier>?
    public var functionsRequireParentheses = false
    public var dynamicPlaceQueries = false
    public var historicalWeatherQueries = false
    public var historicalCurrencyQueries = false
    public var disabledConverters: Set<ConverterIdentifier>?
    public var misplacedThousandsSeparatorBehavior = MisplacedThousandsSeparatorBehavior.allow
    public var cosmeticallyLenientInterpretationOfCommaAsThousandsSeparatorForEuropeans = true
    public var timeZoneParsingOptions = TimeZoneParsingOptions()
    public var dateParsingOptions = DateParsingOptions()
    public var preserveAllParsedTokenTypes = false
    public var useDefaultRatesForUnhandledCurrencies = false
    public var properFractionParsing = false
    public var dashSeparatedLabels = false
    public var listMarkerParsing = false
    public var ordinalLabelParsing = false
    public var cadenceParsing = false
    public var inAmbiguityPreferSomethingToNothing = true
    var additionalOptions = AdditionalOptions()
    var commentingOptions = CommentingOptions(bracketComments: false, quotationMarkComments: true, trailingComments: false, labelComments: false, hashTags: false)
    var subexpressions = true
    var bitwiseOperators = true
    var paceCalculations = true
    var cookingSubstances = true
    var musicalConversions = true
    var GPSAndDMS = true
    var specialDays = true
    var dateTemplateFormatStrings = true
    var shortFormUSTimezones = true
    var disabledUnits: Set<UnitIdentifier>?
    var disabledStatisticsTypes: Set<StatisticType>?
    var compoundUnitExpressions = true
    var identifyNumbersInClusters = false
    var prototypeExpressionGeneratingMode = false
    var dataPointScanningMode = false

    public init() {}

    public var seeksFutureDate: Bool {
        get { dateParsingOptions.seeksFutureDate }
        set { dateParsingOptions.seeksFutureDate = newValue }
    }

    public var hashTags: Bool {
        get { commentingOptions.hashTags }
        set { commentingOptions.hashTags = newValue }
    }

    public var quotationMarkComments: Bool {
        get { commentingOptions.quotationMarkComments }
        set { commentingOptions.quotationMarkComments = newValue }
    }

    public var bracketComments: Bool {
        get { commentingOptions.bracketComments }
        set { commentingOptions.bracketComments = newValue }
    }

    public var labelComments: Bool {
        get { commentingOptions.labelComments }
        set { commentingOptions.labelComments = newValue }
    }

    public var trailingComments: Bool {
        get { commentingOptions.trailingComments }
        set { commentingOptions.trailingComments = newValue }
    }
}
