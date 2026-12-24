import Foundation

/// Words named before signs merge: places (custom ones first), zone names and codes, substances and month words. A minus after a name signs
/// the number after it, as after an operator (`5 Paris - 3` = 5 and -3, `5 abc - 3` = 2).
struct NamedWords {
    let customPlaces: [Place]
    let zoneOptions: TimeZoneParsingOptions
    let vocabulary: Vocabulary
    let dateWords: DateWords

    private static let parts: TokenTypes = [.wordComment, .unidentified, .grammarArticleWord, .grammarPossessiveWord, .dateWord]

    /// The words a name ending with `tokens` could take, in line order: up to 12; the longest place name has 11 pieces (ru, ja
    /// `San Fernando del Valle de Catamarca`).
    static func window(ending tokens: ArraySlice<Token>) -> [String] {
        var words: [String] = []
        for token in tokens.reversed() where !token.isWhitespace {
            guard parts.contains(token.type), words.count < 12 else { break }
            words.append(token.stringValue)
        }
        return words.reversed()
    }

    /// Whether reading `words` left to right, each time taking the longest name that starts at a word (a place before a
    /// substance: `brussels sprouts` is Brussels and a word), ends on a name.
    func endsWithName(_ words: [String]) -> Bool {
        let lowercased = words.map { $0.lowercased() }
        var start = 0
        while start < words.count {
            let length = nameLength(words, lowercased, from: start)
            if length > 0, start + length == words.count { return true }
            start += max(length, 1)
        }
        return false
    }

    private func nameLength(_ words: [String], _ lowercased: [String], from start: Int) -> Int {
        let rest = lowercased[start...]
        for place in customPlaces {
            for name in [place.name] + (place.aliases ?? []) {
                let pieces = PlaceCatalogue.pieces(name.lowercased())
                if !pieces.isEmpty, rest.starts(with: pieces) { return pieces.count }
            }
        }
        let word = words[start]
        if TimeZones.abbreviation(word, options: zoneOptions) != nil { return 1 }
        let catalogue = PlaceCatalogue.current
        for name in catalogue.names(startingWith: word) where rest.count >= name.pieces.count {
            let continues = rest.dropFirst().prefix(name.pieces.count - 1).allSatisfy(continuesPlace)
            if continues, rest.starts(with: name.pieces) { return name.pieces.count }
        }
        if vocabulary.fixture(word[...]) == nil, dateWords.month(word) == nil, catalogue.place(word: word) != nil { return 1 }
        if let zone = TimeZones.named(word, followedBy: words.dropFirst(start + 1).first, options: zoneOptions) { return zone.words }
        if dateWords.month(word) != nil { return 1 }
        for end in stride(from: min(rest.count, UnitWordFunctions.longestSubstance), through: 1, by: -1)
        where UnitWordFunctions.substances[rest.prefix(end).joined(separator: " ")] != nil {
            return end
        }
        return 0
    }

    /// `and`, an article or a converter word ends a place name (`Bosnia and Herzegovina`).
    private func continuesPlace(_ word: String) -> Bool {
        guard let fixture = vocabulary.fixture(word[...]) else { return true }
        return ![.conjunctionWord, .grammarArticleWord, .converterSymbol].contains(fixture.type)
    }
}

extension NamedWords {
    init(_ context: ParseContext) {
        self.init(customPlaces: context.customization.customPlaces, zoneOptions: context.customization.featureFlags.timeZoneParsingOptions,
                  vocabulary: context.vocabulary, dateWords: DateWords.current(context.customization))
    }
}
