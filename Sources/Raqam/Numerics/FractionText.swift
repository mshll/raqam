import Foundation

extension ResultFormatter {
    private static let vulgarFractions: [Int: [Int: String]] = [
        2: [1: "½"], 3: [1: "⅓", 2: "⅔"], 4: [1: "¼", 3: "¾"], 5: [1: "⅕", 2: "⅖", 3: "⅗", 4: "⅘"], 6: [1: "⅙", 5: "⅚"], 8: [1: "⅛", 3: "⅜", 5: "⅝", 7: "⅞"],
    ]

    /// What a fraction character stands for (`⅔` = 2/3).
    static func vulgarFraction(_ character: Character) -> Decimal? { vulgarValues[character] }

    private static let vulgarValues: [Character: Decimal] = Dictionary(uniqueKeysWithValues: vulgarFractions.flatMap { denominator, texts in
        texts.map { numerator, text in (Character(text), Decimal(numerator) / Decimal(denominator)) }
    })

    func fractionText(_ fraction: Fraction) -> String? {
        let value = fraction.decimalValue
        // A ratio as written (`(4/2)` = 4/2, `(1/3)` = 1/3).
        if fraction.style == .literalRatio, let denominator = fraction.preferredDenominator, !(value < 0) {
            return plainText((value * Decimal(denominator)).rounded(0, .plain)) + "/\(denominator)"
        }
        guard !(value < 0), let ratio = ratio(of: value, preferredDenominator: fraction.preferredDenominator) else {
            return decimalText(value)
        }
        let whole = value.rounded(0, .down)
        if ratio.denominator == 1, fraction.preferredDenominator == nil { return decimalText(whole + Decimal(ratio.numerator)) }
        let ratioText = fraction.preferredDenominator == nil ? Self.vulgarFractions[ratio.denominator]?[ratio.numerator] ?? "\(ratio.numerator)/\(ratio.denominator)" : "\(ratio.numerator)/\(ratio.denominator)"
        return value.magnitude < 1 ? ratioText : plainText(whole) + " " + ratioText
    }

    private func ratio(of value: Decimal, preferredDenominator: Int?) -> (numerator: Int, denominator: Int)? {
        let remainder = (value - value.rounded(0, .down)).parsedDouble
        let (numerator, denominator) = preferredDenominator.map { ($0 <= 2000 ? Int(remainder * Double($0)) : 0, $0) } ?? Self.rationalApproximation(remainder)
        return numerator > 0 && denominator <= 2000 ? (numerator, denominator) : nil
    }

    private static func rationalApproximation(_ value: Double) -> (Int, Int) {
        let epsilon = 1e-15
        var term = value.rounded(.down)
        var (hPrevious, kPrevious, h, k) = (1, 0, Int(term), 1)
        if value - term <= epsilon { return (h, 1) }
        var x = value - term
        repeat {
            let reciprocal = 1 / x
            term = reciprocal.rounded(.down)
            (hPrevious, kPrevious, h, k) = (h, k, hPrevious + Int(term) * h, kPrevious + Int(term) * k)
            x = reciprocal - term
        } while x > epsilon * Double(k) * Double(k)
        return (h, k)
    }
}
