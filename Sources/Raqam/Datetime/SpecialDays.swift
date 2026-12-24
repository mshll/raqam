import Foundation

/// Special days: the date of each `SpecialDayType` in a Gregorian year, at the single-date default time.
enum SpecialDays {
    static func stamp(_ type: SpecialDayType, year: Int?, environment: DateEnvironment) -> Datestamp? {
        let hour = environment.singleDateHour
        if let year {
            guard let day = day(type, year: year), let date = environment.date(year: day.year!, month: day.month!, day: day.day!, hour: hour) else { return nil }
            var stamp = environment.stamp(date, .specialDayWithYear)
            stamp.specialDayType = type
            return stamp
        }
        let today = environment.today
        let todayStart = environment.todayDate(year: today.year!, month: today.month!, day: today.day!)!
        for candidate in [today.year!, today.year! + 1] {
            guard let day = day(type, year: candidate), let date = environment.todayDate(year: day.year!, month: day.month!, day: day.day!, hour: hour) else { continue }
            guard environment.dayStart(date) >= todayStart else { continue }
            var stamp = environment.stamp(date, .specialDay)
            stamp.specialDayType = type
            return stamp
        }
        return nil
    }

    static func day(_ type: SpecialDayType, year: Int) -> DateComponents? {
        switch type {
        case .christmasEve: DateComponents(year: year, month: 12, day: 24)
        case .christmasDay: DateComponents(year: year, month: 12, day: 25)
        case .boxingDay: DateComponents(year: year, month: 12, day: 26)
        case .newYearsEve: DateComponents(year: year, month: 12, day: 31)
        case .newYearsDay: DateComponents(year: year, month: 1, day: 1)
        case .valentinesDay: DateComponents(year: year, month: 2, day: 14)
        case .halloween: DateComponents(year: year, month: 10, day: 31)
        case .orthodoxChristmas: DateComponents(year: year, month: 1, day: 7)
        case .easterSunday: easter(year)
        case .goodFriday: shifted(easter(year), -2)
        case .holySaturday: shifted(easter(year), -1)
        case .easterMonday: shifted(easter(year), 1)
        case .orthodoxEaster: orthodoxEaster(year)
        case .orthodoxGoodFriday: shifted(orthodoxEaster(year), -2)
        case .thanksgiving: thanksgiving(year)
        case .blackFriday: shifted(thanksgiving(year), 1)
        case .chineseNewYear: chineseNewYear(year)
        case .chineseNewYearsEve: shifted(chineseNewYear(year), -1)
        case .ramadanStart: shifted(islamic(month: 9, year: year), -1)
        case .ramadanEnd: shifted(islamic(month: 10, year: year), -1)
        case .hanukkahStart: shifted(kislev25(year), -1)
        case .hanukkahEnd: shifted(kislev25(year), 7)
        }
    }

    private static let gmt = TimeZone(secondsFromGMT: 0)!

    private static var gregorian: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = gmt
        return calendar
    }

    private static func shifted(_ components: DateComponents?, _ days: Int) -> DateComponents? {
        guard let components, let date = gregorian.date(from: components), let moved = gregorian.date(byAdding: .day, value: days, to: date) else { return nil }
        return gregorian.dateComponents([.year, .month, .day], from: moved)
    }

    private static func easter(_ year: Int) -> DateComponents {
        let a = year % 19, b = year / 100, c = year % 100
        let d = b / 4, e = b % 4, f = (b + 8) / 25, g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = (h + l - 7 * m + 114) % 31 + 1
        return DateComponents(year: year, month: month, day: day)
    }

    private static func orthodoxEaster(_ year: Int) -> DateComponents? {
        let a = year % 4, b = year % 7, c = year % 19
        let d = (19 * c + 15) % 30
        let e = (2 * a + 4 * b - d + 34) % 7
        let month = (d + e + 114) / 31
        let day = (d + e + 114) % 31 + 1
        let julianToGregorian = year / 100 - year / 400 - 2
        return shifted(DateComponents(year: year, month: month, day: day), julianToGregorian)
    }

    private static func thanksgiving(_ year: Int) -> DateComponents? {
        guard let first = gregorian.date(from: DateComponents(year: year, month: 11, day: 1)) else { return nil }
        let weekday = gregorian.component(.weekday, from: first)
        let firstThursday = 1 + (5 - weekday + 7) % 7
        return DateComponents(year: year, month: 11, day: firstThursday + 21)
    }

    private static func chineseNewYear(_ year: Int) -> DateComponents? {
        var chinese = Calendar(identifier: .chinese)
        chinese.timeZone = gmt
        guard let reference = gregorian.date(from: DateComponents(year: year, month: 3, day: 1)) else { return nil }
        let components = chinese.dateComponents([.era, .year], from: reference)
        guard let start = chinese.date(from: DateComponents(era: components.era, year: components.year, month: 1, day: 1)) else { return nil }
        return gregorian.dateComponents([.year, .month, .day], from: start)
    }

    private static func islamic(month: Int, year: Int) -> DateComponents? {
        var islamic = Calendar(identifier: .islamicUmmAlQura)
        islamic.timeZone = gmt
        guard let newYear = gregorian.date(from: DateComponents(year: year, month: 1, day: 1)) else { return nil }
        let islamicYear = islamic.component(.year, from: newYear)
        for candidate in [islamicYear, islamicYear + 1] {
            guard let date = islamic.date(from: DateComponents(year: candidate, month: month, day: 1)), date >= newYear else { continue }
            return gregorian.dateComponents([.year, .month, .day], from: date)
        }
        return nil
    }

    private static func kislev25(_ year: Int) -> DateComponents? {
        var hebrew = Calendar(identifier: .hebrew)
        hebrew.timeZone = gmt
        guard let date = hebrew.date(from: DateComponents(year: year + 3761, month: 3, day: 25)) else { return nil }
        return gregorian.dateComponents([.year, .month, .day], from: date)
    }
}
