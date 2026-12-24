import Foundation

/// Month, weekday, special-day and time-zone words for one vocabulary language, locale and calendar. Month and weekday names are the
/// customization calendar's, in the calendar's locale, and the Gregorian en_US names join them when that locale is not English.
final class DateWords: Sendable {
    let months: [String: Int]
    let weekdays: [String: Int]
    private let isGregorian: Bool
    private let dayNames: [String: DateCore]
    private let dayPhrases: PhraseNames
    /// The words before a period that name its first day (false) or its last (true).
    private let periodEdges: [String: Bool]
    /// Every prefix of a day's name's first word: a word that starts none skips the phrase lookups.
    private let dayStarts: Set<String>
    /// The whole first word of each name (`mother's` of `mother's day`).
    private let dayHeads: Set<String>
    let timeZoneOffsets: [String: Decimal]
    /// The locale's short quarter names (fr_FR `T1`).
    let quarterSymbols: Set<String>

    /// The inputs the words are built from.
    struct Source: Hashable {
        let locale: String
        let calendar: Calendar.Identifier
        let names: String

        init(_ customization: EngineCustomization) {
            locale = customization.locale.identifier
            calendar = customization.calendar.identifier
            names = (customization.calendar.locale.flatMap { $0.identifier.isEmpty ? nil : $0 } ?? customization.locale).identifier
        }
    }

    private init(_ source: Source) {
        var months: [String: Int] = [:]
        var weekdays: [String: Int] = ["tues": 3, "thurs": 5]
        // An English calendar gives only its own names: under a Hebrew calendar `Nisan 1` is a date and `March 18 2026` = 2,026;
        // en_US@calendar=islamic-umalqura `Muharram 3` is a date, `March 3` = 3; fr_FR@calendar=islamic `March 3` is a date.
        let names = Locale(identifier: source.names)
        var calendars = [(names, source.calendar)]
        if names.language.languageCode != "en" { calendars.append((Locale(identifier: "en_US"), .gregorian)) }
        for (locale, calendar) in calendars {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = Calendar(identifier: calendar)
            for symbols in [formatter.monthSymbols, formatter.shortMonthSymbols, formatter.standaloneMonthSymbols] {
                for (index, symbol) in (symbols ?? []).enumerated() where months[symbol.lowercased()] == nil {
                    months[symbol.lowercased()] = index + 1
                }
            }
            for symbols in [formatter.weekdaySymbols, formatter.shortWeekdaySymbols] {
                for (index, symbol) in (symbols ?? []).enumerated() where weekdays[symbol.lowercased()] == nil {
                    weekdays[symbol.lowercased()] = index + 1
                }
            }
        }
        // `в феврале` = in February: the genitive with its last letter changed.
        if StaticResources.vocabularyLanguage == "ru" {
            for (name, month) in months where name.count > 2 && ["а", "я"].contains(name.last) { months[name.dropLast() + "е"] = month }
            // `в среду`, `до пятницы`, `к понедельнику`.
            for (name, weekday) in weekdays where name.count > 3 {
                let forms = name.hasSuffix("а") ? ["у", "ы", "е"].map { name.dropLast() + $0 } : name.hasSuffix("е") ? ["я", "ю"].map { name.dropLast() + $0 } : ["а", "у", "е"].map { name + $0 }
                for form in forms { weekdays[form] = weekday }
            }
        }
        // `Sept` joins `Sep` in an English locale (ko_KR, de_DE `Sept 3` = 3), so not under a calendar without Gregorian names
        // (en_US Hebrew or Islamic `Sept 1` = 1).
        if Locale(identifier: source.locale).language.languageCode == "en", let september = months["sep"] { months["sept"] = september }
        self.months = months
        self.weekdays = weekdays
        isGregorian = source.calendar == .gregorian
        let quarters = DateFormatter()
        quarters.locale = Locale(identifier: source.locale)
        quarterSymbols = Set(quarters.shortQuarterSymbols ?? [])

        var dayNames: [String: DateCore] = [:]
        var periodEdges: [String: Bool] = [:]
        let language = StaticResources.vocabularyLanguage
        for layer in StaticResources.layers(language) {
            for (name, aliases) in StaticResources.decode([String: [String]].self, "holidays", in: layer).sorted(by: { $0.key < $1.key }) {
                guard let type = SpecialDayType(rawValue: name) else { continue }
                for alias in aliases {
                    dayNames[Self.normalized(alias)] = .special(type, year: nil)
                }
            }
            let days = StaticResources.decode([String: [String]].self, "days", in: layer)
            for (key, isEnd) in [("periodStarts", false), ("periodEnds", true)] {
                for word in days[key] ?? [] { periodEdges[word] = isEnd }
            }
            for (name, aliases) in days {
                guard let day = NamedDay(rawValue: name) else { continue }
                for alias in aliases { dayNames[Self.normalized(alias)] = day.core }
                // `来月末`, `다음 달 말`: the edge comes after the period.
                guard Self.edgesFollow(language), case .period(let period, let qualifier) = day.core, period != .week else { continue }
                for (word, isEnd) in periodEdges {
                    for alias in aliases {
                        for link in ["", " "] { dayNames[Self.normalized(alias + link + word)] = .edge(PeriodEdge(period: .relative(period, qualifier), isEnd: isEnd)) }
                    }
                }
            }
        }
        self.dayNames = dayNames
        self.periodEdges = Self.edgesFollow(language) ? [:] : periodEdges
        dayPhrases = PhraseNames(dayNames.keys)
        var dayStarts: Set<String> = []
        var dayHeads: Set<String> = []
        for name in dayNames.keys {
            let head = name.split(separator: " ").first.map(String.init) ?? name
            dayHeads.insert(head)
            for length in 1...max(1, head.count) { dayStarts.insert(String(head.prefix(length))) }
        }
        for word in self.periodEdges.keys {
            dayHeads.insert(word)
            for length in 1...word.count { dayStarts.insert(String(word.prefix(length))) }
        }
        self.dayStarts = dayStarts
        self.dayHeads = dayHeads

        let offsets = StaticResources.decode([String: String].self, "zones")
        timeZoneOffsets = offsets.compactMapValues { Decimal(string: $0, locale: NumberSyntax.posix) }
    }

    static func normalized(_ phrase: String) -> String {
        let name = PhraseNames.normalized(phrase)
        return name.unicodeScalars.contains("’") ? name.replacingOccurrences(of: "’", with: "'") : name
    }

    private static func edgesFollow(_ language: String) -> Bool { ["ja", "ko", "zh-Hans"].contains(language) }

    /// Whether `word` names the last day of the period after it, or the first; nil for any other word.
    func periodEdge(_ word: String) -> Bool? { periodEdges[word.lowercased()] }

    /// Whether a day's name can start with this word (`christ` can, `kg` cannot).
    func mayStartDayName(_ word: String) -> Bool {
        let lowered = word.lowercased()
        return dayStarts.contains(lowered.unicodeScalars.contains("’") ? lowered.replacingOccurrences(of: "’", with: "'") : lowered)
    }

    /// Whether a day's name starts with this whole word.
    func startsDayName(_ word: String) -> Bool {
        let lowered = word.lowercased()
        return dayHeads.contains(lowered.unicodeScalars.contains("’") ? lowered.replacingOccurrences(of: "’", with: "'") : lowered)
    }

    /// The day named `name`, normalized, and whether a longer name starts with it.
    func day(named name: String) -> (core: DateCore?, startsName: Bool) {
        (dayNames[name], dayPhrases.hasName(startingWith: name))
    }

    func month(_ word: String) -> Int? {
        months[word.lowercased()]
    }

    /// A name of a Gregorian month.
    func monthName(_ month: Int) -> String? {
        isGregorian ? months.filter { $0.value == month }.keys.min() : nil
    }

    func weekday(_ word: String) -> Int? {
        weekdays[word.lowercased()]
    }

    private struct Key: Hashable {
        let language: String
        let source: Source
    }

    private static let cache = Mutex(LastHitCache<Key, DateWords>(capacity: FunctionList.compileCacheCapacity))

    static func current(_ customization: EngineCustomization) -> DateWords {
        let source = Source(customization)
        let key = Key(language: StaticResources.vocabularyLanguage, source: source)
        if let words = cache.withLock({ $0[key] }) { return words }
        let words = DateWords(source)
        return cache.withLock { $0.insert(words, for: key) }
    }
}
