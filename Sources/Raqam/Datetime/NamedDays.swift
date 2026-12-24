/// A name of `days.json`: a day counted from today, or the week, month or year beside the one that holds now.
enum NamedDay: String {
    case dayBeforeYesterday, dayAfterTomorrow, inThreeDays, threeDaysAgo
    case lastWeek, thisWeek, nextWeek
    case lastMonth, thisMonth, nextMonth
    case lastYear, thisYear, nextYear
    case startOfMonth, endOfMonth, startOfYear, endOfYear

    var core: DateCore {
        switch self {
        case .threeDaysAgo: .daysFromToday(-3)
        case .dayBeforeYesterday: .daysFromToday(-2)
        case .dayAfterTomorrow: .daysFromToday(2)
        case .inThreeDays: .daysFromToday(3)
        case .lastWeek: .period(.week, .previous)
        case .thisWeek: .period(.week, .this)
        case .nextWeek: .period(.week, .next)
        case .lastMonth: .period(.month, .previous)
        case .thisMonth: .period(.month, .this)
        case .nextMonth: .period(.month, .next)
        case .lastYear: .period(.year, .previous)
        case .thisYear: .period(.year, .this)
        case .nextYear: .period(.year, .next)
        case .startOfMonth: .edge(PeriodEdge(period: .relative(.month, .this), isEnd: false))
        case .endOfMonth: .edge(PeriodEdge(period: .relative(.month, .this), isEnd: true))
        case .startOfYear: .edge(PeriodEdge(period: .relative(.year, .this), isEnd: false))
        case .endOfYear: .edge(PeriodEdge(period: .relative(.year, .this), isEnd: true))
        }
    }
}

extension DateScanner {
    /// `next week`, `la semana próxima`, `来週`.
    func relativePeriod(_ k: Int) -> (period: DatePeriod, qualifier: DateQualifier, end: Int)? {
        let found: (period: DatePeriod, qualifier: DateQualifier, end: Int)
        if let qualifier = qualifier(k), let period = period(k + 1) {
            found = (period, qualifier, k + 2)
        } else if Self.qualifierFollows, let period = period(k), let qualifier = qualifier(k + 1) {
            found = (period, qualifier, k + 2)
        } else if let (core, end) = dayName(k), case .period(let period, let qualifier) = core {
            found = (period, qualifier, end)
        } else {
            return nil
        }
        return found.qualifier == .this && asksWhich ? nil : found
    }

    /// `올해 몇 번째 날` asks for a place in the period, so the period is no date.
    private var asksWhich: Bool { sig.indices.contains { word($0)?.hasPrefix("몇") == true } }

    /// `friday next week`, `friday of next week`, `next week friday`, `来週の金曜日`.
    func weekdayOfWeek(_ k: Int) -> DateRun? {
        let core: DateCore, end: Int
        if let weekday = weekday(k), let (period, qualifier, last) = relativePeriod(skippingLinks(k + 1)), period == .week {
            (core, end) = (.weekdayOfWeek(weekday, qualifier), last)
        } else if let (period, qualifier, last) = relativePeriod(k), period == .week, let weekday = weekday(skippingLinks(last)) ?? chineseWeekday(last) {
            (core, end) = (.weekdayOfWeek(weekday, qualifier), skippingLinks(last) + 1)
        } else {
            return nil
        }
        var run = DateRun(start: k, end: end, core: core)
        run.phrases.append((k, end, .dateComponents))
        return run
    }

    /// `next friday`, `viernes próximo`. In Chinese the weekday is one of that week (`下周五`).
    func qualifiedWeekday(_ k: Int) -> DateRun? {
        let found: (weekday: Int, qualifier: DateQualifier, position: Int)
        if let qualifier = qualifier(k), let weekday = weekday(k + 1) {
            found = (weekday, qualifier, k + 1)
        } else if Self.qualifierFollows, let weekday = weekday(k), let qualifier = qualifier(k + 1) {
            found = (weekday, qualifier, k)
        } else {
            return nil
        }
        let isOfWeek = StaticResources.vocabularyLanguage == "zh-Hans"
        var run = DateRun(start: k, end: k + 2, core: isOfWeek ? .weekdayOfWeek(found.weekday, found.qualifier) : .qualifiedWeekday(found.weekday, found.qualifier))
        run.retyped[found.position] = [retyped(found.position, .dateComponents)]
        return run
    }

    private static var qualifierFollows: Bool { ["es", "fr", "it"].contains(StaticResources.vocabularyLanguage) }

    func skippingLinks(_ k: Int) -> Int {
        var k = k
        while isType(k, .grammarPossessiveWord) || isArticle(k) { k += 1 }
        return k
    }

    func isArticle(_ k: Int) -> Bool {
        isType(k, .grammarArticleWord, .definiteGrammarArticleWord) || word(k).map { Self.articles.contains($0.lowercased()) } == true
    }

    private static let articles: Set = ["the", "der", "die", "das", "den", "dem", "el", "la", "le", "il", "des", "l'"]

    /// `上周五`: the number of the day right after the week.
    private func chineseWeekday(_ k: Int) -> Int? {
        guard StaticResources.vocabularyLanguage == "zh-Hans", let word = word(k), glued(k - 1) else { return nil }
        return ["日": 1, "天": 1, "一": 2, "二": 3, "三": 4, "四": 5, "五": 6, "六": 7][word]
    }

    func qualifier(_ k: Int) -> DateQualifier? {
        guard let token = token(k), token.type == .dateQualifier else { return nil }
        return DateQualifier(token.subType)
    }

    func period(_ k: Int) -> DatePeriod? {
        guard let token = token(k), word(k) != nil || token.type == .unit else { return nil }
        guard StaticResources.vocabularyLanguage != "en" else { return Self.periods[token.stringValue.lowercased()] }
        return switch token.value?.unitValue?.identifier {
        case .weeks: .week
        case .months: .month
        case .years: .year
        default: Self.periods[token.stringValue.lowercased()]
        }
    }

    private static let periods: [String: DatePeriod] = ["week": .week, "month": .month, "year": .year]
}
