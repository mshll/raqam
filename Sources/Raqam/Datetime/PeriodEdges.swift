import Foundation

/// The first or the last day of a period: `end of 2027`, `Ende des Monats`, `fin avril`, `月末`.
struct PeriodEdge: Hashable {
    enum Period: Hashable {
        case relative(DatePeriod, DateQualifier)
        case month(Int, year: Int?)
        case year(Int)
    }

    var period: Period
    let isEnd: Bool
}

extension DateEnvironment {
    func resolve(_ edge: PeriodEdge) -> Datestamp? {
        let interval: DateInterval?
        switch edge.period {
        case .relative(let period, let qualifier):
            interval = resolve(.period(period, qualifier)).flatMap { calendar.dateInterval(of: period.component, for: $0.date) }
        case .month(let month, let year):
            interval = date(year: year ?? today.year!, month: month, day: 1).flatMap { calendar.dateInterval(of: .month, for: $0) }
        case .year(let year):
            interval = date(year: year, month: 1, day: 1).flatMap { calendar.dateInterval(of: .year, for: $0) }
        }
        return interval.map { self.edge(of: $0, isEnd: edge.isEnd) }
    }

    /// The first or last day of `interval`, with its year when that is not the current one.
    func edge(of interval: DateInterval, isEnd: Bool) -> Datestamp {
        let day = isEnd ? calendar.date(byAdding: .day, value: -1, to: interval.end)! : interval.start
        return stamp(day, calendar.isDate(day, equalTo: now, toGranularity: .year) ? .dayAndMonth : .dayMonthYear)
    }
}

extension DateScanner {
    func periodEdge(_ k: Int) -> DateRun? {
        guard let (edge, end) = leadingEdge(k) ?? numberedEdge(k) else { return nil }
        var run = DateRun(start: k, end: end, core: .edge(edge))
        run.phrases.append((k, end, .dateComponents))
        return run
    }

    /// `end of 2027`, `Ende April 2027`, `fin de mes`. English months and named periods are read by its functions.
    private func leadingEdge(_ k: Int) -> (PeriodEdge, end: Int)? {
        guard let word = word(k), let isEnd = words.periodEdge(word) else { return nil }
        let isEnglish = StaticResources.vocabularyLanguage == "en"
        let start = skippingLinks(k + 1)
        guard !isEnglish || start > k + 1 else { return nil }
        if let year = integer(start), year.digits == 4, !isClockStart(start) { return (PeriodEdge(period: .year(year.value), isEnd: isEnd), start + 1) }
        if !isEnglish, let month = monthNamed(start) {
            guard let year = integer(skippingLinks(start + 1)), year.digits == 4 else { return (PeriodEdge(period: .month(month, year: nil), isEnd: isEnd), start + 1) }
            return (PeriodEdge(period: .month(month, year: year.value), isEnd: isEnd), skippingLinks(start + 1) + 1)
        }
        if !isEnglish, let (period, qualifier, end) = relativePeriod(start) { return (PeriodEdge(period: .relative(period, qualifier), isEnd: isEnd), end) }
        return period(start).map { (PeriodEdge(period: .relative($0, .this), isEnd: isEnd), start + 1) }
    }

    /// `4月末`, `2027年底`: the number of the month or year before its edge.
    private func numberedEdge(_ k: Int) -> (PeriodEdge, end: Int)? {
        guard let number = integer(k), let (core, end) = dayName(k + 1), case .edge(var edge) = core else { return nil }
        switch edge.period {
        case .relative(.month, .this) where (1...12).contains(number.value): edge.period = .month(number.value, year: nil)
        case .relative(.year, .this) where number.digits == 4: edge.period = .year(number.value)
        default: return nil
        }
        return (edge, end)
    }
}
