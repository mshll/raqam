import Foundation
import Testing
@testable import Raqam

private func tokens(_ expression: String, _ customization: EngineCustomization = .notepad, variables: VariableList = VariableList()) -> [Token] {
    var customization = customization
    customization.featureFlags.preserveAllParsedTokenTypes = true
    let engine = Engine(customization: customization)
    return engine.run(expression, variables: variables, commenting: customization.featureFlags.commentingOptions, mode: .synchronous).tokens.tokens
}

private func shape(_ token: Token) -> String {
    let subType = token.subType == .notSpecified ? "" : "/\(token.subType)"
    let children = token.subtokens.map { "{" + $0.tokens.map(shape).joined(separator: " ") + "}" } ?? ""
    return "\(token.type)\(subType)'\(token.stringValue)'@\(token.range.location)+\(token.range.length)\(children)"
}

// Shapes with `preserveAllParsedTokenTypes`.
private let parsed: [(String, String)] = [
    ("(1 + 2) * 3", "subexpression'(1 + 2)'@0+7{bracket/openBracket'('@0+1 number/decimalNumber'1'@1+1 whitespace' '@2+1 operator/additionOperator'+'@3+1 whitespace' '@4+1 number/decimalNumber'2'@5+1 bracket/closeBracket')'@6+1} whitespace' '@7+1 operator/multiplicationOperator'*'@8+1 whitespace' '@9+1 number/decimalNumber'3'@10+1"),
    ("sqrt(16)", "functionExpression'sqrt(16)'@0+8{functionName'sqrt'@0+4 subexpression'(16)'@4+4{bracket/openBracket'('@4+1 number/decimalNumber'16'@5+2 bracket/closeBracket')'@7+1}}"),
    ("sqrt 16 + 1", "functionExpression'sqrt 16'@0+7{functionName'sqrt'@0+4 whitespace' '@4+1 subexpression'16'@5+2{number/decimalNumber'16'@5+2}} whitespace' '@7+1 operator/additionOperator'+'@8+1 whitespace' '@9+1 number/decimalNumber'1'@10+1"),
    ("(2)k", "functionExpression'(2)k'@0+4{subexpression'(2)'@0+3{bracket/openBracket'('@0+1 number/decimalNumber'2'@1+1 bracket/closeBracket')'@2+1} functionName'k'@3+1}"),
    ("10 % 3", "number/decimalNumber'10'@0+2 whitespace' '@2+1 operator/modOperator'%'@3+1 whitespace' '@4+1 number/decimalNumber'3'@5+1"),
    ("50% + 1", "percentage'50%'@0+3{number/decimalNumber'50'@0+2 percentageSymbol'%'@2+1} whitespace' '@3+1 operator/additionOperator'+'@4+1 whitespace' '@5+1 number/decimalNumber'1'@6+1"),
    ("3.14159 to 2 dp", "number/decimalNumber'3.14159'@0+7 whitespace' '@7+1 converter'to 2 dp'@8+7{converterSymbol/converterSymbolTo'to'@8+2 whitespace' '@10+1 number/decimalNumber'2'@11+1 whitespace' '@12+1 wordComment'dp'@13+2}"),
    ("255 in hex", "number/decimalNumber'255'@0+3 whitespace' '@3+1 converter'in hex'@4+6{converterSymbol/converterSymbolIn'in'@4+2 whitespace' '@6+1 functionName'hex'@7+3}"),
    ("x = 5 + 1", "variableDeclaration'x = 5 + 1'@0+9{declaredVariable'x'@0+1 whitespace' '@1+1 variableAssignmentOperator/regularVariableAssignment'='@2+1 whitespace' '@3+1 number/decimalNumber'5'@4+1 whitespace' '@5+1 operator/additionOperator'+'@6+1 whitespace' '@7+1 number/decimalNumber'1'@8+1}"),
    ("if = 3", "conditionalKeyword/conditionalKeywordIf'if'@0+2 whitespace' '@2+1 variableAssignmentOperator/regularVariableAssignment'='@3+1 whitespace' '@4+1 number/decimalNumber'3'@5+1"),
    ("1 > 2 and 3 < 4", "number/decimalNumber'1'@0+1 whitespace' '@1+1 operator/greaterThan'>'@2+1 whitespace' '@3+1 number/decimalNumber'2'@4+1 whitespace' '@5+1 operator/logicalAndOperator'and'@6+3 whitespace' '@9+1 number/decimalNumber'3'@10+1 whitespace' '@11+1 operator/lessThan'<'@12+1 whitespace' '@13+1 number/decimalNumber'4'@14+1"),
    ("!(1 > 2)", "operator/logicalNotOperator'!'@0+1 subexpression'(1 > 2)'@1+7{bracket/openBracket'('@1+1 number/decimalNumber'1'@2+1 whitespace' '@3+1 operator/greaterThan'>'@4+1 whitespace' '@5+1 number/decimalNumber'2'@6+1 bracket/closeBracket')'@7+1}"),
    ("5 to 10", "number/decimalNumber'5'@0+1 whitespace' '@1+1 operator/reverseSubtractionOperator'to'@2+2 whitespace' '@4+1 number/decimalNumber'10'@5+2"),
    ("2x * 3", "multiplier'2x'@0+2{number/decimalNumber'2'@0+1 operator/multiplicationOperator'x'@1+1} whitespace' '@2+1 operator/multiplicationOperator'*'@3+1 whitespace' '@4+1 number/decimalNumber'3'@5+1"),
    ("3x4", "number/decimalNumber'3'@0+1 operator/multiplicationOperator'x'@1+1 number/decimalNumber'4'@2+1"),
    ("1/2/3/4/5", "number/decimalNumber'1'@0+1 operator/divisionOperator'/'@1+1 fraction'2/3'@2+3{number/decimalNumber'2'@2+1 operator/divisionOperator'/'@3+1 number/decimalNumber'3'@4+1} operator/divisionOperator'/'@5+1 fraction'4/5'@6+3{number/decimalNumber'4'@6+1 operator/divisionOperator'/'@7+1 number/decimalNumber'5'@8+1}"),
    ("-3 1/4", "operator/subtractionOperator'-'@0+1 fraction'3 1/4'@1+5{number/decimalNumber'3'@1+1 whitespace' '@2+1 fraction'1/4'@3+3{number/decimalNumber'1'@3+1 operator/divisionOperator'/'@4+1 number/decimalNumber'4'@5+1}}"),
    ("1/2x", "number/decimalNumber'1'@0+1 operator/divisionOperator'/'@1+1 multiplier'2x'@2+2{number/decimalNumber'2'@2+1 operator/multiplicationOperator'x'@3+1}"),
    // A month no date takes stays a month word.
    ("March", "dateWord/dateWordMonthOfYear'March'@0+5"),
    ("jan foo 3", "dateWord/dateWordMonthOfYear'jan'@0+3 whitespace' '@3+1 wordComment'foo'@4+3 whitespace' '@7+1 number/decimalNumber'3'@8+1"),
    ("32nd March", "ordinalNumber'32nd'@0+4 whitespace' '@4+1 dateWord/dateWordMonthOfYear'March'@5+5"),
]

@Test(arguments: parsed)
func parsedTokenTrees(_ expression: String, _ expected: String) {
    #expect(tokens(expression).map(shape).joined(separator: " ") == expected)
}

@Test func converterIdentifiers() {
    #expect(tokens("3.14159 to 2 dp").last?.converterIdentifier == .roundedToDp)
    #expect(tokens("255 in hex").last?.converterIdentifier == .toHexadecimal)
    #expect(tokens("17 rounded up to nearest 5").last?.converterIdentifier == .roundedUpToNearestX)
}

@Test func bracketCommentsAndNesting() {
    #expect(tokens("abc(2,3)").last?.type == .bracketComment)
    let deep = String(repeating: "(", count: 300) + "1" + String(repeating: ")", count: 300)
    #expect(tokens(deep).map(\.type) == [.subexpression])
}

@Test func variableReferencesAndStandardLines() {
    let variables = VariableList(variables: [Variable(name: "total cost", value: "4", type: .local)])
    #expect(tokens("total cost * 2", variables: variables).first?.type == .variable)
    #expect(Calculator(customization: .notepad).calculate("total cost * 2", with: variables).stringValue == "8")
    #expect(tokens("x = 5", .standard).allSatisfy { $0.type != .variableDeclaration })
}

@Test func deepTokenTreesReleaseOnASmallStack() {
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
        var list = TokenList(tokens: [])
        for _ in 0..<100_000 {
            list = TokenList(tokens: [Token(type: .number, stringValue: "1", range: Token.Range(location: 0, length: 1), subtokens: list)])
        }
        list = TokenList(tokens: [])
        done.signal()
    }
    thread.stackSize = 512 * 1024
    thread.start()
    done.wait()
}

@Test func compoundAssignmentTokens() {
    let variables = VariableList(variables: [Variable(name: "x", value: "5", type: .local)])
    #expect(tokens("x += 2", variables: variables).map(shape).joined(separator: " ")
        == "variableDeclaration'x += 2'@0+6{declaredVariable'x'@0+1{variable'x'@0+1} whitespace' '@1+1 variableAssignmentOperator/additiveVariableAssignment'+='@2+2 whitespace' '@4+1 number/decimalNumber'2'@5+1}")
    #expect(tokens("x ^= 2", variables: variables).map(shape).joined(separator: " ")
        == "variableDeclaration'x ^= 2'@0+6{declaredVariable'x ^'@0+3{variable'x'@0+1 whitespace' '@1+1 operator/powerOperator'^'@2+1} variableAssignmentOperator/regularVariableAssignment'='@3+1 whitespace' '@4+1 number/decimalNumber'2'@5+1}")
}

@Test(arguments: [
    ("abc plus 3", "plus", TokenType.operator), ("5 abc plus def", "plus", .wordComment), ("5 abc minus def", "minus", .wordComment),
    ("5 abc + def", "+", .wordComment), ("abc mod 3", "mod", .wordComment), ("5 abc mod def", "mod", .operator),
    ("abc == 3", "==", .wordComment), ("5 abc == def", "==", .operator),
])
func strayOperatorsAreDemoted(_ expression: String, _ text: String, _ expected: TokenType) {
    let engine = Engine(customization: .notepad)
    let tokens = engine.run(expression, variables: VariableList(), commenting: EngineCustomization.notepad.featureFlags.commentingOptions, mode: .synchronous).tokens.tokens
    #expect(tokens.first { $0.stringValue == text }?.type == expected)
}

@Test func fractionsAreFlattenedOutsideConverters() {
    let engine = Engine(customization: .notepad)
    let commenting = EngineCustomization.notepad.featureFlags.commentingOptions
    let flat = engine.run("3 1/4 + 1", variables: VariableList(), commenting: commenting, mode: .synchronous).tokens.tokens
    #expect(!flat.contains { $0.type == .fraction })
    let converted = engine.run("0.6 to nearest 3 1/4", variables: VariableList(), commenting: commenting, mode: .synchronous).tokens.tokens
    #expect(converted.last.map(shape) == "converter'to nearest 3 1/4'@4+16{converterSymbol/converterSymbolTo'to'@4+2 whitespace' '@6+1 wordComment'nearest'@7+7 whitespace' '@14+1 fraction'3 1/4'@15+5{number/decimalNumber'3'@15+1 whitespace' '@16+1 number/decimalNumber'1'@17+1 operator/divisionOperator'/'@18+1 number/decimalNumber'4'@19+1}}")
}
