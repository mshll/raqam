/// A source position per character. The lexer keeps several of these, most the same for every character of an ordinary line,
/// so storage comes with the first position that is not the default and takes half of an `[Int]`'s.
struct Positions {
    private let count: Int
    /// What every position holds by default; nil for its own index.
    private let constant: Int?
    private var stored: [Int32] = []

    /// Each of `0..<count` holds itself.
    init(count: Int) {
        self.count = count
        constant = nil
    }

    init(repeating constant: Int, count: Int) {
        self.count = count
        self.constant = constant
    }

    var isIdentity: Bool { stored.isEmpty && constant == nil }

    subscript(i: Int) -> Int {
        get {
            precondition(i >= 0 && i < count)
            return stored.isEmpty ? constant ?? i : Int(stored[i])
        }
        set {
            if stored.isEmpty {
                guard newValue != constant ?? i else { return }
                stored = constant.map { Array(repeating: Int32($0), count: count) } ?? Array(0..<Int32(count))
            }
            stored[i] = Int32(newValue)
        }
    }
}
