/// At most `capacity` entries. Storing into a full cache drops the entry read or stored longest ago, so a working set of up to
/// `capacity` keys stays cached in any access order.
struct LRUCache<Key: Hashable, Value> {
    private let capacity: Int
    private var entries: [Key: (value: Value, lastUse: UInt64)] = [:]
    private var clock: UInt64 = 0

    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    var count: Int { entries.count }

    subscript(key: Key) -> Value? {
        mutating get {
            guard let index = entries.index(forKey: key) else { return nil }
            clock += 1
            entries.values[index].lastUse = clock
            return entries.values[index].value
        }
    }

    /// A stored value that satisfies `predicate`, read as a use.
    mutating func first(where predicate: (Value) -> Bool) -> Value? {
        guard let index = entries.firstIndex(where: { predicate($0.value.value) }) else { return nil }
        clock += 1
        entries.values[index].lastUse = clock
        return entries.values[index].value
    }

    /// The value stored for `key`: the one another thread stored first, else `value`.
    @discardableResult
    mutating func insert(_ value: Value, for key: Key) -> Value {
        if let stored = self[key] { return stored }
        if entries.count >= capacity, let oldest = entries.min(by: { $0.value.lastUse < $1.value.lastUse })?.key {
            entries[oldest] = nil
        }
        clock += 1
        entries[key] = (value, clock)
        return value
    }
}
