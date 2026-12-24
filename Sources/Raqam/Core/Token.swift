import Foundation

// Engine-side payload of a token. Stored off the public fields so the token tree can carry
// parsed values from the lexer to the evaluator.
struct TokenMetadata: Hashable, @unchecked Sendable {
    var value: EvaluationResult?
    var functionIdentifier: FunctionIdentifier?
    var converterIdentifier: ConverterIdentifier?
    var scalarSymbol: String?
    // Boxed: Foundation's types have no size fixed at compile time, so a field of one makes every function that holds
    // metadata size its stack frame at run time.
    private var zoneBox: Boxed<TimeZone>?
    private var variableBox: Boxed<Variable>?
    var wordFunction: PrototypeSequence?
    var isPrepositionOperator = false
    /// Shown whole, evaluated as its pieces (a numeric date beside a number).
    var evaluatesPieces = false

    init(value: EvaluationResult? = nil, functionIdentifier: FunctionIdentifier? = nil, converterIdentifier: ConverterIdentifier? = nil, scalarSymbol: String? = nil,
         timeZone: TimeZone? = nil, variable: Variable? = nil, wordFunction: PrototypeSequence? = nil, isPrepositionOperator: Bool = false) {
        self.value = value
        self.functionIdentifier = functionIdentifier
        self.converterIdentifier = converterIdentifier
        self.scalarSymbol = scalarSymbol
        self.wordFunction = wordFunction
        self.isPrepositionOperator = isPrepositionOperator
        zoneBox = timeZone.map(Boxed.init)
        variableBox = variable.map(Boxed.init)
    }

    var timeZone: TimeZone? {
        get { zoneBox?.value }
        set { zoneBox = newValue.map(Boxed.init) }
    }

    var variable: Variable? {
        get { variableBox?.value }
        set { variableBox = newValue.map(Boxed.init) }
    }
}

/// A value behind one reference, equal by value.
final class Boxed<Value: Hashable & Sendable>: Hashable, Sendable {
    let value: Value

    init(_ value: Value) {
        self.value = value
    }

    static func == (lhs: Boxed, rhs: Boxed) -> Bool {
        lhs === rhs || lhs.value == rhs.value
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(value)
    }
}

// Immutable, so tokens rebuilt from a token share its box.
private final class MetadataBox: Sendable {
    let value: TokenMetadata

    init(_ value: TokenMetadata) {
        self.value = value
    }
}

public struct Token: Hashable, Comparable, @unchecked Sendable {
    public struct Range: Hashable, Sendable {
        public let location: Int
        public let length: Int

        public init(location: Int, length: Int) {
            self.location = location
            self.length = length
        }

        public var lowerBound: Int { location }
        public var upperBound: Int { location + length }
        public static let zero = Range(location: 0, length: 0)

        public func contains(_ loc: Int) -> Bool {
            loc >= lowerBound && loc < upperBound
        }

        public func contains(_ range: Range) -> Bool {
            range.lowerBound >= lowerBound && range.upperBound <= upperBound
        }

        public var nsRange: NSRange { NSRange(location: location, length: length) }
    }

    public let type: TokenType
    public let subType: TokenSubType
    /// Empty while the text is read from the line `list` holds: nested tokens would each keep a copy of all they span.
    private var text: String
    private var span: Range
    fileprivate var list: TokenList?
    private var metadataBox: MetadataBox?

    public var stringValue: String {
        get { line?.string(span) ?? text }
        set { self = Token(type: type, subType: subType, stringValue: newValue, range: span, subtokens: list, metadataOf: self) }
    }

    public var range: Range {
        get { span }
        set {
            ownText()
            span = newValue
        }
    }

    public var subtokens: TokenList? {
        get { list }
        set {
            ownText()
            list = text.isEmpty ? newValue?.withoutLine : newValue
        }
    }

    var metadata: TokenMetadata? {
        get { metadataBox?.value }
        set { metadataBox = newValue.map(MetadataBox.init) }
    }

    init(type: TokenType, subType: TokenSubType = .notSpecified, stringValue: String, range: Range, subtokens: TokenList? = nil, metadata: TokenMetadata? = nil) {
        self.type = type
        self.subType = subType
        text = stringValue
        span = range
        list = stringValue.isEmpty ? subtokens?.withoutLine : subtokens
        metadataBox = metadata.map(MetadataBox.init)
    }

    /// A token with `other`'s metadata.
    init(type: TokenType, subType: TokenSubType, stringValue: String, range: Range, subtokens: TokenList?, metadataOf other: Token) {
        self.init(type: type, subType: subType, stringValue: stringValue, range: range, subtokens: subtokens)
        metadataBox = other.metadataBox
    }

    /// A token over `children` whose text is `line`'s at `range`.
    init(type: TokenType, subType: TokenSubType, line: LineText, range: Range, children: [Token], metadata: TokenMetadata?) {
        self.type = type
        self.subType = subType
        let isInline = range.length <= line.inlineLength
        text = isInline ? line.string(range) : ""
        span = range
        list = TokenList(tokens: children, line: isInline ? nil : line)
        metadataBox = metadata.map(MetadataBox.init)
    }

    /// `other` under another type, over `children` or its own.
    init(type: TokenType, subType: TokenSubType, like other: Token, children: [Token]?) {
        self.type = type
        self.subType = subType
        text = other.text
        span = other.span
        list = children.map { TokenList(tokens: $0, line: other.line) } ?? other.list
        metadataBox = other.metadataBox
    }

    private var line: LineText? {
        text.isEmpty ? list?.line : nil
    }

    private mutating func ownText() {
        guard line != nil else { return }
        stringValue = stringValue
    }

    public static func == (lhs: Token, rhs: Token) -> Bool {
        lhs.type == rhs.type && lhs.subType == rhs.subType && lhs.stringValue == rhs.stringValue && lhs.range == rhs.range
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(type)
        hasher.combine(subType)
        hasher.combine(stringValue)
        hasher.combine(range)
    }

    public static func < (lhs: Token, rhs: Token) -> Bool {
        lhs.range.location < rhs.range.location
    }

    // Fields read through the box: `metadata` copies the whole struct out of it.
    var value: EvaluationResult? { metadataBox?.value.value }
    var variable: Variable? { metadataBox?.value.variable }
    var scalarSymbol: String? { metadataBox?.value.scalarSymbol }
    var timeZone: TimeZone? { metadataBox?.value.timeZone }
    var wordFunction: PrototypeSequence? { metadataBox?.value.wordFunction }
    var isPrepositionOperator: Bool { metadataBox?.value.isPrepositionOperator == true }
    var evaluatesPieces: Bool { metadataBox?.value.evaluatesPieces == true }
    public var functionIdentifier: FunctionIdentifier? { metadataBox?.value.functionIdentifier }
    public var converterIdentifier: ConverterIdentifier? { metadataBox?.value.converterIdentifier }
}

extension Token: CustomReflectable {
    public var customMirror: Mirror {
        Mirror(self, children: [
            "type": type, "subType": subType, "stringValue": stringValue, "range": range, "subtokens": subtokens as Any, "metadataBox": metadataBox as Any,
        ], displayStyle: .struct)
    }
}

/// A line's text, shared by the tokens over it.
final class LineText: Sendable {
    /// The UTF-16 length up to which a part of the line needs no storage of its own (15 bytes of UTF-8).
    let inlineLength: Int
    private let text: String
    private let isASCII: Bool

    /// `text` with contiguous storage.
    init(_ text: String, isASCII: Bool) {
        self.text = text
        self.isASCII = isASCII
        inlineLength = isASCII ? 15 : 5
    }

    func string(_ range: Token.Range) -> String {
        if isASCII, let part = text.utf8.withContiguousStorageIfAvailable({ String(decoding: $0[range.lowerBound..<range.upperBound], as: UTF8.self) }) { return part }
        return String(text[String.Index(utf16Offset: range.lowerBound, in: text)..<String.Index(utf16Offset: range.upperBound, in: text)])
    }
}

public final class TokenList: Hashable, @unchecked Sendable {
    public final var tokens: [Token]
    /// The line the token over this list reads its text from.
    fileprivate let line: LineText?

    init(tokens: [Token]) {
        self.tokens = tokens
        line = nil
    }

    fileprivate init(tokens: [Token], line: LineText?) {
        self.tokens = tokens
        self.line = line
    }

    fileprivate var withoutLine: TokenList {
        line == nil ? self : TokenList(tokens: tokens)
    }

    // WARNING: number-word folds nest one list per word, and the default recursive release overflows a 512 KB stack.
    deinit {
        var pending = tokens
        tokens = []
        while var token = pending.popLast() {
            guard var list = token.list else { continue }
            token.list = nil
            if isKnownUniquelyReferenced(&list) {
                pending += list.tokens
                list.tokens = []
            }
        }
    }

    public static func == (lhs: TokenList, rhs: TokenList) -> Bool {
        lhs.tokens == rhs.tokens
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(tokens)
    }

    public subscript(index: Int) -> Token {
        get { tokens[index] }
        set { tokens[index] = newValue }
    }

    public var count: Int { tokens.count }
    public var isEmpty: Bool { tokens.isEmpty }
}

extension TokenList: CustomReflectable {
    public var customMirror: Mirror {
        Mirror(self, children: ["tokens": tokens], displayStyle: .class)
    }
}

public struct TokenTypeSet: Hashable, Sendable {
    public let types: Set<TokenType>

    public init(types: Set<TokenType>) {
        self.types = types
    }

    public var count: Int { types.count }

    public func contains(_ tokenType: TokenType) -> Bool {
        types.contains(tokenType)
    }

    public func containsTypesFrom(otherSet: TokenTypeSet) -> Bool {
        !types.isDisjoint(with: otherSet.types)
    }
}

public typealias TokenIndex = Int

public struct TokenIndexPath: Hashable, Sendable {
    public let tokenIndex: TokenIndex
    public let lineIndex: LineIndex

    public init(tokenIndex: TokenIndex, lineIndex: LineIndex) {
        self.tokenIndex = tokenIndex
        self.lineIndex = lineIndex
    }
}
