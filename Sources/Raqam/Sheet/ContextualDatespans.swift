import Foundation

/// With `contextualDatespans`, `12-14` under a date line names days 12 to 14 of that date's month.
extension ParseContext {
    func contextualDatespans(_ tokens: [Token]) -> [Token] {
        guard customization.featureFlags.additionalOptions.contextualDatespans,
              let date = variables[RelativeVariables.arrow]?.contextualDate,
              !hasDates(tokens), !readsMonthDay(tokens) else { return tokens }
        let calendar = customization.calendar
        return rewritingDaySpans(tokens, year: calendar.component(.year, from: date), month: calendar.component(.month, from: date))
    }

    /// A datestamp or datespan anywhere bails, as does a variable holding one (`12-14 + March 3`, `12-14 + line1`).
    private func hasDates(_ tokens: [Token]) -> Bool {
        var pending = tokens
        while let token = pending.popLast() {
            switch token.type {
            case .datestamp, .datespan: return true
            case .variable:
                switch token.variable?.definition ?? variables[token.stringValue]?.definition {
                case .date?, .datespan?: return true
                default: break
                }
            default: break
            }
            pending += token.children
        }
        return false
    }

    /// Beside a duration the dates stage reads a glued month and day as a date (`12-14 + 2 days` = December 16), and that bails even when
    /// it is undone (`12-14 + 1 hour` = -1 hour, `12-14 hotel nights` = -2), day first too (`14-1 in days` = 13 days). Not a month (`13-14
    /// + 1 day`), not plain digits (`012-014`, `twelve-fourteen`), spaced (`12 - 14 + 1 hour`), or a duration inside a rate (`12-14
    /// $100/day`) or a `//` comment (`12-14 // 3 days`) does not; a bracket comment does (`12-14 (3 days)`).
    private func readsMonthDay(_ tokens: [Token]) -> Bool {
        let pairs = tokens.indices.dropLast(2).contains { index in
            guard let a = Self.digits(tokens[index]), let b = Self.digits(tokens[index + 2]),
                  (1...12).contains(a) && (1...31).contains(b) || (1...31).contains(a) && (1...12).contains(b) else { return false }
            let minus = tokens[index + 1]
            return minus.is(.operator, .subtractionOperator) && minus.range.location == tokens[index].range.upperBound
                && tokens[index + 2].range.location == minus.range.upperBound
        }
        return pairs && hasDuration(tokens)
    }

    private static func digits(_ token: Token) -> Int? {
        guard token.type == .number, (1...2).contains(token.stringValue.count), token.stringValue.allSatisfy(\.isASCIIDigit) else { return nil }
        return Int(token.stringValue)
    }

    private func hasDuration(_ tokens: [Token]) -> Bool {
        let list = UnitList.current(customization)
        var pending = tokens
        while let token = pending.popLast() {
            switch token.type {
            case .rate, .trailingComment: continue
            case .unit, .unitExpression:
                if DateScanner.isDuration(token) { return true }
            case .wordComment, .unidentified, .timespanWord, .dateWord:
                if list.unit(token.stringValue.lowercased())?.identifier.unitType == .duration { return true }
            default: break
            }
            pending += token.children
        }
        return false
    }

    /// Runs before brackets and declarations form, so the line is still flat (`sqrt(12-14)`, `x = 12-14`). The glued
    /// template runs over the line before the spaced one (`100 - 12-14` = 98 days). A pair of numbers around the minus is
    /// taken whatever its values; a pair that names no days stays as it was and is not read again (`100-31-3` = 66). A
    /// fraction lends its near number (`12-1/2` = 10 days).
    private func rewritingDaySpans(_ tokens: [Token], year: Int, month: Int) -> [Token] {
        rewritingDaySpans(rewritingDaySpans(tokens, spaced: false, year: year, month: month), spaced: true, year: year, month: month)
    }

    private func rewritingDaySpans(_ tokens: [Token], spaced: Bool, year: Int, month: Int) -> [Token] {
        var output: [Token] = []
        var index = 0
        while index < tokens.count {
            guard let (end, first, second, prefix, suffix) = template(tokens, at: index, spaced: spaced) else {
                output.append(tokens[index])
                index += 1
                continue
            }
            if let a = Self.wholeNumber(first), let b = Self.wholeNumber(second),
               let span = Self.interval(year: year, month: month, from: a, to: b, calendar: customization.calendar, machine: customization.machineCalendar) {
                let inner = [first] + tokens[(index + 1)..<end] + [second]
                output += prefix + [source.token(.datespan, spanning: inner, metadata: TokenMetadata(value: .datespan(span)))] + suffix
            } else {
                output += tokens[index...end]
            }
            index = end + 1
        }
        return output
    }

    /// The templates `12-14` and `12 - 14`: two numbers around a bare `-`, glued or spaced on both sides. A number taking a
    /// percent sign is a percentage (`12-14%` = 10.32; `12-14 % 3` is mod and matches).
    private func template(_ tokens: [Token], at index: Int, spaced: Bool) -> (end: Int, first: Token, second: Token, prefix: [Token], suffix: [Token])? {
        let (first, prefix): (Token, [Token])
        if Self.isNumber(tokens[index]) {
            (first, prefix) = (tokens[index], [])
        } else if let parts = Self.fractionParts(tokens[index]) {
            (first, prefix) = (parts[2], [parts[0], parts[1]])
        } else {
            return nil
        }
        var k = index + 1
        guard k < tokens.count, tokens[k].isWhitespace == spaced else { return nil }
        if spaced { k += 1 }
        guard k < tokens.count, tokens[k].type == .operator, tokens[k].stringValue == "-", variables["-"] == nil else { return nil }
        k += 1
        if spaced {
            guard k < tokens.count, tokens[k].isWhitespace else { return nil }
            k += 1
        }
        guard k < tokens.count else { return nil }
        if Self.isNumber(tokens[k]) {
            guard !takesPercent(tokens, after: k) else { return nil }
            return (k, first, tokens[k], prefix, [])
        }
        guard let parts = Self.fractionParts(tokens[k]) else { return nil }
        return (k, first, parts[0], prefix, [parts[1], parts[2]])
    }

    private static func isNumber(_ token: Token) -> Bool {
        token.type == .number || token.type == .numberWord
    }

    /// A glued `n/m` the fractions stage already formed.
    private static func fractionParts(_ token: Token) -> [Token]? {
        let parts = token.children
        guard token.type == .fraction, parts.count == 3, isNumber(parts[0]), parts[1].is(.operator, .divisionOperator), isNumber(parts[2]) else { return nil }
        return parts
    }

    private func takesPercent(_ tokens: [Token], after index: Int) -> Bool {
        let rest = tokens[(index + 1)...].drop { $0.isWhitespace }
        guard let sign = rest.first else { return false }
        if sign.type == .percentageWord { return true }
        guard sign.type == .percentageSymbol else { return false }
        guard let next = rest.dropFirst().first(where: { !$0.isWhitespace }) else { return true }
        return ![.number, .numberWord, .variable, .numberCluster, .bracket].contains(next.type)
    }

    private static func wholeNumber(_ token: Token) -> Int? {
        let value: Decimal
        switch token.value {
        case .decimal(let decimal)?, .scientificNotation(let decimal)?: value = decimal
        case .hex(let raw)?, .binary(let raw)?, .octal(let raw)?: value = Decimal(raw)
        default: return nil
        }
        var rounded = Decimal()
        var copy = value
        NSDecimalRound(&rounded, &copy, 0, .plain)
        guard rounded == value, value >= -1000, value <= 1000 else { return nil }
        return NSDecimalNumber(decimal: value).intValue
    }

    /// Day A of the month to day B, in the next month when B is before A. The dates come from the customization's calendar and each day is
    /// checked in the current calendar, so only calendars whose days follow the Gregorian ones keep a span (Buddhist, Japanese; not
    /// Islamic, Persian, Hebrew). February 29 never passes, even in a leap year (`28-29` under `February 2028` = -1).
    static func interval(year: Int, month: Int, from first: Int, to last: Int, calendar: Calendar, machine: Calendar) -> Datespan? {
        var endMonth = month + (last < first ? 1 : 0)
        var endYear = year
        if endMonth > 12 {
            endMonth = 1
            endYear += 1
        }
        guard (1...31).contains(first), !(month == 2 && first == 29), !(endMonth == 2 && last == 29),
              let start = day(year: year, month: month, day: first, calendar: calendar, machine: machine),
              let end = day(year: endYear, month: endMonth, day: last, calendar: calendar, machine: machine) else { return nil }
        return Datespan(startDate: start, endDate: end, type: .dateInterval, subtype: .notSpecified, preferredFormattingType: .rangeWithDays)
    }

    private static func day(year: Int, month: Int, day: Int, calendar: Calendar, machine: Calendar) -> Date? {
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 0)), machine.component(.day, from: date) == day else { return nil }
        return date
    }
}
