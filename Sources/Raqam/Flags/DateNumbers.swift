import Foundation

extension Datestamp {
    /// A date as a number: a clock time is its hours (`10:30 to decimal` = 10.5, `5pm EST as number` = 17), a relative year its
    /// year (`this year to num` = 2,026), any other date 0 (`March 18 to decimal`, `now to decimal`).
    var decimalValue: Decimal {
        switch type {
        case .clockTime:
            let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
            return Decimal(parts.hour ?? 0) + Decimal(parts.minute ?? 0) / 60 + Decimal(parts.second ?? 0) / 3600
        case .thisYear, .lastYear, .nextYear:
            return Decimal(calendar.component(.year, from: date))
        default:
            return 0
        }
    }
}
