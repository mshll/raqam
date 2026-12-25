import Foundation

/// A recognised run of atoms: the date and clock it names and how its atoms are typed inside the new token.
struct DateRun {
    var start: Int
    var end: Int
    var core: DateCore?
    var clock: ClockTime?
    // Boxed: `TimeZone` has no size fixed at compile time, so a run that held one inline made each scanner function keeping a
    // run size its stack frame at run time (`___chkstk_darwin` and metadata calls on every call).
    private var zoneBox: ZoneBox?
    var retyped: Retyped = [:]
    var phrases: [(start: Int, end: Int, type: TokenType)] = []
    var converter: (start: Int, end: Int)?
    /// The year after a clock's quarter (`3pm Q1 2025` = March 18, 2025 at 3:00 PM).
    var quarterYear: Int?

    init(start: Int, end: Int, core: DateCore? = nil, clock: ClockTime? = nil) {
        self.start = start
        self.end = end
        self.core = core
        self.clock = clock
    }

    var zone: TimeZone? {
        get { zoneBox?.zone }
        set { zoneBox = newValue.map(ZoneBox.init) }
    }

    var hasZone: Bool { zoneBox != nil }

    mutating func takeZone(of other: DateRun) {
        zoneBox = other.zoneBox
    }

    mutating func absorb(_ other: DateRun) {
        end = other.end
        core = core ?? other.core
        clock = clock ?? other.clock
        zoneBox = zoneBox ?? other.zoneBox
        retyped.merge(other.retyped)
        phrases += other.phrases
    }
}

/// The tokens some significant tokens of a run become. A run retypes one to three, so a list costs less than a dictionary.
struct Retyped: ExpressibleByDictionaryLiteral {
    private var entries: [(k: Int, tokens: [Token])] = []

    init(dictionaryLiteral elements: (Int, [Token])...) {
        for (k, tokens) in elements { self[k] = tokens }
    }

    subscript(k: Int) -> [Token]? {
        get { entries.first { $0.k == k }?.tokens }
        set {
            let index = entries.firstIndex { $0.k == k }
            if let index { entries.remove(at: index) }
            if let newValue { entries.append((k, newValue)) }
        }
    }

    /// Where both retype a token, `other` wins.
    mutating func merge(_ other: Retyped) {
        if entries.isEmpty { entries = other.entries } else { for (k, tokens) in other.entries { self[k] = tokens } }
    }

    func merging(_ other: Retyped) -> Retyped {
        var merged = self
        merged.merge(other)
        return merged
    }
}

private final class ZoneBox {
    let zone: TimeZone

    init(_ zone: TimeZone) {
        self.zone = zone
    }
}

extension DateScanner {
    func match(_ k: Int) -> (Int, Reading)? {
        guard readsCalendar else { return (laptime(k) ?? compoundTimespan(k) ?? colonTimespan(k)).map { ($0, .token($1)) } }
        if let (end, token) = zoneForm(k) { return (end, .token(token)) }
        // A day range before a month takes the ISO date's month and day (`2025-03-05 March` = 2025 - 2 days, `2024-02-29 Feb` stays the date).
        if integer(k)?.digits == 4, isType(k + 1, .operator, .subtractionOperator), dayRange(k + 2) != nil { return nil }
        if let (end, token) = beforeStamp(k) ?? impossibleDate(k, from: k) { return (end, .token(token)) }
        if let found = stamp(k) {
            // Only a minus or `to` after the date takes a number, and then reads the date's token.
            guard isType(found.0, .operator) || isType(found.0, .converterSymbol) else { return found }
            let date = (found.0, built(found.1))
            if endsClockPair(k, date) { return found }
            let (end, token) = (dateRun(k).map(isSteppedBack) == true ? nil : minusNumber(date)) ?? toNumber(date) ?? date
            return (end, .token(token))
        }
        if let (end, token) = impossibleClockDate(k) ?? longClock(k) ?? (word(k) != nil ? zoneTarget(k) : nil) { return (end, .token(token)) }
        return nil
    }

    private func zoneForm(_ k: Int) -> (Int, Token)? {
        if let found = template(k) { return found }
        if let found = loneZoneTime(k) { return found }
        if isType(k - 1, .converterSymbol), let found = zoneTarget(k) { return found }
        return zoneTimeAfterDate(k)
    }

    /// The forms tried before a plain date or clock.
    private func beforeStamp(_ k: Int) -> (Int, Token)? {
        if let found = iso8601(k) { return found }
        if let found = quarterPair(k) ?? quarterClock(k) ?? quarter(k) { return found }
        if let clock = secondsClock(k), let found = datedClock(clock) { return found }
        if let found = clockAfterNow(k) { return found }
        if let found = timeAfterT(k) ?? laptime(k) ?? paceRate(k) { return found }
        if let found = compoundTimespan(k) { return found }
        if let found = dayRange(k) ?? clockRange(k) { return found }
        if isAfterNonMoneyAmount(k), let found = longClock(k) { return found }
        if isMonthYearWithoutDay(k) { return (k + 1, retyped(k, .wordComment)) }
        return nil
    }

    // Out of line, as `dayRange(after:)`.
    @inline(never)
    private func datedClock(_ clock: DateRun) -> (Int, Token)? {
        // `1:59:59 Tuesday 20 March`: a weekday before a date is a word. A day with its own clock after it takes that one, and
        // the seconds clock stays a clock time (`07:13:44 on March 30 2026 PDT` = 7:13:44 AM, then March 30 at 8:26 PM). `at`
        // links as `on` does (`08:05:09 at tomorrow`).
        if case let on = isType(clock.end, .prepositionWord, .prepositionWordOn) || isType(clock.end, .prepositionWord, .prepositionWordAt),
           let core = coreRun(on || weekday(clock.end) != nil && coreRun(clock.end) == nil ? clock.end + 1 : clock.end),
           Self.takesSeconds(core.core) || on && Self.isWeekday(core.core), var run = Optional(clock) {
            // The day's own clock is the one the date grammar gives it (`13:13:13 at next week at 6pm`). A slash date right after the clock
            // is an `h:mm` and a fraction (`08:05:09 11/3/27 6pm`), and takes no seconds clock even across `on`.
            let slash = isType(core.start + 1, .operator, .divisionOperator)
            if let own = dateRun(core.start)?.clock, !slash || on && own.second == nil {
                if let stamp = environment.resolve(nil, clock.clock, zone: nil) { return (clock.end, token(.datestamp, .clockstamp, clock, value: .date(stamp))) }
            } else {
                run.absorb(core)
                run = zoned(run, zoneTime: true)
                takeConverter(&run)
                if let stamp = environment.resolve(run.core, run.clock, zone: run.zone) { return (run.end, token(.datestamp, Self.subType(run, stamp), run, value: .date(stamp))) }
            }
        }
        return nil
    }

    /// `March 4 to 10`, `March 4-10`, `4-10 March`: days of one month as a datespan, end day exclusive. With `-` a comma year
    /// after the end day is the range's when the day has none (`March 3-4, 2024`).
    private func dayRange(_ k: Int) -> (Int, Token)? {
        if let run = calendarDate(k), let found = dayRange(after: run) { return found }
        // A numeric date with a year is no day range (`03-04-26 + 1 day` = March 5).
        // An ISO date ends no day range (`1 - 2026-03-01T00:00:00Z` is none).
        guard let first = integer(k), first.digits <= 2, isRangeSeparator(k + 1), (numericDate(k)?.end ?? k) <= k + 3, iso8601(k + 2) == nil else { return nil }
        return dayRange(k, before: first)
    }

    /// The number at `k` is the start of a date or a mixed fraction, not the end day of a range (`March 4 to 25 December`, `March 4 to 12/25/2024`,
    /// `March 4 to 12 1/2`). A numeric date without a year is not read there (`March 4 to 12/25` divides the range by 25).
    private func startsLongerValue(_ k: Int) -> Bool {
        isMixedFraction(k) || (dateRun(k)?.end ?? k) > k + 1 && numericDate(k)?.end != k + 3
    }

    private func isMixedFraction(_ k: Int) -> Bool {
        isType(k + 1, .number) && isType(k + 2, .operator, .divisionOperator) && isType(k + 3, .number)
    }

    // The bodies hold values of types without a fixed size (`Calendar`, `Datestamp`); kept out of line, the early returns
    // above size no stack frame at run time.
    @inline(never)
    private func dayRange(after run: DateRun) -> (Int, Token)? {
        if run.clock == nil, case .calendar(let year, let month, let day?, nil)? = run.core, isRangeSeparator(run.end), !isSteppedBack(run),
           let last = integer(run.end + 1), last.digits <= 2, last.value > day, month != 2 || last.value != 29, !isClockStart(run.end + 1), !isType(run.end + 2, .unit),
           !isType(run.end + 2, .percentageSymbol), !startsLongerValue(run.end + 1), case let commaYear = isType(run.end, .operator, .subtractionOperator) ? commaYear(run.end + 2) : nil,
           let span = daySpan(year: commaYear ?? year, month: month, from: day, to: last.value), let core = run.core, let stamp = environment.resolve(core) {
            let date = token(.datestamp, .notSpecified, run, value: .date(stamp))
            let end = commaYear == nil ? run.end + 2 : run.end + 4
            let rest = atoms[(sig[run.end - 1] + 1)...sig[end - 1]].map { [.number, .operator].contains($0.type) || $0.isWhitespace || context.preservesAllTokenTypes ? $0 : $0.retyped(.wordComment, .notSpecified, keepChildren: false) }
            return (end, context.source.token(.datespan, spanning: [date] + rest, metadata: TokenMetadata(value: .datespan(span))))
        }
        return nil
    }

    @inline(never)
    private func dayRange(_ k: Int, before first: (value: Int, digits: Int)) -> (Int, Token)? {
        guard var run = numericDate(k + 2) ?? calendarDateBody(k + 2), run.start == k + 2,
              case .calendar(let year, let month, let day?, nil)? = run.core, first.value >= 1 else { return nil }
        // A dated day to itself is no time (`3-3 March 2024` = 0 months); not on February 29 (`29-29 Feb 2024` = 29).
        let isEmpty = first.value == day && year != nil && isType(k + 1, .operator, .subtractionOperator) && (month != 2 || day != 29)
        let span = first.value < day ? daySpan(year: year, month: month, from: first.value, to: day)
            : first.value == day ? yearSpan(k, year: year, month: month, day: day) : previousMonthSpan(k, year: year, month: month, from: first.value, to: day)
        var value: EvaluationResult
        if isEmpty {
            value = .unitExpression(UnitExpression.with(unit: .months, and: 0))
        } else if let span {
            value = .datespan(span)
        } else {
            return nil
        }
        // A clock after the day runs the range at that time (`3-5 March 3pm` = 2 days, 3:00 PM to 3:00 PM; `3-3 March 2024 3pm`
        // = 0 months).
        if first.value < day || isEmpty, let clock = clockRun(run.end), clock.core == nil, !clock.hasZone, let time = clock.clock, coreRun(clock.end) == nil {
            let resolved = year ?? environment.today.year!
            if let start = environment.date(year: resolved, month: month, day: first.value, hour: time.hour, minute: time.minute),
               let end = environment.date(year: resolved, month: month, day: day, hour: time.hour, minute: time.minute) {
                run.absorb(clock)
                if !isEmpty { value = .datespan(Datespan(startDate: start, endDate: end, type: .dateInterval, subtype: .notSpecified, preferredFormattingType: .rangeWithDays)) }
            }
        }
        let pieces = atoms[sig[k]...sig[k + 1]].map { [.number, .operator].contains($0.type) || $0.isWhitespace ? $0 : $0.retyped(.wordComment, .notSpecified, keepChildren: false) }
        let tail = token(.datestamp, .notSpecified, run, value: environment.resolve(run.core, run.clock, zone: nil).map { .date($0) } ?? .none)
        let between = Array(atoms[(sig[k + 1] + 1)..<sig[k + 2]])
        return (run.end, context.source.token(.datespan, spanning: pieces + between + [tail], metadata: TokenMetadata(value: value)))
    }

    /// `now UTC time`, `March 5 UTC time`: right after a date without a zone, a zone and `time` are one zone token, not the time
    /// there; it ends a word (`9am EST UTC time` is the time in UTC).
    private func zoneTimeAfterDate(_ k: Int) -> (Int, Token)? {
        guard hasTimeWord, k > 0, let last = lastDate(endingAt: k - 1), last.type == .datestamp || last.type == .datespan, !last.hasZone else { return nil }
        return zoneTime(k)
    }

    @inline(never)
    private func zoneTime(_ k: Int) -> (Int, Token)? {
        guard let run = placeZone(k) ?? zone(k), let zone = run.zone, isType(run.end, .dateWord, .dateWordTime) else { return nil }
        var token = context.source.token(.timezone, spanning: Array(atoms[sig[k]...sig[run.end]]), keepChildren: false)
        token.metadata = TokenMetadata(timeZone: zone)
        return (run.end + 1, token)
    }

    /// `Central time` or `Eastern Time` alone on a line is now in that zone.
    private func loneZoneTime(_ k: Int) -> (Int, Token)? {
        k == 0 && sig.count <= 2 ? loneZoneTime() : nil
    }

    @inline(never)
    private func loneZoneTime() -> (Int, Token)? {
        guard let parts = sig.count == 2 ? [word(0), word(1)].compactMap({ $0 }) : sig.count == 1 ? word(0)?.split(separator: " ").map(String.init) : nil,
              parts.count == 2, let zone = TimeZones.named(parts[0], followedBy: parts[1], options: context.customization.featureFlags.timeZoneParsingOptions),
              zone.words == 2 else { return nil }
        return (sig.count, make(.datestamp, 0, sig.count, value: .date(environment.stamp(environment.now, .now, zone: zone.zone))))
    }

    /// `2 - 5pm` = 3 hours, `9 - 5pm` = 8 hours, `3pm - 5pm`: an hour or clock before `-` or `to` and a later clock form a time
    /// range. A start under 12 without am or pm takes the end's pm when that is still before it (`0 - 5pm` and `midnight - 5pm`
    /// start at noon, `2 - 17:00` at 2:00); a start at or after the end forms nothing (`10 - 2am`, `5pm - 3pm`).
    private func clockRange(_ k: Int) -> (Int, Token)? {
        var start: ClockTime
        var startMeridiem = false
        var separator: Int
        var startRun: DateRun?
        if let hour = integer(k).flatMap({ $0.digits <= 2 && !isClockStart(k) ? $0.value : nil }) ?? spelledHour(k), hour < 24 {
            // A negated hour other than 0, and 0 before `to`, start nothing (`-2 - 5pm Tokyo` = -2, `0 to 5am` = 0; `10 -2 - 5pm Tokyo` = 4 hours,
            // `-0 - 5pm Tokyo` = -8 hours).
            let negated = isType(k - 1, .operator, .subtractionOperator) && !(token(k - 2).map { ParseContext.operandTypes.contains($0.type) } ?? false)
            guard token(k)?.type == .numberWord || !negated || hour == 0, hour > 0 || !isType(k + 1, .converterSymbol, .converterSymbolTo) else { return nil }
            start = ClockTime(hour: hour, minute: 0)
            separator = k + 1
        } else if let run = clockRun(k), run.core == nil, !run.hasZone, let clock = run.clock, clock.second == nil,
                  // Two clocks across `to` are an interval function, no range (`9am to 11:30`).
                  !isType(run.end, .converterSymbol, .converterSymbolTo) {
            start = clock
            startMeridiem = (run.start..<run.end).contains { meridiem($0) != nil }
            separator = run.end
            startRun = run
        } else {
            return nil
        }
        guard isRangeSeparator(separator) else { return nil }
        return clockRange(k, from: start, meridiem: startMeridiem, separator: separator, startRun: startRun)
    }

    /// A spelled whole number as an hour before a minus (`three - 5pm` = 2 hours; `three to 5pm` = 5:00 PM).
    private func spelledHour(_ k: Int) -> Int? {
        guard let token = token(k), token.type == .numberWord, case .decimal(let value)? = token.value, value.isInteger, (value * 3600).checkedInt != nil,
              isType(k + 1, .operator, .subtractionOperator) else { return nil }
        return value.checkedInt
    }

    @inline(never)
    private func clockRange(_ k: Int, from start: ClockTime, meridiem startMeridiem: Bool, separator: Int, startRun: DateRun?) -> (Int, Token)? {
        var start = start
        guard var end = clockRun(separator + 1), end.core == nil, let finish = end.clock, coreRun(end.end) == nil else { return nil }
        // `2 - 5pm in Tokyo` = `2 - 5pm Tokyo`.
        takeConverter(&end)
        guard let last = environment.resolve(nil, finish, zone: end.zone) else { return nil }
        let endsPM = (end.start..<end.end).contains { meridiem($0) == true }
        let begin: Date
        if startRun == nil, end.zone != nil {
            // An hour before a zoned clock starts on the end's day, by the calendar's clock (`2 - 5pm Tokyo` = 2:00 to 8:00 in UTC,
            // `2 - 5am Tokyo` = 2:00 to 20:00 the day before); after `to` it takes pm against the written end (`2 to 5pm Tokyo` = 2).
            let calendar = environment.calendar
            let wall = calendar.dateComponents([.hour, .minute], from: last.date)
            let endMinutes = (wall.hour ?? 0) * 60 + (wall.minute ?? 0)
            let pmLimit = isType(separator, .converterSymbol, .converterSymbolTo) ? finish.hour * 60 + finish.minute : endMinutes
            if !startMeridiem, start.hour < 12, endsPM, (start.hour + 12) * 60 + start.minute < pmLimit { start.hour += 12 }
            guard start.hour * 60 + start.minute < endMinutes,
                  let date = calendar.date(bySettingHour: start.hour, minute: start.minute, second: 0, of: last.date), date < last.date else { return nil }
            begin = date
        } else {
            // Otherwise the end counts in minutes from the start of today by the calendar's clock, below 0 or past a day for a
            // zoned end (`2:30 - 5pm Tokyo` = 2:30 to 8:00 in UTC, `2:30 - 5:30pm PST` = 14:30 to 0:30 the next day; `9am - 5pm
            // Tokyo` is no range).
            let endMinutes: Int
            if end.zone == nil {
                endMinutes = finish.hour * 60 + finish.minute
            } else {
                guard let day = environment.resolve(nil, ClockTime(hour: 0, minute: 0), zone: nil),
                      let elapsed = environment.calendar.dateComponents([.minute], from: day.date, to: last.date).minute else { return nil }
                endMinutes = elapsed
            }
            if !startMeridiem, start.hour < 12, endsPM, (start.hour + 12) * 60 + start.minute < endMinutes { start.hour += 12 }
            guard start.hour * 60 + start.minute < endMinutes, let first = environment.resolve(nil, start, zone: nil), first.date < last.date else { return nil }
            begin = first.date
        }
        let interval = Intervals.timespan(begin, last.date, calendar: environment.calendar)
        // A clock start keeps its token (`9am - 11:30`); `to` is a word unless parsed types are preserved (`2 to 5pm`).
        let opening = startRun.flatMap { run in environment.resolve(nil, run.clock, zone: nil).map { [token(.datestamp, .clockstamp, run, value: .date($0))] } }
        let separatorAtoms = opening == nil ? atoms[sig[k]...sig[separator]] : atoms[(sig[separator - 1] + 1)...sig[separator]]
        let kept: [TokenType] = context.preservesAllTokenTypes ? [.number, .operator, .converterSymbol] : [.number, .operator]
        let head = (opening ?? []) + separatorAtoms.map {
            kept.contains($0.type) || $0.isWhitespace ? $0 : $0.type == .numberWord ? $0.retyped(.number) : $0.retyped(.wordComment, .notSpecified, keepChildren: false)
        }
        let between = Array(atoms[(sig[separator] + 1)..<sig[separator + 1]])
        let tail = token(.datestamp, .clockstamp, end, value: .date(last))
        return (end.end, context.source.token(.datespan, spanning: head + between + [tail], metadata: TokenMetadata(value: interval)))
    }

    /// `5pm - 3`, `March 4 - 10`: a stamp, a minus and a number form a datespan holding the interval to that hour or day ; without one, or
    /// past Int32 (`5pm - 2147483648`), the minus is left to evaluation (`5pm - 12` = 5:00 AM). Past Int a clock reads hour 0 (`5pm - 1e40`
    /// = 7 hours).
    private static let calendarDays: Set<Datestamp.DatestampType> = [
        .dayAndMonth, .dayMonthYear, .dayAndMonthAndWeekday, .dayMonthYearAndWeekday, .dayMonthYearWithClockTimeDownToMinutes,
        .dayMonthYearWithClockTimeDownToSeconds, .dayMonthYearWithClockTimeDownToSubSeconds,
    ]

    /// A year from 1900 to 2100 after a comma is part of the span and makes a calendar day that day of that year, its clock
    /// dropped (`March 3-3, 2024` = 0 months, `March 3 2023 3pm - 4, 2024` = March 3 to 4, 2024); a clock keeps its day
    /// (`5pm - 3, 2024` = 10 hours).
    private func minusNumber(_ found: (Int, Token)) -> (Int, Token)? {
        let (end, date) = found
        guard isType(end, .operator, .subtractionOperator), case .date(var stamp)? = date.value, let number = token(end + 1),
              number.is(.number, .decimalNumber) || number.type == .numberWord,
              let value = Self.written(number),
              value.checkedInt == nil ? stamp.type == .clockTime && !isOffsetSign(end, after: date) : value >= 0 && value <= Decimal(Int32.max),
              !isClockStart(end + 1), !isType(end + 2, .percentageSymbol),
              !(glued(end + 1) && isType(end + 2, .operator, .multiplicationOperator)), !isType(end + 2, .unit), !isMixedFraction(end + 1), dateRun(end + 1) == nil,
              // An ISO date's year is no number to take (`5:30 - 2026-03-01T00:00:00Z` is 5:30 less the ISO date).
              iso8601(end + 1) == nil else { return nil }
        var last = end + 1
        if let year = commaYear(end + 2) {
            last = end + 3
            if Self.calendarDays.contains(stamp.type) {
                let parts = environment.calendar(in: stamp.timezone).dateComponents([.month, .day], from: stamp.date)
                guard let month = parts.month, let day = parts.day, let dated = environment.date(year: year, month: month, day: day, hour: 12) else { return nil }
                stamp = environment.stamp(dated, .dayMonthYear, zone: stamp.timezone)
            }
        }
        guard let interval = DateArithmetic.interval(stamp, minus: value.checkedInt == nil ? 0 : value) else { return nil }
        let rest = atoms[(sig[end - 1] + 1)...sig[last]].map { $0.type == .comma ? $0.retyped(.wordComment, .notSpecified, keepChildren: false) : $0 }
        return (last + 1, context.source.token(.datespan, spanning: [date] + rest, metadata: TokenMetadata(value: interval)))
    }

    /// `March 4 2024 - 1` = March 3, 2024, `March 4 2024 - 10` = February 23, 2024: a day written with its year steps back by the
    /// number after a minus with a space on both sides, unless a comma year follows. `March 4 - 10`, `March 4 2024-10`,
    /// `March 4 2024 to 10` and `March 3 2023 - 4, 2024` are ranges.
    private func isSteppedBack(_ date: DateRun) -> Bool {
        let end = date.end
        return date.yearOfCore != nil && date.dayOfCore != nil && isType(end, .operator, .subtractionOperator) && !glued(end - 1) && !glued(end)
            && commaYear(end + 2) == nil
    }

    /// A minus glued to `utc` or `gmt` signs an offset (`3pm gmt-1e20`), not a subtraction.
    private func isOffsetSign(_ k: Int, after date: Token) -> Bool {
        glued(k - 1) && ["utc", "gmt"].contains(date.children.last?.stringValue.lowercased() ?? "")
    }

    /// A number's value, NaN for one past Decimal (`1e1631`).
    private static func written(_ number: Token) -> Decimal? {
        switch number.value {
        case .decimal(let value)?: value
        case .error(.Infinity)?: .nan
        default: nil
        }
    }

    /// `, 2024` after a stamp less a day: a year from 1900 to 2100.
    private func commaYear(_ k: Int) -> Int? {
        guard isType(k, .comma), let year = integer(k + 1), year.digits == 4, (1900...2100).contains(year.value) else { return nil }
        return year.value
    }

    /// `today to 23`, `noon to 23`, `March to 23`: a stamp, `to` and a later day of its month form a datespan holding the interval to it.
    private func toNumber(_ found: (Int, Token)) -> (Int, Token)? {
        let (end, date) = found
        guard isType(end, .converterSymbol, .converterSymbolTo) || isType(end, .operator, .reverseSubtractionOperator), case .date(let stamp)? = date.value, stamp.type != .nakedYear,
              let number = token(end + 1), number.is(.number, .decimalNumber), case .decimal(let value)? = number.value, value >= 1, value < 32, !isType(end + 2, .percentageSymbol),
              !(glued(end + 1) && isType(end + 2, .operator, .multiplicationOperator)), !isType(end + 2, .unit), !isMixedFraction(end + 1), dateRun(end + 1) == nil, laptime(end + 1) == nil,
              let interval = Intervals.untilDayOfMonth(stamp, day: Int(NSDecimalNumber(decimal: value).doubleValue.rounded())) else { return nil }
        let rest = atoms[(sig[end - 1] + 1)...sig[end + 1]].map { !context.preservesAllTokenTypes && ($0.is(.converterSymbol, .converterSymbolTo) || $0.is(.operator, .reverseSubtractionOperator)) ? $0.retyped(.wordComment, .notSpecified, keepChildren: false) : $0 }
        let children = context.preservesAllTokenTypes ? [date] + rest : WeakDates.demoted([date] + rest)
        return (end + 2, context.source.token(.datespan, spanning: children, metadata: TokenMetadata(value: interval)))
    }

    /// The second of two clocks that form no range keeps its operator free: `9pm - 5pm - 1` = 1, `9pm - noon to 23` = 23, while
    /// `today 9pm - 5pm - 1` subtracts from the clock first (= 1:00 PM).
    private func endsClockPair(_ k: Int, _ found: (Int, Token)) -> Bool {
        guard found.1.subType == .clockstamp, isType(k - 1, .operator, .subtractionOperator) else { return false }
        let before = (max(0, k - 7)..<max(0, k - 1)).firstMap { start in dateRun(start).flatMap { $0.end == k - 1 ? $0 : nil } }
        return before.map { $0.core == nil && $0.clock != nil } ?? false
    }

    private func isRangeSeparator(_ k: Int) -> Bool {
        isType(k, .converterSymbol, .converterSymbolTo) || isType(k, .operator, .subtractionOperator)
    }

    /// `12 - March 10` starts on February 12; never across a year (`12 - Jan 10` stays arithmetic), on February 29, or after `to`.
    private func previousMonthSpan(_ k: Int, year: Int?, month: Int, from first: Int, to last: Int) -> Datespan? {
        let year = year ?? environment.today.year!
        guard isType(k + 1, .operator, .subtractionOperator), month > 1, month != 3 || first != 29, environment.isValid(year: year, month: month - 1, day: first),
              let start = rangeEnd(year: year, month: month - 1, day: first), let end = rangeEnd(year: year, month: month, day: last) else { return nil }
        return Datespan(startDate: start, endDate: end, type: .dateInterval, subtype: .notSpecified, preferredFormattingType: .rangeWithDays)
    }

    /// `3-3 March` = 1 year: a range from a day to itself runs to that day next year; not after `to` (`3 to 3 March` = 3) or with
    /// a year (`3-3 March 2024`).
    private func yearSpan(_ k: Int, year: Int?, month: Int, day: Int) -> Datespan? {
        guard isType(k + 1, .operator, .subtractionOperator), year == nil, let year = environment.today.year, environment.isValid(year: year, month: month, day: day),
              environment.isValid(year: year + 1, month: month, day: day), let start = rangeEnd(year: year, month: month, day: day), let end = rangeEnd(year: year + 1, month: month, day: day) else { return nil }
        return Datespan(startDate: start, endDate: end, type: .dateInterval, subtype: .notSpecified, preferredFormattingType: .rangeWithDays)
    }

    /// A day range end: the day at noon in the calendar zone, taken to its start of day on the machine, then to noon when ranges default to
    /// noon (`March 4 - 10`: 12:00 to 12:00).
    private func rangeEnd(year: Int, month: Int, day: Int) -> Date? {
        guard let date = environment.date(year: year, month: month, day: day, hour: 12) else { return nil }
        let machine = environment.machineCalendar, start = machine.startOfDay(for: date)
        return environment.options.defaultTimeForDateRange == .noon ? machine.date(bySettingHour: 12, minute: 0, second: 0, of: start) : start
    }

    private func daySpan(year: Int?, month: Int, from first: Int, to last: Int) -> Datespan? {
        let year = year ?? environment.today.year!
        guard environment.isValid(year: year, month: month, day: last), let start = rangeEnd(year: year, month: month, day: first),
              let end = rangeEnd(year: year, month: month, day: last) else { return nil }
        return Datespan(startDate: start, endDate: end, type: .dateInterval, subtype: .notSpecified, preferredFormattingType: .rangeWithDays)
    }

    private func stamp(_ k: Int) -> (Int, Reading)? {
        guard let run = zoneFirstClock(k) ?? dateRun(k) else { return nil }
        return stamp(k, run)
    }

    @inline(never)
    private func stamp(_ k: Int, _ run: DateRun) -> (Int, Reading)? {
        var run = run
        let quartered = takesQuarter(run) && takeQuarterWord(&run)
        // A weekday before a clock that takes a quarter is a date (`Monday 3pm Q1` = [Monday] [3pm Q1]).
        let beforeQuarterClock = clockRun(run.end).map { clockQuarterStart($0.end) != nil } ?? false
        if case .weekday? = run.core, run.clock == nil, !quartered, !beforeQuarterClock, !isLoneWeekday(k) {
            return (k + 1, .token(retyped(k, .dateWord, .dateWordDayOfWeek)))
        }
        // A bare month right before a quarter it does not take is a date word (`March Q1`, `today March Q1` = [March] [Q1]).
        if case .month? = run.core, run.clock == nil, !quartered, let quarter = quarterWord(run.end), quarterWord(quarter) == nil { return (run.end, .token(retyped(k, .dateWord, .dateWordMonthOfYear))) }
        guard var stamp = environment.resolve(run.core, run.clock, zone: run.zone) else { return nil }
        if run.core == nil, !run.hasZone, run.end == run.start + 3, isType(run.start + 1, .colon), let clock = run.clock {
            stamp.writtenTime = TimeInterval(clock.hour * 3600 + clock.minute * 60)
        }
        if quartered { stamp = written(stamp, run) }
        // A bare month with its quarter is a quarter stamp on its first day (`3000 March Q2 + 1 day` = March 2; seeking,
        // `March Q1` = March 1).
        if quartered, run.clock == nil, case .month(let month)? = run.core, let year = environment.today.year, let first = environment.date(year: year, month: month, day: 1) {
            stamp = environment.stamp(first, .quarter, zone: stamp.timezone)
        }
        if run.core == nil, let year = run.quarterYear {
            let calendar = environment.calendar(in: stamp.timezone)
            var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: stamp.date)
            parts.year = year
            if let date = calendar.date(from: parts) { stamp = environment.stamp(date, stamp.type, zone: stamp.timezone) }
        }
        return (run.end, reading(Self.subType(run, stamp), run, stamp))
    }

    /// A weekday at an hour past 23 resolves to a clock time (`next monday at 25:47:21`), and its token is a clockstamp too.
    private static func subType(_ run: DateRun, _ stamp: Datestamp) -> TokenSubType {
        run.core == nil || isWeekday(run.core) && stamp.type == .clockTime || run.clock != nil && isMonthOnly(run.core) ? .clockstamp : .notSpecified
    }

    /// `today Q1`, `Monday Q1`, `now Q1`, `next week Q1`: a quarter after a relative day, a weekday or a week or month away is
    /// a word inside it, as before it (`Q1 today`).
    private var seeksDate: Bool { context.customization.featureFlags.dateParsingOptions.seeksDate }

    private func takesQuarter(_ run: DateRun) -> Bool {
        guard !run.hasZone, run.converter == nil else { return false }
        // A clock on a bare month takes the quarter right after it (`3pm April Q1` = April 18 at 3:00 PM).
        guard run.clock == nil else {
            if case .month? = run.core { return quarterWord(run.end) != nil }
            return false
        }
        switch run.core {
        case .relative(let type)?: return [.now, .today, .tomorrow, .yesterday].contains(type)
        case .weekday?: return true
        case .period(let component, _)?: return component != .year
        // A calendar day or month (`March 4 Q1`, `4 March Q1`, `2024 March Q1`, `March 2024 Q1` keep the date); a bare month
        // only after a number that is no day, a day with a month or a quarter (`3000 March Q1` = [3000] [March Q1], `4 March
        // March Q1` = [4 March] [March Q1], `Q2 March Q1`; `March Q1`, `foo March Q1`, `March March Q1` stay apart), or when
        // seeking a date (`March Q1`, `March foo Q1` = March 1).
        case .calendar?: return true
        case .month?:
            guard seeksDate || quarterWord(run.end) != nil else { return false }
            return isType(run.start - 1, .number) || quarterWord(run.start - 1) == run.start || seeksDate
                || followsDate(run.start) && lastDate(endingAt: run.start - 1)?.isNakedMonth != true
        default: return false
        }
    }

    /// One word may stand between (`today until Q1` = March 18), after a weekday only a preposition (`Monday of Q1` is Q1).
    private func takeQuarterWord(_ run: inout DateRun) -> Bool {
        var start = run.end
        if case .month? = run.core {
            // Seeking a date, a word between a bare month and its quarter is a word inside (`March foo Q1`; `March foo bar Q1`
            // and `March Monday Q1` stay apart).
            if seeksDate, run.clock == nil, let found = quarterStart(run.end) { start = found }
        } else if case .weekday? = run.core {
            if quarterWord(run.end) == nil, isType(run.end, .prepositionWord), quarterWord(run.end + 1) != nil { start = run.end + 1 }
        } else if let found = quarterStart(run.end) {
            start = found
        }
        guard let end = quarterWord(start), quarterWord(end) == nil else { return false }
        // Preserved, a word between is unidentified (`March 4 foo Q1`); a comma stays one.
        for i in run.end..<start where !context.preservesAllTokenTypes || isType(i, .wordComment) {
            run.retyped[i] = [retyped(i, context.preservesAllTokenTypes ? .unidentified : .wordComment)]
        }
        if end != start + 1 {
            // A year right after the quarter dates a calendar day without one (`March 4 Q1 2025` = March 4, 2025).
            // Seeking, a bare month's quarter year makes it that month of the year (`April Q2 2024` = April 2024).
            if case .month(let month)? = run.core, let year = integer(end - 1) {
                run.core = .calendar(year: year.value, month: month, day: nil, weekday: nil)
            } else {
                guard case .calendar(nil, let month, let day, let weekday)? = run.core, let year = integer(end - 1) else { return false }
                run.core = .calendar(year: year.value, month: month, day: day, weekday: weekday)
            }
        }
        run.retyped[start] = [retyped(start, .dateWord)]
        run.end = end
        return true
    }

    /// A week or month away is today's date moved at noon (`Q2 next week` = March 25, `Q1 next month` = April 18); a relative
    /// day is written out (`Q1 now` = March 18, 2026 at 3:30:00 PM, `Q1 today` = March 18).
    private func written(_ stamp: Datestamp, _ run: DateRun) -> Datestamp {
        if case .period(let component, let qualifier)? = run.core, run.clock == nil, component != .year, let today = environment.today.day.flatMap({ day in
            environment.todayDate(year: environment.today.year!, month: environment.today.month!, day: day, hour: 12) }) {
            return environment.stamp(environment.adding(component.component, qualifier.offset, to: today), .dayMonthYear, zone: stamp.timezone)
        }
        if case .relative(let type)? = run.core, run.clock == nil, [.now, .today, .tomorrow, .yesterday].contains(type) {
            return environment.stamp(stamp.date, type == .now ? .dayMonthYearWithClockTimeDownToSeconds : .dayMonthYear, zone: stamp.timezone)
        }
        return stamp
    }

    /// `Q1 Q2` = January 1, `Q1 2024 Q2 5` = January 5, 2024: two quarters with at most one year and one day between them are that
    /// day of January (`Q1 2024 Q2 2025` stays two quarters).
    private func quarterPair(_ k: Int) -> (Int, Token)? {
        guard quarterWord(k) != nil, startsQuarterPair(k), let (_, end, date) = neighbouringQuarters(k) else { return nil }
        let children = atoms[sig[k]...sig[end - 1]].map { atom -> Token in
            if Self.isQuarterWord(atom.stringValue) { return atom.retyped(.dateWord, .notSpecified, keepChildren: false) }
            return atom.type == .comma && !context.preservesAllTokenTypes ? atom.retyped(.wordComment, .notSpecified) : atom
        }
        return (end, context.source.token(.datestamp, spanning: Array(children), metadata: TokenMetadata(value: .date(environment.stamp(date, .quarter)))))
    }

    /// The start of the quarter after the one at `k`, the end of both and their day, when no date takes the second.
    @inline(never)
    private func neighbouringQuarters(_ k: Int) -> (second: Int, end: Int, date: Date)? {
        guard let first = datedQuarter(k) else { return nil }
        let at = quarterWord(first.end) == nil && isWordInQuarter(first.end) ? first.end + 1 : first.end
        guard let second = datedQuarter(at), first.year == nil || second.year == nil, first.day == nil || second.day == nil, quarterClock(at) == nil,
              let date = environment.date(year: first.year ?? second.year ?? environment.today.year!, month: 1, day: first.day ?? second.day ?? 1) else { return nil }
        return (at, second.end, date)
    }

    /// Whether the quarter at `k` pairs with the next one. That one gives way to a date or a quarter after it, so the first stands
    /// alone (`Q1 Q2 today` is Q1, then Q2 today; `Q1 Q2 Q3` is Q1, then Q2 Q3): a run of quarters is settled from its end, once.
    private func startsQuarterPair(_ k: Int) -> Bool {
        let (count, end) = scanned, outer = memo.earliest
        var run: [(start: Int, earliest: Int)] = []
        var pairs = false, earliest = Int.max, start = k
        while true {
            if let known = memo.quarterPairs[start], known.isValid(count: count, end: end) {
                (pairs, earliest) = (known.pairs, known.earliest)
                break
            }
            memo.earliest = .max
            let next = neighbouringQuarters(start)?.second
            run.append((start, memo.earliest))
            guard let next else {
                pairs = true
                break
            }
            start = next
        }
        for part in run.reversed() {
            pairs.toggle()
            earliest = min(earliest, part.earliest)
            memo.quarterPairs[part.start] = DateRunMemo.QuarterPair(pairs: pairs, count: count, end: end, earliest: earliest)
        }
        memo.earliest = min(outer, earliest)
        return pairs
    }

    /// A quarter with the year or day after it, across one word at most (`Q1 2024`, `Q1 foo 5`).
    private func datedQuarter(_ k: Int) -> (end: Int, year: Int?, day: Int?)? {
        guard let end = quarterWord(k) else { return nil }
        if end > k + 1 { return (end, integer(end - 1)?.value, nil) }
        let j = isWordInQuarter(end) ? end + 1 : end
        guard let number = integer(j), number.digits <= 2, (1...31).contains(number.value), !isClockStart(j), !isType(j + 1, .ordinalSuffix) else { return (end, nil, nil) }
        return (j + 1, nil, number.value)
    }

    /// A month or weekday word is no word between (`Q2 March Q1` = Q2, then March 1), nor is a quarter or a unit (`Q1 kg Q2` is Q2).
    func isWordInQuarter(_ k: Int) -> Bool {
        isWordBetween(k) && quarterWord(k) == nil && token(k)?.value?.unitValue == nil && word(k).map { words.month($0) == nil && words.weekday($0) == nil } ?? true
    }

    private func clockDay(_ k: Int) -> DateRun? {
        let core = coreRun(k) ?? qualifiedMonth(k)
        if case .calendar(_, _, _, _?)? = core?.core {} else if core != nil { return core }
        guard let weekday = weekday(k) else { return nil }
        var run = DateRun(start: k, end: k + 1, core: .weekday(weekday))
        run.retyped[k] = [retyped(k, .dateComponents)]
        return run
    }

    /// A clock takes a month date with its qualifier, which moves nothing (`3pm until last April` = April 18, 2026 at 3:00 PM,
    /// `3pm next April 5` = April 5, 2026 at 3:00 PM).
    private func qualifiedMonth(_ k: Int) -> DateRun? {
        guard qualifier(k) != nil, zone(k - 1) == nil, let (month, end) = month(k + 1) else { return nil }
        var run = calendarDate(k + 1) ?? DateRun(start: k, end: end, core: .month(month))
        guard clockRun(run.end) == nil, !(Self.isMonthOnly(run.core) && integer(isType(run.end, .comma) ? run.end + 1 : run.end) != nil) else { return nil }
        run.start = k
        if run.end == end { run.retyped[k + 1] = [retyped(k + 1, .dateWord, .dateWordMonthOfYear)] }
        return run
    }

    /// The year before a unit is the unit's amount (`3pm on April 2027 kg` = 2,027 kg).
    private func leavingAmount(_ day: DateRun) -> DateRun {
        guard case .calendar(_?, let month, nil, _)? = day.core, isType(day.end, .unit), integer(day.end - 1) != nil else { return day }
        var run = day
        run.core = .month(month)
        run.end -= 1
        run.retyped[run.end] = nil
        return run
    }

    private func isAt(_ k: Int) -> Bool {
        isType(k, .prepositionWord, .prepositionWordAt) || isType(k, .prepositionWord, .prepositionWordOn)
    }

    func uncachedDateRun(_ k: Int) -> DateRun? {
        if var run = clockRun(k) {
            let j = dayStart(run)
            // A zoned clock takes a date only right after it, and no weekday or bare month (`5pm EST tomorrow`; `5pm PST Friday`,
            // `2:00 CLT on Sun`, `5pm PST April`; seeking a date, `5pm PST April` = April 18 at 5:00 PM).
            // A weekday before a date is the clock's day (`5pm Tuesday 20 March` is 5pm Tuesday, then March 20).
            // A day that takes a clock across a word goes with it (`3pm March 3 until 3pm` is 3pm, then March 3 at 3pm), and a
            // day across `on` that takes a clock right after it (`3pm on March 3 3pm` is 3pm, then March 3 at 3pm), or a month across `at`.
            if !isType(run.end - 1, .dateWord, .dateWordTime), let core = clockDay(j), !Self.isNow(core.core), !run.hasZone || j == run.end && !Self.isWeekday(core.core) && (!Self.isMonth(core.core) || environment.options.seeksDate),
               j > run.end ? clockRun(core.end) == nil && !(Self.isMonth(core.core) && isAt(core.end) && clockRun(core.end + 1) != nil) : !takesClockAcrossWord(core, at: core.end) {
                run.absorb(leavingAmount(core))
                if !run.hasZone { takeZone(&run) }
                takeConverter(&run)
                return run
            }
            takeQuarter(&run)
            takeConverter(&run)
            return run
        }
        guard var run = coreRun(k) else { return nil }
        // `now 4pm`, `now EST 4pm`: now takes no clock.
        if case .relative(.now)? = run.core { return run }
        // `today EST 4pm`, `March 5 London 4pm`: a zone between a day and a clock is the clock's zone; with a zone converter
        // or another zone after the clock the day stays alone (`today EST 4pm in JFK` is a word, a word and 4pm in JFK).
        if Self.takesWordBetween(run.core), let between = placeZone(run.end) ?? zone(run.end), between.hasZone, let clock = clock(between.end) {
            guard zoneConverter(clock.end) == nil, placeZone(clock.end) == nil, self.zone(clock.end) == nil else { return run }
            run.retyped.merge(between.retyped.merging(clock.retyped))
            run.phrases += between.phrases + clock.phrases
            run.clock = clock.clock
            run.takeZone(of: between)
            run.end = clock.end
            return run
        }
        var j = run.end
        if isType(j, .comma) { j += 1 }
        let connected = isAt(j)
        // A clock after the word that takes a day right after it goes with that day (`today on 3pm March 3` is today, then
        // March 3 at 3pm).
        if connected, let clock = clockRun(j + 1), dayStart(clock) == clock.end, clockDay(clock.end) != nil { return run }
        // A bare month takes a clock only right after it (`April at 3pm` = 3:00 PM), or across `at` after a preposition, `in`, a qualifier
        // or a clock and comma (`on May at 6pm`, `next May at 6pm` = May 18 at 6:00 PM; `foo, May at 6pm` = 6:00 PM).
        let isAnchored = isType(k, .dateQualifier) || isType(k - 1, .dateQualifier) || isType(k - 1, .prepositionWord) || isType(k - 1, .converterSymbol)
            || isType(k - 1, .comma) && (isType(k - 2, .dateWord) || isType(k - 3, .colon))
        if Self.isMonth(run.core) ? connected && isAnchored : connected || takesClockAcrossWord(run, at: j) { j += 1 }
        // A clock that takes a day across a word goes with it (`March 3 3pm until today` is March 3, then today at 3pm,
        // `March 3 3pm on Monday` March 3, then Monday at 3pm).
        if j == run.end, let clock = clockRun(j), dayStart(clock) > clock.end, let far = clockDay(dayStart(clock)), !Self.isNow(far.core) { return run }
        let zoneTime = !Self.isNamedDay(run.core)
        if let clock = clockRun(j, zoneTime: zoneTime) ?? (Self.takesSeconds(run.core) || connected && Self.isWeekday(run.core) ? secondsClockRun(j, zoneTime: zoneTime) : nil) {
            // A quarter after the clock takes the clock and leaves the day alone (`March 4 3pm Q1` = [March 4] [3pm Q1]).
            if run.core != nil, clock.core == nil, clockQuarterStart(clock.end) != nil { return run }
            run.retyped.merge(clock.retyped)
            run.phrases += clock.phrases
            run.clock = clock.clock
            run.takeZone(of: clock)
            run.end = clock.end
            if Self.takesZoneConverter(run.core) { takeConverter(&run) }
        }
        return run
    }

    /// `Q1 3pm`, `Q1, 2026 at 3pm in JFK`, `Q1 March 5`: a quarter (and its year) gives way to a date after it and is a word
    /// inside it (`Q1 3pm` is today's 3:00 PM).
    private func quarterClock(_ k: Int) -> (Int, Token)? {
        guard let end = quarterWord(k) else { return nil }
        return quarterClock(k, end: end)
    }

    @inline(never)
    private func quarterClock(_ k: Int, end: Int) -> (Int, Token)? {
        var j = isType(end, .prepositionWord, .prepositionWordAt) ? end + 1 : end
        // One word between too (`Q1 foo today`, `Q1, today`, `Q1 until March`), not before a year (`Q1 until 2025` is Q1 2025).
        let isBetween = { (i: Int) in self.isWordBetween(i) && self.quarterWord(i) == nil || self.isType(i, .prepositionWord, .prepositionWordOn) || self.token(i)?.stringValue.lowercased() == "until" }
        if dateRun(j) == nil, j == end, isBetween(j), let far = dateRun(j + 1), far.core.map({ if case .year = $0 { false } else { true } }) ?? true { j += 1 }
        // `Q1 5 3pm`, `Q1, 5 3pm`, `Q1 until 5 3pm` = March 5 at 3:00 PM: a day number before the clock is this month's day, the
        // stamp still a clock time; not after a year (`Q1 2024 5 3pm` = 5).
        let hasYear = end > k + 1
        var day: Int?
        let d = j == end && isBetween(j) ? j + 1 : j
        // An ordinal day leaves the quarter its own form (`Q1 5th March` is words, `Q1 5th` is Q1).
        if !hasYear, integer(d) != nil, isType(d + 1, .ordinalSuffix) { return nil }
        if !hasYear, dateRun(j) == nil, let number = integer(d), number.digits <= 2, (1...31).contains(number.value), !isClockStart(d),
           let clock = clockRun(d + 1), clock.core == nil {
            day = number.value
            j = d + 1
        }
        // The quarter takes a day number before a month or weekday, which then stands alone (`Q1 5 March`, `Q1 foo 5 March` = March,
        // `Q1 5 friday` = Friday, `Q1 5 March 3pm` = 3:00 PM); a dated day keeps it (`Q1 5 March 2024` = March 5, 2024).
        var absorbed = false
        if !hasYear, day == nil, let number = integer(d), number.digits <= 2, (1...31).contains(number.value), !isClockStart(d),
           month(d + 1) != nil || weekday(d + 1) != nil, !isDatedDay(d) {
            j = d + 1
            absorbed = true
        }
        guard var run = dateRun(j) else { return nil }
        // A bare month before another quarter takes that one (`Q2 March Q1` = [Q2] [March Q1]).
        if case .month? = run.core, run.clock == nil, quarterWord(run.end) != nil { return nil }
        // A weekday or a bare month takes no quarter across a word (`Q1 foo friday`, `Q1, friday`, `Q1 foo Jan` are words; `Q1, Jan` and `Q1 at Jan` are January).
        if j > end, day == nil, !absorbed, Self.isWeekday(run.core) { return nil }
        let plainWord = token(end).map { [.wordComment, .unidentified, .grammarArticleWord].contains($0.type) && $0.stringValue.lowercased() != "until" } == true
        if j > end, plainWord, !absorbed, case .month? = run.core { return nil }
        if j > end, case .year? = run.core { return nil }
        // A year or day the date does not take leaves the quarter apart, and so does a day with a clock (`Q1 2024 friday`, `Q1 2024 March 2025`,
        // `Q1 5 March 5`, `Q1 friday 3pm` are the date).
        switch run.core {
        case nil: break
        case .month? where run.clock == nil: break
        case .calendar(nil, _, _, _)? where run.clock == nil && !absorbed && day == nil: break
        default: guard run.clock == nil, !hasYear, !absorbed else { return nil }
        }
        run.start = k
        run.retyped[k] = [retyped(k, .dateWord)]
        for i in k + 1..<j where !isType(i, .number) { run.retyped[i] = [retyped(i, .wordComment)] }
        if run.core == nil { takeConverter(&run) }
        // The quarter's year dates a calendar day without one (`Q1 2024 March 5` = March 5, 2024), not one with a clock
        // (`Q2 2024 March 4 3pm` = March 4, 2026 at 3:00 PM).
        let year = hasYear ? integer(end - 1)?.value : nil
        if let year, run.clock == nil, case .calendar(nil, let month, let calendarDay, let weekday)? = run.core { run.core = .calendar(year: year, month: month, day: calendarDay, weekday: weekday) }
        // and a bare month (`Q1 3000 March`, `Q1, 3000 March` = March 3000).
        if let year, run.clock == nil, case .month(let month)? = run.core { run.core = .calendar(year: year, month: month, day: nil, weekday: nil) }
        guard var stamp = environment.resolve(run.core, run.clock, zone: run.zone) else { return nil }
        // and moves a clock to that year (`Q1 2024 3pm` = March 18, 2024 at 3:00 PM, still a clock time).
        if let year, run.core == nil {
            let calendar = environment.calendar(in: stamp.timezone)
            var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: stamp.date)
            parts.year = year
            if let date = calendar.date(from: parts) { stamp = environment.stamp(date, .clockTime, zone: stamp.timezone) }
        }
        if let day {
            let calendar = environment.calendar(in: stamp.timezone)
            var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: stamp.date)
            parts.day = day
            if let date = calendar.date(from: parts) { stamp = environment.stamp(date, .clockTime, zone: stamp.timezone) }
        }
        // A week or month away is today's date moved at noon, a relative day written out (`Q2 next week` = March 25,
        // `Q1 now`); after a year the period keeps its stamp (`Q1 2024 next week` is next week, `Q1 2024 next month` April).
        if !hasYear { stamp = written(stamp, run) }
        // A holiday is written out (`Q1 Christmas` = December 25, dayMonthYear).
        if !hasYear, case .special? = run.core, run.clock == nil { stamp = environment.stamp(stamp.date, .dayMonthYear, zone: stamp.timezone) }
        return (run.end, token(.datestamp, run.core == nil ? .clockstamp : .notSpecified, run, value: .date(stamp)))
    }

    /// `5 March 2024`: a calendar day with its year and no clock.
    private func isDatedDay(_ k: Int) -> Bool {
        guard let run = dateRun(k), run.clock == nil, case .calendar(_?, _, _, _)? = run.core else { return false }
        return true
    }

    /// `3pm Q1`, `3pm EST Q1 2026`: a quarter after a clock is a word inside it.
    private func takeQuarter(_ run: inout DateRun) {
        // A zoned clock takes a quarter only right after it (`5pm EST Q1 2024` = March 18, 2024 at 5:00 PM; `5pm EST, Q1 2024`,
        // `5pm EST at Q1 2024`, `5pm London foo Q1 2024` = 5:00 PM and words).
        guard run.core == nil, let start = quarterStart(run.end), let end = quarterWord(start), !run.hasZone || start == run.end else { return }
        // Preserved, a word between is unidentified (`March 4 foo Q1`); a comma stays one.
        for i in run.end..<start where !context.preservesAllTokenTypes || isType(i, .wordComment) {
            run.retyped[i] = [retyped(i, context.preservesAllTokenTypes ? .unidentified : .wordComment)]
        }
        run.retyped[start] = [retyped(start, .dateWord)]
        for i in start + 1..<end where !isType(i, .number) && !context.preservesAllTokenTypes { run.retyped[i] = [retyped(i, .wordComment)] }
        if end > start + 1, let year = integer(end - 1), year.digits == 4 { run.quarterYear = year.value }
        run.end = end
    }

    /// Where a quarter word starts at or after `k`, with one word and a comma between at most (`3pm foo Q1`, `March 4, Q1`,
    /// `March 4 foo, Q1`; `March 4 foo bar Q1` keeps them apart).
    private func quarterStart(_ k: Int) -> Int? {
        var j = k
        // A month or weekday word is no word between (`today March Q1` keeps today apart).
        if quarterWord(j) == nil, isWordBetween(j), !isType(j, .comma), dateRun(j) == nil, word(j).map({ words.month($0) == nil && words.weekday($0) == nil }) ?? true { j += 1 }
        if isType(j, .comma) { j += 1 }
        return quarterWord(j) != nil ? j : nil
    }

    /// Where the quarter a clock takes starts: also after a bare month (`3pm April Q1`).
    private func clockQuarterStart(_ k: Int) -> Int? {
        quarterStart(k) ?? month(k).flatMap { quarterWord($0.1) != nil ? $0.1 : nil }
    }

    /// The end of `Q1`, `Q1 2026` or `Q1, 2026`; a quarter with a day (`Q1 5 3pm`) is left to the quarter form.
    private func quarterWord(_ k: Int) -> Int? {
        guard let text = word(k), text.count == 2, text.first == "Q" || text.first == "q", let number = Int(text.dropFirst()), (1...4).contains(number) else { return nil }
        let j = isType(k + 1, .comma) ? k + 2 : k + 1
        if let year = integer(j), !isClockStart(j), year.digits == 4, year.value >= 1000 { return j + 1 }
        return k + 1
    }

    /// `5pm in EST time`, `tomorrow 3pm in EST`: a clock without its own zone, alone or on a relative or special day, a period
    /// or a month, takes the zone converter after it (`3pm next week in JFK time`, `March 3pm in EST time`, `March 2027 3pm in
    /// JFK time`), and so does a clock before any day (`3pm March 5 in JFK time`, `3pm last friday in JFK time`); a calendar
    /// day or weekday before the clock leaves it to the converter stage (`March 5 3pm in EST time` is time in EST).
    private func takeConverter(_ run: inout DateRun) {
        guard !run.hasZone, let converter = zoneConverter(run.end) else { return }
        run.zone = converter.zone
        run.converter = (run.end, converter.end)
        run.end = converter.end
    }

    private static func takesZoneConverter(_ core: DateCore?) -> Bool {
        if case .calendar(_, _, nil, _)? = core { return true }
        return !isNamedDay(core)
    }

    /// `now at 17:30:15`, `now on 25:30:15`, `now 9:05:59 EST`: a seconds clock after `now` is today's clock, not a laptime.
    /// `now` takes no clock on either side (`17:30:15 now` = `5pm now` = now).
    private func clockAfterNow(_ k: Int) -> (Int, Token)? {
        let between = isType(k - 1, .prepositionWord, .prepositionWordAt) || isType(k - 1, .prepositionWord, .prepositionWordOn) ? 1 : 0
        guard k > between, lastDate(endingAt: k - 1 - between)?.stampType == .now, var run = secondsClock(k) else { return nil }
        takeZone(&run)
        guard let stamp = environment.resolve(nil, run.clock, zone: run.zone) else { return nil }
        return (run.end, token(.datestamp, .clockstamp, run, value: .date(stamp)))
    }

    /// A bare weekday, month or year takes no `18:14:50` (`18:15:30 Sunday` is a laptime and a word); a weekday does after
    /// `at` or `on` (`Wednesday at 8:59:30`, `8:59:30 on thurs`).
    static func takesSeconds(_ core: DateCore?) -> Bool {
        switch core {
        case .weekday?, .month?, .year?, .relative(.now)?, nil: false
        default: true
        }
    }

    /// `18:14:50` beside a date (`2028-03-15 18:14:50`, `18:14:50 today`) is its time, any hour (`25:14:50` rolls over);
    /// alone it stays a laptime.
    func secondsClock(_ k: Int) -> DateRun? {
        guard let hour = integer(k), hour.digits <= 2, isType(k + 1, .colon), glued(k), glued(k + 1), let minute = integer(k + 2),
              isType(k + 3, .colon), glued(k + 2), glued(k + 3), let seconds = secondsValue(k + 4), meridiem(k + 5) == nil,
              let total = (Decimal(hour.value * 3600) + Decimal(minute.value) * 60 + Decimal(seconds.second)).checkedInt else { return nil }
        var run = DateRun(start: k, end: k + 5, clock: ClockTime(hour: total / 3600, minute: total / 60 % 60, second: total % 60, nanosecond: seconds.nanosecond))
        run.phrases.append((k, k + 5, .dateComponents))
        return run
    }

    // MARK: Date cores

    func coreRun(_ k: Int) -> DateRun? {
        if let run = numericDate(k) ?? dotDate(k) { return run }
        if let run = periodEdge(k) ?? special(k) { return run }
        if let run = nthDay(k) { return run }
        if let run = qualified(k) { return run }
        if let run = calendarDate(k) { return run }
        if let run = relativeWord(k) { return run }
        if let run = nakedPeriod(k) { return run }
        if let weekday = weekday(k), environment.options.seeksDate || calendarDateBody(isType(k + 1, .comma) ? k + 2 : k + 1) == nil {
            var run = DateRun(start: k, end: k + 1, core: .weekday(weekday))
            run.retyped[k] = [retyped(k, .dateComponents)]
            return run
        }
        return nil
    }

    private func relativeWord(_ k: Int) -> DateRun? {
        guard let token = token(k), token.type == .dateWord else { return nil }
        let type: Datestamp.DatestampType
        switch token.subType {
        case .dateWordToday: type = .today
        case .dateWordTomorrow: type = .tomorrow
        case .dateWordYesterday: type = .yesterday
        case .dateWordNow: type = .now
        default: return nil
        }
        var run = DateRun(start: k, end: k + 1, core: .relative(type))
        run.retyped[k] = [retyped(k, .dateComponents)]
        return run
    }

    private func qualified(_ k: Int) -> DateRun? {
        if let qualifier = qualifier(k) {
            // `last Christmas` is last year's, `next Valentine's Day` and `this Easter` the coming one, each with its year.
            if var run = special(k + 1), case .special(let type, nil)? = run.core,
               let year = qualifier == .previous ? environment.today.year.map({ $0 - 1 }) : environment.resolve(.special(type, year: nil)).map({ environment.calendar.component(.year, from: $0.date) }) {
                run.start = k
                run.core = .special(type, year: year)
                run.retyped[k] = [retyped(k, .wordComment)]
                return run
            }
        }
        if let run = weekdayOfWeek(k) ?? qualifiedWeekday(k) { return run }
        // `days until the day after tomorrow`, `the next friday`.
        if isArticle(k), var run = qualified(k + 1) ?? special(k + 1) {
            run.start = k
            run.retyped[k] = [retyped(k, .wordComment)]
            return run
        }
        // `5 kg next week in km` = none like `5 kg abc week in km`: after an amount other than money the period is a word and a unit.
        // So is it after a bare unit (`kg next week to London`, `kg next month` are words; `kg tomorrow to London` is a date), and with
        // units off (`this week` is none; `Monday next week` is a date).
        if context.customization.featureFlags.units, !isAfterNonMoneyAmount(k), !(token(k - 1)?.type == .unit && token(k - 1)?.value?.unitValue?.identifier.isCurrency == false),
           let (period, qualifier, end) = relativePeriod(k) {
            var run = DateRun(start: k, end: end, core: .period(period, qualifier))
            run.phrases.append((k, end, .dateComponents))
            return run
        }
        return nil
    }

    private func special(_ k: Int) -> DateRun? {
        guard let (core, end) = dayName(k) else { return nil }
        var run = DateRun(start: k, end: end, core: core)
        switch core {
        case .special(let type, _):
            run.phrases.append((k, end, .specialDay))
            if let year = integer(end), year.digits == 4, !isClockStart(end) {
                run.core = .special(type, year: year.value)
                run.end += 1
            }
        case .daysFromToday, .edge: run.phrases.append((k, end, .dateComponents))
        default: return nil
        }
        return run
    }

    /// The longest name of a day, week, month or year at `k`, of a holiday or counted from today, and the end of it.
    func dayName(_ k: Int) -> (core: DateCore, end: Int)? {
        guard let first = token(k), let head = word(k) ?? ([.dateQualifier, .prepositionWord, .unit, .periodicity].contains(first.type) ? first.stringValue : nil),
              words.mayStartDayName(head) else { return nil }
        var longest: (core: DateCore, end: Int)?
        for end in (k + 1)...min(k + 8, sig.count) {
            let last = token(end - 1)!
            let text = context.source.string(Token.Range(location: first.range.location, length: last.range.upperBound - first.range.location))
            let day = words.day(named: DateWords.normalized(text))
            // A calendar's month name is a month before it is a special day (Islamic `ramadan 2026` = November 2587).
            if let core = day.core, end > k + 1 || words.month(text) == nil { longest = (core, end) }
            guard day.startsName else { break }
        }
        return longest
    }

    // MARK: Calendar dates

    private func calendarDate(_ k: Int) -> DateRun? {
        if let entry = memo.calendarDates[k] { return entry.run }
        let outer = memo.earliest
        memo.earliest = .max
        let run = uncachedCalendarDate(k)
        if memo.earliest == .max { memo.calendarDates[k] = DateRunMemo.Entry(run) }
        memo.earliest = min(outer, memo.earliest)
        return run
    }

    private func uncachedCalendarDate(_ k: Int) -> DateRun? {
        // A date-seeking parse keeps the weekday apart (`Monday 4 March 2024` = March 4, 2024).
        if !environment.options.seeksDate, let weekday = weekday(k), !isType(k + 1, .comma), var run = calendarDateBody(k + 1), let day = run.dayOfCore {
            let resolved = run.yearOfCore ?? environment.today.year!
            if environment.weekday(year: resolved, month: run.monthOfCore!, day: day) == weekday {
                run.start = k
                run.core = .calendar(year: run.yearOfCore, month: run.monthOfCore!, day: day, weekday: weekday)
                run.retyped[k] = [retyped(k, .dateWord, .dateWordDayOfWeek)]
                return run
            }
        }
        return calendarDateBody(k)
    }

    private func calendarDateBody(_ k: Int) -> DateRun? {
        if let (month, afterMonth) = month(k) {
            let next = partGap(afterMonth)
            if let day = day(next), !isClockStart(next) {
                var run = DateRun(start: k, end: afterMonth)
                run.retyped[k] = [retyped(k, .dateWord, .dateWordMonthOfYear)]
                run.end = next + 1
                run.retyped.merge(day.retyped)
                var year: Int?
                // A dot glued to the day before the year (`March 4. 2024`).
                let dotted = isType(next + 1, .dot) && glued(next)
                if let (found, end) = dotted ? yearNumber(next + 2, short: true).map({ ($0, next + 3) }) : yearAfterDay(next + 1, zoned: true) {
                    year = found
                    run.end = end
                }
                run.core = .calendar(year: year, month: month, day: day.value, weekday: nil)
                return run
            }
            if let year = yearNumber(next, short: false, zoned: false) {
                guard !isMonthYearWithoutDay(k) else { return nil }
                var run = DateRun(start: k, end: next + 1)
                run.retyped[k] = [retyped(k, .dateWord, .dateWordMonthOfYear)]
                run.core = .calendar(year: year, month: month, day: nil, weekday: nil)
                // `March 2024 3`, `March 2024 3rd`, `March 2024 3 years`: a day after the year, any unit after it a word.
                let after = partGap(next + 1)
                if !isClockStart(after), let day = day(after) ?? amountDay(after), environment.isValid(year: year, month: month, day: day.value) {
                    run.end = after + 1
                    run.retyped.merge(day.retyped)
                    run.core = .calendar(year: year, month: month, day: day.value, weekday: nil)
                }
                return run
            }
            return nil
        }
        let m = partGap(k + 1)
        if let year = integer(k), year.digits == 4, let (month, next) = month(m), let day = day(next), !isClockStart(next) {
            var run = DateRun(start: k, end: next + 1, core: .calendar(year: year.value, month: month, day: day.value, weekday: nil))
            run.retyped[m] = [retyped(m, .dateWord, .dateWordMonthOfYear)]
            run.retyped.merge(day.retyped)
            return run
        }
        // After a quarter and a word the year runs from 1000 to 5000 (`Q1 foo 3000 March` = March 3000).
        let afterQuarter = k >= 2 && quarterWord(k - 2) == k - 1 && isWordBetween(k - 1)
        if let year = integer(k), year.digits == 4, (1901...2101).contains(year.value) || afterQuarter && (1000...5000).contains(year.value), let (month, next) = month(m) {
            var run = DateRun(start: k, end: next, core: .calendar(year: year.value, month: month, day: nil, weekday: nil))
            run.retyped[m] = [retyped(m, .dateWord, .dateWordMonthOfYear)]
            return run
        }
        var j = k
        if isType(j, .grammarArticleWord, .definiteGrammarArticleWord), ordinal(j + 1) != nil { j += 1 }
        guard let day = day(j) ?? degreeDay(j) ?? dayWord(j), !isClockStart(j) else { return nil }
        var next = j + 1
        // `3. März 2024`, `3. March`: the dot of an ordinal day.
        if isType(next, .dot), glued(j), !glued(next) { next += 1 }
        if isType(next, .grammarPossessiveWord) { next += 1 }
        guard let (month, afterMonth) = month(next) else { return nil }
        var run = DateRun(start: k, end: afterMonth)
        run.retyped.merge(day.retyped)
        run.retyped[next] = [retyped(next, .dateWord, .dateWordMonthOfYear)]
        var year: Int?
        if let (found, end) = yearAfterDay(afterMonth, zoned: false) {
            year = found
            run.end = end
        }
        run.core = .calendar(year: year, month: month, day: day.value, weekday: nil)
        return run
    }

    /// A month alone when the line has more (`March + 1 day`; `March` by itself is a word), and a four-digit year after
    /// `since`/`until`/`from` (`from 1990`), after `in` that follows an operand, or after `in`/`to` in a line with a duration (`days to 2030`).
    private func nakedPeriod(_ k: Int) -> DateRun? {
        // `noon June`, `June noon`, `5pm PST June`: a bare month beside noon or midnight, or after a zoned clock, is a word.
        let isNamedClock = { (j: Int) in self.isType(j, .dateWord, .dateWordMidday) || self.isType(j, .dateWord, .dateWordMidnight) }
        if let (month, next) = month(k), sig.count > 1 || environment.options.seeksDate, !isNamedClock(k - 1), !isNamedClock(next),
           environment.options.seeksDate || !isClockEnd(k - 2) || zone(k - 1)?.end != k {
            var run = DateRun(start: k, end: next, core: .month(month))
            run.retyped[k] = [retyped(k, .dateWord, .dateWordMonthOfYear)]
            return run
        }
        // After a bare unit or a non-money amount and `to`, any whole number from 1000 to 5000 is a year, grouped or not
        // (`5 km to 1,999` = 5 km, `USD to 1920` = 1920).
        if readsAmountYears, isType(k - 1, .converterSymbol, .converterSymbolTo) || isType(k - 1, .operator, .reverseSubtractionOperator), isAmount(k - 2), let token = token(k), token.is(.number, .decimalNumber), token.subtokens == nil,
           case .decimal(let value)? = token.value, value.isInteger, value >= 1000, value <= 5000, let year = Int("\(value)") {
            return DateRun(start: k, end: k + 1, core: .year(year))
        }
        guard let year = integer(k), year.digits == 4, year.value >= 1000, !isClockStart(k) else { return nil }
        if (1901...2101).contains(year.value), isSubtractedFromDate(k) || isShiftedByDays(k + 1) { return DateRun(start: k, end: k + 1, core: .year(year.value)) }
        if year.value <= 5000, isYearToDate(k) { return DateRun(start: k, end: k + 1, core: .year(year.value)) }
        guard let before = token(k - 1) else { return nil }
        let isOperandBefore = token(k - 2).map { [.number, .unitExpression, .unit, .percentage].contains($0.type) } ?? false
        // After a clock a preposition takes no year (`3pm until 2025` = 2,025, `15:00 since 2025`; `3pm EST until 2025` is one).
        if before.type == .prepositionWord, isClockEnd(k - 2) { return nil }
        switch (before.type, before.subType) {
        case (.prepositionWord, .prepositionWordSince), (.prepositionWord, .prepositionWordUntil): break
        case (.converterSymbol, .converterSymbolIn) where isOperandBefore || hasDateContext || year.value <= 5000 && isWordOrDate(k - 2): break
        case (.converterSymbol, .converterSymbolTo) where takesYearAfterTo(k): break
        case (.prepositionWord, .prepositionWordFrom) where !isType(k - 2, .percentageSymbol) && (yearContext(k) || !isSubtracted(k + 1)): break
        default: return nil
        }
        return DateRun(start: k, end: k + 1, core: .year(year.value))
    }

    /// `5 km to 2000` = 5 km, `5 km to 2000 + 1` = 2000 (January 2); money keeps the number (`$5 to 2000 + 1` = $1,996.00).
    private func isAmount(_ k: Int) -> Bool {
        token(k).map(Self.isYearAmount) == true
    }

    /// `days to 2030`, `1 hour to 2030`, `today to 2030`, `5 to 2030 in days` and `foo to 2030 + 2 hours` take the year;
    /// `grew to 2030 over 1.5 years`, `foo to 2030 in days` and `days foo to 2030` keep the number.
    private func takesYearAfterTo(_ k: Int) -> Bool {
        // A year an amount read before `to` is no date start (`5 km to 2000 to 2010` = 5 km).
        let isAmountYear = readsAmountYears && (isType(k - 3, .converterSymbol, .converterSymbolTo) || isType(k - 3, .operator, .reverseSubtractionOperator)) && isAmount(k - 4)
        if let before = token(k - 2), Self.isDuration(before) || isDateEnd(k - 2) && !isAmountYear || yearContext(k) && [.number, .unitExpression].contains(before.type) { return true }
        guard isType(k + 1, .operator, .additionOperator) || isType(k + 1, .operator, .subtractionOperator), let amount = token(k + 2) else { return false }
        return Self.isDuration(amount) || amount.type == .number && token(k + 3).map(Self.isDuration) == true
    }

    /// A time unit on the line (`from 2000 to 2010 in days`) or a duration before the year (`5 days from 2000 to 2010`); a later
    /// amount does not count (`from 2000 to 2010 over 5 years` = 10).
    private func yearContext(_ k: Int) -> Bool {
        firstDuration.map { $0 < k } == true || hasDurationUnit
    }

    /// Whether the last date this pass read ends at `k`.
    private func isDateEnd(_ k: Int) -> Bool {
        lastDate(endingAt: k)?.type == .datestamp
    }

    /// `worth in 2020`, `today in 2020`: a word or date before `in` makes a year up to 5000 a date; `(foo) in 2020` and `foo, in 2020` do not.
    private func isWordOrDate(_ k: Int) -> Bool {
        guard k >= 0, let token = token(k) else { return false }
        if [.wordComment, .unidentified].contains(token.type) { return true }
        return lastDate(endingAt: k)?.type == .datestamp
    }

    /// `March 4 2024 - 2026`, `2026 - today`: a year from 1901 to 2101 on either side of a minus beside a date is a year.
    private func isSubtractedFromDate(_ k: Int) -> Bool {
        if isType(k - 1, .operator, .subtractionOperator), k >= 2, lastDate(endingAt: k - 2)?.type == .datestamp {
            return true
        }
        return isType(k + 1, .operator, .subtractionOperator) && dateRun(k + 2) != nil
    }

    /// `2000 to March 3`, `1850 to tomorrow 5pm`: a year before `to` and a date counts from its first day; a qualified weekday, a
    /// period or a year after `to` keeps the number (`2000 to next Monday` = 2,000).
    private func isYearToDate(_ k: Int) -> Bool {
        guard isType(k + 1, .converterSymbol, .converterSymbolTo) || isType(k + 1, .operator, .reverseSubtractionOperator) else { return false }
        if iso8601(k + 2) != nil { return true }
        guard let run = dateRun(k + 2) else { return false }
        switch run.core {
        case nil: return run.clock != nil
        case .qualifiedWeekday?, .weekdayOfWeek?, .daysFromToday?, .period?, .edge?, .year?: return false
        default: return true
        }
    }

    /// `from 1990 to 2000` and `from 1990 to 5 km` subtract numbers; `to` and a date or money after it keep the year a date.
    private func isSubtracted(_ k: Int) -> Bool {
        guard isType(k, .converterSymbol, .converterSymbolTo) || isType(k, .operator, .reverseSubtractionOperator), let next = token(k + 1) else { return false }
        if next.type == .number { return true }
        guard case .unitExpression(let expression)? = next.value else { return false }
        return !expression.unit.identifier.isCurrency
    }

    private func month(_ k: Int) -> (Int, Int)? {
        guard let month = monthNamed(k) else { return nil }
        if isType(k + 1, .dot), glued(k) { return (month, k + 2) }
        return (month, k + 1)
    }

    private enum Side { case edge, link, operation, other }

    /// A bare weekday is a date next to a preposition, converter, date word or operator, or at the line's end after anything
    /// but a word (`on monday foo`, `foo monday + 3 days`, `(Monday - Friday)`); otherwise it stays a word (`every monday`, `(Friday)`).
    private func isLoneWeekday(_ k: Int) -> Bool {
        if context.customization.featureFlags.dateParsingOptions.seeksDate || followsDate(k) { return true }
        let before = side(k - 1), after = side(k + 1)
        return [before, after].contains(.link) || [before, after].contains(.operation) || after == .edge && before != .other
    }

    /// `March 4 Monday`, `March 2024 Monday`, `Q1 5 Monday`: right after a date with a month word or a quarter with its number the
    /// weekday is the date (`2024-03-04 Monday` is March 4).
    private func followsDate(_ k: Int) -> Bool {
        guard k > 0, let last = lastDate(endingAt: k - 1) else { return false }
        return last.isQuarter || namesMonth(last)
    }

    private func side(_ k: Int) -> Side {
        guard let token = token(k) else { return .edge }
        switch token.type {
        case .prepositionWord, .converterSymbol, .dateWord: return .link
        case .operator: return .operation
        // A label is a word, `x:` too, whose `x` reads as times (`x: Monday` is none).
        case .label, .labelExpression: return .other
        case .wordComment where [.converterSymbol, .prepositionWord].contains(Vocabulary.current(locale: context.customization.locale).fixture(token.stringValue[...])?.type):
            return .link
        default:
            var leaf = token
            while let first = leaf.children.first { leaf = first }
            if leaf.type == .operator { return .operation }
            return weekday(k) == nil ? .other : .link
        }
    }

    private func day(_ k: Int) -> (value: Int, retyped: Retyped)? {
        if let number = integer(k), number.digits <= 2, (1...31).contains(number.value) { return (number.value, [:]) }
        if let value = ordinal(k), (1...31).contains(value) { return (value, [k: split(ordinal: k)]) }
        return nil
    }

    /// The whole number of an amount as a day (`3 years` in `March 2024 3 years`), its unit then a word.
    private func amountDay(_ k: Int) -> (value: Int, retyped: Retyped)? {
        guard let token = token(k), token.type == .unitExpression, token.children.count == 2, token.children[0].type == .number,
              token.children[0].stringValue.count <= 2, token.children[0].stringValue.allSatisfy(\.isASCIIDigit),
              let value = Int(token.children[0].stringValue), (1...31).contains(value) else { return nil }
        return (value, [k: [token.children[0], token.children[1].retyped(.wordComment, .notSpecified, keepChildren: false)]])
    }

    /// `1° marzo`, which the units stage reads as an angle.
    private func degreeDay(_ k: Int) -> (value: Int, retyped: Retyped)? {
        guard let token = token(k), token.type == .unitExpression, token.children.last?.stringValue == "°" else { return nil }
        return amountDay(k)
    }

    /// `first of march`.
    private func dayWord(_ k: Int) -> (value: Int, retyped: Retyped)? {
        guard isType(k + 1, .grammarPossessiveWord), let day = nth(k), (1...31).contains(day) else { return nil }
        return (day, [:])
    }

    private func nth(_ k: Int) -> Int? {
        guard let token = token(k) else { return nil }
        if token.is(.dateQualifier, .dateQualifierPrevious) { return -1 }
        return ordinal(k) ?? Cadences.ordinals[token.subType] ?? (token.stringValue.lowercased() == "second" ? 2 : nil)
    }

    /// `first monday of march 2026`, `last friday in may`, `last day of february`: the day it names, this year's without a year.
    private func nthDay(_ k: Int) -> DateRun? {
        guard let nth = nth(k), nth <= 5,
              case let weekday = weekday(k + 1), weekday != nil || ["day", "days"].contains(token(k + 1)?.stringValue.lowercased() ?? ""),
              isType(k + 2, .grammarPossessiveWord) || isType(k + 2, .converterSymbol, .converterSymbolIn), let (month, afterMonth) = month(k + 3),
              day(partGap(afterMonth)) == nil, let thisYear = environment.today.year else { return nil }
        var end = afterMonth, year = thisYear
        if let (found, next) = yearAfterDay(afterMonth, zoned: false), integer(next - 1)?.digits == 4 { (year, end) = (found, next) }
        guard let length = (28...31).last(where: { environment.isValid(year: year, month: month, day: $0) }) else { return nil }
        let days = (1...length).filter { weekday == nil || environment.weekday(year: year, month: month, day: $0) == weekday }
        guard nth != 0, let day = nth < 0 ? days.last : days.dropFirst(nth - 1).first else { return nil }
        var run = DateRun(start: k, end: end, core: .calendar(year: end > afterMonth ? year : nil, month: month, day: day, weekday: nil))
        run.retyped[k + 3] = [retyped(k + 3, .dateWord, .dateWordMonthOfYear)]
        return run
    }

    /// `March 2025 0 days ago` = 2,025, `Feb 2025 30` = 30: a month and year before a whole number, alone or leading an amount,
    /// that the month cannot take as its day are no date, the month a word (`March 2025 1.5 hours` keeps March 2025).
    private func isMonthYearWithoutDay(_ k: Int) -> Bool {
        guard let (month, afterMonth) = month(k), case let next = partGap(afterMonth), day(next) == nil || isClockStart(next),
              let year = yearNumber(next, short: false, zoned: false), case let after = partGap(next + 1), !isClockStart(after), wholeNumber(after) != nil else { return false }
        guard let day = day(after) ?? amountDay(after) else { return true }
        return !environment.isValid(year: year, month: month, day: day.value)
    }

    private func wholeNumber(_ k: Int) -> Int? {
        if let number = integer(k) { return number.value }
        guard let token = token(k), token.type == .unitExpression, let number = token.children.first, number.type == .number,
              number.stringValue.allSatisfy(\.isASCIIDigit) else { return nil }
        return Int(number.stringValue)
    }

    private func ordinal(_ k: Int) -> Int? {
        guard let token = token(k), token.type == .ordinalNumber, case .decimal(let value)? = token.value, value.isInteger else { return nil }
        return value.checkedInt ?? .max
    }

    /// A comma, `of` or `the` between a date's parts is a word inside it (`March 3 of 10` = March 3, 2010, `2025 of the March 3`,
    /// `March 2025 of 3`).
    private func partGap(_ j: Int) -> Int {
        var j = j
        if isType(j, .comma) || isType(j, .grammarPossessiveWord) { j += 1 }
        if isType(j, .grammarArticleWord, .definiteGrammarArticleWord) { j += 1 }
        return j
    }

    /// The year after a date's day and its end: after `since`, `until` or `from` only four digits (`March 3 until 2025` =
    /// March 3, 2025; `March 3 until 10` = 10). Unless `zoned`, a year right after the day is no clock before a zone
    /// (`4 March 2024 PST`).
    private func yearAfterDay(_ j: Int, zoned: Bool) -> (Int, Int)? {
        if let preposition = token(j), preposition.type == .prepositionWord,
           [.prepositionWordSince, .prepositionWordUntil, .prepositionWordFrom].contains(preposition.subType) {
            // Not the year of a numeric date (`March 3 until 2025-03-03` = 1 year), which `of` does take (= -3 months).
            return numericDate(j + 1) == nil ? yearNumber(j + 1, short: false).map { ($0, j + 2) } : nil
        }
        let y = partGap(j)
        return yearNumber(y, short: true, zoned: zoned || y != j).map { ($0, y + 1) }
    }

    private func yearNumber(_ k: Int, short: Bool, zoned: Bool = true) -> Int? {
        guard let number = integer(k), !isClockStart(k, zoned: zoned) else { return nil }
        switch number.digits {
        case 4: return number.value
        // Three digits only with a leading zero (`March 3 025` = March 3, 2025; `March 3 100` = 100).
        case 2 where short, 3 where short && token(k)?.stringValue.hasPrefix("0") == true: return number.value % 100 < 50 ? 2000 + number.value % 100 : 1900 + number.value % 100
        default: return nil
        }
    }

    /// A number that begins a clock time (`5pm`, `17:30`, `5.30pm`) is never a day or a year. A four-digit number before a zone
    /// or airport code (`2024 PST`, `2024 LHR`) is a clock only where `zoned`: `4 March 2024 PST` and `March 2024 PST` keep their year.
    func isClockStart(_ k: Int, zoned: Bool = true) -> Bool {
        guard let number = integer(k) else { return false }
        if isType(k + 1, .colon) && glued(k) || meridiem(k + 1) != nil { return true }
        guard zoned, !followsRelativeDay(k) else { return false }
        return number.digits == 4 && (isClockZone(k + 1) || isAirportCode(k + 1)) || number.digits == 2 && (13...23).contains(number.value) && isClockZone(k + 1) && month(k - 1) == nil
    }

    // MARK: Numeric dates

    /// With `impossible`, the run of a date whose month lacks its day instead (`2025-02-30`, `02/30/2024`).
    private func numericDate(_ k: Int, impossible: Bool = false) -> DateRun? {
        guard let first = integer(k), glued(k) else { return nil }
        let separator = token(k + 1)
        let isDash = separator?.is(.operator, .subtractionOperator) ?? false
        let isSlash = separator?.is(.operator, .divisionOperator) ?? false
        guard isDash || isSlash, glued(k + 1), let second = integer(k + 2) else { return nil }
        let third = glued(k + 2) && token(k + 3)?.stringValue == separator?.stringValue && glued(k + 3) ? integer(k + 4) : nil
        guard third == nil || !continuesChain(k) else { return nil }
        if first.digits == 4, let third, second.digits == 2, third.digits == 2 {
            guard impossible ? (isDash || isReadYear(first.value)) && isImpossible(year: first.value, month: second.value, day: third.value)
                : environment.isValid(year: first.value, month: second.value, day: third.value) else { return nil }
            return DateRun(start: k, end: k + 5, core: .calendar(year: first.value, month: second.value, day: third.value, weekday: nil))
        }
        let padded = first.digits == 2 && second.digits == 2
        guard isSlash || padded && third != nil || readsDashedPairs() else { return nil }
        let year = third.flatMap { Self.year(digits: $0.digits, value: $0.value, text: token(k + 4)?.stringValue ?? "") }
        guard third == nil && !impossible || year != nil else { return nil }
        // `1/1/2024` is a date with a year from 1900 to 2100, unless a unit or `%` makes that an amount (`1/1/2024 kg` = 2,024/kg);
        // `1/1/24` and `1/1/2200` need two digits each or a duration on the line.
        let writtenYear = isSlash && first.digits <= 2 && second.digits <= 2 && third?.digits == 4 && (1900...2100).contains(year ?? 0)
            && !isType(k + 5, .unit) && !isType(k + 5, .percentageSymbol)
        guard hasDateContext || padded && third != nil || writtenYear else { return nil }
        guard third != nil || takesYearless(k) else { return nil }
        guard let year else {
            return environment.yearlessDate(first.value, second.value).map { DateRun(start: k, end: k + 3, core: .calendar(year: nil, month: $0.month, day: $0.day, weekday: nil)) }
        }
        let orders = readsMonthFirst ? [(first.value, second.value), (second.value, first.value)] : [(second.value, first.value)]
        let valid = orders.first { environment.isValid(year: year, month: $0.0, day: $0.1) }
        let lacking = impossible && valid == nil && third?.digits == 4 && isReadYear(year) ? orders.first { isImpossible(year: year, month: $0.0, day: $0.1) } : nil
        guard let (month, day) = impossible ? lacking : valid else { return nil }
        return DateRun(start: k, end: k + 5, core: .calendar(year: year, month: month, day: day, weekday: nil))
    }

    /// `2025-02-30`, `Feb 30 2024`, `02/30/2024`: a date with a four-digit year whose month lacks its day is a date without a value.
    /// `2024-13-45`, `Feb 32 2024`, `Feb 30` and `Feb 30 24` are numbers.
    @inline(never)
    private func impossibleDate(_ start: Int, from k: Int) -> (Int, Token)? {
        guard readsImpossibleDates, var run = numericDate(k, impossible: true) ?? impossibleNamedDay(k) else { return nil }
        run.start = start
        return (run.end, token(.datestamp, .notSpecified, run, value: .error(.Other)))
    }

    /// A clock before the day belongs to it (`5pm Feb 30 2024`, `5pm on Feb 30 2024`).
    private func impossibleClockDate(_ k: Int) -> (Int, Token)? {
        guard readsImpossibleDates, let clock = clockRun(k) else { return nil }
        return impossibleDate(k, from: isType(clock.end, .prepositionWord, .prepositionWordOn) ? clock.end + 1 : clock.end)
    }

    private func impossibleNamedDay(_ k: Int) -> DateRun? {
        guard let run = calendarDate(k), case .calendar(let year?, let month, let day?, _)? = run.core, isImpossible(year: year, month: month, day: day),
              integer(k)?.digits == 4 || integer(run.end - 1)?.digits == 4 && !isType(run.end - 2, .prepositionWord) else { return nil }
        return run
    }

    private func isImpossible(year: Int, month: Int, day: Int) -> Bool {
        year <= DateEnvironment.lastYear && (1...12).contains(month) && (1...31).contains(day) && !environment.isValid(year: year, month: month, day: day)
    }

    /// The years a numeric date is read in, however it is written (`01/01/3001` is a division).
    private func isReadYear(_ year: Int) -> Bool {
        (1900...3000).contains(year)
    }

    /// Three glued numbers from `k` that a glued `-` or `/` continues on either side are a sum, not a date (`12-14-16-18` = -36,
    /// `1-12-14-16` = -41, `12/14/16-3`; `12-14-16+3` and `12-14-16 - 3` are dates).
    private func continuesChain(_ k: Int) -> Bool {
        let isChainSign = { (j: Int) in isType(j, .operator, .subtractionOperator) || isType(j, .operator, .divisionOperator) }
        return glued(k + 4) && isChainSign(k + 5) || k > 1 && glued(k - 1) && isChainSign(k - 1) && glued(k - 2) && token(k - 2)?.type == .number
    }

    /// With calendar calculations or units off a dashed pair is a date only as `MM-DD-YY` (`12-25 - 1 week` = -14 weeks).
    @inline(never)
    private func readsDashedPairs() -> Bool {
        context.customization.featureFlags.calendarCalculations && context.customization.featureFlags.units
    }

    /// A yearless `3/4` is a date before a calendar amount (`3/4 + 1 day`, `12/25 3pm - 2 weeks`; not `3/4 + 2 hours`), after a date
    /// preposition (`days since 3/4`, `3 days after 1/2`), or beside another (`3/10 - 3/4 in days`); `1/2 day`, `1 day + 12/25` and
    /// `12/25 foo + 1 day` stay fractions.
    private func takesYearless(_ k: Int) -> Bool {
        let end = k + 3
        var j = end
        if isType(j, .prepositionWord, .prepositionWordAt) { j += 1 }
        if let clock = clockRun(j) { j = clock.end }
        if j == end, let next = token(end), [.unit, .unitExpression, .number].contains(next.type) { return false }
        if let before = token(k - 1) {
            let prepositions: [TokenSubType] = [.prepositionWordSince, .prepositionWordUntil, .prepositionWordFrom, .prepositionWordAfter, .prepositionWordBefore, .prepositionWordOn]
            if before.type == .prepositionWord && prepositions.contains(before.subType) || before.is(.converterSymbol, .converterSymbolTo) || isWord(k - 1, "between") { return true }
            if isDateEnd(k - 2), before.is(.operator, .subtractionOperator) || before.is(.conjunctionWord, .conjunctionWordAnd) { return true }
        }
        if isType(end, .converterSymbol, .converterSymbolTo) || isType(end, .operator, .subtractionOperator), let first = integer(end + 1),
           let separator = token(k + 1)?.subType, isType(end + 2, .operator, separator), let second = integer(end + 3),
           [(first.value, second.value), (second.value, first.value)].contains(where: { (1...12).contains($0.0) && (1...31).contains($0.1) }) {
            return true
        }
        // The `1/2` of `2 1/2 + 2 weeks` is a fraction.
        return isShiftedByDays(j) && !isType(k - 1, .number)
    }

    /// `+ 1 day`, `- 2 weeks` at `k`: a sign and an amount of a day or more (`2024 + 1 day` = 2024, `3/4 + 1 day`).
    private func isShiftedByDays(_ k: Int) -> Bool {
        guard isType(k, .operator, .additionOperator) || isType(k, .operator, .subtractionOperator), let amount = token(k + 1) else { return false }
        let unit = amount.type == .number ? token(k + 2)?.value?.unitValue : amount.value?.unitExpressionValue?.unit
        return unit.map { Self.calendarUnits.contains($0.identifier) } ?? false
    }

    private static let calendarUnits: Set<UnitIdentifier> = [.days, .weekdays, .nights, .weeks, .months, .years]

    /// `28.9.2028`, `1.2.3` (February 1, 2003), `2028.10.31`: a dotted date outside month-first locales, lexed as one word or number.
    private func dotDate(_ k: Int) -> DateRun? {
        guard !readsMonthFirst, let token = token(k), token.type == .wordComment || token.type == .number, token.subtokens == nil,
              token.stringValue.utf8.contains(UInt8(ascii: ".")) else { return nil }
        let parts = token.stringValue.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.count <= 4 && $0.allSatisfy(\.isASCIIDigit) }), parts[1].count <= 2 else { return nil }
        let yearFirst = parts[0].count == 4
        guard yearFirst ? parts[2].count <= 2 : parts[0].count <= 2 else { return nil }
        let text = yearFirst ? parts[0] : parts[2]
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == 3 else { return nil }
        let value = yearFirst ? numbers[0] : numbers[2]
        guard let year = text.count == 1 ? 2000 + value : Self.year(digits: text.count, value: value, text: text) else { return nil }
        let month = numbers[1], day = yearFirst ? numbers[2] : numbers[0]
        guard environment.isValid(year: year, month: month, day: day) else { return nil }
        var run = DateRun(start: k, end: k + 1, core: .calendar(year: year, month: month, day: day, weekday: nil))
        run.retyped[k] = [retyped(k, .dateComponents)]
        return run
    }

    /// `70` and `070` are 1970, `49` and `049` are 2049; a three-digit year needs its leading zero (`125` is no year).
    private static func year(digits: Int, value: Int, text: String) -> Int? {
        if digits == 4 { return value }
        guard digits == 2 || digits == 3 && text.hasPrefix("0") else { return nil }
        return value < 50 ? 2000 + value : 1900 + value
    }

    // MARK: Clock times

    func clockRun(_ k: Int, zoneTime: Bool = true) -> DateRun? {
        guard let clock = clock(k), !isBeforeOpenYear(clock.end) else { return nil }
        return zoned(clock, zoneTime: zoneTime)
    }

    /// `until`, `since` or `from` and a year at `k`: a clock before them is none (`3pm until 2025` = 2,025, `today 3pm since 2025`),
    /// unless the year has a zone, month or clock (`3pm until 2025 PST` = 12 hours 25 min).
    private func isBeforeOpenYear(_ k: Int) -> Bool {
        guard let word = token(k), word.type == .prepositionWord,
              [.prepositionWordUntil, .prepositionWordSince, .prepositionWordFrom].contains(word.subType) else { return false }
        return yearNumber(k + 1, short: false) != nil && placeZone(k + 2) == nil && zone(k + 2) == nil && month(k + 2) == nil && clock(k + 2) == nil
    }

    /// `today at 18:47:21 EST`: a seconds clock beside a day takes its zone as a clock does.
    private func secondsClockRun(_ k: Int, zoneTime: Bool) -> DateRun? {
        secondsClock(k).map { zoned($0, zoneTime: zoneTime) }
    }

    private func zoned(_ clock: DateRun, zoneTime: Bool) -> DateRun {
        var run = clock
        // `5pm Paris 3pm`: a zone before another clock belongs to that clock.
        if let zone = placeZone(run.end) ?? zone(run.end), bindsRight(zone.end) { return run }
        takeZone(&run, zoneTime: zoneTime)
        return run
    }

    /// A zone after a run (`5pm EST`, `3pm March 4 EST time`) sets its zone, with a following `time` word.
    private func takeZone(_ run: inout DateRun, zoneTime: Bool = true) {
        guard var zone = placeZone(run.end) ?? zone(run.end) else { return }
        if zoneTime, isType(zone.end, .dateWord, .dateWordTime) {
            zone.retyped = [:]
            zone.phrases = [(zone.start, zone.end + 1, .timezone)]
            zone.end += 1
        }
        run.zone = zone.zone
        run.retyped.merge(zone.retyped)
        run.phrases += zone.phrases
        run.end = zone.end
    }

    /// A zone between two clock times belongs to the second: `5pm Paris 3pm` is 5pm, then 3pm in Paris (`Paris 3pm` alone is
    /// a word and a clock; `5pm hyderabad india 5pm` keeps the second clock in GMT, the first having its zone). Not when a
    /// converter follows the second: `3pm Paris 4pm in Tokyo` is 3pm in Paris, then 4pm converted.
    private func zoneFirstClock(_ k: Int) -> DateRun? {
        // After `now` too, which takes no clock (`now EST 4pm` is now, then 4pm EST).
        guard k > 0, let last = lastDate(endingAt: k - 1), let stampType = last.stampType,
              last.subType == .clockstamp || stampType == .now, !last.hasZone,
              let zone = placeZone(k) ?? zone(k), bindsRight(zone.end), let clock = clock(zone.end) else { return nil }
        var run = DateRun(start: k, end: clock.end, clock: clock.clock)
        run.zone = zone.zone
        run.retyped = zone.retyped.merging(clock.retyped)
        run.phrases = zone.phrases + clock.phrases
        return run
    }

    /// A clock at `k` takes the zone before it (zoneFirstClock), unless `in` or a zone of its own follows it (`3pm Paris 4pm in
    /// Tokyo`, `3pm EST 4pm London`; `3pm EST 4pm to JFK` binds).
    private func bindsRight(_ k: Int) -> Bool {
        guard let clock = clock(k) else { return false }
        return !isType(clock.end, .converterSymbol, .converterSymbolIn) && placeZone(clock.end) == nil && zone(clock.end) == nil
    }

    private func clock(_ k: Int) -> DateRun? {
        guard let token = token(k) else { return nil }
        // A named clock is a date components child (`noon`, `March 4 noon`, `today at noon`).
        if token.is(.dateWord, .dateWordMidday) || token.is(.dateWord, .dateWordMidnight) {
            var run = DateRun(start: k, end: k + 1, clock: ClockTime(hour: token.is(.dateWord, .dateWordMidday) ? 12 : 0, minute: 0))
            run.retyped[k] = [retyped(k, .dateComponents)]
            return run
        }
        guard token.type == .number || token.type == .unitExpression else { return nil }
        if let military = military(k) { return military }
        if let hourH = hourH(k) { return hourH }
        if isType(k - 1, .colon), glued(k - 1), integer(k - 2) != nil, glued(k - 2) { return nil }
        if let hour = integer(k), hour.digits == 2, (13...23).contains(hour.value), isClockZone(k + 1), isClockStart(k) {
            return DateRun(start: k, end: k + 1, clock: ClockTime(hour: hour.value, minute: 0))
        }
        // `€20 CLT` = 8:00 PM CLT: the amount after a currency symbol reads as the hour.
        if token.type == .unitExpression, case .unitExpression(let money)? = token.value, money.unit.unitType == .currency, token.children.count == 2,
           token.children[0].type == .unit, token.children[1].stringValue.count == 2, token.children[1].stringValue.allSatisfy(\.isASCIIDigit),
           let hour = Int(token.children[1].stringValue), (13...23).contains(hour), isClockZone(k + 1) {
            var run = DateRun(start: k, end: k + 1, clock: ClockTime(hour: hour, minute: 0))
            run.retyped[k] = [token.children[0].retyped(.wordComment, .notSpecified, keepChildren: false), token.children[1]]
            return run
        }
        if let hour = integer(k), hour.digits == 4, hour.value / 100 < 24, hour.value % 100 < 60, isClockZone(k + 1) || isAirportCode(k + 1), !followsRelativeDay(k) {
            return DateRun(start: k, end: k + 1, clock: ClockTime(hour: hour.value / 100, minute: hour.value % 100))
        }
        if let hour = integer(k), hour.digits == 2, (13...23).contains(hour.value), isAirportCode(k + 1) {
            return DateRun(start: k, end: k + 1, clock: ClockTime(hour: hour.value, minute: 0))
        }
        if let hour = integer(k), hour.digits <= 2 {
            if isType(k + 1, .colon), glued(k), glued(k + 1), let minute = integer(k + 2), minute.digits == 2 || isType(k + 3, .colon) && glued(k + 2) && glued(k + 3) && secondsValue(k + 4) != nil {
                var end = k + 3
                var second: Int?
                var nanosecond: Int?
                if isType(k + 3, .colon), glued(k + 2), glued(k + 3), let seconds = secondsValue(k + 4) {
                    second = seconds.second
                    nanosecond = seconds.nanosecond
                    end = k + 5
                }
                // `9:60:00 pm` = 10:00 PM, `1:59:75 pm` = 2:00 PM: with seconds and a meridiem, minutes and seconds past 59 carry.
                guard minute.value < 60 || second != nil && meridiem(end) != nil else { return nil }
                if let pm = meridiem(end) {
                    guard let total = (Decimal(hour.value * 3600) + Decimal(minute.value) * 60 + Decimal(second ?? 0)).checkedInt else { return nil }
                    var run = DateRun(start: k, end: end + 1, clock: ClockTime(hour: Self.hour(total / 3600, pm: pm), minute: total / 60 % 60, second: second.map { _ in total % 60 }, nanosecond: nanosecond))
                    if second != nil { run.phrases.append((k, end + 1, .dateComponents)) }
                    return run
                }
                guard second == nil, hour.value < 24 else { return nil }
                return DateRun(start: k, end: end, clock: ClockTime(hour: daytime(hour.value), minute: minute.value))
            }
            if let pm = meridiem(k + 1), hour.value < 24 {
                return DateRun(start: k, end: k + 2, clock: ClockTime(hour: Self.hour(hour.value, pm: pm), minute: 0))
            }
            return nil
        }
        if token.is(.number, .decimalNumber), token.subtokens == nil, let pm = meridiem(k + 1) {
            let parts = token.stringValue.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].count <= 2, !parts[1].isEmpty, parts[1].allSatisfy(\.isASCIIDigit), let hour = Int(parts[0]) else { return nil }
            // `9.00pm` = 12:09 AM: two or more zeros read the hour as minutes past midnight; `9.5pm` = 9:50 PM, `9.60pm` = 9:00 PM.
            if parts[1].count >= 2, parts[1].allSatisfy({ $0 == "0" }) {
                return hour < 60 ? DateRun(start: k, end: k + 2, clock: ClockTime(hour: 0, minute: hour)) : nil
            }
            guard hour < 24, let minute = Int((parts[1] + "0").prefix(2)) else { return nil }
            return DateRun(start: k, end: k + 2, clock: ClockTime(hour: Self.hour(hour, pm: pm), minute: minute < 60 ? minute : 0))
        }
        return nil
    }

    private func military(_ k: Int) -> DateRun? {
        guard let token = token(k), token.type == .unitExpression, case .unitExpression(let expression)? = token.value,
              expression.unit.identifier == .hours, token.children.count == 2, token.children[1].stringValue == "h" else { return nil }
        let digits = token.children[0].stringValue
        guard digits.count == 4, digits.allSatisfy(\.isASCIIDigit), let value = Int(digits), value / 100 < 24, value % 100 < 60 else { return nil }
        return DateRun(start: k, end: k + 1, clock: ClockTime(hour: value / 100, minute: value % 100))
    }

    /// `5h30` = 5:30 AM, `23h59`: an hour amount in `h` with glued digits of minutes is a clock as `hourClock` reads them. After a scaled
    /// hour (`5kh1#` = 5:01 AM, lexed per character) one digit is enough.
    private func hourH(_ k: Int) -> DateRun? {
        guard let token = token(k), token.type == .unitExpression, case .unitExpression(let expression)? = token.value,
              expression.unit.identifier == .hours, token.children.count == 2, token.children[1].stringValue == "h", glued(k),
              let minutes = self.token(k + 1), minutes.is(.number, .decimalNumber), minutes.subtokens == nil else { return nil }
        let hourText = token.children[0].stringValue, digits = hourText.prefix { $0.isASCIIDigit }
        let clock: ClockTime
        if digits.count < hourText.count {
            guard !digits.isEmpty, digits.count <= 2, let hour = Int(digits), hour < 24, hourText.dropFirst(digits.count).allSatisfy(\.isLetter),
                  minutes.stringValue.allSatisfy(\.isASCIIDigit), (1...2).contains(minutes.stringValue.count), let minute = Int(minutes.stringValue), minute < 60 else { return nil }
            clock = ClockTime(hour: hour, minute: minute)
        } else {
            guard let read = Self.hourClock(hour: hourText, minutes: minutes.stringValue) else { return nil }
            clock = read
        }
        var run = DateRun(start: k, end: k + 2, clock: clock)
        run.retyped[k] = token.children
        return run
    }

    /// The clock an hour written before `h` and its glued minutes make: the hour a whole number under 24 in at most three digits,
    /// the minutes digits under 60, both together three digits or more (`5h30`, `05h1`, `00h5`, `5h000`, `012h30`; `5h1`, `0h5`,
    /// `24h00`, `5h60` and `5.5h30` stay hours). The units stage asks it too, with units off (`5h30` = 5:30 AM, `5h60` = 5).
    static func hourClock(hour: String, minutes: String) -> ClockTime? {
        guard (1...3).contains(hour.count), hour.allSatisfy(\.isASCIIDigit), let value = Int(hour), value < 24, !minutes.isEmpty,
              minutes.allSatisfy(\.isASCIIDigit), let minute = Int(minutes), minute < 60, hour.count + minutes.count >= 3 else { return nil }
        return ClockTime(hour: value, minute: minute)
    }

    private func secondsValue(_ k: Int) -> (second: Int, nanosecond: Int?)? {
        guard let token = token(k), token.is(.number, .decimalNumber), token.subtokens == nil else { return nil }
        let parts = token.stringValue.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts[0].isEmpty, let second = Int(parts[0]) else { return nil }
        guard parts.count == 2 else { return (second, nil) }
        let fraction = Decimal(string: "0." + parts[1], locale: NumberSyntax.posix) ?? 0
        return (second, NSDecimalNumber(decimal: fraction * 1_000_000_000).intValue)
    }

    private func isClockEnd(_ k: Int) -> Bool {
        meridiem(k) != nil || isType(k, .dateWord, .dateWordMidday) || isType(k, .dateWord, .dateWordMidnight) || integer(k) != nil && isType(k - 1, .colon)
    }

    func meridiem(_ k: Int) -> Bool? {
        guard let token = token(k), token.type == .dateWord else { return nil }
        switch token.subType {
        case .dateWordAm: return false
        case .dateWordPm: return true
        default: return nil
        }
    }

    static func hour(_ hour: Int, pm: Bool) -> Int {
        hour > 12 && pm ? hour : hour % 12 + (pm ? 12 : 0)
    }

    private func daytime(_ hour: Int) -> Int {
        guard environment.options.clockTimeInterpretationBehavior == .preferDaytimeForAmbiguous12HourTimes, (1...5).contains(hour) else { return hour }
        return hour + 12
    }

    private func isAfterNonMoneyAmount(_ k: Int) -> Bool {
        guard case .unitExpression(let expression)? = token(k - 1)?.value, token(k - 1)?.type == .unitExpression else { return false }
        return !expression.unit.identifier.isCurrency
    }

    /// `H:MM` from 24 hours on is a timespan, `2:30 hours` too, and any `H:MM` without a meridiem after an amount other than money
    /// (`5 kg 12:30` = 12 hours 30 min; `$5 12:30` and `5 kg 12:30pm` keep the clock).
    private func longClock(_ k: Int) -> (Int, Token)? {
        guard let found = colonTimespan(k), let hour = integer(k), hour.value >= 24 || isAfterNonMoneyAmount(k) && meridiem(k + 3) == nil else { return nil }
        return found
    }

    /// `H:MM` with two-digit minutes under 60 as hours and minutes (`100:30` = 4 days 4 hours 30 min; `12:5` and `12:60` are none).
    private func colonTimespan(_ k: Int) -> (Int, Token)? {
        guard let hour = integer(k), isType(k + 1, .colon), glued(k), glued(k + 1), let minute = integer(k + 2), minute.digits == 2, minute.value < 60,
              !(isType(k + 3, .colon) && glued(k + 2)) else { return nil }
        return colonTimespan(k, hour: hour.value, minute: minute.value)
    }

    @inline(never)
    private func colonTimespan(_ k: Int, hour: Int, minute: Int) -> (Int, Token)? {
        let timespan = Timespan(dateComponents: DateComponents(hour: hour, minute: minute))
        return (k + 3, make(.timespan, k, k + 3, value: .timespan(timespan)))
    }

    // MARK: Converter targets

    /// `to CET`, `in UTC+3`: the zone after a converter symbol; `local` is none (`5pm EST to local` stays 5:00 PM EST).
    /// After `now in`, a `time` belongs to the zone (`now in UTC time` stays now); after other dates it is a function.
    private func zoneTarget(_ k: Int) -> (Int, Token)? {
        guard let run = zone(k), let zone = run.zone else { return nil }
        let found = (zone: zone, end: run.end + (followsNow(k - 1) && isType(run.end, .dateWord, .dateWordTime) ? 1 : 0))
        var token = context.source.token(.timezone, spanning: Array(atoms[sig[k]...sig[found.end - 1]]), keepChildren: false)
        token.metadata = TokenMetadata(timeZone: found.zone)
        return (found.end, token)
    }

    private func followsNow(_ k: Int) -> Bool {
        isType(k, .converterSymbol, .converterSymbolIn) && lastDate(endingAt: k - 1)?.stampType == .now
    }

    /// `to dd/MM/yyyy`, `as EEEE` after a datestamp: a date format template (R-L7).
    private func template(_ k: Int) -> (Int, Token)? {
        guard isType(k, .converterSymbol), lastDate(endingAt: k - 1)?.type == .datestamp else { return nil }
        guard let first = token(k + 1), Self.isLetterPiece(first.stringValue), first.stringValue != "a" else { return nil }
        var end = k + 2
        // A date-seeking parse reads `a` as am, which ends the template (`5:30pm to h:mm a` = 5:30).
        let isMeridiem = { (token: Token) in self.environment.options.seeksDate && token.is(.dateWord, .dateWordAm) }
        while let token = token(end), Self.isLetterPiece(token.stringValue) && !isMeridiem(token) || Self.separators.contains(token.stringValue) { end += 1 }
        while Self.separators.contains(token(end - 1)!.stringValue) { end -= 1 }
        let final = token(end - 1)!
        let text = context.source.string(Token.Range(location: first.range.location, length: final.range.upperBound - first.range.location))
        let parts = atoms[sig[k]...sig[end - 1]].map { [.wordComment, .unidentified, .dateWord].contains($0.type) ? $0.retyped(.wordComment, .notSpecified, keepChildren: false) : $0 }
        var token = context.source.token(.converter, spanning: Array(parts))
        token.metadata = TokenMetadata(value: .rawString(text), converterIdentifier: .toDateFormatWithTemplate)
        return (end, token)
    }

    /// The pattern letters; `G`, `Q`, `L`, `k`, `c` and the rest leave the date as it is.
    private static let patternLetters = Set("adehmsvwyzDEHMSTVYZ")

    private static let separators: Set<String> = ["/", "-", ":", ".", ",", "|", "*", "+", "&", "^"]

    /// `dd`, `MMM` or `d.M.yy`: runs of one pattern letter, split only by separators (`Mdyy` and `yyyyMMdd` are not templates).
    private static func isLetterPiece(_ text: String) -> Bool {
        let runs = text.split(whereSeparator: { ".-/:,".contains($0) })
        return !runs.isEmpty && runs.allSatisfy { run in patternLetters.contains(run.first!) && run.allSatisfy { $0 == run.first } }
    }

    // MARK: Time zones

    private func zone(_ k: Int) -> DateRun? {
        guard let text = word(k) ?? (token(k)?.type == .unit ? token(k)?.stringValue : nil) else { return nil }
        if let offset = offsetZone(k) { return offset }
        if let zone = TimeZones.named(text, followedBy: word(k + 1), options: context.customization.featureFlags.timeZoneParsingOptions), zonePlace(k) == nil {
            var run = DateRun(start: k, end: k + zone.words)
            run.zone = zone.zone
            if zone.words == 1 {
                var zoneToken = retyped(k, .timezone)
                zoneToken.metadata = TokenMetadata(timeZone: zone.zone)
                run.retyped[k] = [zoneToken]
            } else {
                run.phrases.append((k, k + zone.words, .timezone))
            }
            return run
        }
        return nil
    }

    /// A place after a clock time is its zone: `5pm London`, `5pm in New York`, `5pm x` with `x = Paris`.
    private func placeZone(_ k: Int) -> DateRun? {
        if let variable = token(k), variable.type == .variable,
           case .place(let place)? = context.variables.allVariables().first(where: { $0.name == variable.stringValue })?.definition?.resolved {
            var run = DateRun(start: k, end: k + 1)
            run.zone = place.timeZone
            return run
        }
        guard let found = zonePlace(k) else { return nil }
        var run = DateRun(start: k, end: k + found.length)
        run.zone = found.place.timeZone
        run.phrases.append((k, k + found.length, .timezone))
        return run
    }

    /// The place named at `k`; a one-word place that is a month or weekday is the date word (`5pm SAT`, `17:00 JAN`).
    private func zonePlace(_ k: Int) -> (place: Place, length: Int)? {
        guard k >= 0, k < sig.count, ParseContext.placeStarts.contains(atoms[sig[k]].type), let found = context.place(at: k, { token($0) }) else { return nil }
        if found.length == 1, let text = word(k), words.month(text) != nil || words.weekday(text) != nil { return nil }
        return found
    }

    /// An airport name or code in capitals takes a four-digit clock time like a zone code (`2024 SGN`, `2024 HEATHROW`; `2024 Paris`
    /// stays a number), and an hour from 13 to 23 (`20 LHR` is 8:00 PM).
    private func isAirportCode(_ k: Int) -> Bool {
        guard let found = zonePlace(k), case .airport = found.place.type else { return false }
        return (k..<k + found.length).allSatisfy { token($0).map { isCodeCase($0.stringValue) } == true }
    }

    /// Codes take a clock in capitals; seeking a date, in lower case too (`20 est`, `1730 est`, `20 lhr`; `20 Est` stays 20).
    private func isCodeCase(_ text: String) -> Bool {
        text == text.uppercased() || environment.options.seeksDate && text == text.lowercased()
    }

    /// A clock time's zone takes a `time` after it (`3pm Paris time`, `3pm EST time`), except after a date of its own words
    /// (`March 4`, `friday`, `next friday`): `March 4 3pm Paris time` leaves the `time` out.
    /// `Monday 2024 PST` and `today 1730 PST` keep the number: a weekday or relative day takes no four-digit clock.
    private func followsRelativeDay(_ k: Int) -> Bool {
        relativeWord(k - 1) != nil || word(k - 1).flatMap(words.weekday) != nil
    }

    private static func isNow(_ core: DateCore?) -> Bool {
        if case .relative(.now)? = core { true } else { false }
    }

    private static func isMonth(_ core: DateCore?) -> Bool {
        if case .month? = core { true } else { false }
    }

    private static func isMonthOnly(_ core: DateCore?) -> Bool {
        if case .calendar(_, _, nil, _)? = core { true } else { isMonth(core) }
    }

    private static func isWeekday(_ core: DateCore?) -> Bool {
        switch core {
        case .weekday?, .qualifiedWeekday?: true
        default: false
        }
    }

    /// One word between a clock and a day joins them (`5pm foo tomorrow`, `March 5 foo 5pm`, `5pm, tomorrow`, `3pm until March 3`,
    /// `March 3 of 3pm`); not with a bare weekday, month or year (`5pm foo monday` is 5pm), nor across two words.
    func isWordBetween(_ k: Int) -> Bool {
        !isTimeWord(k) && token(k).map { [.wordComment, .unidentified, .grammarArticleWord, .comma, .prepositionWord, .grammarPossessiveWord].contains($0.type) } ?? false
    }

    /// Where a clock's day starts: right after it, after `on`, or after one word the day takes (`5pm foo tomorrow`).
    private func dayStart(_ clock: DateRun) -> Int {
        let j = clock.end
        if isType(j, .prepositionWord, .prepositionWordOn) { return j + 1 }
        if !clock.hasZone, isWordBetween(j), qualifiedMonth(j + 1) != nil { return j + 1 }
        // A preposition and `the` before a dated day (`3pm until the March 3`).
        if !clock.hasZone, isType(j, .prepositionWord), token(j + 1)?.stringValue.lowercased() == "the", let core = coreRun(j + 2), Self.takesWordBetween(core.core),
           joinsAcrossWord(j + 1) { return j + 2 }
        if !clock.hasZone, weekday(j) == nil, isWordBetween(j), let core = coreRun(j + 1), takesWord(j, core.core), joinsAcrossWord(j),
           // Not a month and year before another number (`3pm since June 2025 2027` = 2,027).
           !(Self.isMonthOnly(core.core) && integer(core.end) != nil) { return j + 1 }
        return j
    }

    /// `March 5 foo 5pm`, `next week of 3pm`: a day that takes the clock one word after it.
    private func takesClockAcrossWord(_ day: DateRun, at j: Int) -> Bool {
        isWordBetween(j) && takesWord(j, day.core) && clockRun(j + 1) != nil && joinsAcrossWord(j)
    }

    /// The far side of the word must be a lone day or clock (`3pm foo March 3 3pm` is two dates), and never `now`
    /// (`3pm until now` = 30 min, `3pm foo now` = 3:00 PM).
    private func joinsAcrossWord(_ j: Int) -> Bool {
        guard let far = dateRun(j + 1), far.clock == nil || far.core == nil else { return false }
        return !Self.isNow(far.core)
    }

    /// A period and a month with a year take the clock across any word (`3pm foo next week`, `next year of 3pm`, `3pm foo April 2027`),
    /// a weekday only across a preposition (`Monday until 3pm`; `5pm foo monday` is 5pm), a bare month across an article or comma too
    /// (`3pm until April`, `3pm, April` = April 18 at 3:00 PM; `3pm foo April` is 3pm) and any word before a conversion (`3pm foo April
    /// in hours` = 15 hours).
    private func takesWord(_ j: Int, _ core: DateCore?) -> Bool {
        if Self.takesWordBetween(core) { return true }
        switch core {
        case .period?, .calendar(_?, _, nil, _)?: return true
        case .weekday?: return isType(j, .prepositionWord)
        case .month?:
            // `noon` takes one only across a preposition (`noon until April`; `noon, April` and `noon of April` are noon).
            guard integer(j - 1) != nil || isType(j - 1, .dateWord, .dateWordAm) || isType(j - 1, .dateWord, .dateWordPm) else { return isType(j, .prepositionWord) }
            let text = token(j)?.stringValue.lowercased()
            return isType(j, .prepositionWord) || isType(j, .comma) || isType(j, .dot) || text == "of" || ["the", "a"].contains(text)
                || month(j + 1).map { isType($0.1, .converterSymbol) } == true
        default: return false
        }
    }

    private static func takesWordBetween(_ core: DateCore?) -> Bool {
        switch core {
        case .calendar(_, _, let day, _)?: day != nil
        case .qualifiedWeekday?, .daysFromToday?, .edge?, .relative?, .special?: true
        default: false
        }
    }

    private static func isNamedDay(_ core: DateCore?) -> Bool {
        switch core {
        case .calendar, .weekday, .qualifiedWeekday: true
        default: false
        }
    }

    /// A four-digit number reads as a clock before an uppercase code or `UTC±H` (`2024 PST`, `1730 EST`); lowercase codes and US
    /// names keep it (`2024 pst`, `1730 ET`).
    private func isClockZone(_ k: Int) -> Bool {
        if offsetZone(k) != nil { return true }
        guard let text = word(k), isCodeCase(text), TimeZones.abbreviation(text, options: context.customization.featureFlags.timeZoneParsingOptions) != nil else { return false }
        return zone(k) != nil
    }

    private func offsetZone(_ k: Int) -> DateRun? {
        guard let text = word(k), ["utc", "gmt"].contains(text.lowercased()), TimeZones.isOneCase(text), let sign = token(k + 1), sign.type == .operator,
              sign.subType == .additionOperator || sign.subType == .subtractionOperator, glued(k + 1),
              let number = token(k + 2), number.is(.number, .decimalNumber), case .decimal(let hours)? = number.value else { return nil }
        guard let seconds = (hours * 3600).checkedInt, let zone = TimeZone(secondsFromGMT: sign.subType == .subtractionOperator ? -seconds : seconds) else { return nil }
        var run = DateRun(start: k, end: k + 3)
        run.zone = zone
        run.phrases.append((k, k + 3, .timezone))
        return run
    }

    /// `in <zone>` after a clock time without its own zone: the clock time is read in that zone. A `time` after the zone is
    /// part of it (`9am in London time`).
    private func zoneConverter(_ k: Int) -> (zone: TimeZone, end: Int)? {
        guard isType(k, .converterSymbol, .converterSymbolIn), let run = placeZone(k + 1) ?? zone(k + 1), let zone = run.zone else { return nil }
        return (zone, run.end + (isType(run.end, .dateWord, .dateWordTime) ? 1 : 0))
    }

    // MARK: Children

    func retyped(_ k: Int, _ type: TokenType, _ subType: TokenSubType = .notSpecified) -> Token {
        atoms[sig[k]].retyped(type, subType, keepChildren: false)
    }

    private func split(ordinal k: Int) -> [Token] {
        Self.leaves(ordinal: atoms[sig[k]])
    }

    func token(_ type: TokenType, _ subType: TokenSubType, _ run: DateRun, value: EvaluationResult) -> Token {
        var children: [Token] = []
        var k = run.start
        var atom = sig[run.start]
        let last = sig[run.end - 1]
        while atom <= last {
            if k < sig.count, sig[k] == atom {
                if let phrase = run.phrases.first(where: { $0.start == k }) {
                    let parts = Array(atoms[sig[phrase.start]...sig[phrase.end - 1]])
                    children.append(context.source.token(phrase.type, spanning: parts, keepChildren: false))
                    atom = sig[phrase.end - 1] + 1
                    k = phrase.end
                    continue
                }
                if let converter = run.converter, converter.start == k {
                    children.append(converterToken(converter.start, converter.end))
                    atom = sig[converter.end - 1] + 1
                    k = converter.end
                    continue
                }
                // A span's own words are words (`next quarter`), a day's qualifier is not (`next Monday`).
                children += run.retyped[k] ?? [type == .datespan && [.dateWord, .dateQualifier].contains(atoms[atom].type) && !context.preservesAllTokenTypes ? atoms[atom].asWord : child(atoms[atom])]
                k += 1
            } else {
                children.append(atoms[atom])
            }
            atom += 1
        }
        return context.source.token(type, subType, spanning: children, metadata: TokenMetadata(value: value))
    }

    /// The converter word and the place after it, one timezone token (`in New York`, `in EST time`).
    private func converterToken(_ start: Int, _ end: Int) -> Token {
        let place = Array(atoms[sig[start + 1]...sig[end - 1]])
        let parts = atoms[sig[start]..<sig[start + 1]] + [context.source.token(.timezone, spanning: place, keepChildren: false)]
        return context.source.token(.converter, spanning: Array(parts), metadata: TokenMetadata(converterIdentifier: .toTimezone))
    }

    private func child(_ token: Token) -> Token {
        switch token.type {
        case .prepositionWord, .grammarPossessiveWord, .grammarArticleWord, .comma, .dot, .unidentified, .conjunctionWord:
            // Preserved, a date keeps its punctuation and grammar words (`March 4, 2024`, `the 4th of March`, `Q1, 2024`); with
            // `cadenceParsing` the roles cadences read (`friday at 3pm`, `the 4th of March`).
            if context.preservesAllTokenTypes, token.type != .unidentified { return token }
            if context.customization.featureFlags.cadenceParsing, Engine.isCadenceRole(token) { return token }
            return token.retyped(.wordComment, .notSpecified, keepChildren: false)
        case .dateWord where !token.children.isEmpty:
            return token.retyped(.dateWord, children: token.children.map { $0.retyped(.wordComment, .notSpecified) })
        default:
            return token
        }
    }
}

extension DateEnvironment {
    func weekday(year: Int, month: Int, day: Int) -> Int? {
        guard let date = date(year: year, month: month, day: day, hour: 12) else { return nil }
        return calendar.component(.weekday, from: date)
    }
}

extension DateRun {
    var dayOfCore: Int? {
        if case .calendar(_, _, let day, _)? = core { return day }
        return nil
    }

    var monthOfCore: Int? {
        if case .calendar(_, let month, _, _)? = core { return month }
        return nil
    }

    var yearOfCore: Int? {
        if case .calendar(let year, _, _, _)? = core { return year }
        return nil
    }
}

extension Locale {
    /// Numeric dates read month first, then day first, only in the United States.
    var prefersMonthFirst: Bool {
        region?.identifier == "US"
    }
}
