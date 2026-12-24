import Foundation

extension ParseContext {
    /// Whether the dates stage can change `tokens`; a line it cannot change skips the stage. Every date the scanner reads starts on a token
    /// other than whitespace, a unit, a converter, an operator, a boolean, a `#` and a childless word (`wordComment`, `unidentified`, a
    /// conjunction, the `dateWord` `time`), or on such a word that is a month, a weekday, a zone code or US zone name, `utc` or `gmt`, the
    /// whole first word of a day's name, such a name's first-word prefix glued to the next token, or holds a digit or a space. A place
    /// only names a zone after a clock, a number or a date; a unit only after a converter symbol or a date. The stage's other rewrites act
    /// only on tokens outside that set: word tokens with children (meridiems), datestamps and datespans, converter symbols, and month words
    /// (preserved types). An article starts one only on a line that names a unit (`a week from today`, `a month ago`).
    func mayHoldDates(_ tokens: [Token]) -> Bool {
        let words = DateWords.current(customization)
        var known: [String: DateText] = [:]
        lazy var namesUnit = tokens.contains { $0.type == .unit || $0.type == .periodicity }
        for (index, token) in tokens.enumerated() {
            switch token.type {
            case .whitespace, .unit, .converter, .operator, .boolean, .hash:
                continue
            case .grammarArticleWord where token.children.isEmpty && !namesUnit:
                continue
            case .wordComment, .unidentified, .dateWord, .conjunctionWord:
                guard token.children.isEmpty, token.type != .dateWord || token.subType == .dateWordTime else { return true }
                let text = token.stringValue
                let kind = known[text] ?? dateText(text, words)
                known[text] = kind
                switch kind {
                case .date: return true
                case .specialPrefix where index + 1 < tokens.count && !tokens[index + 1].isWhitespace: return true
                case .specialPrefix, .none: continue
                }
            default:
                return true
            }
        }
        return false
    }

    private enum DateText {
        case none, specialPrefix, date
    }

    private func dateText(_ text: String, _ words: DateWords) -> DateText {
        if text.utf8.contains(where: { (0x30...0x39).contains($0) }) || text.contains(where: \.isWhitespace) { return .date }
        if words.month(text) != nil || words.weekday(text) != nil || words.startsDayName(text) { return .date }
        if TimeZones.named(text, followedBy: nil, options: customization.featureFlags.timeZoneParsingOptions) != nil || ["utc", "gmt"].contains(text.lowercased()) {
            return .date
        }
        return words.mayStartDayName(text) ? .specialPrefix : .none
    }
}
