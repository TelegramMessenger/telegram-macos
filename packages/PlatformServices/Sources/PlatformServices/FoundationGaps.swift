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

public final class PortableCache<Key: AnyObject & Hashable, Value: AnyObject> {
    private let lock = NSLock()
    private var entries: [Key: (value: Value, cost: Int, used: Int)] = [:]
    private var totalCost = 0
    private var uses = 0
    public var countLimit = 0
    public var totalCostLimit = 0

    public init() {}

    var kept: [Value] { lock.withLock { entries.values.map(\.value) } }
    private var isOverLimit: Bool { (countLimit > 0 && entries.count > countLimit) || (totalCostLimit > 0 && totalCost > totalCostLimit) }

    public func object(forKey key: Key) -> Value? {
        lock.withLock {
            uses += 1
            entries[key]?.used = uses
            return entries[key]?.value
        }
    }

    public func setObject(_ value: Value, forKey key: Key, cost: Int) {
        _ = lock.withLock { () -> [Value] in
            uses += 1
            var removed = [entries.updateValue((value, cost, uses), forKey: key)].compactMap { $0 }
            totalCost += cost - removed.reduce(0) { $0 + $1.cost }
            while isOverLimit, let oldest = entries.min(by: { $0.value.used < $1.value.used }) {
                entries[oldest.key] = nil
                totalCost -= oldest.value.cost
                removed.append(oldest.value)
            }
            return removed.map(\.value)
        }
    }

    public func removeAllObjects() {
        _ = lock.withLock { () -> [Value] in
            defer { (entries, totalCost) = ([:], 0) }
            return entries.values.map(\.value)
        }
    }
}

#if canImport(Darwin)
public typealias RecentCache = NSCache
#else
public typealias RecentCache = PortableCache
public typealias NSMapTable = PortableMapTable
public typealias NSHashTable = PortableHashTable
public typealias UndoManager = PortableUndoManager
public typealias CFTimeInterval = Double
public typealias CFAbsoluteTime = Double

public func CFAbsoluteTimeGetCurrent() -> CFAbsoluteTime { Date.timeIntervalSinceReferenceDate }
public func CACurrentMediaTime() -> CFTimeInterval { PlatformClock.now }
public func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }
#endif
