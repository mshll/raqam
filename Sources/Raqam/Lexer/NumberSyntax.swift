import Foundation

/// What lexing reads from a locale. The user's number format preferences change the separators of `Locale.current` and
/// keep its identifier.
struct LexicalLocale: Hashable {
    let identifier: String
    let decimalSeparator: String?
    let groupingSeparator: String?

    init(_ locale: Locale) {
        identifier = locale.identifier
        decimalSeparator = locale.decimalSeparator
        groupingSeparator = locale.groupingSeparator
    }
}

struct NumberSyntax {
    let decimal: Character
    let grouping: Character?
    let groupsWithSpaces: Bool
    let policy: MisplacedThousandsSeparatorBehavior
    /// Digits per group above the lowest group of three: 2 in Indian grouping (`1,00,000`), else 3.
    let upperGroupSize: Int

    /// Arabic and Persian marks read as the ones typed with Latin digits: ar_KW `1,234.5` and `١٬٢٣٤٫٥` are one number.
    init(locale: Locale, policy: MisplacedThousandsSeparatorBehavior) {
        let decimal = locale.decimalSeparator?.first ?? "."
        self.decimal = decimal == Self.arabicDecimal ? "." : decimal
        let grouping = locale.groupingSeparator?.first ?? ","
        groupsWithSpaces = grouping.isWhitespace
        self.grouping = grouping == Self.arabicGrouping ? "," : Self.marks.contains(grouping) ? grouping : nil
        self.policy = policy
        upperGroupSize = Self.upperGroupSizes.value(locale.identifier)
    }

    /// Every syntax's `decimal` is `.` or `,` and its `grouping` one of these or nil, so `isSeparator`, `isRunSeparator` and `joins`
    /// answer alike under every syntax for any character but `'`, and `decimal` and `grouping` match no other character.
    static let marks: Set<Character> = [".", ",", "'", "\u{2019}"]
    private static let upperGroupSizes = UpperGroupSizes()

    private final class UpperGroupSizes: @unchecked Sendable {
        private var sizes: [String: Int] = [:]
        private let lock = NSLock()

        func value(_ identifier: String) -> Int {
            lock.lock()
            defer { lock.unlock() }
            if let size = sizes[identifier] { return size }
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: identifier)
            formatter.numberStyle = .decimal
            let size = formatter.secondaryGroupingSize > 0 ? formatter.secondaryGroupingSize : 3
            sizes[identifier] = size
            return size
        }
    }

    private static let arabicDecimal: Character = "٫", arabicGrouping: Character = "٬"

    /// Arabic and Persian digits, their separators and `٪` as the characters this syntax reads, each one UTF-16 unit as before. The digits that end an
    /// Arabic word are part of the name (`سعر٢ = 10`).
    func readable(_ text: String) -> String {
        // Their first UTF-8 bytes.
        guard text.utf8.contains(where: { $0 == 0xD9 || $0 == 0xDB }) else { return text }
        var endsName = false
        return String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            let zero: UInt32? = switch scalar {
            case "٠"..."٩": 0x0660
            case "۰"..."۹": 0x06F0
            default: nil
            }
            if let zero { return endsName ? scalar : Unicode.Scalar(scalar.value - zero + 0x30)! }
            endsName = (0x0620...0x06FF).contains(scalar.value) && scalar.properties.isAlphabetic
            return switch scalar {
            case "٫": decimal.unicodeScalars.first!
            case "٬": (grouping ?? " ").unicodeScalars.first!
            case "٪": "%"
            default: scalar
            }
        }))
    }

    func isSeparator(_ c: Character) -> Bool {
        c == "." || c == "," || c == "’" || c == "_" || c == decimal || c == grouping || c == "'" && grouping == "’"
    }

    func isRunSeparator(_ c: Character) -> Bool {
        isSeparator(c) || c == "'"
    }

    /// A single separator between digits stays in the number. ASCII `'` groups where `’` is the grouping separator (de_CH),
    /// and only before exactly three digits in space-grouping locales (`1'000` fr).
    func joins(_ c: Character, digitsAfter: Int) -> Bool {
        isSeparator(c) || c == "'" && groupsWithSpaces && digitsAfter == 3
    }

    /// A separator pair after an integer keeps the following digits in a number cluster (`1,,5`, `1’,5`, `1.'5`);
    /// otherwise the number ends before the pair (`1._5` = `1`, `._5`; `1_.5` = `1`, `_`, `.5`; `1’’5` = `1`, `’’`, `5`).
    func doubledSeparatorClusters(_ first: Character, _ second: Character) -> Bool {
        let isPoint: (Character) -> Bool = { $0 == "." || $0 == "," }
        if first == decimal { return second != "_" && second != "\u{2019}" }
        if isPoint(first) { return true }
        if second == decimal { return false }
        if isPoint(second) { return true }
        return second == "_" && first != "_"
    }

    private func isGrouping(_ c: Character) -> Bool {
        c != decimal && (c == grouping || c == "’" || c == "_" || c == "'" && grouping == "’")
    }

    /// The locale's grouping separator; `'` and `’` stand for each other (de_CH).
    private func isGroupingMark(_ c: Character) -> Bool {
        let apostrophes: Set<Character> = ["'", "\u{2019}"]
        return c == grouping || grouping.map(apostrophes.contains) == true && apostrophes.contains(c)
    }

    func value(_ text: String) -> Decimal? {
        if !text.isEmpty, text.utf8.allSatisfy(Self.isDigit) { return text.utf8.count <= 18 ? Self.wholeNumber(text.utf8) : Self.parse(text, "") }
        if groupsWithSpaces, text.contains("'") {
            return text.contains(".") || value(text.filter { $0 != "'" }) == nil ? nil : Self.parse(text.prefix(while: \.isASCIIDigit), "")
        }
        // Where spaces group, a point separates nothing else (fr `12.5`).
        if groupsWithSpaces, decimal == ",", !text.contains(","), let point = text.firstIndex(of: "."), text.lastIndex(of: ".") == point {
            return value(text.replacing(".", with: ","))
        }
        let lexeme = groupsWithSpaces ? text.filter { !$0.isWhitespace }[...] : text[...]
        guard let first = lexeme.first, !isGrouping(first) else { return nil }
        var groups: [Substring] = []
        var fraction: Substring?
        var groupStart = lexeme.startIndex
        var separators: [Character] = []
        for index in lexeme.indices {
            let c = lexeme[index]
            if c == "_" || c == "\u{2019}", fraction != nil {
                continue
            } else if c == decimal {
                guard fraction == nil else { return nil }
                groups.append(lexeme[groupStart..<index])
                fraction = lexeme[lexeme.index(after: index)...]
            } else if fraction == nil, isGrouping(c) {
                groups.append(lexeme[groupStart..<index])
                separators.append(c)
                groupStart = lexeme.index(after: index)
            } else if !c.isNumber {
                return nil
            }
        }
        if fraction == nil { groups.append(lexeme[groupStart...]) }
        // Groups sit right when the top group has 1 to upperGroupSize digits and is not a lone `0` without fraction (`0,282`), the middle ones
        // upperGroupSize, and the lowest three (`1,00,000` in en_IN).
        let placed = groups.count == 1 || (groups[0] != "0" || fraction != nil) && (1...upperGroupSize).contains(groups[0].count)
            && groups.dropFirst().dropLast().allSatisfy { $0.count == upperGroupSize } && groups.last?.count == 3
        var integer = groups.joined()
        var fractionDigits = fraction.map { $0.filter { $0 != "_" && $0 != "\u{2019}" } } ?? ""
        if policy == .disallow, !placed || !separators.allSatisfy(isGroupingMark) { return nil }
        if policy == .interpretAsDecimalPoint, !placed, fraction == nil, separators == [grouping].compactMap({ $0 }) {
            integer = String(groups[0])
            fractionDigits = String(groups[1])
        }
        return Self.parse(integer, fractionDigits)
    }

    static func parse(_ integer: some StringProtocol, _ fraction: some StringProtocol = "") -> Decimal? {
        var text = String(integer.prefix(while: \.isASCIIDigit))
        if text.count == integer.count, fraction.contains(where: \.isASCIIDigit) {
            text += "." + fraction.prefix(while: \.isASCIIDigit)
        } else if text.utf8.count <= 18 {
            return wholeNumber(text.utf8)
        }
        return Decimal(string: "0" + text, locale: posix)
    }

    /// The value `Decimal(string:)` reads from at most 18 ASCII digits (a compact decimal).
    private static func wholeNumber(_ digits: String.UTF8View) -> Decimal {
        var value = Decimal(digits.reduce(UInt64(0)) { $0 * 10 + UInt64($1 - UInt8(ascii: "0")) })
        NSDecimalCompact(&value)
        return value
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }

    static let posix = Locale(identifier: "en_US_POSIX")
}

extension Character {
    var isASCIIDigit: Bool { utf8.count == 1 && (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(utf8.first!) }
    var isASCIILetter: Bool { isASCII && isLetter }
}
