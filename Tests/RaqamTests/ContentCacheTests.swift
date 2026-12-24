import Foundation
import Testing
@testable import Raqam

// Each test uses its own cache.

private final class Rates: CurrencyRateProvider, @unchecked Sendable {
    func rateFor(request: CurrencyRateRequest) -> Decimal? { nil }
}

private func rated(_ provider: Rates?, defaults: Bool, _ locale: String = "en_US") -> EngineCustomization {
    var customization = EngineCustomization.notepad.convertTo(locale: Locale(identifier: locale))
    customization.currencyRateProvider = provider
    customization.featureFlags.useDefaultRatesForUnhandledCurrencies = defaults
    return customization
}

/// A `Calculator` for the customization evaluating `expression`: its content, then the parse stages as `Engine.parse` runs them.
private func calculate(_ cache: ContentCache, _ expression: String, _ customization: EngineCustomization) {
    _ = cache.defaultRates(for: customization)
    let context = ParseContext(source: Source(expression), customization: customization, variables: VariableList(), commenting: CommentingOptions(),
                               vocabulary: .current(locale: customization.locale))
    var tokens: [Token] = []
    for stage in ParseStage.allCases {
        cache.noteReaching(stage, tokens, customization)
        tokens = stage.run(tokens, context)
        if stage.runsInsideQuotations { tokens = stage.runInsideQuotations(tokens, context) }
    }
}

/// Provider P with the flag on evaluates `1` (en_US), then `expression` in `locale`; whether a later flag-off customization
/// in `checked` gets fresh content (the flag off) instead of content derived from the flag-on one.
private func endsInheritance(_ expression: String, in locale: String = "en_US", checked: String = "en_US") -> Bool {
    let cache = ContentCache(), provider = Rates()
    calculate(cache, "1", rated(provider, defaults: true, checked))
    calculate(cache, expression, rated(provider, defaults: true, locale))
    return !cache.defaultRates(for: rated(provider, defaults: false, checked))
}

@Test func derivedContentKeepsTheRatesFlag() {
    let cache = ContentCache(), provider = Rates()
    #expect(!cache.defaultRates(for: rated(provider, defaults: false)))
    #expect(!cache.defaultRates(for: rated(provider, defaults: true)))
    #expect(cache.defaultRates(for: rated(Rates(), defaults: true)))
    #expect(cache.defaultRates(for: rated(provider, defaults: true, "en_GB")))
}

@Test func clockDateAndPercentPassesNeedANumber() {
    for expression in ["1 + 1", "-1", "5 -", "x = 5", "1/2", "pi + pi", "3:45", "1:", "10%", "five%", "1e-91", "2026-01-01"] {
        #expect(endsInheritance(expression, in: "ja_JP"), "\(expression)")
    }
    for expression in ["1", "-", "x x", "five - five", "one + one", "five:", "%", "5 = 3", "1e91", "1 1"] {
        #expect(!endsInheritance(expression, in: "ja_JP"), "\(expression)")
    }
}

@Test func matcherTemplateFollowsCJKLocales() {
    #expect(endsInheritance("hello"))
    #expect(endsInheritance("half of 10"))
    #expect(!endsInheritance("5 USD EUR"))
    #expect(!endsInheritance("today"))
    #expect(!endsInheritance("hello", in: "ja_JP"))
    for locale in ["ja_JP", "ja_US", "ko_KR", "zh_CN"] {
        #expect(endsInheritance("hello", in: locale, checked: locale), "\(locale)")
        #expect(!endsInheritance("1 + 1", in: locale, checked: locale), "\(locale)")
    }
    #expect(endsInheritance("hello", in: "de_DE"))
}

/// `first` builds its template, 31 other customizations empty the dictionary, then `expression` only asks again when its
/// own builder has not run.
@Test func templatesAreBuiltOncePerProcess() {
    func endsInheritanceAfterClearing(_ first: String, _ expression: String) -> Bool {
        let cache = ContentCache(), provider = Rates()
        calculate(cache, first, rated(nil, defaults: true))
        for _ in 0..<31 {
            _ = cache.defaultRates(for: rated(Rates(), defaults: true))
        }
        calculate(cache, "1", rated(provider, defaults: true))
        calculate(cache, expression, rated(provider, defaults: true))
        return !cache.defaultRates(for: rated(provider, defaults: false))
    }
    #expect(!endsInheritanceAfterClearing("1 + 1", "1 + 1"))
    #expect(!endsInheritanceAfterClearing("1 + 1", "5 * 2"))
    #expect(endsInheritanceAfterClearing("1 + 1", "10%"))
    #expect(endsInheritanceAfterClearing("1 + 1", "3:45"))
    #expect(endsInheritanceAfterClearing("1 + 1", "hello"))
    #expect(!endsInheritanceAfterClearing("hello", "hello"))
    #expect(endsInheritanceAfterClearing("hello", "1 + 1"))
}

/// In a CJK customization a word holding `x`, `per`, `plus`, `mod` or `minus` counts as an operator for the date templates.
@Test func cjkWordsWithOperatorWordsBuildTheDateTemplates() {
    for locale in ["ja_JP", "zh_CN", "ko_KR"] {
        for expression in ["5 box", "5 super", "5 surplus", "5 model", "5 aminusb", "5 \"box\"", "5box", "income tax on 50000"] {
            #expect(endsInheritance(expression, in: locale), "\(locale) \(expression)")
        }
    }
    for expression in ["5 TAX", "5 pErM", "5 often", "5 timesheet", "5 percent", "5 hex", "5 max", "box", "box5", "five box"] {
        #expect(!endsInheritance(expression, in: "ja_JP"), "\(expression)")
    }
    let cache = ContentCache(), provider = Rates()
    calculate(cache, "5 box", rated(nil, defaults: true, "ja_JP"))
    calculate(cache, "1", rated(provider, defaults: true))
    calculate(cache, "1 + 1", rated(provider, defaults: true, "ja_JP"))
    #expect(cache.defaultRates(for: rated(provider, defaults: false)))
}
