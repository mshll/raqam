/// A character-level view of the line: at each position the seven lexeme types are tried in order and the first that yields a run wins;
/// `other` always takes one character.
/// The lexer uses this view only to tell when a run comes apart one character at a time: the word reading fails (it ends on a digit, `#`, a
/// dot not before a letter, or crosses U+3000) and the wordNumberCluster reading fails too (it does not end on a digit). Neighbouring
/// unidentified lexemes then join again.
enum BaseLexemes {
    enum Kind: Int { case whitespace, number, superscript, symbol, word, wordNumberCluster, other }

    private enum Class { case ws, num, letter, symbol, apostrophe, dot, comma, underscore, hash, superscript, letterLike, hanzi, internalRef, other }

    private static let internalRefs: Set<UInt32> = Set(Array(0x2460...0x2473) + Array(0x3251...0x325F) + Array(0x32B1...0x32BF))
    private static let hanzi: [ClosedRange<UInt32>] = [0x4E00...0x9FFF, 0x3400...0x4DBF, 0x20000...0x2A6DF, 0x2A700...0x2B73F]

    /// The kind of a character. ASCII uses the same rule with zh off.
    private static func cls(_ c: Character, zh: Bool) -> Class {
        if c.isASCII, let scalar = c.unicodeScalars.first { return asciiClasses[Int(scalar.value)] }
        return computedClass(c, zh: zh)
    }

    /// The zh flag reads only scalars from U+0080, and a two-scalar ASCII character (`\r\n`) is whitespace like its first scalar.
    private static let asciiClasses = (0..<128).map { computedClass(Character(Unicode.Scalar(UInt8($0))), zh: false) }

    private static func computedClass(_ c: Character, zh: Bool) -> Class {
        guard let scalar = c.unicodeScalars.first else { return .other }
        let v = scalar.value
        if v < 0x3000, scalar.isCommonLetter, c.unicodeScalars.count == 1 { return .letter }
        if v >= 0x80 {
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark: return .letter
            default: break
            }
        }
        if c.isWhitespace { return .ws }
        if v &- 0xE000 < 0x1801 || internalRefs.contains(v) { return .internalRef }
        if zh, v >= 0x80, hanzi.contains(where: { $0.contains(v) }) { return .hanzi }
        if v >= 0x3000 { return .letter }
        if "⁻⁰¹²³⁴⁵⁶⁷⁸⁹".unicodeScalars.contains(scalar) { return .superscript }
        if c.isNumber { return .num }
        if c.isLetter, !"º°π".unicodeScalars.contains(scalar) { return .letter }
        switch c {
        case ".": return .dot
        case ",": return .comma
        case "'", "\u{2019}": return .apostrophe
        case "#": return .hash
        case "_": return .underscore
        case "π": return .letterLike
        default: break
        }
        if c.isSymbol || "(){}[]<>".unicodeScalars.contains(scalar) || c.isPunctuation || "º°".unicodeScalars.contains(scalar) { return .symbol }
        return .other
    }

    private static let start: [Kind: Set<Class>] = [
        .whitespace: [.ws], .number: [.num, .dot, .comma], .superscript: [.superscript], .symbol: [.symbol, .letterLike, .dot, .comma],
        .word: [.letter, .underscore, .hash, .letterLike], .wordNumberCluster: [.letter, .underscore],
    ]
    private static let cont: [Kind: Set<Class>] = [
        .whitespace: [.ws], .number: [.num, .dot, .comma, .underscore, .apostrophe], .superscript: [.superscript], .symbol: [],
        .word: [.letter, .apostrophe, .dot, .num, .underscore, .hash, .letterLike], .wordNumberCluster: [.letter, .num, .underscore, .dot, .comma, .hash],
    ]
    private static let end: [Kind: Set<Class>] = [
        .number: [.num, .underscore], .word: [.letter, .apostrophe, .underscore, .letterLike], .wordNumberCluster: [.num],
    ]

    /// The lexemes of `chars[from..<to]` as (start, end, kind), offsets into `chars`.
    static func lexemes(_ chars: [Character], _ from: Int, _ to: Int, zh: Bool) -> [(start: Int, end: Int, kind: Kind)] {
        var result: [(Int, Int, Kind)] = []
        var p = from
        while p < to {
            for raw in 0...6 {
                let kind = Kind(rawValue: raw)!
                if let end = consume(chars, p, to, kind, zh: zh) {
                    result.append((p, end, kind))
                    p = end
                    break
                }
            }
        }
        return result
    }

    private static func consume(_ chars: [Character], _ p: Int, _ to: Int, _ kind: Kind, zh: Bool) -> Int? {
        if kind == .other { return p + 1 }
        let first = chars[p]
        guard start[kind]!.contains(cls(first, zh: zh)) else { return nil }
        let isWide = { (c: Character) in (c.unicodeScalars.first?.value ?? 0) >= 0x3000 }
        let isHigh = { (c: Character) in (c.unicodeScalars.first?.value ?? 0) >= 0x80 }
        if kind == .symbol, cls(first, zh: zh) == .letterLike, p + 1 < to, isHigh(chars[p + 1]), cls(chars[p + 1], zh: zh) == .letter { return nil }
        if kind == .wordNumberCluster, zh, isHigh(first) { return nil }
        var last = first
        var i = p + 1
        while i < to {
            let c = chars[i], k = cls(c, zh: zh)
            guard cont[kind]!.contains(k) else { break }
            let next = i + 1 < to ? cls(chars[i + 1], zh: zh) : nil
            if kind == .number, [.underscore, .comma, .dot, .apostrophe].contains(k), next != .num { break }
            if kind == .wordNumberCluster, [.comma, .dot].contains(k), next != .num { break }
            if kind == .word {
                if k == .dot, next != .letter { break }
                if isWide(last) != isWide(c) { break }
            }
            last = c
            i += 1
        }
        if let ends = end[kind], !ends.contains(cls(last, zh: zh)) { return nil }
        return i
    }

    /// The non-whitespace lexeme texts of a vocabulary key (`australian dollar` = `australian`, `dollar`; `km/h` = `km`, `/`, `h`).
    static func words(_ text: String) -> [String] {
        let chars = Array(text)
        return lexemes(chars, 0, chars.count, zh: false).filter { $0.kind != .whitespace }.map { String(chars[$0.start..<$0.end]) }
    }

    /// The first words of the keys that lex to more than one lexeme: the unit pass tries a run only from such a token.
    static func firstWords(_ keys: some Sequence<String>) -> Set<String> {
        Set(keys.compactMap { key in
            if let first = key.unicodeScalars.first, key.unicodeScalars.allSatisfy({ $0 == " " || $0.isCommonLetter && ($0.value >= 0x3000) == (first.value >= 0x3000) }) {
                let parts = key.utf8.split(separator: UInt8(ascii: " "), maxSplits: 1)
                return parts.count > 1 ? String(Substring(parts[0])) : nil
            }
            let parts = words(key)
            return parts.count > 1 ? parts[0] : nil
        })
    }

    /// The run at `from` comes apart one character at a time: its first lexeme is a one-character `other` letter.
    static func splitsPerCharacter(_ chars: [Character], _ from: Int, _ to: Int, zh: Bool) -> Bool {
        guard from < to, chars[from].isLetter || chars[from] == "#" else { return false }
        return (0..<6).allSatisfy { consume(chars, from, to, Kind(rawValue: $0)!, zh: zh) == nil }
    }
}

extension Unicode.Scalar {
    /// Whether the scalar is in a block or range of letters alone: ASCII, Latin with diacritics, Cyrillic, kana, Han or Hangul. A letter of
    /// another script is not counted.
    var isCommonLetter: Bool {
        switch value {
        case 0x61...0x7A, 0x41...0x5A, 0xC0...0xD6, 0xD8...0xF6, 0xF8...0x24F, 0x400...0x481, 0x48A...0x52F, 0x3041...0x3096, 0x30A1...0x30FA,
             0x4E00...0x9FFF, 0xAC00...0xD7A3: true
        default: false
        }
    }
}
