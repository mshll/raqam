import Foundation

/// The types of a token array's top-level tokens, taken in one scan where a pass asks. A pass whose trigger types are all absent returns
/// its input.
struct TokenTypes {
    private var low: UInt64 = 0
    private var high: UInt64 = 0

    init(_ tokens: [Token]) {
        for token in tokens { insert(token.type) }
    }

    init(_ types: TokenType...) {
        for type in types { insert(type) }
    }

    func contains(_ type: TokenType) -> Bool {
        let bit = Self.bit(type)
        return bit < 64 ? low & 1 << bit != 0 : high & 1 << (bit - 64) != 0
    }

    func containsAny(of other: TokenTypes) -> Bool {
        low & other.low != 0 || high & other.high != 0
    }

    func union(_ other: TokenTypes) -> TokenTypes {
        var result = self
        result.low |= other.low
        result.high |= other.high
        return result
    }

    func subtracting(_ other: TokenTypes) -> TokenTypes {
        var result = self
        result.low &= ~other.low
        result.high &= ~other.high
        return result
    }

    mutating func insert(_ type: TokenType) {
        let bit = Self.bit(type)
        if bit < 64 { low |= 1 << bit } else { high |= 1 << (bit - 64) }
    }

    // A case's tag: `TokenType` has no payloads and fewer than 128 cases, so it is one byte; a dictionary of case indices
    // costs a hash per token.
    private static func bit(_ type: TokenType) -> UInt64 {
        UInt64(unsafeBitCast(type, to: UInt8.self))
    }
}

extension TokenTypes: ExpressibleByArrayLiteral {
    init(arrayLiteral types: TokenType...) {
        for type in types { insert(type) }
    }
}
