import Foundation

extension Datespans {
    /// The amount a span is beside a number: its days, or its seconds when it covers less than one (`2 + (March 4 - 10)` = 8 days, `2 +
    /// (5pm - 3)` = 36,002 s, `12-12 - 3` in a sheet = -3 s). Only a preserved parse and a sheet keep such a range. A span that ends before
    /// it starts is empty (`10 / (Q1 - 1 year)` = Error: divide by zero).
    static func counted(_ span: Datespan) -> EvaluationResult {
        guard !span.isReversed else { return .unitExpression(UnitExpression.with(unit: .seconds, and: 0)) }
        let days = calendar.dateComponents([.day], from: span.startDate, to: span.endDate).day ?? 0
        guard days == 0 else { return .unitExpression(UnitExpression.with(unit: .days, and: Decimal(days))) }
        return .unitExpression(UnitExpression.with(unit: .seconds, and: Decimal(span.endDate.timeIntervalSince(span.startDate))))
    }

    /// The amount a span is under a percentage or an amount: a range of less than a month in its largest unit (`$5 / March 12-14`
    /// = $2.50/day, `10%/2-14` in a sheet = 5.8333333333% / week), any other in seconds (`$10 / Q1` = $0.000001286/s).
    static func measured(_ span: Datespan) -> EvaluationResult {
        let seconds = EvaluationResult.unitExpression(UnitExpression.with(unit: .seconds, and: Decimal(max(0, span.endDate.timeIntervalSince(span.startDate)))))
        guard span.type == .dateInterval, span.startDate < span.endDate,
              (calendar.dateComponents([.month], from: span.startDate, to: span.endDate).month ?? 0) == 0 else { return seconds }
        return Timespans.largestAmount(Intervals.timespan(span.startDate, span.endDate, calendar: calendar)) ?? seconds
    }
}
