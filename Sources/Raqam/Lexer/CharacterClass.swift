import Foundation

enum CharacterClass: Equatable {
    case whitespace
    case digit
    case letter
    case numberCharacter
    case superscript
    case symbol
    case other
}

extension Unicode.Scalar {
    var characterClass: CharacterClass {
        value < 0x80 ? Self.asciiClasses[Int(value)] : classified
    }

    private static let asciiClasses = (0..<0x80).map { Unicode.Scalar(UInt8($0)).classified }

    private var classified: CharacterClass {
        let value = value
        if Self.symbols.contains(value) { return .symbol }
        if properties.isWhitespace { return .whitespace }
        if value >= 0x3000 { return .other }
        if Self.superscripts.contains(value) { return .superscript }
        switch properties.numericType {
        case .decimal: return .digit
        case .some: return (0x2460...0x2473).contains(value) ? .other : .numberCharacter
        case nil: break
        }
        if CharacterSet.letters.contains(self) || properties.isAlphabetic { return .letter }
        return .other
    }

    var superscriptValue: Int? {
        switch value {
        case 0x2070: 0
        case 0x00B9: 1
        case 0x00B2: 2
        case 0x00B3: 3
        case 0x2074...0x2079: Int(value - 0x2070)
        default: nil
        }
    }

    private static let superscripts: Set<UInt32> = [0x00B2, 0x00B3, 0x00B9, 0x2070, 0x2074, 0x2075, 0x2076, 0x2077, 0x2078, 0x2079, 0x207B]

    static let symbols: Set<UInt32> = Set("+-\u{2013}\u{2212}*\u{00B7}\u{0387}\u{00D7}\u{22C5}/\u{00F7}^%&|<>=()\u{FF08}\u{FF09},.:\u{FF1A};\u{037E}\"?@#\u{221A}'$\u{00A3}\u{00A5}\u{20A9}\u{20AC}\u{20B9}\u{20BA}\u{20BD}\u{20BF}\u{4E30}\u{FDFC}\u{00B0}\u{00BA}\u{2032}\u{2033}\u{2103}\u{2109}\u{2127}\u{5343}".unicodeScalars.map(\.value))
}
