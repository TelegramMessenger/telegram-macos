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

public final class PortableCache<Key: AnyObject, Value: AnyObject> {
    private let entries = MemoryCache<AnyHashable, (key: Key, value: Value)>()
    var storedCount: Int { entries.count }

    public init() {}

    public var countLimit: Int {
        get { entries.maximumCount == .max ? 0 : entries.maximumCount }
        set { entries.maximumCount = newValue > 0 ? newValue : .max }
    }

    public var totalCostLimit: Int {
        get { entries.maximumCost == .max ? 0 : entries.maximumCost }
        set { entries.maximumCost = newValue > 0 ? newValue : .max }
    }

    public func object(forKey key: Key) -> Value? { entries.value(forKey: Self.id(key))?.value }

    public func setObject(_ value: Value, forKey key: Key, cost: Int = 0) {
        if !entries.insert((key, value), forKey: Self.id(key), cost: max(0, cost)) { entries.removeAll() }
    }

    public func removeObject(forKey key: Key) { entries.removeValue(forKey: Self.id(key)) }

    public func removeAllObjects() { entries.removeAll() }

    private static func id(_ key: Key) -> AnyHashable { key as? AnyHashable ?? AnyHashable(ObjectIdentifier(key)) }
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

public func pinnedList<T: Equatable>(current: [T], shown: [T], requested: [T], newFirst: Bool = false) -> [T] {
    let kept = current.filter { !shown.contains($0) || requested.contains($0) }, added = requested.filter { !shown.contains($0) && !current.contains($0) }
    return newFirst ? added + kept : kept + added
}

public final class PinQueue<Ref: Equatable> {
    private var waiting: [(Ref, Bool, (Bool) -> Void)] = [], busy = false
    private let fetch: (@escaping ([Ref]?) -> Void) -> Void, write: ([Ref]) -> Void, attempts: Int, delay: TimeInterval

    public init(attempts: Int = 10, delay: TimeInterval = 1, fetch: @escaping (@escaping ([Ref]?) -> Void) -> Void, write: @escaping ([Ref]) -> Void) {
        (self.attempts, self.delay, self.fetch, self.write) = (attempts, delay, fetch, write)
    }

    public func toggle(_ ref: Ref, pin: Bool, done: @escaping (Bool) -> Void) {
        waiting.append((ref, pin, done))
        next()
    }

    private func next() {
        guard !busy, !waiting.isEmpty else { return }
        busy = true
        let (ref, pin, done) = waiting.removeFirst()
        fetch { [self] current in
            guard let current else { return finish(false, done) }
            let list = pinnedList(current: current, shown: pin ? [] : [ref], requested: pin ? [ref] : [], newFirst: true)
            write(list)
            confirm(list, attempts, done)
        }
    }

    private func confirm(_ list: [Ref], _ left: Int, _ done: @escaping (Bool) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
            fetch { [self] current in
                if current == list { finish(true, done) } else if left > 1, current != nil { confirm(list, left - 1, done) } else { finish(false, done) }
            }
        }
    }

    private func finish(_ confirmed: Bool, _ done: (Bool) -> Void) {
        done(confirmed)
        busy = false
        let rest = confirmed ? [] : waiting
        if !confirmed { waiting = [] }
        rest.forEach { $0.2(false) }
        next()
    }
}
