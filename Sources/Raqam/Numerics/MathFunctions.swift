import Foundation

enum MathFunction: String, CaseIterable, Sendable {
    case assert
    case unitStrip = "unitstrip"
    case fromunix
    case squareRootSymbol = "√"
    case squareRoot = "sqrt"
    case cubedRoot = "cbrt"
    case ceil
    case floor
    case round
    case bankersRound
    case abs
    case exp
    case log
    case ln
    case log10
    case log2
    case fact
    case sin
    case sind
    case sinh
    case asin
    case arcsin
    case asind
    case asinh
    case cos
    case cosh
    case cosd
    case acos
    case acosd
    case acosh
    case arccos
    case atan
    case arctan
    case atand
    case atanh
    case tan
    case tand
    case tanh
    case cot
    case cotd
    case coth
    case acot
    case acotd
    case csc
    case cscd
    case csch
    case acsc
    case acscd
    case int
    case hex
    case bin
    case oct
    case multiplyByOneThousand = "__times_1_K"
    case multiplyByOneMillion = "__times_1_M"
    case multiplyByOneBillion = "__times_1_G"
    case multiplyByOneTrillion = "__times_1_T"
    case multiplyByOneQuadrillion = "__times_1_P"

    var takesDegrees: Bool {
        [.sind, .cosd, .tand, .cotd, .cscd].contains(self)
    }

    var returnsDegrees: Bool {
        [.asind, .acosd, .atand, .acotd, .acscd].contains(self)
    }

    var returnsRadians: Bool {
        [.asin, .arcsin, .acos, .arccos, .atan, .arctan, .acot, .acsc].contains(self)
    }

    func domainError(_ x: Decimal) -> EvaluationError? {
        switch self {
        case .log, .ln, .log10, .log2: x == 0 || x.isSignMinus ? .Infinity : nil
        case .squareRoot, .squareRootSymbol: x.isNaN ? .Infinity : x.isSignMinus ? .ImaginaryNumber : nil
        default: nil
        }
    }

    func evaluate(_ x: Decimal, degreeInput: Bool = false) -> Decimal? {
        switch self {
        case .assert, .unitStrip, .fromunix, .hex, .bin, .oct: x
        case .squareRoot, .squareRootSymbol: MathFunctions.squareRoot(x)
        case .cubedRoot: try? MathFunctions.root(x, degree: 3)
        case .ceil: x.rounded(0, .up)
        case .floor: x.rounded(0, .down)
        case .round: x.rounded(0, .plain)
        case .int: x.rounded(0, x < 0 ? .up : .down)
        case .bankersRound: x.rounded(0, .bankers)
        case .abs: x.magnitude
        case .exp: MathFunctions.exp(x)
        case .log, .log10: MathFunctions.logarithm(x, base: 10)
        case .log2: MathFunctions.logarithm(x, base: 2)
        case .ln: MathFunctions.naturalLogarithm(x)
        case .fact: MathFunctions.factorial(x)
        case .multiplyByOneThousand: x * Decimal(floatLiteral: 1e3)
        case .multiplyByOneMillion: x * Decimal(floatLiteral: 1e6)
        case .multiplyByOneBillion: x * Decimal(floatLiteral: 1e9)
        case .multiplyByOneTrillion: x * Decimal(floatLiteral: 1e12)
        case .multiplyByOneQuadrillion: x * Decimal(floatLiteral: 1e15)
        default: trigonometric(x, degreeInput: degreeInput)
        }
    }

    private func trigonometric(_ x: Decimal, degreeInput: Bool) -> Decimal? {
        let inDegrees = takesDegrees || degreeInput
        let radians = inDegrees ? x * MathFunctions.pi / Decimal(floatLiteral: 180.0) : x
        guard let value = doubleValue(radians.parsedDouble), value.isFinite else { return nil }
        if inDegrees, let pole, (try? Arithmetic.modulo(x, 180)) == pole { return .nan }
        let result = Swift.abs(value) < 1e-15 ? Decimal(0) : Decimal(value)
        if returnsDegrees { return (result * Decimal(floatLiteral: 180.0) / MathFunctions.pi).rounded(15, .plain) }
        if returnsRadians { return result }
        return result.rounded(15, .plain)
    }

    /// Where in each half turn the function is infinite, in degrees: a Double shows a large number there (`tan(90°)`).
    private var pole: Decimal? {
        switch self {
        case .tan, .tand: 90
        case .cot, .cotd, .csc, .cscd: 0
        default: nil
        }
    }

    private func doubleValue(_ v: Double) -> Double? {
        switch self {
        case .sin, .sind: Foundation.sin(v)
        case .cos, .cosd: Foundation.cos(v)
        case .tan, .tand: Foundation.tan(v)
        case .sinh: Foundation.sinh(v)
        case .cosh: Foundation.cosh(v)
        case .tanh: Foundation.tanh(v)
        case .asinh: Foundation.asinh(v)
        case .acosh: Foundation.acosh(v)
        case .atanh: Foundation.atanh(v)
        case .cot, .cotd: 1 / Foundation.tan(v)
        case .csc, .cscd: 1 / Foundation.sin(v)
        case .coth: Foundation.cosh(v) / Foundation.sinh(v)
        case .csch: 2 / (Foundation.exp(v) - Foundation.exp(-v))
        case .asin, .arcsin, .asind: Foundation.asin(v)
        case .acos, .arccos, .acosd: Foundation.acos(v)
        case .atan, .arctan, .atand: Foundation.atan(v)
        case .acot, .acotd: v == 0 ? Double(bitPattern: 0x3ff9_21fb_5444_2d18) : Foundation.atan(1 / v)
        case .acsc, .acscd: Foundation.asin(1 / v)
        default: nil
        }
    }
}

enum MathFunctions {
    static let pi = Decimal(string: "3.141592653589793238462643383279503", locale: Locale(identifier: "en_US_POSIX"))!
    static let e = Decimal(string: "2.718281828459045235360287471352662", locale: Locale(identifier: "en_US_POSIX"))!

    static func exp(_ x: Decimal) -> Decimal {
        Arithmetic.power(e, x)
    }

    static func squareRoot(_ x: Decimal) -> Decimal {
        if x == 0 { return 0 }
        var guess = x
        if 1 < x { guess = guess / Arithmetic.power(10, logarithm(x, base: 10)) }
        let root = newton(from: guess, steps: 1000) { guess in
            (x.dividing(by: guess).value + guess).dividing(by: 2).value
        } isDone: { guess in
            converged(guess * guess - x)
        }
        return isRoot(root, of: x, degree: 2) ? root : scaledRoot(x, degree: 2)
    }

    /// The `n`th root; a negative number has a real one only for an odd `n`.
    static func root(_ x: Decimal, degree n: Decimal) throws(EvaluationError) -> Decimal {
        if x.isNaN || n.isNaN { return .nan }
        if x == 0 { return 0 }
        if x < 0, n != 0, !isOdd(n) { throw .ImaginaryNumber }
        let root = newtonRoot(x, degree: n, from: x)
        return n == 0 || isRoot(root, of: x, degree: n) ? root : scaledRoot(x, degree: n)
    }

    private static func newtonRoot(_ x: Decimal, degree n: Decimal, from seed: Decimal) -> Decimal {
        let degreeMinusOne = n - Decimal(floatLiteral: 1.0)
        return newton(from: seed, steps: 1000) { guess in
            (degreeMinusOne * guess + x.dividing(by: Arithmetic.power(guess, degreeMinusOne)).value).dividing(by: n).value
        } isDone: { guess in
            converged(x - Arithmetic.power(guess, n))
        }
    }

    /// Whether the iteration ended at the root: it can overflow, run out of steps, or stop early where all of `x` is within its tolerance.
    private static func isRoot(_ root: Decimal, of x: Decimal, degree n: Decimal) -> Bool {
        Swift.abs((pow(root.parsedDouble, n.parsedDouble) / x.parsedDouble - 1) / n.parsedDouble) < 1e-12
    }

    /// The root for an `x` the plain iteration fails on. Whole powers of ten come out first (`sqrt(1e80)` = 1e40). A Double root is the
    /// first guess, and the answer where the steps still leave the range.
    private static func scaledRoot(_ x: Decimal, degree n: Decimal) -> Decimal {
        guard !x.isNaN else { return x }
        if x < 0 { return -scaledRoot(-x, degree: n) }
        let shift = n.isInteger ? (log10(x.parsedDouble) / n.parsedDouble).rounded(.towardZero) : 0
        let mantissa = Decimal(sign: .plus, exponent: Int(-shift * n.parsedDouble), significand: x)
        let seed = Decimal(finite: pow(mantissa.parsedDouble, 1 / n.parsedDouble))
        if seed.isNaN || seed == 0 { return seed }
        let root = newtonRoot(mantissa, degree: n, from: seed)
        return Decimal(sign: .plus, exponent: Int(shift), significand: isRoot(root, of: mantissa, degree: n) ? root : seed)
    }

    /// The guess after `steps` applications of `step`, or the first one `isDone` accepts. A step depends only on the bits of
    /// the guess, so once a guess repeats the rest is a cycle and the last guess is read from it.
    static func newton(from start: Decimal, steps: Int, step: (Decimal) -> Decimal, isDone: (Decimal) -> Bool) -> Decimal {
        var guess = start
        var history: [Decimal] = []
        var seen: [DecimalBits: Int] = [:]
        for count in 1...steps {
            guess = step(guess)
            if isDone(guess) || count == steps { break }
            let bits = DecimalBits(guess)
            if let first = seen[bits] { return history[first - 1 + (steps - first) % (count - first)] }
            seen[bits] = count
            history.append(guess)
        }
        return guess
    }

    static func logarithm(_ x: Decimal, base: Decimal) -> Decimal {
        Decimal(normal: Foundation.log(x.parsedDouble)).dividing(by: Decimal(normal: Foundation.log(base.parsedDouble))).value
    }

    static func naturalLogarithm(_ x: Decimal) -> Decimal {
        Decimal(normal: Foundation.log(x.parsedDouble))
    }

    static func factorial(_ x: Decimal) -> Decimal {
        guard x.isInteger else {
            let value = tgamma(x.parsedDouble + 1)
            return value.isNormal ? Decimal(value) : .nan
        }
        if !x.isNaN, x < 0 { return .nan }
        var result = Decimal(1)
        var n = x
        while compare(n, 1) == .orderedDescending {
            let step = result.multiplying(by: n)
            result = step.value
            n = n - Decimal(floatLiteral: 1.0)
            if step.error == .overflow { break }
        }
        return result
    }

    /// NaN when the remainders do not settle: 38 digits take under 200 rounds, and a pair whose remainder is rounded can go round
    /// forever (`gcd of 340282366920938463463374607431768211455 and 1e127`).
    static func gcd(_ a: Decimal, _ b: Decimal) -> Decimal {
        var (big, small) = b < a ? (a, b) : (b, a)
        for _ in 0..<1000 {
            if small == 0 { return big.magnitude }
            if small.isNaN { return .nan }
            (big, small) = (small, Arithmetic.floorModulo(big, small))
        }
        return .nan
    }

    static func lcm(_ a: Decimal, _ b: Decimal) -> Decimal {
        if a == 0 || b == 0 { return a.magnitude }
        return (a / gcd(a, b) * b).magnitude
    }

    private static let convergence = Decimal(sign: .plus, exponent: -64, significand: 1)

    private static func converged(_ difference: Decimal) -> Bool {
        var distance = difference
        if compare(distance, 0) == .orderedAscending { distance = distance.multiplying(by: -1).value }
        return compare(distance, convergence) == .orderedAscending
    }

    private static func isOdd(_ n: Decimal) -> Bool {
        n.isInteger && !(n / 2).isInteger
    }

    private static func compare(_ lhs: Decimal, _ rhs: Decimal) -> ComparisonResult {
        var lhs = lhs, rhs = rhs
        return NSDecimalCompare(&lhs, &rhs)
    }
}

struct DecimalBits: Hashable {
    let low: UInt64, high: UInt64, rest: UInt32

    init(_ value: Decimal) {
        (low, high, rest) = withUnsafeBytes(of: value) {
            ($0.loadUnaligned(as: UInt64.self), $0.loadUnaligned(fromByteOffset: 8, as: UInt64.self), $0.loadUnaligned(fromByteOffset: 16, as: UInt32.self))
        }
    }
}

extension Decimal {
    init(normal value: Double) {
        self = value.isNormal ? Decimal(value) : Decimal(floatLiteral: 0)
    }
}
