public final class WeakOwners<Owner: AnyObject> {
    private struct Entry {
        weak var key: AnyObject?
        weak var owner: Owner?
    }

    private var entries: [ObjectIdentifier: Entry] = [:]

    public init() {}

    var count: Int { entries.count }

    public func set(_ owner: Owner, for key: AnyObject) {
        entries = entries.filter { $0.value.key != nil && $0.value.owner != nil }
        entries[ObjectIdentifier(key)] = Entry(key: key, owner: owner)
    }

    public func owner(of key: AnyObject) -> Owner? {
        guard let entry = entries[ObjectIdentifier(key)], entry.key === key else { return nil }
        return entry.owner
    }
}
