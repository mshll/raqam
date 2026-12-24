import Foundation
import Testing
@testable import Raqam

@Test func tokenTypesGiveEveryTypeItsOwnBit() {
    for type in TokenType.allCases {
        let one = TokenTypes(type)
        #expect(one.contains(type))
        #expect(TokenType.allCases.filter { one.contains($0) } == [type])
    }
    let present = TokenTypes([Token(type: .unit, stringValue: "kg", range: .zero), Token(type: .whitespace, stringValue: " ", range: .zero)])
    #expect(present.containsAny(of: TokenTypes(.number, .unit)))
    #expect(!present.containsAny(of: TokenTypes(.number, .unitExpression)))
}

/// The tokens reaching the dates stage, and that stage's context.
private func beforeDates(_ expression: String, _ customization: EngineCustomization = .notepad, _ variables: VariableList = VariableList()) -> (ParseContext, [Token]) {
    let customization = Engine(customization: customization).parsingCustomization
    let context = ParseContext(source: Source(expression), customization: customization, variables: variables,
                               commenting: customization.featureFlags.commentingOptions,
                               vocabulary: Vocabulary.current(locale: customization.locale, seeksDate: customization.featureFlags.dateParsingOptions.seeksDate))
    var tokens: [Token] = []
    for stage in ParseStage.allCases.prefix(while: { $0 != .dates }) {
        tokens = stage.run(tokens, context)
    }
    return (context, tokens)
}

private func same(_ a: [Token], _ b: [Token]) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { $0 == $1 && $0.metadata == $1.metadata && same($0.children, $1.children) }
}

@Test(arguments: ["mo time kg mo time kg", "kg mo foo", "apple river stone", "chris time", "kg - g", "Est foo"])
func dateGateSkipsLinesTheScannerLeaves(_ expression: String) {
    let (context, tokens) = beforeDates(expression)
    #expect(!context.mayHoldDates(tokens))
    var scanner = DateScanner(context: context, tokens: tokens)
    #expect(same(scanner.run(), tokens))
}

@Test(arguments: ["foo march", "monday", "foo EST", "utc", "today", "noon", "Q1 foo", "christmas", "foo 5", "abc in EST", "4.3.2024", "foo new years"])
func dateGateKeepsLinesWithDateWords(_ expression: String) {
    let (context, tokens) = beforeDates(expression)
    #expect(context.mayHoldDates(tokens))
}
