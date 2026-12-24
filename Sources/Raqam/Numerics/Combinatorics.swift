import Foundation

enum Combinatorics {
    /// The ways to pick from a set, in order or not; none when more are picked than there are.
    static func selections(of picks: Int, from size: Int, ordered: Bool) -> Decimal {
        guard picks >= 0, picks <= size else { return 0 }
        let steps = ordered ? picks : min(picks, size - picks)
        var result = Decimal(1)
        var index = 1
        while index <= steps, !result.isNaN, !result.isZero {
            let factor = Decimal(size - index + 1)
            result = ordered ? result * factor : result * factor / Decimal(index)
            index += 1
        }
        return result
    }
}
