import Foundation

/// A number as its words build it: falling terms, each under the unit of the scale words it took. `one million two hundred five` is
/// 1,000,000 of unit 1,000,000, 200 of unit 100 and 5 of unit 1. A scale word takes all terms below it (`one hundred twenty three thousand`
/// = 123,000). What does not read as one number has no `SpelledNumber`, and the pair rule of the fold answers (`five twenty` = 100,
/// `nineteen eighty four` = 1,524).
struct SpelledNumber {
    private struct Term {
        var value: Decimal
        var unit: Decimal
    }

    private var terms: [Term]
    private let isNegative: Bool
    /// Digits, a variable or a pair-rule result take a scale word but no smaller word (`20 five` = 100).
    private var isLiteral: Bool

    var value: Decimal {
        let sum = terms.reduce(Decimal(0)) { $0 + $1.value }
        return isNegative ? -sum : sum
    }

    init(literal value: Decimal) {
        terms = [Term(value: value.magnitude, unit: 1)]
        isNegative = value < 0
        isLiteral = true
    }

    /// The reading of one number word token, which may spell a scale too (`three thousand`).
    init(word: Token, value: Decimal) {
        let empty = SpelledNumber()
        self = (Self.isScale(word, value) ? empty.taking(scale: value, inEnglish: false) : empty.taking(value)) ?? SpelledNumber(literal: value)
    }

    private init() {
        terms = []
        isNegative = false
        isLiteral = false
    }

    private static let scales: [Decimal] = [15, 12, 9, 6, 3, 2].map { Decimal(sign: .plus, exponent: $0, significand: 1) }
    private static let englishScales: Set<String> = ["hundred", "thousand", "million", "billion", "trillion", "quadrillion"]

    private static func isScale(_ word: Token, _ value: Decimal) -> Bool {
        scales.contains(value) && !word.stringValue.contains(where: \.isWhitespace)
    }

    /// This number followed by a number word.
    func followed(by word: Token, _ value: Decimal, hasAnd: Bool) -> SpelledNumber? {
        guard Self.isScale(word, value) else { return taking(value, hasAnd: hasAnd) }
        return hasAnd ? nil : taking(scale: value, inEnglish: Self.englishScales.contains(word.stringValue.lowercased()))
    }

    /// This number followed by digits and their scale words (`1 million 200 thousand`).
    func followed(by next: SpelledNumber) -> SpelledNumber? {
        guard !next.isNegative, let last = terms.last, next.value < last.unit else { return nil }
        var result = self
        result.terms += next.terms
        result.isLiteral = next.isLiteral
        return result
    }

    private func taking(_ word: Decimal, hasAnd: Bool = false) -> SpelledNumber? {
        if let scale = Self.scales.first(where: { $0 <= word }) {
            return takingCount(word / scale, hasAnd: hasAnd)?.taking(scale: scale, inEnglish: false)
        }
        guard let last = terms.last, last.unit == 1 else { return appending(Term(value: word, unit: 1)) }
        guard !isLiteral, hasAnd || last.value > word else { return nil }
        return joining(word)
    }

    /// The count of a word that spells a scale too stands alone or right after tens (`twenty three thousand` = 23,000, `five three
    /// thousand` = 15,000).
    private func takingCount(_ count: Decimal, hasAnd: Bool) -> SpelledNumber? {
        guard let last = terms.last, last.unit == 1 else { return taking(count) }
        guard !isLiteral, !hasAnd, count < 10, last.value >= 20, last.value < 100, (last.value / 10).isInteger else { return nil }
        return joining(count)
    }

    private func joining(_ word: Decimal) -> SpelledNumber {
        var result = self
        result.terms[terms.count - 1].value += word
        return result
    }

    /// English scale words in a row multiply (`3 million thousand` = 3,000,000,000); elsewhere the lower one is one of its kind (fr
    /// `mille cent` = 1,100).
    private func taking(scale: Decimal, inEnglish: Bool) -> SpelledNumber? {
        var result = self
        var count = Decimal(0)
        while let last = result.terms.last, last.unit < scale {
            count += last.value
            result.terms.removeLast()
        }
        result.isLiteral = false
        if result.terms.count < terms.count { return result.appending(Term(value: count * scale, unit: scale)) }
        guard let last = terms.last, inEnglish || last.unit == scale else { return appending(Term(value: scale, unit: scale)) }
        result.terms.removeLast()
        return result.appending(Term(value: last.value * scale, unit: last.unit * scale))
    }

    /// Terms fall (`two hundred five hundred` and `three million one million` are two numbers each).
    private func appending(_ term: Term) -> SpelledNumber? {
        guard terms.last.map({ term.value < $0.unit }) ?? true else { return nil }
        var result = self
        result.terms.append(term)
        return result
    }
}
