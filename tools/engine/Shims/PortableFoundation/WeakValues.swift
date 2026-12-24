public struct WeakValues<Key: Hashable, Value: AnyObject> {
    private struct Entry {
        weak var value: Value?
    }

    private var entries: [Key: Entry] = [:]

    public init() {
    }

    public var values: [Value] {
        return self.entries.values.compactMap { $0.value }
    }

    public subscript(key: Key) -> Value? {
        get {
            return self.entries[key]?.value
        }
        set {
            self.entries = self.entries.filter { $0.value.value != nil }
            self.entries[key] = newValue.map { Entry(value: $0) }
        }
    }

    public mutating func removeAll() {
        self.entries = [:]
    }
}
