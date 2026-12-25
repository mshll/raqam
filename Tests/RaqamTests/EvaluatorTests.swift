import Foundation
import Testing
@testable import Raqam

private func calculate(_ expression: String, _ customization: EngineCustomization = .notepad) -> CalculationResult {
    Calculator(customization: customization).calculate(expression)
}

/// Runs `body` on a thread whose stack matches a Swift concurrency worker (512 KB).
private func onSmallStack(_ body: @escaping @Sendable () -> Void) {
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
        body()
        done.signal()
    }
    thread.stackSize = 512 * 1024
    thread.start()
    done.wait()
}

private let longInputs = [
    String(repeating: "one ", count: 46),
    String(repeating: "one ", count: 400),
    String(repeating: "twenty one ", count: 50),
    String(repeating: "one and ", count: 70),
    String(repeating: "=", count: 5000),
    String(repeating: "*", count: 5000),
    String(repeating: "<", count: 5000),
    String(repeating: "(", count: 5000) + "1" + String(repeating: ")", count: 5000),
    String(repeating: "-", count: 5000) + "1",
    String(repeating: "sqrt ", count: 2000) + "4",
    String(repeating: "√", count: 53) + "4",
    String(repeating: "√ ", count: 53) + "4",
    String(repeating: "sqrt(", count: 60) + "4" + String(repeating: ")", count: 60),
]

@Test(arguments: longInputs)
func longInputsDoNotOverflowTheStack(_ expression: String) {
    onSmallStack { _ = calculate(expression) }
}

/// Runs and releases the result on a concurrency worker, whose stack is 512 KB.
@Test(arguments: longInputs)
func longInputsDoNotOverflowTheStackInBackground(_ expression: String) async {
    _ = await Calculator(customization: .notepad).calculateInBackground(expression)
}

@Test(arguments: [String(repeating: "√", count: 53) + "4", String(repeating: "sqrt(", count: 60) + "4" + String(repeating: ")", count: 60)])
func deepFunctionChainsReturnAValue(_ expression: String) async {
    onSmallStack { #expect(calculate(expression).stringValue == "1") }
    #expect(await Calculator(customization: .notepad).calculateInBackground(expression).stringValue == "1")
}

@Test func operatorChainsUpToTheLimitReturnAValue() {
    let cases = [
        (String(repeating: "-1", count: 1001), "-1,001"), (String(repeating: "1+", count: 1000), "1,000"),
        (String(repeating: "(1+1)+", count: 1000), "2,000"), (String(repeating: "1+-", count: 1000) + "1", "-999"),
    ]
    for (expression, expected) in cases {
        onSmallStack { #expect(calculate(expression).stringValue == expected) }
    }
}

/// More than 1000 operators in one clause, implicit joins and a trailing operator included, is a SilentError for the
/// whole line; operators in brackets and in other clauses count apart.
@Test func clausesOverTheOperatorLimitAreSilentErrors() {
    let errors = [
        String(repeating: "-1", count: 1002), String(repeating: "1+", count: 1001), String(repeating: "π", count: 1002),
        String(repeating: "(1)", count: 1002), "(" + String(repeating: "1+", count: 1001) + "1)", "7 " + String(repeating: "1+", count: 1001) + "1",
    ]
    for expression in errors {
        #expect(calculate(expression).evaluationResult == .error(.SilentError))
    }
    #expect(calculate(String(repeating: "1+1 ", count: 1001)).stringValue == "2")
}

/// An ordinal or count word is the whole answer before an operator or converter or after a leading `+`, and an
/// operator before it voids the line.
@Test(arguments: [
    ("first +", "1"), ("+ first", "1"), ("5 + 3 first +", "1"), ("(5) twice +", "2"), ("twice as fraction", "2"), ("first in hex", "1"),
    ("twice to nearest thousand", "0"), ("abc + twice", "2"), ("5 - twice - abc", ""), ("ten x twice plus a dozen", ""), ("- twice +", ""),
    ("first + third", ""), ("first in hex +", ""), ("2 * (first +)", ""), ("twice - 5 -", "-5"), ("first + 1", ""), ("first", ""),
    ("5 + first first +", "1"), ("+ first twice", "1"), ("+ twice first +", "2"), ("+ first - 1 +", "1"), ("- first - 1 +", ""),
    ("+ first per week", ""), ("twice to nearest 0", "Error: ∞"),
])
func countWords(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

/// A word glued to a bracket calls it unless the content calculates.
@Test(arguments: [
    ("abc(5)", ""), ("c(x & a)", ""), ("abc(d ^ true)", ""), ("f(e o 9)", "9 °F"), ("7 d(0 9.)", "7 days"), ("max(1 m, 2 ft)", "1 m"),
    ("abc(5 + 1)", "6"), ("abc(half of 10)", "5"), ("abc((5))", "5"), ("abc(sqrt 4)", "4"),
])
func gluedWordCalls(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

/// A run of multi-character operators demotes in linear time (`&&` x20,000 chars took 2.2 s in release, now 0.41 s).
@Test func longMultiCharacterOperatorRunsAreFast() {
    let start = Date()
    _ = calculate(String(repeating: "&&", count: 5_000))
    #expect(Date().timeIntervalSince(start) < 10)
}

@Test(arguments: [
    ("1 + 2 * 3", "7"), ("2 ^ 3 ^ 2", "512"), ("2 ^ (3) ^ 2", "512"), ("-2^2", "-4"), ("-2^(2)", "4"),
    ("13 - * 5", "18"), ("13 * ^ 5", "13"), ("13 ^ * 5", "5"), ("13 * / 5", "2.6"), ("5 -11 23", "-6"),
    ("10 to 20", "10"), ("10 % 3", "1"), ("(5) -3", "2"), ("- x 3", "3"), ("5 ^", "5"),
    ("7 * - * 2", "-14"), ("7 + - & 2", "0"), ("7 / - * 2", "-5"), ("10 - 7 / - * 2", "19"), ("7 / - & 3", "3"), ("5 * -", "-5"),
    ("1 + 7 / -", "-6"), ("7 ^ - * 2", "-2"),
])
func precedenceAndOperatorRuns(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test func leadingOperators() {
    #expect(calculate("* 5").evaluationResult == .error(.SilentError))
    #expect(calculate("(/ 5)").evaluationResult == .error(.BadDivision))
    #expect(calculate("2 * (* 5)").evaluationResult == .error(.SilentError))
    #expect(calculate("apples(5) + 2").stringValue == "2")
}

@Test(arguments: [
    ("10% + 10", "1,010%"), ("50 + 10%", "55"), ("10% * 10%", "1%"), ("10% / 10%", "1"), ("2 ^ 10%", ""),
    ("true + 1", "2"), ("true + true", ""), ("0x10 * 1.5", "0x20"), ("0b101 ^ 2", "0b111"), ("12 & 0b0110", "4"),
    ("0b101 - 0b111", "-2"), ("2x + 1", "3x"), ("3 * 2x", "6x"), ("1 != 2 or 1", "true"),
])
func operandPairs(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test(arguments: [
    ("0xff > 2", "0x1"), ("0b101 == 5", "0b1"), ("2 < 0xff", "1"), ("0xff == 0o17", "0o0"), ("0x2 == 2.4", "0x1"), ("0b10 == 2.4", "0b0"),
    ("0xff + true", "256"), ("0xff + 50%", "382.5"), ("0xff + 2x", "257x"), ("0xff + (3/4 as fraction)", "255 ¾"),
    ("(1000 as scientific) + 50%", "1,500"), ("(1000 as scientific) * 2x", "2,000x"), ("50% + 2x", "250%"), ("50% ^ 50%", ""),
    ("50% * (3/4 as fraction)", "⅜"), ("2x ^ 1000", "Error: ∞x"), ("2 ^ 0x40", "0"), ("0b101 ^ 0o17", "0o343277244615"), ("0b101 mod -3", "-1"),
])
func typedOperandPairs(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test func unpairedKindsVoidTheLine() {
    #expect(calculate("3 + (true + 50%)").stringValue == "")
    #expect(calculate("(1000 as scientific) * 2 + 3").stringValue == "")
    #expect(calculate("3 + (true + true)").stringValue == "3")
}

@Test(arguments: [("(3) minus 7", "-4"), ("sqrt(16) minus 7", "-3"), ("five minus 7", "-2"), ("2x minus 3²", "-18"), ("(3) - 50%", "1.5"), ("2x - 1/4", "-0.5")])
func signsMergedIntoNumbersSplitAfterAnOperand(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test(arguments: [
    ("1 + 2 in hex", "0x3"), ("3.14159 to 2 dp", "3.14"), ("17 rounded up to nearest 5", "20"), ("0.7 to nearest 3rd", "2/3"),
    ("255 in base 3", ""), ("1 + 255 in base 3 + 1", "1"), ("1/3 to 3 dp * 3", "0.999"), ("1e30 in hex", "0x0"),
])
func numberFormConverters(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test(arguments: [
    ("sqrt 16", "4"), ("sqrt(-4)", "Error: imaginary number"), ("log(0)", "Error: ∞"), ("asin(2)", ""), ("abs(-2x)", "Error: incompatible units"),
    ("hex(255)", "0xFF"), ("sqrt 4 5", "10"), ("2 sqrt(4)", "4"), ("SQRT(16)", ""),
])
func classicFunctions(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test(arguments: [
    ("1 + ;", ""), ("1 + ; 2", ""), ("1 + ; 2 + 3", "5"), ("(1 + ;) + 1", ""), ("- ;", ""), ("* ;", ""), ("1 + (;)", "1"),
    ("1 + asin(2)", ""), ("2 (asin(2))", ""), ("hex(asin(2)) 3", ""), ("1 + sqrt(abc)", "1"), ("2 * (true + true)", "2"),
])
func voidOperandsVoidTheirClause(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test func leadingPowersInBrackets() {
    #expect(calculate("(^ 3)").evaluationResult == .none)
    #expect(calculate("(^ 50%)").stringValue == "50%")
    #expect(calculate("2 * (^ 3)").stringValue == "2")
    var preserving = EngineCustomization.notepad
    preserving.featureFlags.preserveAllParsedTokenTypes = true
    #expect(calculate("(^ 3)", preserving).evaluationResult == .error(.SilentError))
    #expect(calculate("2 * (^)", preserving).evaluationResult == .error(.SilentError))
}

@Test func signedNumberAfterAnOrdinalIsNotSubtracted() {
    var preserving = EngineCustomization.notepad
    preserving.featureFlags.preserveAllParsedTokenTypes = true
    #expect(calculate("1st -3", preserving).stringValue == "-3")
    #expect(calculate("1st + 3", preserving).stringValue == "4")
}

@Test func fractionTokens() {
    var preserving = EngineCustomization.notepad
    preserving.featureFlags.preserveAllParsedTokenTypes = true
    #expect(calculate("1/4/2", preserving).stringValue == "0.5")
    #expect(calculate("3 1/4/2", preserving).stringValue == "1.625")
    #expect(calculate("1/0", preserving).stringValue == "Error: ∞")
    #expect(calculate("1/4/2").stringValue == "0.125")
    #expect(calculate("0.6 to nearest 1/4").stringValue == "0.5")
    #expect(calculate("0.6 to nearest 1/3").stringValue == "0.6666666667")
}

@Test func gluedRootWithoutParentheses() {
    var strict = EngineCustomization.notepad
    strict.featureFlags.functionsRequireParentheses = true
    #expect(calculate("√4 + 1", strict).stringValue == "3")
    #expect(calculate("√ 4", strict).stringValue == "4")
    #expect(calculate("√√16", strict).stringValue == "4")
}

@Test func juxtapositionAnswerSelection() async {
    #expect(calculate("2 3").stringValue == "3")
    #expect(calculate("10 + 1 23").stringValue == "11")
    #expect(calculate("5 3 + 1").stringValue == "4")
    var strict = EngineCustomization.notepad
    strict.featureFlags.inAmbiguityPreferSomethingToNothing = false
    #expect(calculate("42", strict).evaluationResult == .none)
    #expect(await Calculator(customization: .notepad).calculateInBackground("2 3").evaluationResult == .none)
    #expect(await Calculator(customization: .notepad).calculateInBackground("42").stringValue == "42")
}

@Test func variableDeclarations() {
    guard case .variable(let variable) = calculate("x = 5 + 1").evaluationResult else {
        Issue.record("expected a variable")
        return
    }
    #expect(variable.name == "x")
    #expect(variable.definition == .decimal(6))
    #expect(calculate("x = 5", .standard).evaluationResult == .none)
    #expect(calculate("sin = 4").stringValue == "4")
}

@Test(arguments: [
    ("5 apples (2)", "2"), ("(2) apples 5", "5"), ("(2) true", "true"), ("5^2 3", "75"), ("(5)^2 3", "25"), ("5^2 true", "true"),
    ("(5)^2 true", "25"), ("3 5^2", "75"), ("sqrt(4) 50%", "1"), ("pi2", "6.2831853072"), ("(2 3) + 1", "1"),
])
func bracketsAndPlainPowersSelectLikeCalls(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test func emptyBrackets() {
    #expect(calculate("(note) * 5").evaluationResult == .error(.SilentError))
    #expect(calculate("(note) 5").evaluationResult == .error(.SilentError))
    #expect(calculate("(note) + 5").stringValue == "5")
    #expect(calculate("(note) - 5 * 2").stringValue == "-10")
    #expect(calculate("5 apples (note) * 3").stringValue == "15")
    #expect(calculate("2 (note) 5").stringValue == "10")
    #expect(calculate("-(note) 5").evaluationResult == .error(.SilentError))
    #expect(calculate("-(note) apples 5").stringValue == "5")
    #expect(calculate("5 - (note) 3 * 2").stringValue == "11")
    #expect(calculate("13 - * 5 * 2").stringValue == "23")
    #expect(calculate("(note) abc (note) 5").evaluationResult == .error(.SilentError))
    #expect(calculate("(note) abc (note) + 5").stringValue == "5")
}

@Test(arguments: [
    ("(1/4 as fraction) * 2", "0.5"), ("2 / (1/4 as fraction)", "8"), ("(3/4 as fraction) > 0.5", "1"), ("(1/4 as fraction) / 0", "0"),
    ("(1/4 as fraction) + (1/2 as fraction)", ""), ("-(1/4 as fraction)", "-0.25"), ("-(50%)", "-0.5"), ("2x & 3", "2x"),
])
func fractionsAndMultipliers(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test func degenerateLines() {
    #expect(calculate("- -").evaluationResult == .error(.SilentError))
    #expect(calculate("- *").evaluationResult == .none)
    #expect(calculate("hello / world + 5").stringValue == "5")
    #expect(calculate("hello / world * 5").evaluationResult == .error(.SilentError))
    #expect(calculate("== == 3").stringValue == "3")
    #expect(calculate("(** 3) + 2").stringValue == "2")
    var preserve = EngineCustomization.notepad
    preserve.featureFlags.preserveAllParsedTokenTypes = true
    #expect(calculate("-", preserve).evaluationResult == .error(.SilentError))
    #expect(calculate("a * 5", preserve).evaluationResult == .error(.SilentError))
    #expect(calculate(": * 5", preserve).evaluationResult == .none)
    #expect(calculate("1abc + 1", preserve).stringValue == "2")
    #expect(calculate("1abc", preserve).evaluationResult == .none)
}

// The same lines in a sheet after `x = 5`.
@Test(arguments: [
    ("x += 2", "x", EvaluationResult.decimal(7)), ("x -= -1", "x", .decimal(6)), ("x ×= 2", "x", .decimal(10)), ("x / = 4", "x", .decimal(1.25)),
    ("x ÷= 2", "x", .decimal(2.5)), ("x ^= 2", "x ^", .decimal(2)), ("x x= 2", "x x", .decimal(2)), ("2 x += 1", "2 x", .decimal(1)),
    ("y += 1", "y +", .decimal(1)),
])
func compoundAssignments(_ expression: String, _ name: String, _ definition: EvaluationResult) {
    let variables = VariableList(variables: [Variable(name: "x", value: "5", type: .local)])
    guard case .variable(let variable) = Calculator(customization: .notepad).calculate(expression, with: variables).evaluationResult else {
        Issue.record("expected a variable")
        return
    }
    #expect(variable.name == name)
    #expect(variable.definition == definition)
}

// The same lines in a sheet after `my var = 3`, `x = 2`.
@Test(arguments: [("my  var + 1", "4"), ("My Var + 1", "1"), ("myvar + 1", "1"), ("2x", "4"), ("x2", "4"), ("x(3)", "6"), ("-x", "-2"), ("x!", "2"), ("x%", "2%")])
func variableReferences(_ expression: String, _ expected: String) {
    let variables = VariableList(variables: [Variable(name: "my var", value: "3", type: .local), Variable(name: "x", value: "2", type: .local)])
    #expect(Calculator(customization: .notepad).calculate(expression, with: variables).stringValue == expected)
}

// Powers group to the right.
@Test(arguments: [
    ("1 > !true", "false"), ("2 | !true", "3"), ("5 & !(1)", "1"), ("2 * !(7)", ""), ("- -true", "true"), ("1 + !true + 5", "5"),
    ("-3 ^ 2^3", "-6,561"), ("-2^3^2^0", "-8"), ("2 * -3^2^3", "-13,122"), ("-3^2^(3)", "-6,561"),
    ("+0xff", "255"), ("-(0b101)", "-5"), ("10 + -(0b101)", "0b101"), ("- -(0xff)", "0xFF"),
    ("- < 5", "true"), ("- &", "-1"), ("+ <", ""), ("1 > 8^413", "true"), ("8^413 == 8^413", "true"), ("10^200 & 1", "0"), ("1 + 8^413", "Error: ∞"),
])
func operatorRunsSignsAndOverflow(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test(arguments: [
    ("10 + 1 5 in hex", "0xB"), ("5^2 3 2 in hex", "0x4B"), ("10 + 1 5 to 2 dp", "11"), ("5 3 in hex", "0x3"), ("10 + 1 5 ; in hex", "0xB"), ("5 ; in hex", ""),
    ("true as %", "true"), ("true rounded", ""), ("2.5x rounded", "2.5x"), ("2x as scientific", "2x"), ("(3/4 as fraction) to 2 dp", "¾"),
    ("50% as scientific", "50%"), ("50% to nearest 10", "0%"),
])
func convertersByTargetAndKind(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test(arguments: [
    ("(3) five", "3"), ("sqrt(16) five", "4"), ("five sqrt(16)", "20"), ("(2)thousand", "2"), ("five in hex", ""), ("sqrt five", "2.2360679775"),
    ("(3 + five)", "8"), ("of five", ""), ("two words: 10", "10"),
    ("pi true", "true"), ("pi 2x", "2x"), ("2x pi", "6.2831853072"), ("2x true", "2"), ("2x false", "0"),
    ("50% 2x", "2x"), ("50% (3)", "2"), ("50%(3)", "1.5"), ("(2)% sqrt(4)", "0"), ("sqrt(4)% 5", "2"),
])
func numberWordsPercentSignsAndTypedJuxtaposition(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test(arguments: [
    ("sqrt(4) ;", ""), ("5 ;", "5"), ("sqrt(4)%", ""), ("1 + %", ""), ("3 + sqrt(4)%", "5"),
    ("in mod 5", "5"), ("abc to & 5", "5"), ("time in per", ""), ("** 2", "2"), ("**", ""), ("21 abc ** 7", "21"),
    ("-(1", "-1"), ("√(tau", "2.5066282746"), ("√(2 * 8", "11.313708499"), ("2√(4", "4"), ("√9 abc", "3"),
    ("(/", "Error: division without divisor"), ("(/ 5 + 1)", "6"), ("(/ + 1)", "Error: division without divisor"), ("(;) 5", "5"),
    ("²1", ""), ("2x²", "2"), ("assert(5) + 1", ""), ("(assert 5) + 3", "8"),
])
func junkUnpairedBracketsAndStrayOperators(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test func bracketCommentsNextToOperatorsAreBrackets() {
    var customization = EngineCustomization.notepad
    customization.featureFlags.commentingOptions.bracketComments = true
    let calculator = Calculator(customization: customization)
    #expect(calculator.calculate("(5 apples) + 2").stringValue == "7")
    #expect(calculator.calculate("-(5 apples)").stringValue == "-5")
    #expect(calculator.calculate("(5 apples) 2").stringValue == "2")
    #expect(calculator.calculate("(5 apples) - 2").stringValue == "-2")
}

// `calculate(name, with:)` with `name = 5` declared, and the same name in a sheet whose variableList declares it.
@Test(arguments: [
    ("π2", "6.2831853072", "5"), ("2π", "6.2831853072", "5"), ("π9", "28.2743338823", "5"), ("π_2", "3.1415926536", "5"),
    ("πa", "3.1415926536", "3.1415926536"), ("ππ", "9.8696044011", "9.8696044011"), ("aπ", "5", "5"), ("aπb", "5", "5"), ("πé", "5", "5"),
    ("a2π", "5", "5"), ("π", "5", "5"), ("x2", "5", "5"),
])
func declaredNamesWithPi(_ name: String, _ calculated: String, _ inSheet: String) {
    let variables = VariableList(variables: [Variable(name: name, value: "5", type: .global)])
    #expect(Calculator(customization: .notepad).calculate(name, with: variables).stringValue == calculated)
    let collection = LineCollection(multiLineText: name, customization: .notepad)
    collection.variableList = VariableList(variables: [Variable(name: name, value: "5", type: .global)])
    collection.evaluateAll()
    #expect(collection[0].result?.stringValue == inSheet)
}

@Test(arguments: [("10 / 5 x", "1"), ("3 x ^ 2", "36"), ("2 ^ x 3", "64"), ("(2) x ^ 2", "8"), ("x y ^ 2", "18"), ("39 1,000 ^ x", "39M")])
func numbersBindToVariablesTighterThanPowers(_ expression: String, _ expected: String) {
    let variables = VariableList(variables: [Variable(name: "x", value: "2", type: .local), Variable(name: "y", value: "3", type: .local)])
    #expect(Calculator(customization: .notepad).calculate(expression, with: variables).stringValue == expected)
}

@Test(arguments: [("a + 1", "1"), ("a - 1", "-1"), ("a * 3", ""), ("3 a", "3"), ("1 + a * 3", "4")])
func errorValuedVariablesActLikeEmptyBrackets(_ expression: String, _ expected: String) {
    var a = Variable(name: "a", value: "", type: .local)
    a.definition = .error(.DivideByZero)
    #expect(Calculator(customization: .notepad).calculate(expression, with: VariableList(variables: [a])).stringValue == expected)
}

@Test(arguments: [("A -= 2", EvaluationResult.decimal(-2)), ("A += 2", .decimal(2)), ("A *= 2", .error(.SilentError))])
func compoundAssignmentToAValuelessVariable(_ expression: String, _ definition: EvaluationResult) {
    var variable = Variable(name: "A", value: "", type: .local)
    variable.definition = EvaluationResult.none
    guard case .variable(let result) = Calculator(customization: .notepad).calculate(expression, with: VariableList(variables: [variable])).evaluationResult else {
        Issue.record("expected a variable")
        return
    }
    #expect(result.definition == definition)
}

@Test(arguments: [("5a = 3", true), ("$x = 3", true), ("my-var = 3", true), ("3ab = 3", true), ("x3 = 3", false), ("pi2 = 3", false), ("a.b = 3", false)])
func phraseNamesSpanSeveralLexerTokens(_ expression: String, _ isPhrase: Bool) {
    guard case .variable(let variable) = calculate(expression).evaluationResult else {
        Issue.record("expected a variable")
        return
    }
    #expect(variable.isPhrase == isPhrase)
}

@Test(arguments: [
    ("first to nearest 1", "0"), ("twice to nearest 0.5", "0"), ("tenth to nearest 10", "0"), ("- twice to nearest 10", "0"),
    ("twice to nearest -1", "0"), ("5 * twice to nearest -1", "0"), ("twice + 5 to nearest 10", "0"), ("twice + 5 to nearest -1", "0"),
    ("twice to nearest -1 + 5", "5"), ("(twice to nearest 10)", "0"), ("10 - (twice to nearest 10) - 3", "7"), ("5 * to nearest -5", "0"),
])
func countWordsRoundAsNothing(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test func countWordsToTheNearestZeroOverflow() {
    #expect(calculate("twice to nearest 0").evaluationResult == .error(.Infinity))
    #expect(calculate("- twice to nearest 0").evaluationResult == .error(.Infinity))
    #expect(calculate("5 to the nearest 0").evaluationResult == .error(.Infinity))
}

@Test(arguments: [
    ("abc(5 to 2 dp)", "5"), ("abc(5 x)", "5"), ("abc(+ 5)", "5"), ("abc(5 +)", "5"), ("2 * abc(5 x) + 1", "11"), ("abc(5 as %)", "500%"),
    ("abc(1 or 1) >", "true"), ("abc(1 or 1) - 2", "-2"), ("abc(5)", ""), ("abc(5 m)", ""),
])
func callContentThatCalculates(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test(arguments: [
    ("40% - / +", "-40%"), ("0xff - * +", "0xFF"), ("0xff - x + foo", "0xFF"), ("0xff - / +", "-255"), ("10 - 4 - / +", "-6"),
    ("10 - 4 + / -", "-6"), ("0xff + / -", "-255"), ("40 + - * -", "39"), ("40% + - * -", "-60%"), ("true + / -", "false"), ("5% * +", "0.05"),
])
func trailingSignRunsOverAllKinds(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test(arguments: [("10 - () - () - 3", "13"), ("10 - () + () - 3", "13"), ("10 - () - () + 3", "7"), ("10 + () - () - 3", "7"), ("10 - () * () - 3", "13")])
func severalEmptyBracketsBetweenSigns(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test(arguments: [
    ("a + a", ""), ("a +", ""), ("10 - a 3", ""), ("a (3)", "3"), ("a 3 m", "3 m"), ("b ^ a - 3", "3"), ("b ^ a * 3", "3"),
    ("5 + b ^ a - 3", "2"), ("b ^ a", "2"), ("a - 1", "-1"),
])
func errorVariablesBesideValues(_ expression: String, _ expected: String) {
    var a = Variable(name: "a", value: "", type: .local)
    a.definition = .error(.DivideByZero)
    var b = Variable(name: "b", value: "", type: .local)
    b.definition = .decimal(2)
    #expect(Calculator(customization: .notepad).calculate(expression, with: VariableList(variables: [a, b])).stringValue == expected)
}

@Test func overflowedVariablesReadLikeErrors() {
    let collection = LineCollection(multiLineText: "a = 1e1000\n0 - a - 34\n36 * a - 34\na + 1", customization: .notepad)
    collection.evaluateAll()
    #expect(collection[0].result?.evaluationResult == .variable({ var v = Variable(name: "a", value: "", type: .local); v.definition = .error(.Infinity); v.isPhrase = false; return v }()))
    #expect((1...3).map { collection[$0].result?.stringValue } == ["34", "-70", "1"])
}

@Test(arguments: [("$5 to nearest 0", "unitExpression"), ("5 km to nearest 0", "unitExpression")])
func amountsToTheNearestZeroOverflow(_ expression: String, _ kind: String) {
    guard case .unitExpression(let expression) = calculate(expression).evaluationResult else {
        Issue.record("expected a unit expression")
        return
    }
    #expect(expression.value.isNaN)
}

@Test(arguments: [("17 to the nearest 5", "15"), ("17 round up to the next 10", "20"), ("17 rounded down to the last 10", "10"), ("17 rounded down to the 10", "17")])
func theBeforeNearestNextOrLast(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test(arguments: [("twice + 1/0", EvaluationResult.error(.DivideByZero)), ("twice abc + 1/0 + 1", .error(.DivideByZero)), ("twice + 2 + 1/0", .none), ("5 + twice + 1/0", .none)])
func countWordsPassOnAnErrorAfterASign(_ expression: String, _ expected: EvaluationResult) {
    #expect(calculate(expression).evaluationResult == expected)
}

@Test(arguments: [("five abc - 3", "2"), ("five abc + 3", "8"), ("five abc", ""), ("(3) five", ""), ("five in hex", "5"), ("five in base 8", "0o5")])
func preserveViewNumberWordsAreOperands(_ expression: String, _ expected: String) {
    var customization = EngineCustomization.notepad
    customization.featureFlags.preserveAllParsedTokenTypes = true
    #expect(calculate(expression, customization).stringValue == expected)
}

@Test(arguments: [("1abc:", "1"), ("1abc: + 5", "6"), ("2abc: * 3", "6"), ("5 ^ 2 . 3", "3")])
func clusterLabelsKeepTheirNumber(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test(arguments: [("r!=8", true), ("ab!c = 3", true), ("a' = 3", false)])
func bangNamesArePhrases(_ expression: String, _ isPhrase: Bool) {
    guard case .variable(let variable) = calculate(expression).evaluationResult else {
        Issue.record("expected a variable")
        return
    }
    #expect(variable.isPhrase == isPhrase)
}

@Test func bracketCommentsAWordFunctionTakesAreBrackets() {
    let collection = LineCollection(multiLineText: "x = 2\ninterest repayment on 30 for (18 months) At 150%\n(18 months)", customization: .notepad)
    collection.evaluateAll()
    #expect(collection[1].result?.stringValue == "46.7063122308")
    #expect(collection[2].result?.stringValue == "18 months")
}

@Test func callOverflowsStayErrors() {
    #expect(calculate("ln(0) + 5x").evaluationResult == .error(.Infinity))
    #expect(calculate("5% + ln(0)").evaluationResult == .error(.Infinity))
    #expect(calculate("1/0 + ln(0)").evaluationResult == .error(.DivideByZero))
    #expect(calculate("fact(200) | 13").stringValue == "13")
    #expect(calculate("abc(2x) * 3").evaluationResult == .error(.SilentError))
    guard case .unitExpression = calculate("2 hours + / - -").evaluationResult else {
        Issue.record("expected a unit expression")
        return
    }
}

@Test(arguments: [("2 a 3", "6"), ("2 a 3 4", "24"), ("a 5 a", "5"), ("a 5 b", "10"), ("1 + a 5 a", "6"), ("b a 3", ""), ("b ^ a ^ 2 - 3", "-1"), ("5 ^ a ^ 4 - 3", "1"), ("a a", ""), ("a / a", ""), ("a / a + 1", "1")])
func errorVariablesJoinedToNumbers(_ expression: String, _ expected: String) {
    var a = Variable(name: "a", value: "", type: .local)
    a.definition = .error(.DivideByZero)
    var b = Variable(name: "b", value: "", type: .local)
    b.definition = .decimal(2)
    #expect(Calculator(customization: .notepad).calculate(expression, with: VariableList(variables: [a, b])).stringValue == expected)
}

@Test(arguments: [("! = 5", false), ("!! = 5", true)])
func loneBangIsNoPhrase(_ expression: String, _ isPhrase: Bool) {
    guard case .variable(let variable) = calculate(expression).evaluationResult else {
        Issue.record("expected a variable")
        return
    }
    #expect(variable.isPhrase == isPhrase)
}

private func sheetResults(_ lines: [String]) -> [String] {
    let collection = LineCollection(multiLineText: lines.joined(separator: "\n"), customization: .notepad)
    collection.includeVariablesReferencingPreviousLine = true
    collection.includeVariablesReferencingLineNumbers = true
    collection.unitDeclarations = true
    collection.evaluateAll()
    return (0..<collection.lineCount).map { collection[$0].result?.stringValue ?? "" }
}

private func preserving(_ expression: String) -> String {
    var customization = EngineCustomization.notepad
    customization.featureFlags.preserveAllParsedTokenTypes = true
    return Calculator(customization: customization).calculate(expression).stringValue
}

@Test func fromunixMakesADate() {
    guard case .date = calculate("fromunix(0)").evaluationResult else {
        Issue.record("expected a date")
        return
    }
}

@Test func dateBesideABareUnitAfterIt() {
    guard case .date = calculate("now kg").evaluationResult else {
        Issue.record("expected a date")
        return
    }
}

@Test func unitTargetsDoNotCountTowardTheConverterLimit() {
    let units = calculate(Array(repeating: "1 in km", count: 20).joined(separator: " "))
    #expect((units.parsedExpression?.tokens ?? []).filter { $0.type == .converter }.count == 20)
    let hex = calculate(Array(repeating: "1 in hex", count: 20).joined(separator: " "))
    #expect((hex.parsedExpression?.tokens ?? []).filter { $0.type == .converter }.count == 17)
}

@Test func phraseVariablesFoldNumberWords() {
    #expect(sheetResults(["tax rate = 3", "tax rate two", "tax rate twenty", "tax rate 2", "(tax rate two)", "my price = $3", "my price two"]) == ["3", "5", "60", "6", "5", "$3.00", "$6.00"])
}

@Test(arguments: ["x in EUR", "* in km", "x as EUR 5 USD", "* 2abc", "abc + 2abc"])
func leadingOperatorsBeforeConvertersAndClustersAreErrors(_ expression: String) {
    #expect(calculate(expression).evaluationResult == .error(.SilentError))
}

@Test(arguments: ["3 days to March 3", "2 hours to Saturday", "12:30 to 5 hours", "5-10 kg pi", "00:01:00:12 to 5"])
func timeAmountsBesideDatesAreNoneInTheBackground(_ expression: String) async {
    #expect(await Calculator(customization: .notepad).calculateInBackground(expression).stringValue == "")
}

/// Each count word reads tables built once per line (`- - first` repeated was quadratic: 26 s at 80,000 characters).
@Test(.serialized, arguments: ["- - first ", "first - "])
func repeatedCountWordsEvaluateInLinearTime(_ pattern: String) {
    func duration(_ length: Int) -> Duration {
        let expression = String(repeating: pattern, count: length / pattern.count)
        return (0..<3).map { _ in calculationCPUTime(expression) }.min()!
    }
    let short = duration(5_000), long = duration(20_000)
    #expect(long < short * 8 + .milliseconds(50))
}

/// A custom type symbol `decimal places` lexes the converter prototype `to 3 decimal places` as it lexes the line, also when
/// a calculation without it ran first in the process.
@Test func convertersFollowCustomTypeSymbolsAcrossCalculations() {
    var phrased = EngineCustomization.notepad
    var function = CustomFunction(prototypeExpression: "pad __places", handler: { _ in .rawString("") })
    function.customTypes = [CustomType(prototypePlaceholder: "__places", symbols: ["decimal places"], associatedObject: nil)]
    phrased.customFunctions = [function]
    let expression = "1.23456 to 3 decimal places"
    #expect(Calculator(customization: .notepad).calculate(expression).stringValue == "1.235")
    #expect(Calculator(customization: phrased).calculate(expression).stringValue == "1.235")
    #expect(Calculator(customization: .notepad).calculate(expression).stringValue == "1.235")
}

/// A minus on a percentage right of a comparison, logical or bitwise operator keeps the percentage, which pairs with nothing there (`5 >
/// -(2%)` is none, as `5 > 2%` is); elsewhere it is a decimal.
@Test(arguments: [
    ("5 > -(2%)", ""), ("5 < -(2%)", ""), ("5 != -(2%)", ""), ("5 >= -(2%)", ""), ("5 && -(2%)", ""), ("5 || -(2%)", ""),
    ("true && -(2%)", ""), ("5 xor -(2%)", ""), ("5 | -(2%)", ""), ("5 << -(2%)", ""), ("5 > - (2%)", ""), ("5 > -(2% + 1%)", ""),
    ("5 > -(2%) + 1", ""), ("5 & -(2%) + 1", ""), ("5 > -(2%) * 2", "true"), ("2 > -(50%) ^ 2", "true"),
    ("5 > (-(2%))", "true"), ("5 > -(-(2%))", "true"), ("-(2%) > 5", "false"), ("-(2%)", "-0.02"), ("5 + -(2%)", "4.9"),
    ("5 * -(2%)", "-0.1"), ("5 > -(2)", "true"), ("5 && -(2)", "true"),
])
func aMinusPercentageAfterAComparisonStaysAPercentage(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}
