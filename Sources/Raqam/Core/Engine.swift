import Foundation

/// Entry point that decides juxtaposition fallback.
enum EvaluationMode: Sendable {
    case synchronous
    case background
    case sheet
}

/// The pipeline shared by `Calculator` and `LineCollection`: `run` (parse -> demotion -> evaluate -> demotion) -> format. Each stage lives
/// with its subsystem as an extension on `Engine`: `parse` (Parser/), `run` and `runInBackground`, `format` (Numerics/).
final class Engine: @unchecked Sendable {
    let customization: EngineCustomization
    /// `customization` with the rates flag its cached content carries.
    let parsingCustomization: EngineCustomization

    init(customization: EngineCustomization) {
        self.customization = customization
        var parsing = customization
        parsing.featureFlags.useDefaultRatesForUnhandledCurrencies = ContentCache.shared.defaultRates(for: customization)
        parsingCustomization = parsing
    }

    var now: Date { customization.clock() }
}
