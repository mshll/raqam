import Foundation
import Testing
@testable import Raqam

private func tokens(_ expression: String, preserve: Bool = true, locale: String = "en_US") -> [Token] {
    var customization = EngineCustomization(locale: Locale(identifier: locale))
    customization.featureFlags.preserveAllParsedTokenTypes = preserve
    let engine = Engine(customization: customization)
    return engine.run(expression, variables: VariableList(), commenting: customization.featureFlags.commentingOptions, mode: .synchronous).tokens.tokens
}

private func shape(_ token: Token) -> String {
    let subType = token.subType == .notSpecified ? "" : "/\(token.subType)"
    let children = token.subtokens.map { "{" + $0.tokens.map(shape).joined(separator: " ") + "}" } ?? ""
    return "\(token.type)\(subType)'\(token.stringValue)'@\(token.range.location)+\(token.range.length)\(children)"
}

private func shape(_ expression: String, preserve: Bool = true, locale: String = "en_US") -> String {
    tokens(expression, preserve: preserve, locale: locale).map(shape).joined(separator: " ")
}

private let preserved: [(String, String)] = [
    ("1,000.5 + 2", "number/decimalNumber'1,000.5'@0+7 whitespace' '@7+1 operator/additionOperator'+'@8+1 whitespace' '@9+1 number/decimalNumber'2'@10+1"),
    ("0x1f + 0b101", "number/hexadecimalNumber'0x1f'@0+4 whitespace' '@4+1 operator/additionOperator'+'@5+1 whitespace' '@6+1 number/binaryNumber'0b101'@7+5"),
    ("3x4x2", "number/decimalNumber'3'@0+1 operator/multiplicationOperator'x'@1+1 number/decimalNumber'4'@2+1 operator/multiplicationOperator'x'@3+1 number/decimalNumber'2'@4+1"),
    ("x1,000a", "operator/multiplicationOperator'x'@0+1 number/decimalNumber'1,000'@1+5 grammarArticleWord/indefiniteGrammarArticleWord'a'@6+1"),
    ("-5 + 3", "number/decimalNumber'-5'@0+2{operator/subtractionOperator'-'@0+1 number/decimalNumber'5'@1+1} whitespace' '@2+1 operator/additionOperator'+'@3+1 whitespace' '@4+1 number/decimalNumber'3'@5+1"),
    ("5 - -3", "number/decimalNumber'5'@0+1 whitespace' '@1+1 operator/subtractionOperator'-'@2+1 whitespace' '@3+1 number/decimalNumber'-3'@4+2{operator/subtractionOperator'-'@4+1 number/decimalNumber'3'@5+1}"),
    ("-1abc", "number/decimalNumber'-1'@0+2{operator/subtractionOperator'-'@0+1 number/decimalNumber'1'@1+1} wordComment'abc'@2+3"),
    ("+1abc", "numberCluster/numberHeadCluster'+1abc'@0+5{number/decimalNumber'+1'@0+2{operator/additionOperator'+'@0+1 number/decimalNumber'1'@1+1} unidentified'abc'@2+3}"),
    ("twenty one", "number/decimalNumber'twenty one'@0+10{number/decimalNumber'twenty'@0+6 whitespace' '@6+1 number/decimalNumber'one'@7+3}"),
    ("two hundred and five", "number/decimalNumber'two hundred and five'@0+20{number/decimalNumber'two hundred'@0+11 whitespace' '@11+1 conjunctionWord/conjunctionWordAnd'and'@12+3 whitespace' '@15+1 number/decimalNumber'five'@16+4}"),
    ("1st: 5", "ordinalNumber'1st'@0+3 colon':'@3+1 whitespace' '@4+1 number/decimalNumber'5'@5+1"),
    ("\"note\" 5 + 3", "legacyQuotationComment'\"note\"'@0+6{quotationMark'\"'@0+1 wordComment'note'@1+4 quotationMark'\"'@5+1} whitespace' '@6+1 number/decimalNumber'5'@7+1 whitespace' '@8+1 operator/additionOperator'+'@9+1 whitespace' '@10+1 number/decimalNumber'3'@11+1"),
    ("5 + 3 // comment", "number/decimalNumber'5'@0+1 whitespace' '@1+1 operator/additionOperator'+'@2+1 whitespace' '@3+1 number/decimalNumber'3'@4+1 whitespace' '@5+1 operator/divisionOperator'/'@6+1 operator/divisionOperator'/'@7+1 whitespace' '@8+1 wordComment'comment'@9+7"),
    ("#tag 5", "wordComment'#tag'@0+4 whitespace' '@4+1 number/decimalNumber'5'@5+1"),
    ("10 % 3", "number/decimalNumber'10'@0+2 whitespace' '@2+1 operator/modOperator'%'@3+1 whitespace' '@4+1 number/decimalNumber'3'@5+1"),
    ("½ + 1", "number/decimalNumber'½'@0+1 whitespace' '@1+1 operator/additionOperator'+'@2+1 whitespace' '@3+1 number/decimalNumber'1'@4+1"),
    ("½hundred", "number/decimalNumber'½hundred'@0+8{number/decimalNumber'½'@0+1 number/decimalNumber'hundred'@1+7}"),
    ("2k + 1", "number/decimalNumber'2k'@0+2 whitespace' '@2+1 operator/additionOperator'+'@3+1 whitespace' '@4+1 number/decimalNumber'1'@5+1"),
    ("1e3 * 2", "number/decimalNumber'1e3'@0+3 whitespace' '@3+1 operator/multiplicationOperator'*'@4+1 whitespace' '@5+1 number/decimalNumber'2'@6+1"),
    ("a1,000", "wordComment'a1,000'@0+6"),
    (",5", "wordComment',5'@0+2"),
    ("._5", "number/decimalNumber'._5'@0+3"),
    ("__1,000", "customInternal'__1,000'@0+7"),
    ("foo# 2", "wordComment'foo#'@0+4 whitespace' '@4+1 number/decimalNumber'2'@5+1"),
    ("😀 + 5", "wordComment'😀'@0+2 whitespace' '@2+1 operator/additionOperator'+'@3+1 whitespace' '@4+1 number/decimalNumber'5'@5+1"),
    ("3 && 4 > 2", "number/decimalNumber'3'@0+1 whitespace' '@1+1 operator/logicalAndOperator'&&'@2+2 whitespace' '@4+1 number/decimalNumber'4'@5+1 whitespace' '@6+1 operator/greaterThan'>'@7+1 whitespace' '@8+1 number/decimalNumber'2'@9+1"),
    ("1 000", "number/decimalNumber'1'@0+1 whitespace' '@1+1 number/decimalNumber'000'@2+3"),
    ("2²", "number/decimalNumber'2'@0+1 operator/powerOperator'²'@1+1 number/decimalNumber''@2+0"),
]

private let demoted: [(String, String)] = [
    ("five apples", "wordComment'five'@0+4 whitespace' '@4+1 wordComment'apples'@5+6"),
    ("5 + 3 apples", "number/decimalNumber'5'@0+1 whitespace' '@1+1 operator/additionOperator'+'@2+1 whitespace' '@3+1 number/decimalNumber'3'@4+1 whitespace' '@5+1 wordComment'apples'@6+6"),
    ("total: 5 + 3", "label'total:'@0+6{wordComment'total'@0+5 colon':'@5+1} whitespace' '@6+1 number/decimalNumber'5'@7+1 whitespace' '@8+1 operator/additionOperator'+'@9+1 whitespace' '@10+1 number/decimalNumber'3'@11+1"),
    ("1st: 5", "number/decimalNumber'1'@0+1 label'st:'@1+3{ordinalSuffix'st'@1+2 colon':'@3+1} whitespace' '@4+1 number/decimalNumber'5'@5+1"),
]

@Test(arguments: preserved)
func preservedTokenTrees(_ expression: String, _ expected: String) {
    #expect(shape(expression) == expected)
}

@Test(arguments: demoted)
func demotedTokenTrees(_ expression: String, _ expected: String) {
    #expect(shape(expression, preserve: false) == expected)
}

@Test func germanSeparators() {
    #expect(shape("1.000,5 + 2", locale: "de_DE") == "number/decimalNumber'1.000,5'@0+7 whitespace' '@7+1 operator/additionOperator'+'@8+1 whitespace' '@9+1 number/decimalNumber'2'@10+1")
    #expect(tokens("1.000,5", locale: "de_DE").first?.value == .decimal(Decimal(string: "1000.5")!))
}

@Test(arguments: [
    ("1,000.5", EvaluationResult.decimal(Decimal(string: "1000.5")!)),
    ("0x1f", .hex(31)),
    ("2k", .decimal(2000)),
    ("1e3", .decimal(1000)),
    ("½", .decimal(Decimal(string: "0.5")!)),
    ("-0x1f", .decimal(-31)),
    ("twenty one", .decimal(21)),
    ("two hundred and five", .decimal(205)),
])
func numberValues(_ expression: String, _ expected: EvaluationResult) {
    #expect(tokens(expression).first?.value == expected)
}

private let rareShapes: [(String, String)] = [
    ("x1’.1", "wordComment'x1’'@0+3 number/decimalNumber'.1'@3+2"),
    ("x1’,1", "operator/multiplicationOperator'x'@0+1 number/decimalNumber'1’,1'@1+4"),
    ("x1_.1", "wordComment'x1_'@0+3 number/decimalNumber'.1'@3+2"),
    ("x1_,1", "operator/multiplicationOperator'x'@0+1 number/decimalNumber'1_,1'@1+4"),
    ("1__2", "number/decimalNumber'1'@0+1 customInternal'__2'@1+3"),
    ("2⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹", "number/decimalNumber'2'@0+1 operator/powerOperator'⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹'@1+18 number/decimalNumber''@19+0"),
    ("2⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹", "numberCluster/numberHeadCluster'2⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹'@0+20{number/decimalNumber'2'@0+1 unidentified'⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹⁹'@1+19}"),
    ("1...5", "number/decimalNumber'1'@0+1 dot'.'@1+1 wordComment'..5'@2+3"),
    ("1.5,,2", "number/decimalNumber'1.5'@0+3 wordComment',,2'@3+3"),
    ("1’’5", "numberCluster/numberHeadCluster'1’’'@0+3{number/decimalNumber'1'@0+1 unidentified'’’'@1+2} number/decimalNumber'5'@3+1"),
    ("1''5", "numberCluster/numberHeadCluster'1'''@0+3{number/decimalNumber'1'@0+1 unidentified''''@1+2} number/decimalNumber'5'@3+1"),
    ("2πr", "number/decimalNumber'2'@0+1 number/constantWordPi'π'@1+1 wordComment'r'@2+1"),
    ("π⁻²", "number/constantWordPi'π'@0+1 operator/powerOperator'⁻²'@1+2 number/decimalNumber''@3+0"),
    ("x⁻⁵", "operator/multiplicationOperator'x'@0+1 functionName'⁻⁵'@1+2"),
    ("a⁹⁻", "grammarArticleWord/indefiniteGrammarArticleWord'a'@0+1 wordComment'⁹⁻'@1+2"),
    ("2²⁻ab", "numberCluster/numberHeadCluster'2²⁻ab'@0+5{number/decimalNumber'2'@0+1 unidentified'²⁻ab'@1+4}"),
    ("abc$", "wordComment'abc$'@0+4"),
    ("ab$5", "wordComment'ab$'@0+3 number/decimalNumber'5'@3+1"),
    ("$$", "wordComment'$$'@0+2"),
    ("中$a", "wordComment'中$'@0+2 grammarArticleWord/indefiniteGrammarArticleWord'a'@2+1"),
    ("!(abc def)", "operator/logicalNotOperator'!'@0+1 bracket/openBracket'('@1+1 wordComment'abc'@2+3 whitespace' '@5+1 wordComment'def'@6+3 bracket/closeBracket')'@9+1"),
    ("#tag1 5", "hash'#tag1'@0+5 whitespace' '@5+1 number/decimalNumber'5'@6+1"),
    ("#中ab", "hash'#中ab'@0+4"),
    ("#1a", "wordComment'#1a'@0+3"),
    ("#⅓3", "hash'#⅓3'@0+3"),
    ("5e+0a", "number/decimalNumber'5e+0'@0+4 grammarArticleWord/indefiniteGrammarArticleWord'a'@4+1"),
    ("2E-5k", "number/decimalNumber'2E-5k'@0+5"),
    ("1e2e3e4", "numberCluster/numberHeadCluster'1e2e3e4'@0+7{number/decimalNumber'1'@0+1 unidentified'e2e3e4'@1+6}"),
    ("1e3,5", "number/decimalNumber'1e3,5'@0+5"),
    ("1e3_5", "number/decimalNumber'1e3_5'@0+5"),
    ("3.3 per51’505.7", "number/decimalNumber'3.3'@0+3 whitespace' '@3+1 wordComment'per51’'@4+6 number/decimalNumber'505.7'@10+5"),
    ("x1x1", "wordComment'x1x1'@0+4"),
    ("x3.5x4a", "operator/multiplicationOperator'x'@0+1 number/decimalNumber'3.5'@1+3 wordComment'x4a'@4+3"),
    ("3x4x2", "number/decimalNumber'3'@0+1 operator/multiplicationOperator'x'@1+1 number/decimalNumber'4'@2+1 operator/multiplicationOperator'x'@3+1 number/decimalNumber'2'@4+1"),
    ("e5.7a", "wordComment'e'@0+1 number/decimalNumber'5.7'@1+3 grammarArticleWord/indefiniteGrammarArticleWord'a'@4+1"),
    ("½k", "number/decimalNumber'½k'@0+2"),
    ("πk", "number/decimalNumber'πk'@0+2"),
    ("⅑ ⅒ ↉", "wordComment'⅑'@0+1 whitespace' '@1+1 wordComment'⅒'@2+1 whitespace' '@3+1 wordComment'↉'@4+1"),
    ("tel:123", "wordComment'tel'@0+3 colon':'@3+1 number/decimalNumber'123'@4+3"),
    ("中文：5", "wordComment'中文：'@0+3 number/decimalNumber'5'@3+1"),
]

@Test(arguments: rareShapes)
func tokenTreesOfRareShapes(_ expression: String, _ expected: String) {
    #expect(shape(expression) == expected)
}

private let pinnedRaw: [(String, String, String)] = [
    ("#1a#1a#", "en_US", "hash'#'@0+1 number/decimalNumber'1'@1+1 grammarArticleWord/indefiniteGrammarArticleWord'a'@2+1 hash'#'@3+1 number/decimalNumber'1'@4+1 grammarArticleWord/indefiniteGrammarArticleWord'a'@5+1 hash'#'@6+1"),
    ("zz#1zz#", "en_US", "wordComment'zz#'@0+3 numberCluster/numberHeadCluster'1zz#'@3+4{number/decimalNumber'1'@3+1 unidentified'zz#'@4+3}"),
    ("#zz#", "en_US", "hash'#zz#'@0+4"),
    ("#1a#$", "en_US", "hash'#'@0+1 number/decimalNumber'1'@1+1 grammarArticleWord/indefiniteGrammarArticleWord'a'@2+1 hash'#$'@3+2"),
    ("#1zz##1zz", "en_US", "wordComment'#1zz##1zz'@0+9"),
    ("__2.4a", "en_US", "wordComment'__'@0+2 number/decimalNumber'2.4'@2+3 grammarArticleWord/indefiniteGrammarArticleWord'a'@5+1"),
    ("pi2.4.5a", "en_US", "wordComment'pi2.4.5'@0+7 grammarArticleWord/indefiniteGrammarArticleWord'a'@7+1"),
    ("q_3.5a", "en_US", "wordComment'q_'@0+2 number/decimalNumber'3.5'@2+3 grammarArticleWord/indefiniteGrammarArticleWord'a'@5+1"),
    ("x4e4", "en_US", "operator/multiplicationOperator'x'@0+1 number/decimalNumber'4e4'@1+3"),
    ("pi4e4", "en_US", "number/decimalNumber'pi'@0+2 number/decimalNumber'4e4'@2+3"),
    ("x4e4.5", "en_US", "wordComment'x4e4.5'@0+6"),
    ("2e-7.0_1", "en_US", "number/decimalNumber'2e-7.0_1'@0+8"),
    ("2e7._1", "en_US", "number/decimalNumber'2e7'@0+3 number/decimalNumber'._1'@3+3"),
    ("½e3", "en_US", "number/decimalNumber'½e3'@0+3"),
    ("πe3", "en_US", "number/decimalNumber'πe3'@0+3"),
    ("¾..5", "en_US", "number/decimalNumber'¾'@0+1 wordComment'..5'@1+3"),
    ("#¾.5zz", "en_US", "hash'#¾.5zz'@0+6"),
    ("#¾.5k", "en_US", "hash'#¾.5'@0+4 wordComment'k'@4+1"),
    ("zz1：5", "en_US", "wordComment'zz1：5'@0+5"),
    ("zz1.5：", "en_US", "wordComment'zz'@0+2 number/decimalNumber'1.5'@2+3 colon'：'@5+1"),
    ("zz1：5a", "en_US", "wordComment'zz'@0+2 number/decimalNumber'1'@2+1 colon'：'@3+1 number/decimalNumber'5'@4+1 grammarArticleWord/indefiniteGrammarArticleWord'a'@5+1"),
    ("1⅙.5", "en_US", "wordComment'1⅙.5'@0+4"),
    ("½千", "en_US", "number/decimalNumber'½千'@0+2"),
    ("1.0zz", "en_US", "numberCluster/numberHeadCluster'1.0zz'@0+5{number/decimalNumber'1.0'@0+3 unidentified'zz'@3+2}"),
    ("1.0’’5", "en_US", "numberCluster/numberHeadCluster'1.0’’'@0+5{number/decimalNumber'1.0'@0+3 unidentified'’’'@3+2} number/decimalNumber'5'@5+1"),
    ("0,,8218’’061", "en_US", "numberCluster/numberHeadCluster'0,,8218’’'@0+9{number/decimalNumber'0'@0+1 unidentified',,8218’’'@1+8} number/decimalNumber'061'@9+3"),
    ("12..813,0.50...700", "en_US", "numberCluster/numberHeadCluster'12..813,0.50'@0+12{number/decimalNumber'12'@0+2 unidentified'..813,0.50'@2+10} dot'.'@12+1 wordComment'..700'@13+5"),
    ("__882''96", "en_US", "customInternal'__882'@0+5 wordComment''''@5+2 number/decimalNumber'96'@7+2"),
    ("!'", "en_US", "wordComment'!''@0+2"),
    ("ab,5a", "en_US", "wordComment'ab,5'@0+4 grammarArticleWord/indefiniteGrammarArticleWord'a'@4+1"),
    (",77..33", "en_US", "wordComment',77..33'@0+7"),
    ("pi twenty one", "en_US", "number/decimalNumber'pi twenty one'@0+13{number/decimalNumber'pi twenty'@0+9{number/constantWordPi'pi'@0+2 whitespace' '@2+1 number/decimalNumber'twenty'@3+6} whitespace' '@9+1 number/decimalNumber'one'@10+3}"),
    ("3 5 five", "en_US", "number/decimalNumber'3 5 five'@0+8{number/decimalNumber'3'@0+1 whitespace' '@1+1 number/decimalNumber'5 five'@2+6{number/decimalNumber'5'@2+1 whitespace' '@3+1 number/decimalNumber'five'@4+4}}"),
    ("1abc - 5", "en_US", "numberCluster/numberHeadCluster'1abc'@0+4{number/decimalNumber'1'@0+1 unidentified'abc'@1+3} whitespace' '@4+1 operator/subtractionOperator'-'@5+1 whitespace' '@6+1 number/decimalNumber'5'@7+1"),
    ("#,5a", "en_US", "hash'#,5'@0+3 grammarArticleWord/indefiniteGrammarArticleWord'a'@3+1"),
    ("pi'3a", "en_US", "wordComment'pi'3a'@0+5"),
    ("pi'3", "en_US", "wordComment'pi''@0+3 number/decimalNumber'3'@3+1"),
    ("ab1’000", "en_US", "wordComment'ab1’'@0+4 number/decimalNumber'000'@4+3"),
    ("x1’000a", "en_US", "wordComment'x1’000a'@0+7"),
    ("Rent:: 5", "en_US", "wordComment'Rent'@0+4 colon':'@4+1 colon':'@5+1 whitespace' '@6+1 number/decimalNumber'5'@7+1"),
    ("1._5.5", "en_US", "numberCluster/numberHeadCluster'1._5.5'@0+6{number/decimalNumber'1'@0+1 unidentified'._5.5'@1+5}"),
    ("1,000st", "en_US", "ordinalNumber'1,000st'@0+7"),
    ("0st", "en_US", "number/decimalNumber'0'@0+1 ordinalSuffix'st'@1+2"),
    ("a1#", "en_US", "grammarArticleWord/indefiniteGrammarArticleWord'a'@0+1 number/decimalNumber'1'@1+1 hash'#'@2+1"),
    ("1.2.3ab", "en_US", "wordComment'1.2.3ab'@0+7"),
    ("6271,0’’788", "de_DE", "numberCluster/numberHeadCluster'6271,0’’'@0+8{number/decimalNumber'6271,0'@0+6 unidentified'’’'@6+2} number/decimalNumber'788'@8+3"),
    ("#.5", "de_DE", "hash'#.5'@0+3"),
    ("1.2,,1", "fr_FR", "numberCluster/numberHeadCluster'1.2,,1'@0+6{number/decimalNumber'1.2'@0+3 unidentified',,1'@3+3}"),
    ("1 0,5 0,5", "fr_FR", "number/decimalNumber'1 0,5'@0+5 whitespace' '@5+1 number/decimalNumber'0,5'@6+3"),
    ("57 599.5", "fr_FR", "number/decimalNumber'57 599.5'@0+8"),
    ("1 000 000,5", "fr_FR", "number/decimalNumber'1 000 000,5'@0+11"),
    ("1,5 1,5", "fr_FR", "number/decimalNumber'1,5'@0+3 whitespace' '@3+1 number/decimalNumber'1,5'@4+3"),
    ("x57 0.5", "fr_FR", "operator/multiplicationOperator'x'@0+1 number/decimalNumber'57'@1+2 whitespace' '@3+1 number/decimalNumber'0.5'@4+3"),
    ("1’’5.5", "fr_FR", "numberCluster/numberHeadCluster'1’’'@0+3{number/decimalNumber'1'@0+1 unidentified'’’'@1+2} number/decimalNumber'5.5'@3+3"),
    ("ab9’398’’1", "en_US", "wordComment'ab9’'@0+4 numberCluster/numberHeadCluster'398’’'@4+5{number/decimalNumber'398'@4+3 unidentified'’’'@7+2} number/decimalNumber'1'@9+1"),
    ("9,04 649,,8", "fr_FR", "number/decimalNumber'9,04 649'@0+8 wordComment',,8'@8+3"),
    ("1,5__5", "de_CH", "wordComment'1,5'@0+3 customInternal'__5'@3+3"),
    ("1.5,’5", "fr_FR", "number/decimalNumber'1.5'@0+3 number/decimalNumber',’5'@3+3"),
    ("1zz2.5a", "en_US", "numberCluster/numberHeadCluster'1zz'@0+3{number/decimalNumber'1'@0+1 unidentified'zz'@1+2} number/decimalNumber'2.5'@3+3 grammarArticleWord/indefiniteGrammarArticleWord'a'@6+1"),
    ("1e3.5.5a", "en_US", "numberCluster/numberHeadCluster'1e3.5.5'@0+7{number/decimalNumber'1'@0+1 unidentified'e3.5.5'@1+6} grammarArticleWord/indefiniteGrammarArticleWord'a'@7+1"),
    ("1e3.5.5zz", "en_US", "numberCluster/numberHeadCluster'1e3.5.5zz'@0+9{number/decimalNumber'1'@0+1 unidentified'e3.5.5zz'@1+8}"),
    ("1e3.5a", "en_US", "number/decimalNumber'1'@0+1 wordComment'e'@1+1 number/decimalNumber'3.5'@2+3 grammarArticleWord/indefiniteGrammarArticleWord'a'@5+1"),
]

private let pinnedDefault: [(String, String, String)] = [
    ("Rent:: 5", "en_US", "wordComment'Rent'@0+4 label'::'@4+2{colon':'@4+1 colon':'@5+1} whitespace' '@6+1 number/decimalNumber'5'@7+1"),
    ("one one + one one", "en_US", "number/decimalNumber'one one'@0+7{number/decimalNumber'one'@0+3 whitespace' '@3+1 number/decimalNumber'one'@4+3} whitespace' '@7+1 operator/additionOperator'+'@8+1 whitespace' '@9+1 number/decimalNumber'one one'@10+7{number/decimalNumber'one'@10+3 whitespace' '@13+1 number/decimalNumber'one'@14+3}"),
    ("pi five apples", "en_US", "number/decimalNumber'pi five'@0+7{number/constantWordPi'pi'@0+2 whitespace' '@2+1 number/decimalNumber'five'@3+4} whitespace' '@7+1 wordComment'apples'@8+6"),
    ("1 0,5 0,5", "fr_FR", "number/decimalNumber'1 0,5'@0+5 whitespace' '@5+1 number/decimalNumber'0,5'@6+3"),
]

@Test(arguments: pinnedRaw)
func pinnedRawTokenTrees(_ expression: String, _ locale: String, _ expected: String) {
    #expect(shape(expression, locale: locale) == expected)
}

@Test(arguments: pinnedDefault)
func pinnedDefaultTokenTrees(_ expression: String, _ locale: String, _ expected: String) {
    #expect(shape(expression, preserve: false, locale: locale) == expected)
}

@Test(arguments: [("#", "7", "hash"), ("x", "1", "wordComment")])
func longNumbersAfterAPrefixStayOneWord(_ prefix: String, _ digit: String, _ type: String) {
    let expression = prefix + String(repeating: digit, count: 400)
    #expect(shape(expression) == "\(type)'\(expression)'@0+401")
}

@Test func longFractionKeepsItsExponentInTheWord() {
    let expression = "0." + String(repeating: "0", count: 400) + "1e5"
    #expect(shape(expression) == "wordComment'\(expression)'@0+405")
    let digits = String(repeating: "1", count: 400) + "ab"
    #expect(shape(digits) == "wordComment'\(digits)'@0+402")
}

private func compact(_ tokens: [Token]) -> String {
    tokens.filter { $0.type != .whitespace }.map { token in
        let subType = token.subType == .notSpecified ? "" : "/\(token.subType)"
        let children = token.subtokens.map { "{" + compact($0.tokens) + "}" } ?? ""
        return "\(token.type)\(subType)'\(token.stringValue)'\(children)"
    }.joined(separator: " ¦ ")
}

// Declared variables take precedence over scalars, exponents, radix prefixes, ordinals and `#` words.
private let claimed: [(String, String, String)] = [
    ("5k", "k", "number/decimalNumber'5' ¦ variable'k'"),
    ("½k", "k", "number/decimalNumber'½' ¦ variable'k'"),
    ("πk", "k", "number/constantWordPi'π' ¦ variable'k'"),
    ("5e3", "e3", "number/decimalNumber'5' ¦ variable'e3'"),
    ("1st", "st", "number/decimalNumber'1' ¦ variable'st'"),
    ("0x1f", "x1f", "number/decimalNumber'0' ¦ variable'x1f'"),
    ("kg5", "kg", "variable'kg' ¦ number/decimalNumber'5'"),
    ("x35", "x3", "operator/multiplicationOperator'x' ¦ number/decimalNumber'35'"),
    ("x3x3", "x3", "wordComment'x3x3'"),
    ("#x3", "x3", "hash'#' ¦ variable'x3'"),
    ("x3#", "x3", "operator/multiplicationOperator'x' ¦ number/decimalNumber'3' ¦ hash'#'"),
    ("a1#", "a1", "grammarArticleWord/indefiniteGrammarArticleWord'a' ¦ number/decimalNumber'1' ¦ hash'#'"),
    ("b#", "b", "variable'b' ¦ hash'#'"),
]

@Test(arguments: claimed)
func declaredVariablesPrecedeLexicalRules(_ expression: String, _ name: String, _ expected: String) {
    var customization = EngineCustomization(locale: Locale(identifier: "en_US"))
    customization.featureFlags.preserveAllParsedTokenTypes = true
    let calculator = Calculator(customization: customization)
    let variables = VariableList(variables: [Variable(name: name, value: "2", type: .global)])
    #expect(compact(calculator.calculate(expression, with: variables).parsedExpression?.tokens ?? []) == expected)
}

@Test func exponentDigitsTakeLocaleSeparators() {
    #expect(shape("1e3,5", locale: "de_DE") == "number/decimalNumber'1e3,5'@0+5")
    #expect(shape("1e3.5.5") == "numberCluster/numberHeadCluster'1e3.5.5'@0+7{number/decimalNumber'1'@0+1 unidentified'e3.5.5'@1+6}")
}

@Test func declaredSingleWordVariablesAreClaimed() {
    var customization = EngineCustomization(locale: Locale(identifier: "en_US"))
    customization.featureFlags.preserveAllParsedTokenTypes = true
    let engine = Engine(customization: customization)
    let variables = VariableList(variables: ["x3", "pi2", "a1", "five", "kg"].map { Variable(name: $0, value: "2", type: .global) })
    for name in ["x3", "pi2", "a1", "five", "kg"] {
        let first = engine.parse("\(name) * 2", variables: variables, commenting: customization.featureFlags.commentingOptions).tokens.first
        #expect(first.map(shape) == "variable'\(name)'@0+\(name.utf16.count)")
    }
}

/// Sheet tag totals are `.tag` variables.
@Test func tagVariablesAreNotClaimed() {
    var customization = EngineCustomization(locale: Locale(identifier: "en_US"))
    customization.featureFlags.preserveAllParsedTokenTypes = true
    let engine = Engine(customization: customization)
    let variables = VariableList(variables: [Variable(name: "#food", value: "2", type: .tag)])
    let first = engine.parse("#food 20", variables: variables, commenting: customization.featureFlags.commentingOptions).tokens.first
    #expect(first.map(shape) == "wordComment'#food'@0+5")
}

private final class Box<T>: @unchecked Sendable {
    var value: T?
}

/// Runs `body` on a thread with a 512 KB stack, the size of a secondary thread on Apple platforms.
private func onSmallStack<T>(_ body: @escaping @Sendable () -> T) -> T {
    let box = Box<T>()
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
        box.value = body()
        done.signal()
    }
    thread.stackSize = 512 * 1024
    thread.start()
    done.wait()
    return box.value!
}

private let longInputs: [String] = [
    "x1", "2x3", "pi1", "x12", "0x1", "mod1", "x1.5", "3x", "1e1", "#a1", "abc$", "a1,", "#1a#", "#1a##", "1._", "a'1a", "1’’5.5", "#¾.5", "#¾.5zz1",
].map { String(repeating: $0, count: 20_000 / $0.count) } + ["*", "<", "&", "|", "!", ",", ".", "1’", "²", "⁻", "#"].map { String(repeating: $0, count: 20_000) }

@Test(arguments: longInputs)
func longInputsLexOnASmallStack(_ expression: String) {
    let lengths = onSmallStack {
        let customization = EngineCustomization(locale: Locale(identifier: "en_US"))
        let context = ParseContext(source: Source(expression), customization: customization, variables: VariableList(),
                                   commenting: CommentingOptions(), vocabulary: .current(locale: customization.locale))
        return Lexer.lexicalTokens(context).map { [$0.range.location, $0.range.length] }
    }
    var location = 0
    for token in lengths {
        #expect(token[0] == location)
        location += token[1]
    }
    #expect(location == expression.utf16.count)
}

@Test func stagesRunInOrder() {
    #expect(ParseStage.allCases == [.lexing, .comments, .units, .fractions, .dates, .places, .brackets, .converters, .wordFunctions, .variables, .operators])
}

private let spaceGroupedInputs: [String] = ["1 ", "1 0,5 ", "0,5 1 ", "1,5 ", "599.5 1 "].map { String(repeating: $0, count: 10_000 / $0.count) }

@Test(arguments: spaceGroupedInputs)
func spaceGroupedInputsLexOnASmallStack(_ expression: String) {
    let lengths = onSmallStack {
        let customization = EngineCustomization(locale: Locale(identifier: "fr_FR"))
        let context = ParseContext(source: Source(expression), customization: customization, variables: VariableList(),
                                   commenting: CommentingOptions(), vocabulary: .current(locale: customization.locale))
        return Lexer.lexicalTokens(context).map { $0.range.length }
    }
    #expect(lengths.reduce(0, +) == expression.utf16.count)
}

// Number-word chains up to the 599-fold cap and past it, through the public API on a 512 KB stack. The calculation result is released on
// that stack too.
private let chains: [(String, String)] = ["en_US", "fr_FR"].flatMap { locale in
    [String(repeating: "one ", count: 599), String(repeating: "one ", count: 2_000), String(repeating: "twenty one ", count: 600),
     String(repeating: "2 ", count: 700) + "one"].map { ($0, locale) }
}

private func foldedLength(_ result: CalculationResult) -> Int {
    result.parsedExpression?.tokens.map(\.range.length).max() ?? 0
}

@Test(arguments: chains)
func numberWordChainsCalculateOnASmallStack(_ expression: String, _ locale: String) {
    let longest = onSmallStack {
        var customization = EngineCustomization(locale: Locale(identifier: locale))
        customization.featureFlags.preserveAllParsedTokenTypes = true
        return foldedLength(Calculator(customization: customization).calculate(expression))
    }
    #expect(longest > 0)
}

@Test(arguments: chains)
func numberWordChainsCalculateInBackground(_ expression: String, _ locale: String) async {
    var customization = EngineCustomization(locale: Locale(identifier: locale))
    customization.featureFlags.preserveAllParsedTokenTypes = true
    let calculator = Calculator(customization: customization)
    let longest = await Task.detached { foldedLength(await calculator.calculateInBackground(expression)) }.value
    #expect(longest > 0)
}

@Test(arguments: chains)
func numberWordChainsCalculateOnASmallStackInTheDefaultView(_ expression: String, _ locale: String) {
    let longest = onSmallStack {
        foldedLength(Calculator(customization: EngineCustomization(locale: Locale(identifier: locale))).calculate(expression))
    }
    #expect(longest > 0)
}

@Test(arguments: chains)
func numberWordChainsCalculateInBackgroundInTheDefaultView(_ expression: String, _ locale: String) async {
    let calculator = Calculator(customization: EngineCustomization(locale: Locale(identifier: locale)))
    let longest = await Task.detached { foldedLength(await calculator.calculateInBackground(expression)) }.value
    #expect(longest > 0)
}

// Past the 599-fold cap a line of `one`s is 1 in the foreground and none in the background.
@Test(arguments: [(600, EvaluationResult.decimal(1)), (601, .none), (2_000, .none)])
func numberWordsPastTheFoldCapGiveNoneInBackground(_ count: Int, _ background: EvaluationResult) async {
    let expression = Array(repeating: "one", count: count).joined(separator: " ")
    let calculator = Calculator(customization: EngineCustomization(locale: Locale(identifier: "en_US")))
    #expect(calculator.calculate(expression).evaluationResult == .decimal(1))
    let result = await Task.detached { await calculator.calculateInBackground(expression).evaluationResult }.value
    #expect(result == background)
}

/// it `come` and `ora` are listed under two fixture keys each. Raqam reads keys in sorted order: the same keys rebuilt with other
/// capacities and insertion orders (other iteration orders in this process) give the same fixtures, so every process reads `come` and `ora`
/// one way.
@Test func localizedFixturesDoNotDependOnHashOrder() {
    let italian = StaticResources.decode([String: [String]].self, "words", in: "it")
    let rebuilt = (1...8).map { n in
        var keys = [String: [String]](minimumCapacity: italian.count * n)
        for (key, strings) in italian.sorted(by: { n.isMultiple(of: 2) ? $0.key < $1.key : $0.key > $1.key }) { keys[key] = strings }
        return keys
    }
    #expect(Set(rebuilt.map { $0.keys.joined(separator: ",") }).count > 1)
    let listed = { (keys: [String: [String]]) in Vocabulary.localizedFixtures(keys).map { "\($0.string) \($0.fixture.type) \($0.fixture.subType)" } }
    for keys in rebuilt { #expect(listed(keys) == listed(italian)) }
    let vocabulary = Vocabulary(languages: ["it", "en"], locale: Locale(identifier: "it_IT"))
    #expect(vocabulary.fixture("come") == Fixture(.converterSymbol, .converterSymbolAs))
}

/// de_DE `billion` is the locale's 10^12, never en's 10^9.
@Test func localeNumberWordsOverrideEnglish() {
    #expect(Vocabulary(languages: ["en"], locale: Locale(identifier: "de_DE")).numberWord("billion") == 1_000_000_000_000)
    #expect(Vocabulary(languages: ["en"], locale: Locale(identifier: "fr_FR")).numberWord("billion") == 1_000_000_000_000)
    #expect(Vocabulary(languages: ["en"], locale: Locale(identifier: "en_US")).numberWord("billion") == 1_000_000_000)
}

/// A variable folds with a number word only when it holds a plain number, fraction or radix value (shown in decimal), and a `-`
/// with no value before it joins the fold: `-v two` = -v × 2. Unit amounts never fold, whatever the units stage gives later.
@Test func variableFoldsTakePlainNumbersAndLeadingSigns() {
    let customization = EngineCustomization(locale: Locale(identifier: "en_US"))
    let money = CurrencyCatalogue.identifier("USD").map { EvaluationResult.unitExpression(UnitExpression(value: 4, unit: .currency($0, factor: 1))) }
    let definitions: [(String, EvaluationResult?)] = [("hx", .hex(31)), ("fr", .fraction(Fraction(decimalValue: 0.5))), ("q", .decimal(3)), ("m", money)]
    let variables = VariableList(variables: definitions.map { name, value in
        var variable = Variable(name: name, value: "1", type: .global)
        variable.definition = value
        return variable
    })
    func lexed(_ expression: String) -> [String] {
        let context = ParseContext(source: Source(expression), customization: customization, variables: variables,
                                   commenting: CommentingOptions(), vocabulary: .current(locale: customization.locale))
        return Lexer.lexicalTokens(context).filter { !$0.isWhitespace }.map { "\($0.type):\($0.stringValue)=\($0.value?.decimalValue.map { "\($0)" } ?? "-")" }
    }
    #expect(money != nil)
    #expect(lexed("hx two") == ["number:hx two=33"])
    #expect(lexed("fr two") == ["number:fr two=1"])
    #expect(lexed("-q two") == ["number:-q two=-6"])
    #expect(lexed("5 -q two") == ["number:5=5", "operator:-=-", "number:q two=5"])
    #expect(lexed("+q") == ["number:+q=3"])
    #expect(lexed("m two") == ["variable:m=-", "numberWord:two=2"])
}

/// `CustomType` symbols lex as `customType` tokens: whole words with their letter case, multi-word symbols as one token, ahead of fixtures
/// (`x`) and number clusters (`5apple`).
private let customTypeCases: [(String, String)] = [
    ("apple", "customType'apple'"), ("apples", "wordComment'apples'"), ("Apple", "wordComment'Apple'"),
    ("banana split", "customType'banana split'"), ("banana", "wordComment'banana'"), ("kiwi", "wordComment'kiwi'"),
    ("x", "customType'x'"), ("5 x 3", "number'5' ¦ customType'x' ¦ number'3'"), ("5apple", "number'5' ¦ customType'apple'"),
    ("apple5", "wordComment'apple5'"), ("apple + 1", "customType'apple' ¦ operator/additionOperator'+' ¦ number'1'"),
    ("an apple", "wordComment'an' ¦ customType'apple'"), ("applepie", "wordComment'applepie'"),
]

@Test(arguments: customTypeCases)
func customTypeSymbolsLexAsCustomTypes(_ expression: String, _ expected: String) {
    var customization = EngineCustomization(locale: Locale(identifier: "en_US"))
    customization.featureFlags.preserveAllParsedTokenTypes = true
    var function = CustomFunction(prototypeExpression: "price of __fruit", handler: { _ in .rawString("") })
    function.customTypes = [CustomType(prototypePlaceholder: "__fruit", symbols: ["apple", "banana split", "Kiwi", "x", "5k", "pear#"], associatedObject: nil)]
    customization.customFunctions = [function]
    let tokens = Calculator(customization: customization).calculate(expression).parsedExpression?.tokens ?? []
    #expect(compact(tokens).replacingOccurrences(of: "/decimalNumber", with: "") == expected)
}

/// A sign after a number word merges into the next number, also when the word ends a fold (`twenty one - 0xf` = 21 + -15 = 6), and an
/// exponent marker followed by a sign and digits continues the number (`2e-3EB` = 0.002 EB).
@Test(arguments: [("twenty one - 0xf", "6"), ("1 billion - 0xf", "999.999985M"), ("5 five - 3", "22"), ("0xff five - 1", "259"),
                  ("twenty one - 5 m", "16 m"), ("2e-3EB", "0.002 EB"), ("2.5e-3EUR", "€0.0025"), ("2e+3EB", "2,000 EB")])
func signsMergeAfterNumberWordFoldsAndExponents(_ expression: String, _ expected: String) {
    #expect(Calculator(customization: EngineCustomization(locale: Locale(identifier: "en_US"))).calculate(expression).stringValue == expected)
}

/// With bracket comments on, a colon time alone or beside words in a pair is a comment, beside a value or operator it is math; a label
/// inside a pair is not a word.
@Test(arguments: [("(1:30:00)", true), ("(12:30)", true), ("(1:30:00 abc)", true), ("(at 12:30)", true), ("(12:30 5)", false),
                  ("(12:30 abc) + 1", false), ("(5:3)", false), ("(abc: 5)", false), ("(abc: 5 def)", true), ("(5: 3 abc)", true)])
func colonTimesAndLabelsInBracketComments(_ expression: String, _ isComment: Bool) {
    var customization = EngineCustomization(locale: Locale(identifier: "en_US"))
    customization.featureFlags.commentingOptions.bracketComments = true
    let tokens = Calculator(customization: customization).calculate(expression).parsedExpression?.tokens ?? []
    #expect(tokens.contains { $0.type == .bracketComment } == isComment)
}

/// es and it `a` is the localized "to" converter symbol, not the built-in article.
@Test(arguments: [("es", "es_ES"), ("it", "it_IT")])
func localizedConverterABeatsTheArticle(_ language: String, _ locale: String) {
    #expect(Vocabulary(languages: [language, "en"], locale: Locale(identifier: locale)).fixture("a") == Fixture(.converterSymbol, .converterSymbolTo))
    #expect(Vocabulary(languages: ["en"], locale: Locale(identifier: "en_US")).fixture("a")?.type == .grammarArticleWord)
}

private func expectShapes(_ expression: String, _ locale: String, _ expected: String) {
    var customization = EngineCustomization(locale: Locale(identifier: locale))
    customization.featureFlags.preserveAllParsedTokenTypes = true
    #expect(compact(Calculator(customization: customization).calculate(expression).parsedExpression?.tokens ?? []) == expected, "\(expression)")
}

/// Letters and digits glued before a wide character come apart, the letters split at scalar and single-letter vocabulary letters; a run
/// that ends in a digit stays one word; zh keeps Han glued.
@Test(arguments: [
    ("y2中", "en_US", "wordComment'y' ¦ number/decimalNumber'2' ¦ wordComment'中'"),
    ("x2上海", "en_US", "operator/multiplicationOperator'x' ¦ numberCluster/numberHeadCluster'2上海'{number/decimalNumber'2' ¦ unidentified'上海'}"),
    ("y2中2", "en_US", "wordComment'y2中2'"),
    ("y2中2：", "en_US", "wordComment'y' ¦ number/decimalNumber'2' ¦ wordComment'中' ¦ number/decimalNumber'2' ¦ colon'：'"),
    ("zab2中", "en_US", "wordComment'z' ¦ grammarArticleWord/indefiniteGrammarArticleWord'a' ¦ wordComment'b' ¦ number/decimalNumber'2' ¦ wordComment'中'"),
    ("1y3.5文", "en_US", "number/decimalNumber'1' ¦ wordComment'y' ¦ number/decimalNumber'3.5' ¦ wordComment'文'"),
    ("5zz2中", "en_US", "numberCluster/numberHeadCluster'5zz'{number/decimalNumber'5' ¦ unidentified'zz'} ¦ number/decimalNumber'2' ¦ wordComment'中'"),
    ("円千克", "en_US", "wordComment'円千克'"),
    ("y2中", "zh_CN", "wordComment'y2中'"),
    ("zkz2#", "ru_RU", "wordComment'zkz' ¦ number/decimalNumber'2' ¦ hash'#'"),
])
func lettersAndDigitsBeforeWideCharacters(_ expression: String, _ locale: String, _ expected: String) {
    expectShapes(expression, locale, expected)
}

/// `千` scales the digits before it and is part of a word without them.
@Test(arguments: [
    ("千克", "ja_JP", "wordComment'千克'"),
    ("3千", "ja_JP", "number/decimalNumber'3千'"),
])
func thousandBeforeWideCharacters(_ expression: String, _ locale: String, _ expected: String) {
    expectShapes(expression, locale, expected)
}

/// zh, ja and ko split a word once at its longest suffix word shorter than it: `what` = `wh`, `at`; en `to` is converterSymbolTo, not in
/// the list, so `xto` stays whole; en keeps `what`.
@Test(arguments: [("what", "ja_JP", "unit'wh' ¦ prepositionWord/prepositionWordAt'at'"),
                  ("xatat", "ko_KR", "wordComment'xat' ¦ prepositionWord/prepositionWordAt'at'"),
                  ("xof", "zh_CN", "operator/multiplicationOperator'x' ¦ grammarPossessiveWord/grammarPossessiveWordOf'of'"),
                  ("xto", "ja_JP", "wordComment'xto'"), ("what", "en_US", "wordComment'what'")])
func cjkSuffixWordSplits(_ expression: String, _ locale: String, _ expected: String) {
    expectShapes(expression, locale, expected)
}

/// The suffix list holds the five categories only, longest first: ko `까지` (until) before `의`.
@Test func cjkSuffixWordList() {
    let ko = Vocabulary(languages: ["ko", "en"], locale: Locale(identifier: "ko_KR"))
    #expect(ko.suffixWords.first?.count ?? 0 >= ko.suffixWords.last?.count ?? 0)
    #expect(ko.suffixWords.contains("까지") && ko.suffixWords.contains("을") && !ko.suffixWords.contains("to") && ko.suffixWords.contains("of"))
}

/// Lower-case `x` after a number multiplies a word-final `π` or a glued vulgar fraction; `2xπa` stays a cluster.
@Test(arguments: [("2xπ", "6.2831853072"), ("2x½", "1"), ("2xxπ", "6.2831853072x"), ("2.5xπ", "7.853981634"), ("2xπa", ""), ("2x⅓", "0.6666666667")])
func timesBeforePiAndFractions(_ expression: String, _ expected: String) {
    let calculator = Calculator(customization: EngineCustomization(locale: Locale(identifier: "en_US")))
    #expect(calculator.calculate(expression).stringValue == expected)
}

/// A declared name is not split: ja `what = 5` declares `what` (l10n-ja-step2r10-001).
@Test func cjkSuffixSplitKeepsDeclaredName() {
    expectShapes("what = 5", "ja_JP", "wordComment'what' ¦ wordComment' ' ¦ wordComment'=' ¦ wordComment' ' ¦ wordComment'5'")
}

/// zh: a Han fixture character is its own token; the other characters stay together; `每天` stays one fixture.
@Test(arguments: [("作为", "wordComment'作' ¦ converterSymbol'为'"), ("东的京", "wordComment'东' ¦ grammarPossessiveWord/grammarPossessiveWordOf'的' ¦ wordComment'京'"),
                  ("每天", "periodicity/periodWordDaily'每天'"), ("一天", "wordComment'一天'")])
func zhHanFixtureSegments(_ expression: String, _ expected: String) {
    var customization = EngineCustomization(locale: Locale(identifier: "zh_CN"))
    customization.featureFlags.preserveAllParsedTokenTypes = true
    let vocabulary = Vocabulary(languages: ["zh-Hans", "en"], locale: Locale(identifier: "zh_CN"))
    let context = ParseContext(source: Source(expression), customization: customization, variables: VariableList(), commenting: .none, vocabulary: vocabulary)
    #expect(compact(Lexer.segmentHanFixtures(Lexer.tokens(context), context)) == expected)
}

private func minusTokens(_ expression: String, _ customization: EngineCustomization = EngineCustomization(locale: Locale(identifier: "en_US"))) -> [String] {
    let engine = Engine(customization: customization)
    return engine.run(expression, variables: VariableList(), commenting: customization.featureFlags.commentingOptions, mode: .synchronous).tokens.tokens
        .filter { $0.stringValue.hasPrefix("-") }.map { "\($0.type)'\($0.stringValue)'" }
}

/// After a word that ends a place, zone, substance or custom place name, a spaced minus signs the number; after another word the look-back
/// finds the value before it.
@Test(arguments: [
    ("5 abc Paris - 3", "number'- 3'"), ("5 abc lax - 3", "number'- 3'"), ("5 abc New York - 3", "number'- 3'"), ("5 abc est - 3", "number'- 3'"),
    ("5 abc Central African Republic - 3", "number'- 3'"), ("5 abc Frankfurt am Main - 3", "number'- 3'"), ("5 abc apple juice - 3", "number'- 3'"),
    ("5 kg water - 3", "number'- 3'"), ("5 Paris - 3 km", "unitExpression'- 3 km'"), ("5 abc xyz - 3", "operator'-'"), ("5 Paris abc - 3", "operator'-'"),
    ("5 abc brussels sprouts - 3", "operator'-'"), ("5 abc mo - 3", "operator'-'"), ("5 abc Rica - 3", "operator'-'"),
])
func minusAfterANameSigns(_ expression: String, _ expected: String) {
    #expect(minusTokens(expression) == [expected])
}

@Test func minusAfterACustomPlaceSigns() {
    var customization = EngineCustomization(locale: Locale(identifier: "en_US"))
    customization.customPlaces = [Place(name: "Zorbland", aliases: ["zorb town"], timeZone: TimeZone(identifier: "Asia/Tokyo")!)]
    #expect(minusTokens("5 abc Zorbland - 3", customization) == ["number'- 3'"])
    #expect(minusTokens("5 abc zorb town - 3", customization) == ["number'- 3'"])
    #expect(minusTokens("5 abc Zorbland - 3") == ["operator'-'"])
}

/// Lowercase `est` names no zone when ambiguous zones need capitals; `ist` is still Istanbul's airport.
@Test func minusAfterAZoneCodeFollowsTheCaseOption() {
    var customization = EngineCustomization(locale: Locale(identifier: "en_US"))
    customization.featureFlags.timeZoneParsingOptions.requireUppercaseForAmbiguousTimezones = true
    #expect(minusTokens("5 abc est - 3", customization) == ["operator'-'"])
    #expect(minusTokens("5 abc ist - 3", customization) == ["number'- 3'"])
}
