import Foundation

struct Source {
    let text: String
    let isASCII: Bool
    let chars: [Character]
    let classes: [CharacterClass]
    /// The UTF-16 offset of each character and of the end.
    private let offsets: Positions
    /// Empty when every character is one UTF-8 byte.
    private let indices: [String.Index]
    private let line: LineText

    init(_ text: String) {
        var text = text
        text.makeContiguousUTF8()
        self.text = text
        isASCII = text.utf8.allSatisfy { $0 < 0x80 }
        line = LineText(text, isASCII: isASCII)
        // CR LF is one character, the only one of two ASCII bytes.
        if isASCII, !text.utf8.contains(UInt8(ascii: "\r")) {
            chars = text.utf8.map { Character(Unicode.Scalar($0)) }
            classes = text.utf8.map { Unicode.Scalar($0).characterClass }
            offsets = Positions(count: chars.count + 1)
            indices = []
            return
        }
        chars = Array(text)
        classes = chars.map { $0.unicodeScalars.first!.characterClass }
        var offsets = Positions(count: chars.count + 1)
        var offset = 0
        for (i, character) in chars.enumerated() {
            offset += character.utf16.count
            offsets[i + 1] = offset
        }
        self.offsets = offsets
        indices = Array(text.indices) + [text.endIndex]
    }

    var count: Int { chars.count }

    func range(_ start: Int, _ end: Int) -> Token.Range {
        Token.Range(location: offsets[start], length: offsets[end] - offsets[start])
    }

    func string(_ start: Int, _ end: Int) -> String {
        isASCII ? line.string(range(start, end)) : String(substring(start, end))
    }

    func substring(_ start: Int, _ end: Int) -> Substring {
        guard indices.isEmpty else { return text[indices[start]..<indices[end]] }
        let first = text.utf8.index(text.startIndex, offsetBy: start)
        return text[first..<text.utf8.index(first, offsetBy: end - start)]
    }

    func string(_ range: Token.Range) -> String {
        line.string(range)
    }

    func index(utf16 offset: Int) -> Int? {
        if offsets.isIdentity { return (0...count).contains(offset) ? offset : nil }
        var low = 0, high = count
        while low <= high {
            let mid = (low + high) / 2
            if offsets[mid] == offset { return mid }
            if offsets[mid] < offset { low = mid + 1 } else { high = mid - 1 }
        }
        return nil
    }

    func token(_ type: TokenType, _ start: Int, _ end: Int, children: [Token]? = nil) -> Token {
        token(type, .notSpecified, start, end, children: children)
    }

    func token(_ type: TokenType, _ subType: TokenSubType, _ start: Int, _ end: Int, children: [Token]? = nil, value: EvaluationResult? = nil) -> Token {
        Token(type: type, subType: subType, stringValue: string(start, end), range: range(start, end), subtokens: children.map(TokenList.init), metadata: value.map { TokenMetadata(value: $0) })
    }

    func token(_ type: TokenType, _ subType: TokenSubType = .notSpecified, spanning children: [Token], keepChildren: Bool = true, metadata: TokenMetadata? = nil) -> Token {
        let range = Token.Range(location: children.first!.range.location, length: children.last!.range.upperBound - children.first!.range.location)
        guard keepChildren else { return Token(type: type, subType: subType, stringValue: string(range), range: range, metadata: metadata) }
        return Token(type: type, subType: subType, line: line, range: range, children: children, metadata: metadata)
    }

    func token(_ type: TokenType, _ range: Token.Range) -> Token {
        Token(type: type, stringValue: string(range), range: range)
    }

    func isDigit(_ i: Int) -> Bool { i >= 0 && i < count && classes[i] == .digit }
    func isLetter(_ i: Int) -> Bool { i >= 0 && i < count && classes[i] == .letter }
    func isWhitespace(_ i: Int) -> Bool { i >= 0 && i < count && classes[i] == .whitespace }
}

extension Token {
    var children: [Token] { subtokens?.tokens ?? [] }

    func retyped(_ type: TokenType, _ subType: TokenSubType? = nil, children: [Token]? = nil, keepChildren: Bool = true) -> Token {
        guard keepChildren else { return Token(type: type, subType: subType ?? self.subType, stringValue: stringValue, range: range, subtokens: nil, metadataOf: self) }
        return Token(type: type, subType: subType ?? self.subType, like: self, children: children)
    }

    func `is`(_ type: TokenType, _ subType: TokenSubType? = nil) -> Bool {
        self.type == type && (subType == nil || self.subType == subType)
    }

    var isWhitespace: Bool { type == .whitespace }

    /// Not a division word, which can be a preposition too (`1000 € al 7%`).
    var isArithmeticOperator: Bool { type == .operator && !(subType == .divisionOperator && stringValue.first?.isLetter == true) }
}
