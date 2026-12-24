import Foundation

/// The workday unit of one customization: its coefficient is 1.4 days, but conversions use `hoursPerWorkday`.
final class WorkdayUnit: RaqamUnit, @unchecked Sendable {
    let hoursPerWorkday: Decimal

    init(_ unit: RaqamUnit, hoursPerWorkday: Decimal) {
        self.hoursPerWorkday = hoursPerWorkday
        super.init(identifier: unit.identifier, symbol: unit.symbol, unitDescription: unit.unitDescription, converter: unit.converter)
    }
}

/// Workday conversions: a workday is `hoursPerWorkday` hours against units shorter than a day (`1 workday in hours` = 8 hours, `40 hours in
/// workdays` = 5 workdays) and one day into calendar units (`5 workdays in days` = 5 days); calendar units into workdays use the 1.4-day
/// coefficient.
enum Workdays {
    static func value(_ value: Decimal, from: RaqamUnit, to: RaqamUnit) -> Decimal {
        if from.identifier == .weekdays, to.identifier != .weekdays, to.unitType == .duration {
            if isShorterThanDay(to) { return UnitConversion.value(value * hours(from), from: UnitIdentifier.hours.unit, to: to) }
            return UnitConversion.value(value, from: UnitIdentifier.days.unit, to: to)
        }
        if to.identifier == .weekdays, from.identifier != .weekdays, isShorterThanDay(from) {
            return CurrencyArithmetic.ratio(UnitConversion.value(value, from: from, to: UnitIdentifier.hours.unit), hours(to))
        }
        return UnitConversion.value(value, from: from, to: to)
    }

    private static func hours(_ unit: RaqamUnit) -> Decimal {
        (unit as? WorkdayUnit)?.hoursPerWorkday ?? 8
    }

    private static func isShorterThanDay(_ unit: RaqamUnit) -> Bool {
        unit.unitType == .duration && unit.converter.coefficient < UnitIdentifier.days.unit.converter.coefficient
    }
}
