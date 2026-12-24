import Testing
@testable import Raqam

private func words(_ texts: [String]) -> [Token] {
    texts.enumerated().map { index, text in Token(type: .wordComment, stringValue: text, range: Token.Range(location: index, length: 1)) }
}

private func storage(_ tokens: [Token]) -> UnsafeRawPointer? {
    tokens.withUnsafeBufferPointer { UnsafeRawPointer($0.baseAddress) }
}

private func texts(_ tokens: [Token]) -> [String] {
    tokens.map(\.stringValue)
}

@Test func unchangedRewriteReturnsTheInputStorage() {
    let input = words(["a", "b", "c"])
    var rewrite = TokenRewrite(input)
    for index in input.indices { rewrite.keep(index) }
    #expect(storage(rewrite.tokens) == storage(input))
    #expect(storage(input.replacing { _, _ in nil }) == storage(input))
    #expect(storage(input.splicing { _, _ in nil }) == storage(input))
}

@Test(arguments: [0, 2, 4])
func replacingOneTokenMatchesMap(at changed: Int) {
    let input = words(["a", "b", "c", "d", "e"])
    let replaced = input.replacing { index, token in index == changed ? token.retyped(.unit) : nil }
    let mapped = input.indices.map { $0 == changed ? input[$0].retyped(.unit) : input[$0] }
    #expect(replaced == mapped)
    #expect(replaced.map(\.type) == mapped.map(\.type))
}

@Test func splicingReplacesOneTokenWithSeveralOrNone() {
    let input = words(["a", "b", "c", "d"])
    let spliced = input.splicing { _, token in
        switch token.stringValue {
        case "b": words(["x", "y"])
        case "c": []
        default: nil
        }
    }
    #expect(texts(spliced) == ["a", "x", "y", "d"])
}

@Test func removingFromTheKeptPrefixDoesNotCopy() {
    let input = words(["a", "b", "c", "d"])
    var rewrite = TokenRewrite(input)
    rewrite.keep(0..<3)
    rewrite.removeLast(2)
    #expect(texts(Array(rewrite.built)) == ["a"])
    #expect(texts(rewrite.tokens) == ["a"])
    rewrite.keep(1..<4)
    #expect(storage(rewrite.tokens) == storage(input))
}

@Test func keepingOutOfOrderCopies() {
    let input = words(["a", "b", "c"])
    var rewrite = TokenRewrite(input)
    rewrite.keep(0)
    rewrite.keep(2)
    rewrite.keep(1)
    #expect(texts(rewrite.tokens) == ["a", "c", "b"])
}

@Test func appendingAfterRemovalKeepsTheBuiltOutput() {
    let input = words(["a", "b", "c", "d"])
    var rewrite = TokenRewrite(input)
    rewrite.keep(0..<2)
    rewrite.removeLast()
    rewrite.append(contentsOf: words(["x"]))
    rewrite.keep(2..<4)
    rewrite.removeLast()
    #expect(texts(Array(rewrite.built)) == ["a", "x", "c"])
    #expect(texts(rewrite.tokens) == ["a", "x", "c"])
}

@Test(arguments: ["(one + two + three + four)", "(één + twee + drie)", "(👩🏽‍🚀 + twee + drie)"])
func nestedTokensReadTheirTextFromTheLine(text: String) {
    let source = Source("5 " + text + " km")
    let length = text.utf16.count
    let range = Token.Range(location: 2, length: length)
    let children = [source.token(.bracket, 2, 3), Token(type: .number, stringValue: "1", range: Token.Range(location: 3, length: length - 1))]
    let owned = Token(type: .subexpression, stringValue: text, range: range, subtokens: TokenList(tokens: children))
    let nested = source.token(.subexpression, spanning: children)
    #expect(nested.stringValue == text)
    #expect(nested == owned)
    #expect(nested.hashValue == owned.hashValue)
    #expect(String(reflecting: nested) == String(reflecting: owned))
    #expect(Mirror(reflecting: nested).children.map(\.label) == ["type", "subType", "stringValue", "range", "subtokens", "metadataBox"])

    let retyped = nested.retyped(.functionExpression, children: [])
    #expect(retyped.stringValue == text)
    #expect(nested.retyped(.wordComment, keepChildren: false).stringValue == text)
    #expect(Token(type: .subexpression, stringValue: "", range: range, subtokens: nested.subtokens).stringValue.isEmpty)

    var moved = nested
    moved.range = .zero
    #expect(moved.stringValue == text)
    #expect(moved.subtokens == nested.subtokens)
    var bare = nested
    bare.subtokens = nil
    #expect(bare.stringValue == text)
    var renamed = nested
    renamed.stringValue = ""
    #expect(renamed.stringValue.isEmpty)
    #expect(renamed.children == children)
}

@Test(arguments: ["Christmas  EVE", " \tnew\u{00A0}Year's ", "", "  ", "ÉTÉ\n2", "a\r\nb"])
func namesAreLowercasedWithOneSpaceBetweenWords(text: String) {
    #expect(PhraseNames.normalized(text) == text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " "))
}

@Test func namesAreFoundByTheirStart() {
    let names = PhraseNames(["new year", "new years eve", "easter"])
    #expect(["n", "new", "new year", "new years", "easter"].allSatisfy(names.hasName))
    #expect(!["new year eve", "zebra", "easters", "a"].contains(where: names.hasName))
}
