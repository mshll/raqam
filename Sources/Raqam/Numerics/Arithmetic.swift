import Foundation

enum Arithmetic {
    static func add(_ lhs: Decimal, _ rhs: Decimal) throws(EvaluationError) -> Decimal {
        try checked(lhs, rhs, lhs + rhs)
    }

    static func subtract(_ lhs: Decimal, _ rhs: Decimal) throws(EvaluationError) -> Decimal {
        try checked(lhs, rhs, lhs - rhs)
    }

    static func multiply(_ lhs: Decimal, _ rhs: Decimal) -> Decimal {
        lhs * rhs
    }

    static func divide(_ lhs: Decimal, _ rhs: Decimal) throws(EvaluationError) -> Decimal {
        if rhs == 0 { throw .DivideByZero }
        return quotient(lhs, rhs)
    }

    static func modulo(_ lhs: Decimal, _ rhs: Decimal) throws(EvaluationError) -> Decimal {
        if imprecisionBound < lhs.magnitude { throw .ImpreciseResult }
        return floorModulo(lhs, rhs)
    }

    static func power(_ base: Decimal, _ exponent: Decimal) -> Decimal {
        if base.isNaN || exponent.isNaN { return .nan }
        if exponent == 0 { return 1 }
        if exponent == 1 { return base }
        if base == 1 { return 1 }
        if base == -1 && exponent.isInteger {
            if Decimal(Int.max) < exponent || exponent < Decimal(Int.min) {
                let value = exponent.parsedDouble
                return value - 2 * (value * 0.5).rounded(.towardZero) == 0 ? 1 : -1
            }
            return (exponent.roundedInt ?? 0) & 1 == 0 ? 1 : -1
        }
        if base == 0 { return exponent.isSignMinus ? .nan : 0 }
        if exponent.isInteger { return integralPower(base, exponent) }
        let ratio = fraction(exponent, maximumDenominator: 12)
        if base.isSignMinus && ratio.map({ $0.denominator & 1 == 0 }) ?? true { return .nan }
        guard let ratio, ratio.denominator >= 2 else { return Decimal(finite: pow(base.parsedDouble, exponent.parsedDouble)) }
        return rationalPower(base, ratio.numerator, ratio.denominator)
    }

    static func scientific(_ mantissa: Decimal, exponent: Decimal) -> Decimal {
        let scale = power(10, exponent)
        guard scale == 0, -300 < exponent, let places = exponent.roundedInt else { return mantissa * scale }
        return Decimal(mantissa, timesTenTo: places)
    }

    static func result(_ value: Decimal) -> EvaluationResult {
        value.isNaN ? .error(.Infinity) : .decimal(value)
    }

    static func quotient(_ lhs: Decimal, _ rhs: Decimal) -> Decimal {
        let (value, error) = lhs.dividing(by: rhs)
        if error == .noError { return value }
        let approximation = Decimal(lhs.parsedDouble / rhs.parsedDouble)
        return error == .underflow && approximation.isNaN ? value : approximation
    }

    static func floorModulo(_ lhs: Decimal, _ rhs: Decimal) -> Decimal {
        lhs - rhs.multiplying(by: lhs.dividing(by: rhs).value.rounded(0, .down)).value
    }

    private static let imprecisionBound = Decimal(sign: .plus, exponent: 37, significand: 1)

    private static func checked(_ lhs: Decimal, _ rhs: Decimal, _ result: Decimal) throws(EvaluationError) -> Decimal {
        if lhs == 0 || rhs == 0 { return result }
        if !(imprecisionBound < lhs.magnitude) && !(imprecisionBound < rhs.magnitude) { return result }
        if result == lhs || result == rhs { throw .ImpreciseResult }
        return result
    }

    /// Overflow is NaN; a value below what a Decimal holds comes back rounded, with `.underflow`.
    private static func integerPower(_ base: Decimal, _ exponent: Int) -> (value: Decimal, error: NSDecimalNumber.CalculationError) {
        if exponent == 0 { return (1, .noError) }
        if exponent == 1 || base.isNaN { return (base, .noError) }
        var accumulator = Decimal(1), square = base, remaining = exponent
        var worst = NSDecimalNumber.CalculationError.noError
        func product(_ lhs: Decimal, _ rhs: Decimal) -> Decimal {
            let step = lhs.multiplying(by: rhs)
            if step.error != .noError { worst = step.error }
            return step.value
        }
        while true {
            if remaining & 1 == 1 {
                accumulator = product(accumulator, square)
                remaining -= 1
            }
            square = product(square, square)
            if worst == .overflow { return (.nan, .overflow) }
            let previous = remaining
            remaining >>= 1
            if previous <= 3 { break }
        }
        return (product(accumulator, square), worst)
    }

    private static func integralPower(_ base: Decimal, _ exponent: Decimal) -> Decimal {
        let viaDouble = { Decimal(finite: pow(base.parsedDouble, exponent.parsedDouble)) }
        guard Decimal(Int.min) <= exponent, exponent <= Decimal(Int.max), let n = exponent.roundedInt, n.magnitude <= 10000 else { return viaDouble() }
        let (raised, error) = integerPower(base, abs(n))
        if n >= 0 { return raised }
        let reciprocal = error == .noError ? Decimal(1).dividing(by: raised).value : 0
        if reciprocal != 0 { return reciprocal }
        // The power left the range (`10 ^ -128`, `0.5 ^ -500`). A Double covers less than a Decimal at the top.
        let approximation = viaDouble()
        return approximation.isNaN ? integerPower(Decimal(1).scaledQuotient(by: base), abs(n)).value : approximation
    }

    private static func rationalPower(_ base: Decimal, _ numerator: Int, _ denominator: Int) -> Decimal {
        let viaDouble = { Decimal(finite: pow(base.parsedDouble, Double(numerator) / Double(denominator))) }
        if denominator > 4 || abs(numerator) > 100 { return viaDouble() }
        if base.isSignMinus {
            let power = rationalPower(-base, numerator, denominator)
            return numerator & 1 == 0 || power.isNaN ? power : -power
        }
        let (raised, error) = integerPower(base, abs(numerator))
        if error == .overflow && numerator > 0 { return .nan }
        // The power of the base leaves the range, its root may not (`1e-50 ^ 1.5` = 1e-75).
        if error != .noError { return viaDouble() }
        guard let root = nthRoot(raised, denominator, digits: 20) else { return .nan }
        if numerator >= 0 { return root }
        let reciprocal = Decimal(1).dividing(by: root)
        return reciprocal.error == .underflow || reciprocal.value == 0 ? viaDouble() : reciprocal.value
    }

    private static func nthRoot(_ x: Decimal, _ n: Int, digits: Int) -> Decimal? {
        if n < 2 { return x }
        if x == 0 { return 0 }
        if x.isSignMinus {
            if n & 1 == 0 { return nil }
            return nthRoot(-x, n, digits: digits).map { -$0 }
        }
        let seed = pow(x.parsedDouble, 1.0 / Double(n))
        if !seed.isFinite { return nil }
        var guess = Decimal(seed)
        let degree = Decimal(n)
        var tolerance = Decimal(1)
        for _ in 0..<digits { tolerance /= 10 }
        var raised = integerPower(guess, n - 1).value
        var remaining = 101
        while true {
            if raised.isNaN || raised == 0 || abs(raised.parsedDouble) < 1e-100 { return nil }
            let next = ((degree - 1) * guess + x / raised) / degree
            if next.isNaN || !next.parsedDouble.isFinite { return nil }
            if !(next.magnitude * tolerance < (next - guess).magnitude) { return next }
            remaining -= 1
            if remaining == 0 { return next }
            raised = integerPower(next, n - 1).value
            guess = next
        }
    }

    private static func fraction(_ exponent: Decimal, maximumDenominator: Int) -> (numerator: Int, denominator: Int)? {
        if exponent == 0 { return nil }
        var scaled = exponent, scale = 1, steps = 0
        while true {
            let value = scaled.parsedDouble
            if value - value.rounded(.towardZero) == 0 || maximumDenominator < scale || steps > 9 { break }
            scaled *= 10
            scale *= 10
            steps += 1
        }
        if abs(scaled.parsedDouble) < 9.223372036854776e18 && scale <= maximumDenominator, let n = scaled.roundedInt {
            let divisor = integerGCD(n, scale)
            if divisor > 0 { return (n / divisor, scale / divisor) }
        }
        let x = exponent.parsedDouble
        if !x.isFinite { return nil }
        let whole = x.rounded(.down)
        let limit = Double(maximumDenominator)
        var remainder = x - whole
        var h = whole, k = 1.0, hPrevious = 1.0, kPrevious = 0.0
        if abs(x - whole) >= 1e-15 && remainder > 1e-10 && maximumDenominator > 1 {
            var terms = 0
            while true {
                let reciprocal = 1 / remainder
                if !reciprocal.isFinite { break }
                let term = reciprocal.rounded(.down)
                let hNext = hPrevious + h * term, kNext = kPrevious + k * term
                remainder = reciprocal - term
                (hPrevious, kPrevious, h, k) = (h, k, hNext, kNext)
                let stop = !hNext.isFinite || !kNext.isFinite || abs(reciprocal - term) < 1e-15
                let proceed = !stop && remainder > 1e-10 && kNext < limit && terms < 19
                terms += 1
                if !proceed { break }
            }
        }
        guard k > 0, k <= limit, h.isFinite, abs(h) < 9.223372036854776e18, abs(h / k - x) < 1e-10 else { return nil }
        return (Int(h), Int(k))
    }

    private static func integerGCD(_ a: Int, _ b: Int) -> Int {
        var (a, b) = (abs(a), abs(b))
        while b != 0 { (a, b) = (b, a % b) }
        return a
    }
}

// WARNING: NSDecimal calls round half to even and Swift Decimal operators round plainly. Changing which one a step uses changes the last
// digits.
extension Decimal {
    private static let lowestExponent = -128, highestExponent = 127

    /// `Decimal(Double)` gives NaN from about 1.8e-109 down, well above the smallest Decimal.
    init(finite value: Double) {
        guard value.isFinite else {
            self = .nan
            return
        }
        self = Decimal(value)
        if isNaN && value.magnitude < 1 {
            let raised = Decimal(value * 1e100)
            self = raised.isNaN ? 0 : Decimal(raised, timesTenTo: -100)
        }
    }

    /// `value` × 10^`power`, rounded at the last place a Decimal holds (0 below half of 1e-128); NaN above the range.
    init(_ value: Decimal, timesTenTo power: Int) {
        guard value.exponent + power <= Self.highestExponent else {
            self = .nan
            return
        }
        let digits = Decimal(sign: .plus, exponent: 0, significand: value.significand), exponent = value.exponent + power
        let kept = exponent < Self.lowestExponent ? digits.rounded(exponent - Self.lowestExponent, .plain) : digits
        self = kept == 0 ? 0 : Decimal(sign: value.sign, exponent: exponent, significand: kept)
    }

    var parsedDouble: Double {
        Double(description) ?? 0
    }

    var roundedInt: Int? {
        Int(rounded(0, .plain).description)
    }

    /// The value cut toward zero to an Int, or nil for NaN and past Int. `NSDecimalNumber.intValue` wraps past Int and gives NaN a
    /// different Int on each run. Int.max itself is no date component (Foundation's undefined value).
    var checkedInt: Int? {
        guard !isNaN, self >= Decimal(Int.min), self <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: self).intValue
    }

    var isInteger: Bool {
        rounded(0, .down) == self
    }

    /// A scale past every Decimal's digits rounds as the last one does; Foundation traps on one near Int's ends
    /// (`20 to 9223372036854775807 dp`).
    func rounded(_ scale: Int, _ mode: NSDecimalNumber.RoundingMode) -> Decimal {
        var result = Decimal(), operand = self
        NSDecimalRound(&result, &operand, max(-200, min(scale, 128)), mode)
        return result
    }

    /// A quotient Foundation gives up on for its size comes back rounded at the last place a Decimal holds, with `.underflow`.
    func dividing(by divisor: Decimal, _ mode: NSDecimalNumber.RoundingMode = .bankers) -> (value: Decimal, error: NSDecimalNumber.CalculationError) {
        var result = Decimal(), lhs = self, rhs = divisor
        let error = NSDecimalDivide(&result, &lhs, &rhs, mode)
        return (error == .underflow ? scaledQuotient(by: divisor, mode) : result, error)
    }

    /// The quotient of the leading digits, moved to its place afterwards: Foundation drops digits, or the whole quotient, where the
    /// exponents lie far apart.
    fileprivate func scaledQuotient(by divisor: Decimal, _ mode: NSDecimalNumber.RoundingMode = .bankers) -> Decimal {
        var result = Decimal(), (lhs, power) = scientific, (rhs, divisorPower) = divisor.scientific
        NSDecimalDivide(&result, &lhs, &rhs, mode)
        return Decimal(result, timesTenTo: power - divisorPower)
    }

    /// The value as a number from 1 up to 10 and its power of ten.
    private var scientific: (Decimal, Int) {
        let digits = significand.description.count - 1
        return (Decimal(sign: sign, exponent: -digits, significand: significand), exponent + digits)
    }

    /// Foundation wraps an exponent below -128 around by 256 without an error (`1e-90 * 1e-90` = 1e76); such a product comes back
    /// rounded at the last place a Decimal holds, with `.underflow`.
    func multiplying(by factor: Decimal, _ mode: NSDecimalNumber.RoundingMode = .bankers) -> (value: Decimal, error: NSDecimalNumber.CalculationError) {
        var result = Decimal(), lhs = self, rhs = factor
        let error = NSDecimalMultiply(&result, &lhs, &rhs, mode)
        guard error == .noError, result.exponent - (exponent + factor.exponent) >= 256, result != 0 else { return (result, error) }
        return (Decimal(result, timesTenTo: -256), .underflow)
    }

    // WARNING: these replace Foundation's operators in the whole module, so no product or quotient of the engine wraps around or is lost.
    static func * (lhs: Decimal, rhs: Decimal) -> Decimal {
        lhs.multiplying(by: rhs, .plain).value
    }

    static func / (lhs: Decimal, rhs: Decimal) -> Decimal {
        lhs.dividing(by: rhs, .plain).value
    }
}
