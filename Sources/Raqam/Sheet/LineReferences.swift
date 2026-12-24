import Foundation

public typealias PrivateUnicodeSymbol = String

public final class SingleCharacterUIDGenerator {
    private init() {}

    private static let parameterSymbols: [Unicode.Scalar] = (0x2460...0x2473).map { Unicode.Scalar($0)! }
        + (0x3251...0x325F).map { Unicode.Scalar($0)! } + (0x32B1...0x32BF).map { Unicode.Scalar($0)! }
    static let referenceRange: ClosedRange<UInt32> = 0xE000...0xF800

    public class func isUID(symbol: PrivateUnicodeSymbol) -> Bool {
        guard symbol.unicodeScalars.count == 1, let scalar = symbol.unicodeScalars.first else { return false }
        return referenceRange.contains(scalar.value) || parameterSymbols.contains(scalar)
    }

    public class func parameterIndexFor(UID: PrivateUnicodeSymbol) -> Int? {
        guard UID.unicodeScalars.count == 1, let scalar = UID.unicodeScalars.first else { return nil }
        return parameterSymbols.firstIndex(of: scalar).map { $0 + 1 }
    }

    /// A random private-use character no line uses yet; after 5,001 used draws it is U+1F4A9, even when that is taken.
    static func reference(avoiding used: Set<String>) -> LineReference {
        for _ in 0...5_001 {
            let UID = String(Unicode.Scalar(UInt32.random(in: referenceRange))!)
            if !used.contains(UID) { return LineReference(UID: UID) }
        }
        return LineReference(UID: "\u{1F4A9}")
    }
}

extension LineCollection {
    public static var previousLineReference: LineReference { LineReference(UID: RelativeVariables.arrow) }

    @discardableResult
    public final func makeReferenceForLineAt(lineIndex: LineIndex) -> LineReference {
        state.withLock { state in
            if let reference = state.lines[lineIndex].lineReference { return reference }
            let reference = SingleCharacterUIDGenerator.reference(avoiding: Set(state.lines.compactMap(\.lineReference?.UID)))
            state.lines[lineIndex].lineReference = reference
            return reference
        }
    }

    public final func clearReferenceForLineAt(lineIndex: LineIndex) {
        state.withLock { $0.lines[lineIndex].lineReference = nil }
    }

    public final func lineForLineReference(lineReference: LineReference) -> Line? {
        state.withLock { $0.lines.first { $0.lineReference == lineReference } }
    }

    public final func isValidLineReference(UID: UID, onLineAt lineIndex: LineIndex) -> Bool {
        state.withLock { $0.lines.prefix(lineIndex).contains { $0.lineReference?.UID == UID } }
    }
}
