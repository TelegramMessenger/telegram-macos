public final class WeakTable<Key: AnyObject, Value: AnyObject> {
    private struct Entry {
        weak var key: Key?
        weak var value: Value?
    }

    private var entries: [ObjectIdentifier: Entry] = [:]

    public init() {
    }

    public func object(forKey key: Key) -> Value? {
        guard let entry = self.entries[ObjectIdentifier(key)], entry.key === key else {
            return nil
        }
        return entry.value
    }

    public func setObject(_ value: Value, forKey key: Key) {
        self.entries = self.entries.filter { $0.value.key != nil && $0.value.value != nil }
        self.entries[ObjectIdentifier(key)] = Entry(key: key, value: value)
    }
}
