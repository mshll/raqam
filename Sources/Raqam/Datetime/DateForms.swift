import Foundation

/// The non-datestamp forms of the dates stage: ISO 8601, quarters, laptimes, frametimes, paces and compound timespans.
extension DateScanner {
    // MARK: ISO 8601

    private nonisolated(unsafe) static let isoPattern = /^\d{4}-\d{2}-\d{2}T(\d{1,2}:\d{1,2}:\d{1,2}(\.\d+)?|\d{2}:\d{2})(Z|[+-]\d{2}:\d{2})?/

    /// The length of the ISO 8601 date-time `text` starts with, if any.
    static func isoLength(_ text: String) -> Int? {
        text.prefixMatch(of: isoPattern).map { $0.output.0.count }
    }

    func iso8601(_ k: Int) -> (Int, Token)? {
        guard integer(k)?.digits == 4 else { return nil }
        if let found = memo.iso[k] { return found }
        let found = scanISO8601(k)
        memo.iso[k] = found
        return found
    }

    private func scanISO8601(_ k: Int) -> (Int, Token)? {
        guard let first = token(k), integer(k)?.digits == 4 else { return nil }
        guard let start = context.source.index(utf16: first.range.location) else { return nil }
        // The pattern needs a dash after the four digits, and neither a dash nor a slash right before them (`1-2026-03-01T00:00:00Z` = -2,029 t).
        guard start + 4 < context.source.count, context.source.chars[start + 4] == "-", !followsDash(start) else { return nil }
        let rest = context.source.substring(start, context.source.count)
        guard let found = rest.prefixMatch(of: Self.isoPattern) else { return nil }
        // A year outside 1900-3000 or a day the calendar lacks makes no ISO date (`2025-02-29T10:00:00Z` = 1,994 t, as `timeAfterISODate`).
        let text = found.output.0
        guard readsCalendar, let year = Int(text.prefix(4)), let month = Int(text.dropFirst(5).prefix(2)), let day = Int(text.dropFirst(8).prefix(2)),
              (1900...3000).contains(year), environment.isValid(year: year, month: month, day: day) else { return nil }
        let time = found.output.1
        // A one-digit hour that is the locale's quarter (fr_FR, es_ES `T1` to `T4`) makes no ISO date: fr_FR `2025-12-31T1:2:3` = 1 982.
        if time.dropFirst().first == ":", words.quarterSymbols.contains("T" + time.prefix(1)) { return nil }
        let seconds = time.count(where: { $0 == ":" }) == 2
        var iso = String(found.output.0)
        // A preserved parse ends the date at `Z` and leaves an offset after it to the clock grammar (`…Z+1:00 in hours` is none).
        let endsAtZulu = context.preservesAllTokenTypes && found.output.3 == "Z"
        var offset = seconds && !endsAtZulu ? Self.hourOffset(after: rest.dropFirst(iso.count), zulu: found.output.3 == "Z") : nil
        if context.preservesAllTokenTypes, let read = offset, read.text.last == "Z" { offset = (read.text.dropLast(), read.hours) }
        var matched = iso + (offset?.text ?? "")
        let boundary = { (text: String) in (k..<self.sig.count).first { self.token($0)!.range.upperBound == first.range.location + text.utf16.count } }
        var last = boundary(matched)
        // An offset whose minutes an earlier stage took into a later token (`+05:30 kg`, `+5:30 hours`) is no part of the date, of
        // either width: the date ends at its seconds and the offset is read as what it lexed to (`… +05:30 hours` = 15:30Z, `… +05:30 kg` is none).
        let writtenOffset = found.output.3.map { $0 == "Z" ? 0 : $0.count } ?? 0
        let isCut = last == nil && (offset != nil || writtenOffset > 0)
        if isCut {
            iso.removeLast(writtenOffset)
            offset = nil
            matched = iso
            last = boundary(matched)
        }
        // A `Z` a word runs on from is no part of the date either (`2026-03-01T10:00:00Zfoo` = 2026-03-01T10:00:00Z).
        let isZuluCut = last == nil && iso.last == "Z"
        if isZuluCut {
            iso.removeLast()
            offset = nil
            matched = iso
            last = boundary(matched)
        }
        guard let last else { return nil }
        let children = context.preservesAllTokenTypes ? preservedISOParts(matched, at: start) : Self.lexemes(matched).map { piece in
            Token(type: .wordComment, stringValue: piece.text, range: Token.Range(location: first.range.location + piece.offset, length: piece.text.utf16.count))
        }
        // After a time with seconds, an offset without its colon spoils the date (`2026-03-01T10:00:00-0500`, `5 + 2026-03-01T10:00:00+1` are none).
        if seconds, !isCut, !isZuluCut, !endsAtZulu, case let after = rest.dropFirst(matched.count), after.first == "+" || after.first == "-", after.dropFirst().first?.isASCIIDigit == true {
            return (last + 1, context.source.token(.iso8601, spanning: children, metadata: TokenMetadata(value: .error(.Other))))
        }
        guard var date = Self.isoDate(Self.padded(iso)) else { return nil }
        if let offset { date.addTimeInterval(-offset.hours * 3600) }
        // An ISO date stays in the calendar's zone, whatever offset it was written with.
        let stamp = Datestamp(date: date, type: .iso8601, timezone: environment.calendar.timeZone, calendarEnvironment: environment.calendarEnvironment)
        let token = context.source.token(.iso8601, spanning: children, metadata: TokenMetadata(value: .iso8601(Raqam.iso8601(datestamp: stamp))))
        return (last + 1, token)
    }

    /// Whether a minus or slash stands right before `start`.
    private func followsDash(_ start: Int) -> Bool {
        start > 0 && ["-", "−", "/"].contains(context.source.chars[start - 1])
    }

    /// The typed parts a preserved parse shows in an ISO date: the day, `T`, the time, `Z` and an offset.
    private func preservedISOParts(_ text: String, at start: Int) -> [Token] {
        let source = context.source
        let number = { (from: Int, to: Int) in source.token(.number, .decimalNumber, from, to) }
        let dash = { (at: Int) in source.token(.operator, .subtractionOperator, at, at + 1) }
        let clock = { (type: TokenType, from: Int, to: Int) -> Token in
            var children: [Token] = []
            var i = from
            for part in source.string(from, to).split(separator: ":") {
                if i > from { children.append(source.token(.colon, i - 1, i)) }
                children.append(number(i, i + part.count))
                i += part.count + 1
            }
            return source.token(type, .notSpecified, from, to, children: children)
        }
        let day = [number(start, start + 4), dash(start + 4), number(start + 5, start + 7), dash(start + 7), number(start + 8, start + 10)]
        let end = start + text.count
        let time = (start + 11..<end).first { !source.isDigit($0) && source.chars[$0] != ":" && source.chars[$0] != "." } ?? end
        let parts = [source.token(.dateComponents, .notSpecified, start, start + 10, children: day), source.token(.unit, start + 10, start + 11), clock(.laptime, start + 11, time)]
        guard time < end else { return parts }
        if source.chars[time] == "Z" { return parts + [source.token(.unidentified, time, end)] }
        let sign = source.token(.operator, source.chars[time] == "-" ? .subtractionOperator : .additionOperator, time, time + 1)
        return parts + [sign, clock(.dateComponents, time + 1, end)]
    }

    /// `2025-03-03T10:00` = 10 hours: without seconds `T` lexes apart, so the date stands alone, `T` is a word and the time a timespan of
    /// hours and minutes, `Z` a word and an offset another timespan (`2025-03-03T09:30+02:00` = 11 hours 30 min). A bare hour is a word
    /// (`2025-03-03T10` = March 3, 2025); a time the units stage cut is a word and a colon (`2025-03-03T10:00 USD` = 2,019).
    func timeAfterISODate(_ k: Int) -> (Int, [Token])? {
        guard let first = token(k) else { return nil }
        // A currency takes a year that makes no date (`EUR 1500-03-03T10:00` = €1,494 beside 3 t).
        let amount = first.type == .unitExpression && first.children.first?.type == .unit ? first : nil
        let yearToken = amount?.children.last ?? first
        guard yearToken.is(.number, .decimalNumber), yearToken.subtokens == nil else { return nil }
        return timeAfterISODate(k, year: yearToken, amount: amount)
    }

    // Out of line, as the scanner's other forms.
    @inline(never)
    private func timeAfterISODate(_ k: Int, year yearToken: Token, amount: Token?) -> (Int, [Token])? {
        guard let begin = context.source.index(utf16: yearToken.range.location) else { return nil }
        let source = context.source
        let digits = { (start: Int, count: Int) in (start..<start + count).allSatisfy(source.isDigit) && !source.isDigit(start + count) }
        let char = { (i: Int) in i < source.count ? source.chars[i] : nil }
        guard digits(begin, 4), char(begin + 4) == "-", digits(begin + 5, 2), char(begin + 7) == "-", digits(begin + 8, 2), char(begin + 10) == "T",
              source.isDigit(begin + 11), iso8601(k) == nil, let year = Int(source.string(begin, begin + 4)), let month = Int(source.string(begin + 5, begin + 7)),
              let day = Int(source.string(begin + 8, begin + 10)) else { return nil }
        // A year outside 1900-3000 or a day the calendar lacks makes no date: its numbers stay arithmetic (`0001-01-01T10:00+02:00` = 12 hours,
        // `2025-02-30T10:00 + 1` = 11 hours), as they do after a dash or slash (`1-2026-03-01T00:00` = -2,029 t).
        let isDate = readsCalendar && !followsDash(begin) && (1900...3000).contains(year) && environment.isValid(year: year, month: month, day: day)
        let stamp = isDate ? environment.resolve(.calendar(year: year, month: month, day: day, weekday: nil)) : nil
        guard amount == nil || stamp == nil else { return nil }
        let number = { (start: Int, end: Int) in source.token(.number, .decimalNumber, start, end, value: .decimal(Decimal(string: source.string(start, end)) ?? 0)) }
        let clockEnd = { (start: Int) -> Int? in
            let colon = (start...).first { !source.isDigit($0) }!
            guard colon > start, char(colon) == ":", digits(colon + 1, 2), char(colon + 3) != ":", let minute = Int(source.string(colon + 1, colon + 3)), minute < 60 else { return nil }
            return colon + 3
        }
        let span = { (start: Int, end: Int) -> Token in
            let hour = Int(source.string(start, end - 3)) ?? 0, minute = Int(source.string(end - 2, end)) ?? 0
            let children = [number(start, end - 3), source.token(.colon, end - 3, end - 2), number(end - 2, end)]
            return source.token(.timespan, .notSpecified, start, end, children: children, value: .timespan(Timespan(dateComponents: DateComponents(hour: hour, minute: minute))))
        }
        let dateChildren = [number(begin, begin + 4), source.token(.operator, .subtractionOperator, begin + 4, begin + 5), number(begin + 5, begin + 7),
                            source.token(.operator, .subtractionOperator, begin + 7, begin + 8), number(begin + 8, begin + 10)]
        // Without a date the day and `T` are an amount of tonnes (`0001-01-01T10:00` = -1 t, `0001-01-01T10:00 + 1 hour` = 11 hours).
        let tonnes = source.token(.unitExpression, .notSpecified, begin + 8, begin + 11,
                                  children: [number(begin + 8, begin + 10), source.token(.unit, .notSpecified, begin + 10, begin + 11, value: .unit(UnitIdentifier.metricTons.unit))],
                                  value: .unitExpression(UnitExpression.with(unit: .metricTons, and: Decimal(day))))
        var pieces = stamp.map { [source.token(.datestamp, .notSpecified, begin, begin + 10, children: dateChildren, value: .date($0)), source.token(context.preservesAllTokenTypes ? .unit : .wordComment, begin + 10, begin + 11)] }
            ?? [amount ?? dateChildren[0]] + dateChildren[1..<4] + [tonnes]
        let hour = begin + 11
        var options: [[Token]] = []
        // A time with seconds that makes no ISO date is a lap time, after the tonnes without a date (`2025-02-29T10:00:00Z + 1 hour` =
        // 11:00:00) and after the date and `T` with one (`2026-03-01T10:60:00` = 11:00:00, `2026-03-01T1:60:0+1:30 + 1 day` = 27:30:00).
        // The locale's quarter keeps its date pieces (fr_FR `2025-12-31T1:2:3` = 1 982).
        let isQuarter = char(hour + 1) == ":" && words.quarterSymbols.contains("T" + source.string(hour, hour + 1))
        if stamp == nil || !isQuarter, let laptime = laptimeAfterISODate(hour, source) {
            let end = laptime.range.upperBound
            if char(end) == "Z" { options.append([laptime, source.token(.wordComment, end, end + 1)]) }
            options.append([laptime])
        }
        if let end = clockEnd(hour) {
            let time = span(hour, end)
            if char(end) == "Z" { options.append([time, source.token(.wordComment, end, end + 1)]) }
            if let sign = char(end), sign == "+" || sign == "-", let offset = clockEnd(end + 1) {
                options.append([time, source.token(.operator, sign == "+" ? .additionOperator : .subtractionOperator, end, end + 1), span(end + 1, offset)])
            }
            options.append([time])
        }
        let run = (hour...).first { !source.isDigit($0) }!
        if char(run) == ":" {
            options.append([source.token(.wordComment, hour, run), source.token(.colon, run, run + 1)])
        } else {
            options.append(stamp == nil ? [] : [source.token(.wordComment, hour, run)])
        }
        for option in options {
            guard let end = (option.last ?? pieces.last)?.range.upperBound, let last = (k..<sig.count).first(where: { token($0)!.range.upperBound == end }) else { continue }
            pieces += option
            return (last + 1, pieces)
        }
        return nil
    }

    /// `H:M:S` from source offset `start`, whole numbers but for a fraction of the seconds, as `laptime(_:)` reads it: minutes and
    /// seconds past 59 carry (`2026-03-01T10:60:00.5` = 11:00:00.5).
    private func laptimeAfterISODate(_ start: Int, _ source: Source) -> Token? {
        var ends: [Int] = []
        var values: [Decimal] = []
        var i = start
        while values.count < 3 {
            var end = (i...).first { !source.isDigit($0) }!
            if values.count == 2, end < source.count, source.chars[end] == ".", source.isDigit(end + 1) { end = ((end + 1)...).first { !source.isDigit($0) }! }
            guard end > i, let value = Decimal(string: source.string(i, end)) else { return nil }
            ends.append(end)
            values.append(value)
            let next = end < source.count ? source.chars[end] : nil
            guard values.count == 3 ? next != ":" && next != "." : next == ":" else { return nil }
            i = end + 1
        }
        guard let hour = values[0].checkedInt, let minute = values[1].checkedInt else { return nil }
        let laptime = minute < 60 && values[2] < 60 ? Laptime(hour: hour, minute: minute, seconds: values[2])
            : Laptimes.laptime(values[0] * 3600 + values[1] * 60 + values[2], now: environment.now)
        let starts = [start, ends[0] + 1, ends[1] + 1]
        let children = (0..<3).flatMap { index in
            let number = source.token(.number, .decimalNumber, starts[index], ends[index], value: .decimal(values[index]))
            return index < 2 ? [number, source.token(.colon, ends[index], ends[index] + 1)] : [number]
        }
        return source.token(.laptime, .notSpecified, start, ends[2], children: children, value: .laptime(laptime))
    }

    /// The offset read after a time with seconds, beyond the ISO pattern: after `Z` any `±H:MM` or `±HH:MM`, which changes nothing
    /// (`T10:00:00Z+05:30` = 10:00:00Z); without `Z` a one-digit hour, minutes dropped, then an optional `Z`. Its hours are the first two
    /// digits when they make an hour under 24, else the first (`+5:30` = 5, `+1:30` = 13, `+2:40` = 2).
    private static func hourOffset(after rest: Substring, zulu: Bool) -> (text: Substring, hours: Double)? {
        let chars = Array(rest.prefix(8))
        let digit = { (i: Int) in i < chars.count ? chars[i].wholeNumberValue.flatMap { chars[i].isASCIIDigit ? $0 : nil } : nil }
        let ends = { (i: Int) in i >= chars.count || !chars[i].isASCIIDigit && chars[i] != ":" }
        guard let sign = chars.first, sign == "+" || sign == "-", let first = digit(1) else { return nil }
        if zulu {
            let colon = digit(2) == nil ? 2 : 3
            guard colon < chars.count, chars[colon] == ":", digit(colon + 1) != nil, digit(colon + 2) != nil, ends(colon + 3) else { return nil }
            return (rest.prefix(colon + 3), 0)
        }
        guard chars.count > 2, chars[2] == ":", let second = digit(3), digit(4) != nil else { return nil }
        let length = chars.count > 5 && chars[5] == "Z" && ends(6) ? 6 : 5
        guard ends(length) else { return nil }
        let hours = first * 10 + second < 24 ? first * 10 + second : first
        return (rest.prefix(length), Double(sign == "-" ? -hours : hours))
    }

    /// `2026-03-01T1:5:0Z` = 2026-03-01T01:05:00Z: a time with seconds takes one-digit parts.
    private static func padded(_ text: String) -> String {
        let chars = Array(text)
        var result = ""
        for (i, char) in chars.enumerated() {
            result.append(char)
            if char == "T" || char == ":", i + 1 < chars.count, chars[i + 1].isASCIIDigit, i + 2 == chars.count || !chars[i + 2].isASCIIDigit {
                result.append("0")
            }
        }
        return result
    }

    private static func isoDate(_ text: String) -> Date? {
        var normalized = text
        if !(normalized.hasSuffix("Z") || normalized.dropFirst(10).contains("+") || normalized.dropFirst(10).contains("-")) { normalized += "Z" }
        let first = normalized.contains(".") ? fractionalFormatter : internetFormatter
        if let date = first.withLock({ $0.date(from: normalized) }) { return date }
        return timeFormatter.withLock { $0.date(from: normalized) }
    }

    private static let internetFormatter = isoFormatter([.withInternetDateTime])
    private static let fractionalFormatter = isoFormatter([.withInternetDateTime, .withFractionalSeconds])
    private static let timeFormatter = isoFormatter([.withFullDate, .withTime, .withColonSeparatorInTime, .withTimeZone])

    private static func isoFormatter(_ options: ISO8601DateFormatter.Options) -> Mutex<ISO8601DateFormatter> {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = options
        return Mutex(formatter)
    }

    private static func lexemes(_ text: String) -> [(text: String, offset: Int)] {
        var pieces: [(String, Int)] = []
        var current = ""
        var offset = 0
        var start = 0
        for character in text {
            if character.isASCIIDigit, current.last?.isASCIIDigit ?? false {
                current.append(character)
            } else {
                if !current.isEmpty { pieces.append((current, start)) }
                current = String(character)
                start = offset
            }
            offset += character.utf16.count
        }
        if !current.isEmpty { pieces.append((current, start)) }
        return pieces
    }

    // MARK: Quarters

    func quarter(_ k: Int) -> (Int, Token)? {
        if let text = word(k), text.count == 2, text.first == "Q" || text.first == "q", let number = Int(text.dropFirst()), (1...4).contains(number) {
            var end = k + 1
            var year = environment.today.year!
            var written = false
            // A converter word the units stage made a word before an amount is no word here (`Q1 in 2 days` = 2 days, `Q1 as 5 kg`).
            let isConverterWord = token(k + 1).map { $0.type == .wordComment && Vocabulary.current(locale: context.customization.locale).fixture($0.stringValue[...])?.type == .converterSymbol } ?? false
            let j = isWordInQuarter(k + 1) && !isConverterWord ? k + 2 : k + 1
            // `Q1, 2024`, `Q1 until 2024`; a day number after the quarter is taken and dropped (`Q1 5`, `Q1 foo 10` = Q1 this year).
            let takes = { (digits: Int, value: Int) in digits == 4 && value >= 1000 || digits <= 2 && (1...31).contains(value) }
            // An amount's number takes the quarter into a word with it (`Q1 foo 5 kg`, `Q1, 5 kg`, `Q1 2024 EUR` are none; `Q1 foo 50 kg`
            // = 50 kg, `Q1 foo $5` = $5). Preserved, the quarter takes the number and stays a datespan (`Q1 5 $` = Q1).
            let preserves = context.preservesAllTokenTypes
            if !preserves, let amount = token(j), amount.type == .unitExpression,
               let number = amount.children.first, number.type == .number, number.stringValue.allSatisfy(\.isASCIIDigit),
               let value = Int(number.stringValue), takes(number.stringValue.count, value) {
                return (j + 1, make(.wordComment, k, j + 1, value: .none))
            }
            if let found = integer(j), !isClockStart(j), takes(found.digits, found.value) {
                // A unit or currency word after the day counts too (`Q1 5 kg`, `Q1 10 m`, `Q1 5 $`, `Q1 5 EUR` are none; `Q1 5 apples` is Q1).
                let unitAfter = self.token(j + 1).map {
                    $0.type == .unit || $0.type == .wordComment && (UnitList.current(context.customization).unit($0.stringValue) != nil
                        || CurrencyCatalogue.current(context.customization).match($0.stringValue) != nil)
                } ?? false
                if !preserves, original[owner[sig[j]]].type == .unitExpression || unitAfter { return (j + 1, make(.wordComment, k, j + 1, value: .none)) }
                if found.digits == 4 { (year, written) = (found.value, true) }
                end = j + 1
            }
            return quarterToken(k, end, year: year, quarter: number, written: written)
        }
        guard let token = token(k), token.type == .dateQualifier, let qualifier = DateQualifier(token.subType), self.token(k + 1)?.is(.dateWord, .dateWordQuarter) ?? false,
              self.token(k + 1)?.stringValue.lowercased() == "quarter" else { return nil }
        let today = environment.today
        let index = (today.month! - 1) / 3 + qualifier.offset
        let year = today.year! + Int((Double(index) / 4).rounded(.down))
        return quarterToken(k, k + 2, year: year, quarter: (index % 4 + 4) % 4 + 1, written: false)
    }

    /// A quarter runs from its first month to the next quarter's: Hebrew Q2 (5786, no leap month) is Tevet and Shevat, 59 days,
    /// and Q4 ends on 1 Tishri. Only a written year has the year limit (Hebrew `Q1` falls in 5786, `Q2 5786` = 5,786).
    private func quarterToken(_ start: Int, _ end: Int, year: Int, quarter: Int, written: Bool) -> (Int, Token)? {
        let month = (quarter - 1) * 3 + 1
        guard let first = written ? environment.date(year: year, month: month, day: 1) : environment.todayDate(year: year, month: month, day: 1),
              let last = environment.todayDate(year: quarter == 4 ? year + 1 : year, month: quarter == 4 ? 1 : quarter * 3 + 1, day: 1) else { return nil }
        let subtypes: [Datespan.DatespanSubtype] = [.firstQuarter, .secondQuarter, .thirdQuarter, .fourthQuarter]
        let span = Datespan(startDate: first, endDate: last, type: .quarter, subtype: subtypes[quarter - 1], preferredFormattingType: .calendarPeriodRange)
        var run = DateRun(start: start, end: end)
        // Preserved, the `Qn` word is a date word (`Q1` = datespan [dateWord]; the default view keeps it a word comment).
        if context.preservesAllTokenTypes, word(start) != nil, !isType(start, .dateQualifier) { run.retyped[start] = [retyped(start, .dateWord)] }
        return (end, self.token(.datespan, .notSpecified, run, value: .datespan(span)))
    }

    // MARK: Laptimes, frametimes, paces

    /// `T 10:00` = 10 hours: after a `T` word an hours-and-minutes time is a timespan (`2025-03-03 T 10:00`, `today T 10:00`);
    /// with seconds it is a laptime as anywhere.
    func timeAfterT(_ k: Int) -> (Int, Token)? {
        guard isTimeWord(k - 1), let parts = colonRun(k), parts.count == 2, parts.allSatisfy({ $0.fraction == nil }), parts[1].value < 60, meridiem(k + 3) == nil else { return nil }
        return timeAfterT(k, parts)
    }

    @inline(never)
    private func timeAfterT(_ k: Int, _ parts: [ColonPart]) -> (Int, Token)? {
        return (k + 3, make(.timespan, k, k + 3, value: .timespan(Timespan(dateComponents: DateComponents(hour: parts[0].value, minute: parts[1].value)))))
    }

    /// A `T` word, which keeps a date from the time after it (`2025-03-03 T 5pm` = 5:00 PM).
    func isTimeWord(_ k: Int) -> Bool {
        token(k).map { $0.type == .wordComment && ($0.stringValue == "T" || $0.stringValue == "t") } ?? false
    }

    func laptime(_ k: Int) -> (Int, Token)? {
        guard isType(k + 1, .colon), let parts = colonRun(k), parts.count >= 2 else { return nil }
        // Four numbers make a frametime, and a longer run starts with one (`1:2:3:4:5` = 01:02:03:04).
        if parts.count >= 4, parts.prefix(4).allSatisfy({ $0.fraction == nil }) {
            let frametime = Frametime(fps: 24, hour: parts[0].value, minute: parts[1].value, second: parts[2].value, frame: parts[3].value)
            return (k + 7, make(.frametime, k, k + 7, value: .frametime(frametime)))
        }
        let end = k + parts.count * 2 - 1
        if parts.count == 2, readsCalendar, let pace = pace(k, parts) { return pace }
        if parts.count == 2, unitAfterColon(k + 2) == .hours { return nil }
        guard parts.count == 3, meridiem(end) == nil else { return nil }
        // `7:60:59` = 08:00:59, `9:60:60` = 10:01:00, `1:300:00` = 06:00:00: any digits, and minutes and seconds past 59 carry.
        let laptime = parts[1].value < 60 && parts[2].value < 60 ? Laptime(hour: parts[0].value, minute: parts[1].value, seconds: parts[2].decimal)
            : Laptimes.laptime(Decimal(parts[0].value) * 3600 + Decimal(parts[1].value) * 60 + parts[2].decimal, now: environment.now)
        return (end, make(.laptime, k, end, value: .laptime(laptime)))
    }

    private func pace(_ k: Int, _ parts: [ColonPart]) -> (Int, Token)? {
        var j = k + 3
        guard let slash = token(j), slash.is(.operator, .divisionOperator) else { return nil }
        j += 1
        guard let unitToken = token(j), unitToken.type == .unit, case .unit(let unit)? = unitToken.value,
              [.kilometers, .miles, .meters].contains(unit.identifier), parts[0].value < 24, parts[1].digits == 2, parts[1].value < 60 else { return nil }
        let laptime = Laptime(hour: nil, minute: parts[0].value, seconds: parts[1].decimal)
        guard let clock = environment.resolve(nil, ClockTime(hour: parts[0].value, minute: parts[1].value), zone: nil) else { return nil }
        var children = [make(.datestamp, k, k + 3, subType: .clockstamp, value: .date(clock))]
        children += Array(atoms[(sig[k + 2] + 1)...sig[j]])
        let token = context.source.token(.pace, spanning: children, metadata: TokenMetadata(value: .pace(Pace(laptime: laptime, distanceUnit: unit))))
        return (j + 1, token)
    }

    /// `5:30/km` where the units stage already read `30/km` as a rate: the minutes, the colon and the rate's number form the clock.
    func paceRate(_ k: Int) -> (Int, Token)? {
        guard let minutes = integer(k), minutes.value < 24, isType(k + 1, .colon), glued(k), glued(k + 1), let rate = token(k + 2), rate.type == .rate,
              let seconds = rate.children.first, seconds.is(.number, .decimalNumber), seconds.stringValue.count == 2,
              seconds.stringValue.allSatisfy(\.isASCIIDigit), let value = Int(seconds.stringValue), value < 60,
              let unitToken = rate.children.last, unitToken.type == .unit, case .unit(let unit)? = unitToken.value,
              [.kilometers, .miles, .meters].contains(unit.identifier),
              let clock = environment.resolve(nil, ClockTime(hour: minutes.value, minute: value), zone: nil) else { return nil }
        let stamp = context.source.token(.datestamp, .clockstamp, spanning: [atoms[sig[k]], atoms[sig[k + 1]], seconds], metadata: TokenMetadata(value: .date(clock)))
        let pace = Pace(laptime: Laptime(hour: nil, minute: minutes.value, seconds: Decimal(value)), distanceUnit: unit)
        return (k + 3, context.source.token(.pace, spanning: [stamp] + rate.children.dropFirst(), metadata: TokenMetadata(value: .pace(pace))))
    }

    private struct ColonPart {
        let value: Int
        let digits: Int
        let fraction: Decimal?

        var decimal: Decimal { Decimal(value) + (fraction ?? 0) }
    }

    /// Numbers glued by colons: `1:30:00`, `00:01:00:12`; only the last may have a fraction. Callers tell apart up to four parts,
    /// so the run stops at five: reading it all from every start made a long run quadratic (`30:5:` repeated).
    private func colonRun(_ k: Int) -> [ColonPart]? {
        var parts: [ColonPart] = []
        var j = k
        while parts.count < 5 {
            guard let token = token(j), token.is(.number, .decimalNumber), token.subtokens == nil else { return nil }
            let pieces = token.stringValue.split(separator: ".", omittingEmptySubsequences: false)
            guard pieces[0].allSatisfy(\.isASCIIDigit), !pieces[0].isEmpty, let value = Int(pieces[0]) else { return nil }
            let fraction = pieces.count == 2 ? Decimal(string: "0." + pieces[1], locale: NumberSyntax.posix) : nil
            parts.append(ColonPart(value: value, digits: pieces[0].count, fraction: fraction))
            guard fraction == nil, isType(j + 1, .colon), glued(j), glued(j + 1), integer(j + 2) != nil || self.token(j + 2)?.is(.number, .decimalNumber) == true else { break }
            j += 2
        }
        return parts
    }

    private func unitAfterColon(_ k: Int) -> UnitIdentifier? {
        guard let token = token(k), token.type == .unitExpression, case .unitExpression(let expression)? = token.value else { return nil }
        return expression.unit.identifier
    }

    // MARK: Timespans

    /// Two or more time amounts in a row, each unit smaller than the one before (`1 hour 30 minutes`, `3 months 2 weeks 5 days`,
    /// `3 m 2 s` with a clashing `m` read as minutes) form one timespan; so does `2:30 hours`.
    func compoundTimespan(_ k: Int) -> (Int, Token)? {
        guard isType(k, .unitExpression) || isType(k + 2, .unitExpression) else { return nil }
        return compoundTimespanBody(k)
    }

    @inline(never)
    private func compoundTimespanBody(_ k: Int) -> (Int, Token)? {
        if let hour = integer(k), isType(k + 1, .colon), glued(k), glued(k + 1), let token = token(k + 2), token.type == .unitExpression,
           case .unitExpression(let expression)? = token.value, expression.unit.identifier == .hours, let minutes = token.children.first,
           minutes.stringValue.count == 2, case .decimal(let minute)? = minutes.value {
            let timespan = Timespan(dateComponents: DateComponents(hour: hour.value, minute: NSDecimalNumber(decimal: minute).intValue))
            return (k + 3, make(.timespan, k, k + 3, value: .timespan(timespan)))
        }
        var components = DateComponents()
        var j = k
        var previous: Int?
        var endsPastDecimal = false
        let ranks = Timespans.partOrder
        // A part whose sum overflows its unit adds nothing (`1 year 1.5 months 9223372036854775806 weeks`).
        let accumulate = { (value: Int, unit: Calendar.Component) in
            let (sum, overflow) = (components.value(for: unit) ?? 0).addingReportingOverflow(value)
            components.setValue(overflow ? components.value(for: unit) ?? 0 : sum, for: unit)
        }
        let add = { (spread: DateComponents) in
            for unit in [Calendar.Component.weekOfYear, .day, .hour, .minute, .second, .nanosecond] {
                if let value = spread.value(for: unit) { accumulate(value, unit) }
            }
        }
        while let token = token(j), token.type == .unitExpression, case .unitExpression(let expression)? = token.value,
              let component = Timespans.partComponent(expression.unit.identifier)
                ?? (UnitClash.isMinutes(expression.unit) ? .minute : nil),
              let rank = ranks.firstIndex(of: component), rank > previous ?? -1 {
            previous = rank
            j += 1
            // An amount past Decimal (`1e1631 hour`) is NaN and counts 0; as the last part it undoes the whole compound.
            endsPastDecimal = expression.value.isNaN
            let value = endsPastDecimal ? 0 : expression.value
            // `1 s 500 ms` = 1.5 s: milliseconds are one trip of their seconds from now, spread from weeks to the millisecond
            // (`1 s 1500 ms` = 2.5 s, `1 s 60000 ms` = `minute: 1 second: 1`, `1 s 0.5 ms` = `second: 1`), stopping at the last
            // date with no rest (`1 s 9223372036854775807 ms` = 26.3333M weeks 1 day 8 hours 30 min 1 s).
            if component == .nanosecond {
                add(Timespans.spread(value / 1000, from: .weekOfYear, now: environment.now))
                continue
            }
            // `1 year 1.5 months` = 1 year 6 weeks 3 days 15 hours 43 min 39 s: a part with a fraction spreads from weeks, into
            // larger units too (`30.5 hours 1 minute` = `day: 1 hour: 6 minute: 31`, `7.5 days 1 hour` = `weekOfYear: 1 day: 0 hour: 13`),
            // a workday at 1.4 days (`10.5 workdays 1 hour` = `weekOfYear: 2 day: 0 hour: 17 minute: 48`).
            // So does a workhours part, whole too (`1 week 200 workhours` = `weekOfYear: 2 day: 1 hour: 8`, `2 days 24 workhours` =
            // `day: 3`, so a date plus it stays a date; `4 weeks 0 workhours` = `weekOfYear: 4`).
            if !value.isInteger || expression.unit.identifier == .workhours, !value.isNaN {
                add(Timespans.spread(value * Timespans.seconds(of: component), from: .weekOfYear, now: environment.now))
                continue
            }
            // A part past Int counts 0 (`1e20 hours 1 minute` = 1 min), Int.max none; no weeks are kept (`0 weeks 2 days` = `day: 2`).
            let wholeAmount = value.checkedInt ?? 0
            if component != .weekOfYear || wholeAmount != 0 {
                accumulate(wholeAmount, component)
            }
        }
        guard j - k >= 2, !endsPastDecimal, (lastLoneSignedAmount ?? -1) < j else { return nil }
        let compound = context.source.token(.compoundUnitExpression, spanning: Array(atoms[sig[k]...sig[j - 1]]))
        let token = context.source.token(.timespan, spanning: [compound], metadata: TokenMetadata(value: .timespan(Timespan(dateComponents: components))))
        return (j, token)
    }
}

enum Timespans {
    /// The order a compound's parts take (`1 day 3 hours` is a span, `1 day 3 workdays` two amounts).
    static let partOrder: [Calendar.Component] = [.year, .month, .weekOfYear, .weekday, .day, .hour, .minute, .second, .nanosecond]

    /// An amount after a duration that the dates stage joins into a span with it, so no range takes the duration
    /// (`0 - 1 day 3 hours` = -1 day 3 hours; `0 - 1 day 3 workdays` = 3 workdays).
    static func continues(_ first: UnitExpression, with next: Token?) -> Bool {
        let rank = { (identifier: UnitIdentifier) in partComponent(identifier).flatMap { partOrder.firstIndex(of: $0) } }
        guard let next, next.type == .unitExpression, case .unitExpression(let amount)? = next.value,
              let previous = rank(first.unit.identifier), let following = rank(amount.unit.identifier) else { return false }
        return following > previous
    }

    /// The part of a compound span an amount fills: its calendar component, workdays the workday part, workhours an hour
    /// (`6 months 6 days 8 workhours` = `month: 6 day: 6 hour: 8`), milliseconds nanoseconds.
    static func partComponent(_ identifier: UnitIdentifier) -> Calendar.Component? {
        if let component = component(identifier) { return component }
        switch identifier {
        case .weekdays: return .weekday
        case .workhours: return .hour
        case .milliseconds: return .nanosecond
        default: return nil
        }
    }

    static func component(_ identifier: UnitIdentifier) -> Calendar.Component? {
        switch identifier {
        case .years: .year
        case .months: .month
        case .weeks: .weekOfYear
        case .days: .day
        case .hours: .hour
        case .minutes: .minute
        case .seconds: .second
        default: nil
        }
    }
}
