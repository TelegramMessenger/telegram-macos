struct RowHitStamp: Equatable {
    var lineage: UInt64
    var edits: UInt64

    static let none = RowHitStamp(lineage: 0, edits: 0)
}

public struct RowHit: Hashable {
    public var key: RowKey {
        didSet { stamp = .none }
    }
    public var index: Int {
        didSet { stamp = .none }
    }
    public var topPx: Px {
        didSet { stamp = .none }
    }
    public var heightPx: Px {
        didSet { stamp = .none }
    }
    public var flags: RowFlags {
        didSet { stamp = .none }
    }
    public var order: HistoryOrder {
        didSet { stamp = .none }
    }
    var stamp: RowHitStamp = .none

    public static func == (a: RowHit, b: RowHit) -> Bool {
        a.key == b.key && a.index == b.index && a.topPx == b.topPx && a.heightPx == b.heightPx && a.flags == b.flags && a.order == b.order
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(key)
        hasher.combine(index)
        hasher.combine(topPx)
        hasher.combine(heightPx)
        hasher.combine(flags)
        hasher.combine(order)
    }

    public var bottomPx: Px { topPx + heightPx }
}

struct RowGeometry {
    private var storage: HeightTree

    init(reserving capacity: Int = 512) {
        storage = HeightTree(reserving: capacity)
    }

    var count: Int { storage.count }
    var totalPx: Px { storage.total }
    var isEmpty: Bool { storage.root < 0 }

    func contains(_ key: RowKey) -> Bool {
        storage.slot[key] != nil
    }

    func hit(_ key: RowKey) -> RowHit? {
        storage.slot[key].map(makeHit)
    }

    func topPx(of key: RowKey) -> Px? {
        storage.slot[key].map(storage.top(of:))
    }

    func heightPx(of key: RowKey) -> Px? {
        storage.slot[key].map { Px(storage.height[Int($0)]) }
    }

    func order(of key: RowKey) -> HistoryOrder? {
        storage.slot[key].map { storage.ordering[Int($0)].order }
    }

    func index(of key: RowKey) -> Int? {
        storage.slot[key].map(storage.index(of:))
    }

    func row(at y: Px) -> RowHit? {
        guard let found = storage.node(atY: y) else { return nil }
        return makeHit(found.node, top: found.top, index: found.index)
    }

    func first() -> RowHit? {
        guard let n = storage.outermostNode(along: storage.left) else { return nil }
        return makeHit(n, top: 0, index: 0)
    }

    func last() -> RowHit? {
        guard let n = lastSlot() else { return nil }
        return makeHit(n, top: totalPx - Px(storage.height[Int(n)]), index: count - 1)
    }

    func next(after hit: RowHit) -> RowHit? {
        neighbor(of: hit, forward: true)
    }

    func walkKeys(from first: RowHit, while visit: (RowKey, RowKey?) -> Bool) {
        var key = first.key
        var next = storage.slot[key].map(storage.successor) ?? -1
        while next >= 0 {
            let successor = storage.key[Int(next)]
            guard visit(key, successor) else { return }
            key = successor
            next = storage.successor(next)
        }
        _ = visit(key, nil)
    }

    func previous(before hit: RowHit) -> RowHit? {
        neighbor(of: hit, forward: false)
    }

    @inline(__always)
    private func neighbor(of hit: RowHit, forward: Bool) -> RowHit? {
        guard let n = storage.slot[hit.key] else { return nil }
        let adjacent = forward ? storage.successor(n) : storage.predecessor(n)
        guard adjacent >= 0 else { return nil }
        guard hit.stamp == storage.stamp else { return makeHit(adjacent) }
        let top = forward ? hit.topPx + Px(storage.height[Int(n)]) : hit.topPx - Px(storage.height[Int(adjacent)])
        return makeHit(adjacent, top: top, index: hit.index + (forward ? 1 : -1))
    }

    func firstReadingAnchor(atOrBelow y: Px, scanLimit: Int) -> RowHit? {
        guard scanLimit > 0 else { return nil }
        let start: (node: Int32, top: Px, index: Int)
        if y < 0 {
            guard let first = storage.outermostNode(along: storage.left) else { return nil }
            start = (first, 0, 0)
        } else {
            guard let found = storage.node(atY: y) else { return nil }
            start = found
        }
        var (node, top, index) = start
        for examined in 1...scanLimit {
            guard node >= 0 else { break }
            let i = Int(node)
            if storage.height[i] > 0 && storage.flags[i].isDisjoint(with: .readingExcluded) {
                return makeHit(node, top: top, index: index)
            }
            guard examined < scanLimit else { break }
            top += Px(storage.height[i])
            index += 1
            node = storage.successor(node)
        }
        return nil
    }

    func lastPinTarget(scanLimit: Int) -> RowHit? {
        guard scanLimit > 0, var node = lastSlot() else { return nil }
        var top = totalPx
        var index = count - 1
        for examined in 1...scanLimit {
            guard node >= 0 else { return nil }
            top -= Px(storage.height[Int(node)])
            if !storage.flags[Int(node)].contains(.sponsored) {
                return makeHit(node, top: top, index: index)
            }
            guard examined < scanLimit else { break }
            index -= 1
            node = storage.predecessor(node)
        }
        return nil
    }

    @inline(__always)
    private func lastSlot() -> Int32? {
        if storage.lastNode < 0 {
            guard let node = storage.outermostNode(along: storage.right) else { return nil }
            storage.lastNode = node
        }
        return storage.lastNode
    }

    func lowerBound(order: HistoryOrder) -> RowHit? {
        guard let found = storage.lowerBound(order) else { return nil }
        return makeHit(found.node, top: found.top, index: found.index)
    }

    @discardableResult
    mutating func insert<C: Collection>(_ rows: C, at index: Int) -> Int where C.Element == RowSpec {
        insert(rows, at: index, onInsert: { _ in })
    }

    mutating func insert<C: Collection>(_ rows: C, at index: Int, onInsert: (RowSpec) -> Void) -> Int where C.Element == RowSpec {
        guard !rows.isEmpty else { return 0 }
        makeUnique()
        return storage.insert(rows, at: index, onInsert: onInsert)
    }

    @discardableResult
    mutating func remove(_ key: RowKey) -> RowHit? {
        guard let removed = hit(key) else { return nil }
        removeSingle(key)
        return removed
    }

    mutating func removeSingle(_ key: RowKey) {
        makeUnique()
        guard let node = storage.slot.removeValue(forKey: key) else { return }
        storage.detach(node)
        storage.recycle(node)
    }

    mutating func removeRange(_ indices: Range<Int>) {
        guard !indices.isEmpty, !isEmpty else { return }
        makeUnique()
        storage.removeRange(indices.lowerBound, indices.upperBound)
    }

    mutating func replaceHeight(_ key: RowKey, _ heightPx: Px) -> (old: Px, new: Px)? {
        guard let n = storage.slot[key] else { return nil }
        let old = Px(storage.height[Int(n)])
        let new = RowSpec.storableHeight(heightPx)
        if new != old {
            makeUnique()
            storage.setHeight(n, Int32(new))
        }
        return (old, new)
    }

    mutating func setFlags(_ key: RowKey, _ flags: RowFlags) {
        guard let n = storage.slot[key], storage.flags[Int(n)] != flags else { return }
        makeUnique()
        storage.flags[Int(n)] = flags
    }

    @discardableResult
    mutating func rename(_ key: RowKey, to newKey: RowKey) -> Bool {
        if key == newKey { return contains(key) }
        guard let n = storage.slot[key], storage.slot[newKey] == nil else { return false }
        makeUnique()
        storage.slot.removeValue(forKey: key)
        storage.key[Int(n)] = newKey
        storage.slot[newKey] = n
        return true
    }

    mutating func replaceAll<C: Collection>(_ rows: C) where C.Element == RowSpec {
        makeUnique()
        storage.removeAll()
        storage.reserve(total: rows.count)
        let (run, _) = storage.buildRun(rows)
        storage.setRoot(run)
    }

    mutating func rescale(from old: PixelScale, to new: PixelScale) {
        guard old != new, !isEmpty else { return }
        makeUnique()
        storage.rescaleHeights { Int32(clamping: max(0, old.rescale(Px($0), to: new))) }
    }

    private func makeHit(_ n: Int32) -> RowHit {
        let position = storage.position(of: n)
        return makeHit(n, top: position.top, index: position.index)
    }

    private func makeHit(_ n: Int32, top: Int64, index: Int) -> RowHit {
        let i = Int(n)
        var hit = RowHit(key: storage.key[i], index: index, topPx: top, heightPx: Px(storage.height[i]), flags: storage.flags[i], order: storage.ordering[i].order)
        hit.stamp = storage.stamp
        return hit
    }

    private mutating func makeUnique() {
        if !isKnownUniquelyReferenced(&storage) {
            storage = storage.copy()
        }
        storage.lastNode = -1
        storage.edits &+= 1
    }
}
