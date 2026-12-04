import Foundation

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

    public init(key: RowKey, index: Int, topPx: Px, heightPx: Px, flags: RowFlags, order: HistoryOrder) {
        self.key = key
        self.index = index
        self.topPx = topPx
        self.heightPx = heightPx
        self.flags = flags
        self.order = order
    }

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

    public var isReadingAnchorCandidate: Bool {
        heightPx > 0 && flags.isDisjoint(with: .readingExcluded)
    }
}

public struct RowGeometry {
    private var storage: HeightTree
    public private(set) var copies = 0

    public init(reserving capacity: Int = 512) {
        storage = HeightTree(reserving: capacity)
    }

    public var count: Int { storage.count }
    public var totalPx: Px { storage.total }
    public var isEmpty: Bool { storage.root < 0 }

    public var visits: Int { storage.visits }
    public var growths: Int { storage.growths }

    @discardableResult
    public func takeVisits() -> Int {
        let taken = storage.visits
        storage.visits = 0
        return taken
    }

    public func contains(_ key: RowKey) -> Bool {
        storage.slot[key] != nil
    }

    public func hit(_ key: RowKey) -> RowHit? {
        guard let n = storage.slot[key] else { return nil }
        return makeHit(n, top: storage.top(of: n), index: storage.index(of: n))
    }

    public func topPx(of key: RowKey) -> Px? {
        guard let n = storage.slot[key] else { return nil }
        return storage.top(of: n)
    }

    public func heightPx(of key: RowKey) -> Px? {
        guard let n = storage.slot[key] else { return nil }
        return Px(storage.height[Int(n)])
    }

    public func flags(of key: RowKey) -> RowFlags? {
        guard let n = storage.slot[key] else { return nil }
        return storage.flags[Int(n)]
    }

    public func order(of key: RowKey) -> HistoryOrder? {
        guard let n = storage.slot[key] else { return nil }
        return storage.order[Int(n)]
    }

    public func index(of key: RowKey) -> Int? {
        guard let n = storage.slot[key] else { return nil }
        return storage.index(of: n)
    }

    public func row(at y: Px) -> RowHit? {
        guard let found = storage.node(atY: y) else { return nil }
        return makeHit(found.node, top: found.top, index: found.index)
    }

    public func row(atIndex i: Int) -> RowHit? {
        guard let found = storage.node(atIndex: i) else { return nil }
        return makeHit(found.node, top: found.top, index: i)
    }

    public func first() -> RowHit? {
        row(atIndex: 0)
    }

    public func last() -> RowHit? {
        row(atIndex: count - 1)
    }

    public func next(after hit: RowHit) -> RowHit? {
        guard let n = storage.slot[hit.key] else { return nil }
        let s = storage.successor(n)
        guard s >= 0 else { return nil }
        guard hit.stamp == storage.stamp else { return makeHit(s, top: storage.top(of: s), index: storage.index(of: s)) }
        return makeHit(s, top: hit.topPx + Px(storage.height[Int(n)]), index: hit.index + 1)
    }

    public func previous(before hit: RowHit) -> RowHit? {
        guard let n = storage.slot[hit.key] else { return nil }
        let p = storage.predecessor(n)
        guard p >= 0 else { return nil }
        guard hit.stamp == storage.stamp else { return makeHit(p, top: storage.top(of: p), index: storage.index(of: p)) }
        return makeHit(p, top: hit.topPx - Px(storage.height[Int(p)]), index: hit.index - 1)
    }

    public func firstReadingAnchor(atOrBelow y: Px, scanLimit: Int) -> RowHit? {
        var current = y < 0 ? first() : row(at: y)
        var examined = 0
        while let candidate = current, examined < scanLimit {
            if candidate.isReadingAnchorCandidate { return candidate }
            examined += 1
            current = next(after: candidate)
        }
        return nil
    }

    public func lastPinTarget(scanLimit: Int) -> RowHit? {
        lastPinTarget(from: last(), scanLimit: scanLimit)
    }

    public func lastPinTarget(from last: RowHit?, scanLimit: Int) -> RowHit? {
        var current = last
        var examined = 0
        while let candidate = current, examined < scanLimit {
            if !candidate.flags.contains(.sponsored) { return candidate }
            examined += 1
            current = previous(before: candidate)
        }
        return nil
    }

    public func lowerBound(order: HistoryOrder) -> RowHit? {
        guard let found = storage.lowerBound(order) else { return nil }
        return makeHit(found.node, top: found.top, index: found.index)
    }

    public func forEach(indices: Range<Int>, _ body: (RowHit) -> Void) {
        let lower = max(indices.lowerBound, 0)
        let upper = min(indices.upperBound, count)
        guard lower < upper else { return }
        var current = row(atIndex: lower)
        var remaining = upper - lower
        while let hit = current, remaining > 0 {
            body(hit)
            remaining -= 1
            if remaining > 0 { current = next(after: hit) }
        }
    }

    @discardableResult
    public mutating func insert<C: Collection>(_ rows: C, at index: Int) -> Int where C.Element == RowSpec {
        guard !rows.isEmpty else { return 0 }
        makeUnique()
        return storage.insert(rows, at: index)
    }

    @discardableResult
    public mutating func remove(_ key: RowKey) -> RowHit? {
        guard let removed = hit(key) else { return nil }
        makeUnique()
        storage.removeRange(removed.index, removed.index + 1)
        return removed
    }

    public mutating func removeRange(_ indices: Range<Int>) {
        guard !indices.isEmpty, !isEmpty else { return }
        makeUnique()
        storage.removeRange(indices.lowerBound, indices.upperBound)
    }

    public mutating func removeAll() {
        guard !isEmpty else { return }
        makeUnique()
        storage.freeSubtree(storage.root)
        storage.root = -1
    }

    public mutating func setHeight(_ key: RowKey, _ heightPx: Px) {
        guard let n = storage.slot[key] else { return }
        makeUnique()
        storage.setHeight(n, Int32(clamping: max(0, heightPx)))
    }

    public mutating func setFlags(_ key: RowKey, _ flags: RowFlags) {
        guard let n = storage.slot[key] else { return }
        makeUnique()
        storage.flags[Int(n)] = flags
    }

    public mutating func setOrder(_ key: RowKey, _ order: HistoryOrder) {
        guard let n = storage.slot[key] else { return }
        makeUnique()
        storage.order[Int(n)] = order
    }

    @discardableResult
    public mutating func rename(_ key: RowKey, to newKey: RowKey) -> Bool {
        if key == newKey { return contains(key) }
        guard let n = storage.slot[key], storage.slot[newKey] == nil else { return false }
        makeUnique()
        storage.slot.removeValue(forKey: key)
        storage.key[Int(n)] = newKey
        storage.slot[newKey] = n
        return true
    }

    public mutating func move(_ key: RowKey, toIndex: Int) {
        guard let n = storage.slot[key] else { return }
        makeUnique()
        storage.detach(n, at: storage.index(of: n))
        storage.attach(n, at: toIndex)
    }

    public mutating func replaceAll<C: Collection>(_ rows: C) where C.Element == RowSpec {
        makeUnique()
        storage.freeSubtree(storage.root)
        storage.root = -1
        let (run, _) = storage.buildRun(rows)
        storage.setRoot(run)
    }

    public mutating func rescale(from old: PixelScale, to new: PixelScale) {
        guard old != new, !isEmpty else { return }
        makeUnique()
        storage.rescaleHeights { Int32(clamping: max(0, old.rescale(Px($0), to: new))) }
    }

    var depth: Int { storage.depth }
    var slotCapacity: Int { storage.height.count }
    var freeSlots: Int { storage.free.count }

    func slotIndex(of key: RowKey) -> Int? {
        storage.slot[key].map { Int($0) }
    }

    func validate() -> String? {
        storage.validate()
    }

    private func makeHit(_ n: Int32, top: Int64, index: Int) -> RowHit {
        let i = Int(n)
        var hit = RowHit(key: storage.key[i], index: index, topPx: top, heightPx: Px(storage.height[i]), flags: storage.flags[i], order: storage.order[i])
        hit.stamp = storage.stamp
        return hit
    }

    private mutating func makeUnique() {
        if !isKnownUniquelyReferenced(&storage) {
            storage = storage.copy()
            copies += 1
        }
        storage.edits &+= 1
    }
}
