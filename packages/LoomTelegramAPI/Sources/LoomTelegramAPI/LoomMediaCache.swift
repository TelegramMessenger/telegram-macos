import Foundation

public final class LoomMediaCache<Key: Hashable, Item> {
    private final class Node {
        let key: Key
        var item: Item
        weak var older: Node?
        weak var newer: Node?

        init(_ key: Key, _ item: Item) {
            self.key = key
            self.item = item
        }
    }

    private let capacity: Int
    private var items: [Key: Node] = [:]
    private var oldest: Node?
    private var newest: Node?

    public init(capacity: Int) { self.capacity = max(0, capacity) }

    private func promote(_ node: Node) {
        guard node !== newest else { return }
        if node === oldest { oldest = node.newer }
        node.older?.newer = node.newer
        node.newer?.older = node.older
        node.older = newest
        node.newer = nil
        newest?.newer = node
        newest = node
        if oldest == nil { oldest = node }
    }

    public func contains(_ key: Key) -> Bool { items[key] != nil }

    public func peek(_ key: Key) -> Item? { items[key]?.item }

    public func item(_ key: Key) -> Item? {
        guard let node = items[key] else { return nil }
        promote(node)
        return node.item
    }

    @discardableResult
    public func store(_ item: Item, for key: Key) -> Item {
        guard capacity > 0 else { return item }
        if let node = items[key] {
            node.item = item
            promote(node)
        } else {
            let node = Node(key, item)
            items[key] = node
            promote(node)
            if items.count > capacity, let evicted = oldest {
                oldest = evicted.newer
                oldest?.older = nil
                items.removeValue(forKey: evicted.key)
            }
        }
        return item
    }

    @discardableResult
    public func remove(_ key: Key, if matches: (Item) -> Bool = { _ in true }) -> Item? {
        guard let node = items[key], matches(node.item) else { return nil }
        if oldest === node { oldest = node.newer }
        if newest === node { newest = node.older }
        node.older?.newer = node.newer
        node.newer?.older = node.older
        return items.removeValue(forKey: key)?.item
    }

    public func reset() {
        items.removeAll()
        oldest = nil
        newest = nil
    }
}

public final class LoomMediaBatch<Group: Hashable, Key: Hashable, Item> {
    public typealias Load = ([Group: Set<Key>], @escaping ([Key: Item]) -> Void) -> () -> Void
    public var load: Load?
    private let cache: LoomMediaCache<Key, Item>
    private var pending: [Group: Set<Key>] = [:]
    private var callbacks: [Key: [Int: (Item?) -> Void]] = [:]
    private var active: [Int: () -> Void] = [:]
    private var serial = 0

    public init(capacity: Int) { cache = LoomMediaCache(capacity: capacity) }
    deinit { reset() }

    public func reset(completing: Bool = false) {
        let waiting = callbacks.values, jobs = active.values
        cache.reset()
        pending.removeAll()
        callbacks.removeAll()
        active.removeAll()
        for cancel in jobs { cancel() }
        if completing { for group in waiting { for callback in group.values { callback(nil) } } }
    }

    public func item(_ key: Key) -> Item? { cache.item(key) }

    public func prefetch(_ key: Key, in group: Group) {
        guard !cache.contains(key), callbacks[key] == nil else { return }
        callbacks[key] = [:]
        if pending.isEmpty { DispatchQueue.main.async { [weak self] in self?.flush() } }
        pending[group, default: []].insert(key)
    }

    public func resolve(_ key: Key, in group: Group, completion: @escaping (Item?) -> Void) -> (() -> Void)? {
        if let hit = cache.item(key) { completion(hit); return nil }
        prefetch(key, in: group)
        serial &+= 1
        let token = serial
        callbacks[key]?[token] = completion
        return { [weak self] in self?.callbacks[key]?.removeValue(forKey: token) }
    }

    private func flush() {
        guard !pending.isEmpty else { return }
        let batch = pending
        pending.removeAll()
        serial &+= 1
        let job = serial
        active[job] = {}
        let receive: ([Key: Item]) -> Void = { [weak self] result in
            guard let self, active.removeValue(forKey: job) != nil else { return }
            var ready: [((Item?) -> Void, Item?)] = []
            for key in batch.values.joined() {
                let item = result[key]
                if let item { cache.store(item, for: key) }
                if let waiting = callbacks.removeValue(forKey: key) { ready += waiting.values.map { ($0, item) } }
            }
            for (callback, item) in ready { callback(item) }
        }
        guard let load else { receive([:]); return }
        let cancel = load(batch, receive)
        if active[job] != nil { active[job] = cancel } else { cancel() }
    }
}
