/// At most `capacity` entries in two generations of `capacity / 2`. A full newer generation replaces the older one, and a key read
/// from the older generation moves to the newer one, so a working set of up to `capacity / 2` keys stays cached.
struct GenerationalCache<Key: Hashable, Value> {
    private let generationSize: Int
    private var newer: [Key: Value] = [:]
    private var older: [Key: Value] = [:]

    init(capacity: Int) {
        generationSize = max(1, capacity / 2)
    }

    var count: Int { newer.count + older.count }

    subscript(key: Key) -> Value? {
        mutating get {
            if let value = newer[key] { return value }
            guard let value = older.removeValue(forKey: key) else { return nil }
            store(value, for: key)
            return value
        }
    }

    /// The value stored for `key`: the one another thread stored first, else `value`.
    @discardableResult
    mutating func insert(_ value: Value, for key: Key) -> Value {
        if let stored = self[key] { return stored }
        store(value, for: key)
        return value
    }

    private mutating func store(_ value: Value, for key: Key) {
        if newer.count >= generationSize {
            older = newer
            newer = [:]
        }
        newer[key] = value
    }
}
