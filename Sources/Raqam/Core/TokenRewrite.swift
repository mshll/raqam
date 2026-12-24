import Foundation

/// A pass's output built from its input: input tokens kept in order cost nothing until the first change, and a pass that
/// changes nothing returns its input array itself.
struct TokenRewrite {
    private let input: [Token]
    private var output: [Token] = []
    /// Until the first change, the output is `input[..<kept]`.
    private var kept = 0
    private var changed = false

    init(_ input: [Token]) {
        self.input = input
    }

    /// Appends `input[index]` unchanged.
    mutating func keep(_ index: Int) {
        if !changed, index == kept {
            kept += 1
        } else {
            diverge()
            output.append(input[index])
        }
    }

    mutating func keep(_ indices: Range<Int>) {
        guard !indices.isEmpty else { return }
        if !changed, indices.lowerBound == kept {
            kept = indices.upperBound
        } else {
            diverge()
            output.append(contentsOf: input[indices])
        }
    }

    mutating func keep(_ indices: ClosedRange<Int>) {
        keep(Range(indices))
    }

    mutating func append(_ token: Token) {
        diverge()
        output.append(token)
    }

    mutating func append(contentsOf tokens: some Sequence<Token>) {
        diverge()
        output.append(contentsOf: tokens)
    }

    mutating func removeLast(_ count: Int = 1) {
        if changed {
            output.removeLast(count)
        } else {
            kept -= count
        }
    }

    /// The output so far.
    var built: ArraySlice<Token> {
        changed ? output[...] : input[..<kept]
    }

    var tokens: [Token] {
        changed ? output : kept == input.count ? input : Array(input[..<kept])
    }

    private mutating func diverge() {
        guard !changed else { return }
        changed = true
        output.reserveCapacity(input.count)
        output.append(contentsOf: input[..<kept])
    }
}

extension Token {
    /// The token holding `children`, or nil when they are the very array it holds: a pass that changed nothing inside a bracket
    /// keeps the bracket.
    func rebuilt(children: [Token]) -> Token? {
        if let own = subtokens?.tokens, own.count == children.count,
           own.withUnsafeBufferPointer({ $0.baseAddress }) == children.withUnsafeBufferPointer({ $0.baseAddress }) { return nil }
        return retyped(type, children: children)
    }
}

extension Array where Element == Token {
    /// The tokens with each one `change` returns in place of its own; the array itself when `change` returns nil throughout.
    func replacing(_ change: (Int, Token) -> Token?) -> [Token] {
        var rewrite = TokenRewrite(self)
        for index in indices {
            if let token = change(index, self[index]) {
                rewrite.append(token)
            } else {
                rewrite.keep(index)
            }
        }
        return rewrite.tokens
    }

    /// The tokens with each one `change` returns tokens for replaced by them; the array itself when `change` returns nil throughout.
    func splicing(_ change: (Int, Token) -> [Token]?) -> [Token] {
        var rewrite = TokenRewrite(self)
        for index in indices {
            if let tokens = change(index, self[index]) {
                rewrite.append(contentsOf: tokens)
            } else {
                rewrite.keep(index)
            }
        }
        return rewrite.tokens
    }
}
