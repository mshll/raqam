/// A catalogue cache that compares the key it last returned before hashing: one parse asks for the same key many times in a row.
struct LastHitCache<Key: Hashable, Value> {
    private var last: (key: Key, value: Value)?
    private var entries: LRUCache<Key, Value>

    init(capacity: Int = .max) {
        entries = LRUCache(capacity: capacity)
    }

    subscript(key: Key) -> Value? {
        mutating get {
            if let last, last.key == key { return last.value }
            guard let value = entries[key] else { return nil }
            last = (key, value)
            return value
        }
    }

    /// The value stored for `key`: the one another thread stored first, else `value`.
    mutating func insert(_ value: Value, for key: Key) -> Value {
        let stored = entries.insert(value, for: key)
        last = (key, stored)
        return stored
    }
}
