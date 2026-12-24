import Foundation

public struct PointerTableOptions: OptionSet {
    public let rawValue: UInt

    public init(rawValue: UInt) { self.rawValue = rawValue }

    public static let strongMemory: PointerTableOptions = []
    public static let weakMemory = PointerTableOptions(rawValue: 1)
    public static let objectPointerPersonality = PointerTableOptions(rawValue: 2)
}

private struct PointerTableItem<Object: AnyObject> {
    private weak var weakObject: Object?
    private var strongObject: Object?

    init(_ object: Object, _ options: PointerTableOptions) {
        weakObject = object
        strongObject = options.contains(.weakMemory) ? nil : object
    }

    var object: Object? { strongObject ?? weakObject }

    static func hash(_ object: Object, _ options: PointerTableOptions) -> Int {
        value(object, options)?.hashValue ?? ObjectIdentifier(object).hashValue
    }

    static func equal(_ lhs: Object?, _ rhs: Object, _ options: PointerTableOptions) -> Bool {
        guard let lhs else { return false }
        if lhs === rhs { return true }
        guard let lhs = value(lhs, options), let rhs = value(rhs, options) else { return false }
        return lhs == rhs
    }

    private static func value(_ object: Object, _ options: PointerTableOptions) -> AnyHashable? {
        options.contains(.objectPointerPersonality) ? nil : object as? AnyHashable
    }
}

public final class PortableMapTable<Key: AnyObject, Value: AnyObject> {
    public typealias Options = PointerTableOptions

    private struct Entry {
        let key: PointerTableItem<Key>
        var value: PointerTableItem<Value>
    }

    private let keyOptions: Options
    private let valueOptions: Options
    private var entries: [Int: [Entry]] = [:]
    private var limit = 64
    var storedCount: Int { entries.count }

    public init(keyOptions: Options = .strongMemory, valueOptions: Options = .strongMemory) {
        (self.keyOptions, self.valueOptions) = (keyOptions, valueOptions)
    }

    public static func weakToStrongObjects() -> PortableMapTable { PortableMapTable(keyOptions: .weakMemory) }
    public static func weakToWeakObjects() -> PortableMapTable { PortableMapTable(keyOptions: .weakMemory, valueOptions: .weakMemory) }
    public static func strongToWeakObjects() -> PortableMapTable { PortableMapTable(valueOptions: .weakMemory) }

    private var live: [(key: Key, value: Value)] {
        entries.values.flatMap { $0 }.compactMap { entry in
            guard let key = entry.key.object, let value = entry.value.object else { return nil }
            return (key, value)
        }
    }

    public var count: Int { live.count }
    public var allKeys: [Key] { live.map(\.key) }
    public var allValues: [Value] { live.map(\.value) }

    public func object(forKey key: Key?) -> Value? {
        guard let key else { return nil }
        return entries[PointerTableItem.hash(key, keyOptions)]?.first { PointerTableItem.equal($0.key.object, key, keyOptions) }?.value.object
    }

    public func setObject(_ value: Value?, forKey key: Key?) {
        guard let key else { return }
        removeObject(forKey: key)
        guard let value else { return }
        entries[PointerTableItem.hash(key, keyOptions), default: []].append(Entry(key: PointerTableItem(key, keyOptions), value: PointerTableItem(value, valueOptions)))
        if entries.count > limit { removeReleased() }
    }

    public func removeObject(forKey key: Key?) {
        guard let key else { return }
        let hash = PointerTableItem.hash(key, keyOptions)
        let kept = entries[hash]?.filter { $0.key.object != nil && !PointerTableItem.equal($0.key.object, key, keyOptions) } ?? []
        entries[hash] = kept.isEmpty ? nil : kept
    }

    public func removeAllObjects() { entries.removeAll() }

    private func removeReleased() {
        entries = entries.compactMapValues { list in
            let kept = list.filter { $0.key.object != nil && $0.value.object != nil }
            return kept.isEmpty ? nil : kept
        }
        limit = max(64, entries.count * 2)
    }
}

public final class PortableHashTable<Object: AnyObject> {
    public typealias Options = PointerTableOptions

    private let table: PortableMapTable<Object, Object>
    var storedCount: Int { table.storedCount }

    public init(options: Options = .strongMemory) { table = PortableMapTable(keyOptions: options, valueOptions: options) }

    public static func weakObjects() -> PortableHashTable { PortableHashTable(options: .weakMemory) }

    public var allObjects: [Object] { table.allKeys }
    public var count: Int { table.count }

    public func add(_ object: Object?) {
        guard !contains(object) else { return }
        table.setObject(object, forKey: object)
    }

    public func remove(_ object: Object?) { table.removeObject(forKey: object) }
    public func contains(_ object: Object?) -> Bool { table.object(forKey: object) != nil }
    public func removeAllObjects() { table.removeAllObjects() }
}

private final class RecentObjects {
    private struct Identity: Hashable {
        let object: AnyObject
        let value: (any Hashable)?
        let code: Int

        init(_ object: AnyObject) {
            self.object = object
            value = object as? any Hashable
            code = value?.hashValue ?? ObjectIdentifier(object).hashValue
        }

        static func == (lhs: Identity, rhs: Identity) -> Bool {
            if lhs.object === rhs.object { return true }
            guard lhs.code == rhs.code, let left = lhs.value, let right = rhs.value else { return false }
            return equal(left, right)
        }

        private static func equal<Left: Hashable>(_ left: Left, _ right: any Hashable) -> Bool { left == right as? Left }

        func hash(into hasher: inout Hasher) { hasher.combine(code) }
    }

    private struct Entry {
        let key: Identity
        let value: AnyObject
        let cost: UInt
    }

    private struct Neighbors {
        var newer: Int?
        var older: Int?
    }

    private let lock = NSLock()
    private var slots: [Identity: Int] = [:]
    private var entries: [Entry?] = []
    private var neighbors: [Neighbors] = []
    private var free: [Int] = []
    private var newest: Int?
    private var oldest: Int?
    private var cost: UInt = 0
    private var limits = (count: 0, cost: 0)
    var count: Int { lock.withLock { slots.count } }

    var countLimit: Int {
        get { lock.withLock { limits.count } }
        set { change { limits.count = newValue; return nil } }
    }

    var totalCostLimit: Int {
        get { lock.withLock { limits.cost } }
        set { change { limits.cost = newValue; return nil } }
    }

    func object(forKey key: AnyObject) -> AnyObject? {
        let key = Identity(key)
        return lock.withLock {
            guard let slot = slots[key] else { return nil }
            use(slot)
            return entries[slot]?.value
        }
    }

    func setObject(_ value: AnyObject, forKey key: AnyObject, cost: Int) {
        let entry = Entry(key: Identity(key), value: value, cost: UInt(max(0, cost)))
        change {
            self.cost &+= entry.cost
            if let slot = slots[entry.key] {
                let replaced = entries[slot]
                self.cost &-= replaced?.cost ?? 0
                entries[slot] = entry
                use(slot)
                return replaced
            }
            let slot = free.popLast() ?? entries.count
            if slot == entries.count {
                entries.append(entry)
                neighbors.append(Neighbors())
            } else {
                entries[slot] = entry
            }
            slots[entry.key] = slot
            link(slot)
            return nil
        }
    }

    func removeObject(forKey key: AnyObject) {
        let key = Identity(key)
        change { slots[key].flatMap(remove) }
    }

    func removeAllObjects() {
        let released: [Entry?] = lock.withLock {
            defer { (slots, entries, neighbors, free, newest, oldest, cost) = ([:], [], [], [], nil, nil, 0) }
            return entries
        }
        withExtendedLifetime(released) {}
    }

    private func change(_ body: () -> Entry?) {
        var released: [Entry] = []
        lock.withLock {
            if let entry = body() { released.append(entry) }
            while let oldest, isOverLimit, let entry = remove(oldest) { released.append(entry) }
        }
        withExtendedLifetime(released) {}
    }

    private var isOverLimit: Bool {
        limits.count > 0 && slots.count > limits.count || limits.cost > 0 && cost > UInt(limits.cost)
    }

    private func remove(_ slot: Int) -> Entry? {
        guard let entry = entries[slot] else { return nil }
        unlink(slot)
        entries[slot] = nil
        slots[entry.key] = nil
        free.append(slot)
        cost &-= entry.cost
        return entry
    }

    private func use(_ slot: Int) {
        guard slot != newest else { return }
        unlink(slot)
        link(slot)
    }

    private func unlink(_ slot: Int) {
        let around = neighbors[slot]
        if let newer = around.newer { neighbors[newer].older = around.older } else { newest = around.older }
        if let older = around.older { neighbors[older].newer = around.newer } else { oldest = around.newer }
    }

    private func link(_ slot: Int) {
        neighbors[slot] = Neighbors(newer: nil, older: newest)
        if let newest { neighbors[newest].newer = slot } else { oldest = slot }
        newest = slot
    }
}

public final class PortableCache<Key: AnyObject, Value: AnyObject> {
    private let objects = RecentObjects()
    var storedCount: Int { objects.count }

    public init() {}

    public var countLimit: Int {
        get { objects.countLimit }
        set { objects.countLimit = newValue }
    }

    public var totalCostLimit: Int {
        get { objects.totalCostLimit }
        set { objects.totalCostLimit = newValue }
    }

    public func object(forKey key: Key) -> Value? { objects.object(forKey: key) as? Value }
    public func setObject(_ value: Value, forKey key: Key) { objects.setObject(value, forKey: key, cost: 0) }
    public func setObject(_ value: Value, forKey key: Key, cost: Int) { objects.setObject(value, forKey: key, cost: cost) }
    public func removeObject(forKey key: Key) { objects.removeObject(forKey: key) }
    public func removeAllObjects() { objects.removeAllObjects() }
}

#if canImport(Darwin)
public typealias PlatformCache = NSCache
#else
public typealias PlatformCache = PortableCache
public typealias NSMapTable = PortableMapTable
public typealias NSHashTable = PortableHashTable
public typealias UndoManager = PortableUndoManager
public typealias CFTimeInterval = Double
public typealias CFAbsoluteTime = Double

public func CFAbsoluteTimeGetCurrent() -> CFAbsoluteTime { Date.timeIntervalSinceReferenceDate }
public func CACurrentMediaTime() -> CFTimeInterval { PlatformClock.now }
public func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }
#endif
