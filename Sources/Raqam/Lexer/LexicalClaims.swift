import Foundation

/// Words that later parse stages own, built once per parse from its context (declared variables and place words today; units,
/// currencies, date words and time zones as their steps add them, each depending on feature flags, providers and vocabulary).
/// A claimed word keeps its own token: it is not merged into a neighbouring word run, a number glued to it does not form a cluster,
/// an operator prefix does not split it (`x3` once declared) but splits off before it (`x3'`), and a one-letter claimed word keeps a trailing `#` apart (`b#`).
/// A place word or zone code with no vocabulary meaning glued after a leading digit run stays a word (`5ks` = 5 and Kansas, not 5000 s;
/// `5PST` = 5 and PST, not 5P st; `5New York`; not `x2Paris`).
struct LexicalClaims {
    private let variables: Set<Substring>
    private let customSymbols: Set<Substring>
    private let longest: Int
    private let vocabulary: Vocabulary
    private let zoneOptions: TimeZoneParsingOptions

    init(_ context: ParseContext) {
        let tags = context.customization.featureFlags.additionalOptions.generateTagVariablesFromLabels
        let names = context.variables.allVariables().filter { $0.type != .tag || tags }.map(\.name).filter { !$0.containsWhitespace }
        variables = Set(names.map { $0[...] })
        let symbols = Self.customTypeSymbols(context.customization).filter { !$0.contains(where: \.isWhitespace) }
        customSymbols = Set(symbols.map { $0[...] })
        longest = (names + symbols).map(\.utf8.count).max() ?? 0
        vocabulary = context.vocabulary
        zoneOptions = context.customization.featureFlags.timeZoneParsingOptions
    }

    /// Symbols of the custom functions' `CustomType`s, matched as whole words with their letter case: `apple`, not `Apple` or `apples`.
    static func customTypeSymbols(_ customization: EngineCustomization) -> [String] {
        customization.customFunctions.flatMap { $0.customTypes ?? [] }.flatMap(\.symbols)
    }

    private static let longestPlaceWord = 128

    func claimedType(_ word: Substring) -> Fixture? {
        if word.utf8.count <= longest {
            if variables.contains(word) { return Fixture(.variable) }
            if customSymbols.contains(word) { return Fixture(.customType) }
        }
        // Place words are short; the bound keeps a long glued run from being lowercased once per number in it.
        guard word.utf8.count <= Self.longestPlaceWord, Self.followsLeadingDigits(word), vocabulary.fixture(word) == nil, vocabulary.numberWord(word) == nil,
              vocabulary.scalars[String(word)] == nil, MathFunction.named(word) == nil,
              PlaceCatalogue.current.startsName(word) || TimeZones.abbreviation(String(word), options: zoneOptions) != nil else { return nil }
        return Fixture(.wordComment)
    }

    /// The word follows a digit run that starts its lexeme: `5ks`, `1.5ks`, not `x2Paris` or `0x5Paris`. A wide character
    /// next to the digits parts them, so the run starts a lexeme there too (zh `x2上海`, `上海2Paris`).
    private static func followsLeadingDigits(_ word: Substring) -> Bool {
        let base = word.base
        // An ASCII digit character is its one byte, so no digit byte before the word means no digit run.
        guard word.startIndex > base.startIndex, (0x30...0x39).contains(base.utf8[base.utf8.index(before: word.startIndex)]) else { return false }
        var start = word.startIndex
        while start > base.startIndex, base[base.index(before: start)].isASCIIDigit { start = base.index(before: start) }
        guard start < word.startIndex else { return false }
        guard start > base.startIndex else { return true }
        let before = base[base.index(before: start)]
        return !before.isLetter || isWide(before) || isWide(word[word.startIndex])
    }

    private static func isWide(_ character: Character) -> Bool {
        character.unicodeScalars.first!.value >= 0x3000
    }
}
