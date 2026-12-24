import Foundation

/// Numbers, dates and clock times with Han or Hangul unit characters (`3億5000万`, `1만 5천`, `2024年3月3日`, `15時30分`) and the German `15 Uhr`,
/// lexed as the tokens of their plain forms.
extension Lexer {
    private static let smallScales: [Character: Int] = ["百": 2, "千": 3, "천": 3, "백": 2]
    private static let largeScales: [Character: Int] = ["万": 4, "萬": 4, "만": 4, "億": 8, "亿": 8, "억": 8, "兆": 12, "조": 12]
    private static let years: Set<Character> = ["年", "년"]
    private static let months: Set<Character> = ["月", "월"]
    private static let days: Set<Character> = ["日", "号", "일"]
    private static let hours: Set<Character> = ["時", "时", "点", "點", "시"]
    private static let minutes: Set<Character> = ["分", "분"]
    private static let halves: Set<Character> = ["半", "반"]

    /// The number `mantissa` with digits up to `end` and the scale characters after it, and more digits with theirs. A smaller scale counts in
    /// the next large one (`2千5百万` = 25,000,000).
    func nativeScale(_ mantissa: Decimal, _ end: Int) -> (value: Decimal, end: Int)? {
        guard !source.isASCII, end < count, mantissa >= 0, startsScale(end) else { return nil }
        var total = Decimal(0), group = Decimal(0), part = mantissa, isPartOpen = true, position = end, last = Decimal(0)
        while position < count {
            let character = chars[position]
            if let power = Self.smallScales[character], startsScale(position) {
                last = Decimal(sign: .plus, exponent: power, significand: 1)
                group += (isPartOpen ? part : 1) * last
            } else if let power = Self.largeScales[character], startsScale(position) {
                last = Decimal(sign: .plus, exponent: power, significand: 1)
                total += (group + (isPartOpen ? part : 0)) * last
                group = 0
            } else if !isPartOpen, let next = nextPart(position, below: last) {
                (part, position) = next
                isPartOpen = true
                continue
            } else {
                break
            }
            isPartOpen = false
            position += 1
        }
        return (total + group + (isPartOpen ? part : 0), position)
    }

    /// Whether the character at `position` scales the number before it and starts no unit name (`5千克`, `5兆瓦`) or counting word (`3조각`).
    private func startsScale(_ position: Int) -> Bool {
        let character = chars[position]
        guard Self.smallScales[character] != nil || Self.largeScales[character] != nil else { return false }
        if character == "兆", setup.isZh { return false }
        // `20占50百分之几` asks for a percentage.
        if character == "百", position + 1 < count, chars[position + 1] == "分" { return false }
        if character == "조" || character == "만", position + 1 < count, ["각", "큼"].contains(chars[position + 1]) { return false }
        return !(2...4).contains { length in position + length <= count && !source.isWhitespace(position + length - 1) && setup.isUnit(source.string(position, position + length)) }
    }

    /// Digits after a scale, across one space when Hangul scales follow the digits or there are three of them (`1만 5천`, `3만 500`).
    private func nextPart(_ position: Int, below scale: Decimal) -> (value: Decimal, end: Int)? {
        let start = source.isWhitespace(position) ? position + 1 : position
        guard start < count, chars[start].isASCIIDigit else { return nil }
        let end = digitsEnd(start)
        guard let value = numbers.value(source.string(start, end)), value < scale else { return nil }
        if start > position, !(chars[position - 1].isHangul && (end - start >= 3 || end < count && startsScale(end) && chars[end].isHangul)) { return nil }
        return (value, end)
    }

    private func digitsEnd(_ start: Int) -> Int {
        var end = start
        while end < count, chars[end].isASCIIDigit { end += 1 }
        return end
    }

    /// One or two digits at `position` or after one space, and one of `units` right after them.
    private func component(at position: Int, in range: ClosedRange<Int>, _ units: Set<Character>) -> (value: Int, start: Int, end: Int)? {
        let start = source.isWhitespace(position) ? position + 1 : position
        let end = digitsEnd(start)
        guard end > start, end - start <= 2, end < count, units.contains(chars[end]), let value = Int(source.string(start, end)), range.contains(value) else { return nil }
        return (value, start, end + 1)
    }

    /// Lexes the date or clock time that starts at the digits at `start` and gives its end.
    mutating func lexNativeTime(at start: Int) -> Int? {
        guard chars[start].isASCIIDigit, start == 0 || !chars[start - 1].isASCIIDigit, setup.readsCalendar else { return nil }
        let end = digitsEnd(start)
        guard end < count else { return nil }
        if source.isASCII { return lexUhr(start, end) }
        return lexNativeQuarter(start, end) ?? lexNativeDate(start, end) ?? lexNativeClock(start, end)
    }

    /// `2024年第1四半期`, `2024년 1분기`, `2024年Q1`: the quarter word, then its year, which the date forms read after it.
    private mutating func lexNativeQuarter(_ start: Int, _ digits: Int) -> Int? {
        guard digits - start == 4, Self.years.contains(chars[digits]) else { return nil }
        var position = digits + 1
        while position < count, source.isWhitespace(position) || chars[position] == "第" { position += 1 }
        guard position + 1 < count else { return nil }
        let quarter: Int, end: Int
        if chars[position] == "Q" || chars[position] == "q", let number = Self.quarterDigit(source, position + 1) {
            (quarter, end) = (number, position + 2)
        } else if let number = Self.quarterDigit(source, position),
                  let length = (2...3).first(where: { position + 1 + $0 <= count && setup.fixture(source.substring(position + 1, position + 1 + $0)) == Fixture(.dateWord, .dateWordQuarter) }) {
            (quarter, end) = (number, position + 1 + length)
        } else {
            return nil
        }
        tokens.append(Token(type: .wordComment, stringValue: "Q\(quarter)", range: source.range(start, digits)))
        tokens.append(source.token(.whitespace, digits, digits + 1))
        emit(digits: source.string(start, digits), digits + 1, end)
        return end
    }

    private mutating func lexNativeDate(_ start: Int, _ digits: Int) -> Int? {
        var month = component(at: start, in: 1...12, Self.months)
        let hasYear = month == nil && digits - start == 4 && Self.years.contains(chars[digits])
        if hasYear { month = component(at: digits + 1, in: 1...12, Self.months) }
        guard let month, let name = setup.monthName(month.value) else { return nil }
        let day = component(at: month.end, in: 1...31, Self.days)
        guard hasYear || day != nil else { return nil }
        if hasYear {
            emit(digits: source.string(start, digits), start, digits + 1)
            emitSpace(digits + 1, month.start)
        }
        tokens.append(Token(type: .wordComment, stringValue: name, range: source.range(month.start, month.end)))
        guard let day else { return month.end }
        emitSpace(month.end, day.start)
        emit(digits: "\(day.value)", day.start, day.end)
        return day.end
    }

    /// `3時`, `15点30分`, `오후 3시 반`, not the duration `3時間`. The word for the half of the day stands before the hour.
    private mutating func lexNativeClock(_ start: Int, _ digits: Int) -> Int? {
        guard let hour = component(at: start, in: 0...24, Self.hours) else { return nil }
        let next = hour.end < count ? chars[hour.end] : " "
        guard !["間", "间", "간"].contains(next) else { return nil }
        let isPm = takeHalfOfDay(before: start)
        var minute = 0, end = hour.end, minutesStart = digits
        if let written = component(at: hour.end, in: 0...59, Self.minutes) {
            (minute, end, minutesStart) = (written.value, written.end, written.start)
        } else if let half = [hour.end, hour.end + 1].first(where: { $0 < count && Self.halves.contains(chars[$0]) }), half == hour.end || source.isWhitespace(hour.end) {
            (minute, end, minutesStart) = (30, half + 1, half)
        } else if next == "钟" || next == "鐘" {
            end = hour.end + 1
        }
        emitClock(hour.value, minute, start, digits, minutesStart, end)
        if let isPm {
            tokens.append(Token(type: .dateWord, subType: isPm ? .dateWordPm : .dateWordAm, stringValue: isPm ? "pm" : "am", range: source.range(end, end)))
        }
        return end
    }

    /// Takes `午後` or `오전 ` off the end of the tokens so far.
    private mutating func takeHalfOfDay(before start: Int) -> Bool? {
        guard let last = tokens.lastIndex(where: { !$0.isWhitespace }), last >= tokens.count - 2, tokens[last].subtokens == nil else { return nil }
        let text = tokens[last].stringValue
        for length in stride(from: min(3, text.count), through: 2, by: -1) {
            guard let fixture = setup.fixture(text.suffix(length)), fixture.type == .dateWord, fixture.subType == .dateWordPm || fixture.subType == .dateWordAm else { continue }
            let word = tokens[last]
            tokens.removeSubrange(last...)
            let rest = text.dropLast(length)
            if !rest.isEmpty {
                let range = Token.Range(location: word.range.location, length: rest.utf16.count)
                let known = setup.fixture(rest) ?? Fixture(.wordComment)
                tokens.append(Token(type: known.type, subType: known.subType, stringValue: String(rest), range: range))
            }
            return fixture.subType == .dateWordPm
        }
        return nil
    }

    /// `15 Uhr`, `15 Uhr 30`, `15.30 Uhr`.
    private mutating func lexUhr(_ start: Int, _ digits: Int) -> Int? {
        guard digits - start <= 2, start == 0 || chars[start - 1] != ":", let hour = Int(source.string(start, digits)), hour <= 24, setup.isGerman else { return nil }
        var minutesStart = digits, minute = 0, word = digits
        if chars[digits] == ".", case let end = digitsEnd(digits + 1), end == digits + 3, let written = Int(source.string(digits + 1, end)), written < 60 {
            (minute, minutesStart, word) = (written, digits + 1, end)
        }
        guard word + 4 <= count, source.isWhitespace(word), source.string(word + 1, word + 4).lowercased() == "uhr", word + 4 == count || !source.isLetter(word + 4) else { return nil }
        var end = word + 4
        if word == digits, end + 2 < count, source.isWhitespace(end), case let last = digitsEnd(end + 1), last == end + 3, let written = Int(source.string(end + 1, last)), written < 60,
           last == count || source.isWhitespace(last) {
            (minute, minutesStart, end) = (written, end + 1, last)
        }
        emitClock(hour, minute, start, digits, minutesStart, end)
        return end
    }

    /// `H`, `:` and `MM` over an hour's digits, what stands between, and its minutes; without minutes both cover the hour's unit.
    private mutating func emitClock(_ hour: Int, _ minute: Int, _ start: Int, _ digits: Int, _ minutesStart: Int, _ end: Int) {
        emit(digits: "\(hour == 24 ? 0 : hour)", start, digits)
        tokens.append(Token(type: .colon, stringValue: ":", range: source.range(digits, minutesStart)))
        emit(digits: minute < 10 ? "0\(minute)" : "\(minute)", minutesStart, end)
    }

    private mutating func emit(digits: String, _ start: Int, _ end: Int) {
        let value = Decimal(string: digits, locale: NumberSyntax.posix).map { TokenMetadata(value: .decimal($0)) }
        tokens.append(Token(type: .number, subType: .decimalNumber, stringValue: digits, range: source.range(start, end), metadata: value))
    }

    private mutating func emitSpace(_ start: Int, _ end: Int) {
        if end > start { tokens.append(source.token(.whitespace, start, end)) }
    }

    /// Scale words after a number act as number words: `5 grand`, `5 Mio. Euro`, `200mila`, `5 Md€`, and `$5 mil`.
    static func markScaleWords(_ tokens: [Token], _ source: Source, _ setup: Setup) -> [Token] {
        tokens.splicing { index, token in
            if token.is(.numberCluster, .numberHeadCluster), token.children.count == 2, let power = scalePower(token.children[1].stringValue, setup) {
                return [token.children[0], scaleWord(token.children[1], power)]
            }
            if token.type == .dot { return index > 0 && isAbbreviated(tokens, index - 1, setup) ? [] : nil }
            guard token.type == .wordComment, token.subtokens == nil, let number = numberBefore(tokens, index) else { return nil }
            let text = token.stringValue
            if let power = scalePower(text, setup) {
                guard isAbbreviated(tokens, index, setup) else { return [scaleWord(token, power)] }
                return [scaleWord(source.token(.wordComment, spanning: [token, tokens[index + 1]], keepChildren: false), power)]
            }
            if ["mil", "mill"].contains(text.lowercased()), number > 0, setup.isCurrency(tokens[number - 1].stringValue) { return [scaleWord(token, 6)] }
            // `5 M€`: the lexer splits a scale letter off a currency symbol.
            if ["k", "K", "M"].contains(text), index + 1 < tokens.count, tokens[index + 1].range.location == token.range.upperBound,
               isCurrencySymbol(tokens[index + 1].stringValue.unicodeScalars.first), let power = setup.scalar(text) { return [scaleWord(token, power)] }
            guard case let last = text.unicodeScalars.last, isCurrencySymbol(last), let power = scalePower(String(text.dropLast()), setup) else { return nil }
            let split = token.range.upperBound - 1
            return [scaleWord(source.token(.wordComment, Token.Range(location: token.range.location, length: token.range.length - 1)), power),
                    source.token(.wordComment, Token.Range(location: split, length: 1))]
        }
    }

    private static func isCurrencySymbol(_ scalar: Unicode.Scalar?) -> Bool {
        scalar?.properties.generalCategory == .currencySymbol
    }

    /// Not a unit's name (`5 MN` = 5 meganewtons).
    private static func scalePower(_ word: String, _ setup: Setup) -> Int? {
        setup.scaleWord(word).flatMap { setup.isUnit(word) ? nil : $0 }
    }

    private static func scaleWord(_ token: Token, _ power: Int) -> Token {
        Token(type: .numberWord, stringValue: token.stringValue, range: token.range, metadata: TokenMetadata(value: .decimal(Decimal(sign: .plus, exponent: power, significand: 1))))
    }

    /// The number right before `index` or one space earlier.
    private static func numberBefore(_ tokens: [Token], _ index: Int) -> Int? {
        guard let previous = tokens[..<index].last(where: { !$0.isWhitespace }), previous.is(.number, .decimalNumber) || previous.type == .numberWord else { return nil }
        return index - 1 >= 0 && tokens[index - 1].isWhitespace ? index - 2 : index - 1
    }

    /// Whether the word at `index` is a scale word with its dot (`Mio.`).
    private static func isAbbreviated(_ tokens: [Token], _ index: Int, _ setup: Setup) -> Bool {
        index + 1 < tokens.count && tokens[index + 1].type == .dot && tokens[index].range.upperBound == tokens[index + 1].range.location
            && tokens[index].type == .wordComment && scalePower(tokens[index].stringValue, setup) != nil && numberBefore(tokens, index) != nil
    }
}

private extension Character {
    var isHangul: Bool { ("\u{AC00}"..."\u{D7A3}").contains(self) }
}
