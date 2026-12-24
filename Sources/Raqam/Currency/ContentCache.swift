import Foundation

/// Content derived once per process: content derived from an earlier customization keeps that customization's
/// `useDefaultRatesForUnhandledCurrencies`.
final class ContentCache: Sendable {
    private enum Key: Hashable {
        case customization(EngineCustomization)
        /// The customization without providers the templates are parsed with, per locale identifier.
        case template(String)
    }

    /// The template builders. Each builds once per process: the clock, date and percentage templates once, the matcher's prototypes per
    /// template locale.
    private enum Builder: Hashable {
        case time, date, percent
        case matcher(String)
    }

    private struct Entry {
        let key: Key
        let customization: EngineCustomization
        let defaultRates: Bool
    }

    private struct State {
        var contents: [Key: Bool] = [:]
        var recent: [Entry] = []
        var built: Set<Builder> = []
    }

    static let shared = ContentCache()
    private let state = Mutex(State())

    func defaultRates(for customization: EngineCustomization) -> Bool {
        if customization.bundle == .main, customization == EngineCustomization(locale: .current) {
            return customization.featureFlags.useDefaultRatesForUnhandledCurrencies
        }
        return state.withLock { content(.customization(customization), customization, cacheable: customization.customFunctions.isEmpty, &$0) }
    }

    /// The tokens reaching a parse stage. Lexed tokens reach the clock, date and percentage passes, whose templates are en_US; the
    /// word-function stage reaches the matcher, whose prototypes use the line's CJK locale or en_US.
    func noteReaching(_ stage: ParseStage, _ tokens: [Token], _ customization: EngineCustomization) {
        switch stage {
        case .comments:
            build(Self.lexicalBuilders(tokens, customization), locale: "en_US")
        case .wordFunctions where customization.featureFlags.wordFunctions && Self.reachesMatcher(tokens):
            let locale = Self.isCJK(customization) ? customization.locale.identifier : "en_US"
            build([.matcher(locale)], locale: locale)
        default:
            return
        }
    }

    private func build(_ builders: [Builder], locale: String) {
        guard !builders.isEmpty else { return }
        state.withLock { state in
            for builder in builders where state.built.insert(builder).inserted {
                _ = content(.template(locale), Self.template(locale), cacheable: true, &state)
            }
        }
    }

    /// `init(locale:)` with word functions off.
    private static func template(_ locale: String) -> EngineCustomization {
        var customization = EngineCustomization(locale: Locale(identifier: locale))
        customization.featureFlags.wordFunctions = false
        return customization
    }

    private func content(_ key: Key, _ customization: EngineCustomization, cacheable: Bool, _ state: inout State) -> Bool {
        if cacheable, let cached = state.contents[key] { return cached }
        if state.contents.count > 29 { state.contents = [:] }
        let own = customization.featureFlags.useDefaultRatesForUnhandledCurrencies
        let value: Bool
        if customization.bundle == .main {
            let locale = customization.locale.identifier
            let base = state.recent.last { $0.key == key } ?? state.recent.last { $0.customization.locale.identifier == locale } ?? state.recent.last
            value = base.map { Self.sharesUnitList($0.customization, customization) ? $0.defaultRates : own } ?? own
        } else {
            value = state.recent.last { $0.key == key }?.defaultRates ?? own
        }
        state.recent.removeAll { $0.key == key }
        state.recent.append(Entry(key: key, customization: customization, defaultRates: value))
        if state.recent.count > 4 { state.recent.removeFirst(state.recent.count - 4) }
        if cacheable { state.contents[key] = value }
        return value
    }

    /// The rates flag is not compared.
    private static func sharesUnitList(_ base: EngineCustomization, _ customization: EngineCustomization) -> Bool {
        base.locale.identifier == customization.locale.identifier && base.currencyRateProvider === customization.currencyRateProvider
            && base.weatherDataProvider === customization.weatherDataProvider && base.placeDataProvider === customization.placeDataProvider
            && base.customUnits == customization.customUnits && base.currencySymbolSettings == customization.currencySymbolSettings
            && base.currencySet == customization.currencySet && base.unitSystem == customization.unitSystem
    }

    private static func isCJK(_ customization: EngineCustomization) -> Bool {
        let identifier = customization.locale.identifier
        return ["zh", "ja", "ko"].contains { identifier.hasPrefix($0) }
    }

    /// The passes are gated on a colon, an operator or a percent sign; they only see one in a line that also lexes a number. Number words
    /// count for the percentage pass, which runs after they convert. A signed exponent counts as an operator (`1e-9`). In a CJK
    /// customization, so does an operator word inside a word (`5 box`).
    private static func lexicalBuilders(_ tokens: [Token], _ customization: EngineCustomization) -> [Builder] {
        let cjk = isCJK(customization)
        var types = TokenTypes()
        var pending = [tokens]
        while let level = pending.popLast() {
            for token in level {
                types.insert(token.type)
                if token.type == .number, hasSignedExponent(token.stringValue) { types.insert(.operator) }
                if cjk, [.wordComment, .unidentified].contains(token.type), containsOperatorWord(token.stringValue) { types.insert(.operator) }
                if token.subtokens != nil { pending.append(token.children) }
            }
        }
        let number = types.contains(.number)
        var builders: [Builder] = []
        if number, types.contains(.colon) { builders.append(.time) }
        if number, types.contains(.operator), customization.featureFlags.calendarCalculations { builders.append(.date) }
        if types.contains(.percentageSymbol), number || types.contains(.numberWord) { builders.append(.percent) }
        return builders
    }

    /// Case-sensitive substrings ( `5 box`, `5 surplus`, `5 model` ask; `5 TAX`, `5 pErM`, `5 times` do not).
    private static func containsOperatorWord(_ text: String) -> Bool {
        ["x", "per", "plus", "mod", "minus"].contains { text.contains($0) }
    }

    private static func hasSignedExponent(_ text: String) -> Bool {
        guard text.utf8.contains(where: { $0 == UInt8(ascii: "e") || $0 == UInt8(ascii: "E") }) else { return false }
        let characters = Array(text)
        return characters.indices.dropFirst().dropLast().contains { i in
            "eE".contains(characters[i]) && characters[i - 1].isNumber && "+-−".contains(characters[i + 1])
        }
    }

    /// The matcher's early exit, per bracket list as the matcher runs. An implicit conversion (`5 USD EUR`) is still a unit at this point;
    /// its final tokens keep the `unit`.
    private static func reachesMatcher(_ tokens: [Token]) -> Bool {
        guard WordFunctionMatcher.mayUseCandidates(tokens) else { return false }
        let list = tokens.splicing { _, token in token.type == .converter && !token.children.contains { $0.type == .converterSymbol } ? token.children : nil }
        return WordFunctionMatcher.isWorthMatching(list) || tokens.contains { token in
            switch token.type {
            case .subexpression: reachesMatcher(token.children)
            case .functionExpression: token.children.contains { $0.type == .subexpression && reachesMatcher($0.children) }
            default: false
            }
        }
    }
}
