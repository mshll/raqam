/// Names of several words, looked up one word at a time: a run of words that starts none cannot grow into one.
struct PhraseNames: Sendable {
    private let sorted: [String]

    init(_ names: some Sequence<String>) {
        sorted = names.sorted()
    }

    func hasName(startingWith text: String) -> Bool {
        var low = 0, high = sorted.count
        while low < high {
            let middle = (low + high) / 2
            if sorted[middle] < text { low = middle + 1 } else { high = middle }
        }
        return low < sorted.count && sorted[low].hasPrefix(text)
    }

    /// `text` in lowercase with one space between its words.
    static func normalized(_ text: String) -> String {
        guard text.utf8.allSatisfy({ $0 < 0x80 }) else {
            return text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        return String(unsafeUninitializedCapacity: text.utf8.count) { buffer in
            var count = 0
            var isAfterSpace = false
            for byte in text.utf8 {
                if byte == 0x20 || (0x09...0x0D).contains(byte) {
                    isAfterSpace = count > 0
                    continue
                }
                if isAfterSpace {
                    buffer[count] = 0x20
                    count += 1
                    isAfterSpace = false
                }
                buffer[count] = (0x41...0x5A).contains(byte) ? byte | 0x20 : byte
                count += 1
            }
            return count
        }
    }
}
