import Foundation

final class HeightTreeLineage {
    static let shared = HeightTreeLineage()

    private let lock = NSLock()
    private var issued: UInt64 = 0

    func next() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        issued += 1
        return issued
    }
}

final class HeightTree {
    struct Ordering {
        var order: HistoryOrder
        let priority: UInt32
    }

    var height: ContiguousArray<Int32> = []
    var sum: ContiguousArray<Int64> = []
    var size: ContiguousArray<Int32> = []
    var left: ContiguousArray<Int32> = []
    var right: ContiguousArray<Int32> = []
    var parent: ContiguousArray<Int32> = []
    var key: ContiguousArray<RowKey> = []
    var ordering: ContiguousArray<Ordering> = []
    var flags: ContiguousArray<RowFlags> = []
    var free: ContiguousArray<Int32> = []
    var slot: [RowKey: Int32]
    var root: Int32 = -1
    var lastNode: Int32 = -1
    var serial: UInt64 = 0
    var edits: UInt64 = 0
    let lineage = HeightTreeLineage.shared.next()

    init(reserving capacity: Int) {
        let reserved = max(0, capacity)
        slot = Dictionary(minimumCapacity: reserved)
        reserveNodes(reserved)
        free.reserveCapacity(reserved)
    }

    private func reserveNodes(_ reserved: Int) {
        height.reserveCapacity(reserved)
        sum.reserveCapacity(reserved)
        size.reserveCapacity(reserved)
        left.reserveCapacity(reserved)
        right.reserveCapacity(reserved)
        parent.reserveCapacity(reserved)
        key.reserveCapacity(reserved)
        ordering.reserveCapacity(reserved)
        flags.reserveCapacity(reserved)
    }

    func copy() -> HeightTree {
        let other = HeightTree(reserving: 0)
        other.height = height
        other.sum = sum
        other.size = size
        other.left = left
        other.right = right
        other.parent = parent
        other.key = key
        other.ordering = ordering
        other.flags = flags
        other.free = free
        other.slot = slot
        other.root = root
        other.serial = serial
        other.edits = edits
        return other
    }

    var stamp: RowHitStamp { RowHitStamp(lineage: lineage, edits: edits) }

    var count: Int { Int(sizeOf(root)) }
    var total: Int64 { sumOf(root) }

    @inline(__always)
    func sumOf(_ n: Int32) -> Int64 {
        n < 0 ? 0 : sum[Int(n)]
    }

    @inline(__always)
    func sizeOf(_ n: Int32) -> Int32 {
        n < 0 ? 0 : size[Int(n)]
    }

    @inline(__always)
    func pull(_ n: Int32, buildingRun: Bool = false) {
        let i = Int(n)
        let l = left[i]
        let r = right[i]
        if buildingRun && l < 0 && r < 0 { return }
        sum[i] = sumOf(l) + Int64(height[i]) + sumOf(r)
        size[i] = sizeOf(l) + 1 + sizeOf(r)
        if l >= 0 { parent[Int(l)] = n }
        if !buildingRun && r >= 0 { parent[Int(r)] = n }
    }

    func split(_ t: Int32, _ k: Int) -> (Int32, Int32) {
        guard t >= 0 else { return (-1, -1) }
        if k == 0 { return (-1, t) }
        if k == Int(size[Int(t)]) { return (t, -1) }
        let i = Int(t)
        let leftSize = Int(sizeOf(left[i]))
        if k <= leftSize {
            let (a, b) = split(left[i], k)
            left[i] = b
            sum[i] -= sum[Int(a)]
            size[i] -= Int32(k)
            if b >= 0 { parent[Int(b)] = t }
            parent[Int(a)] = -1
            return (a, t)
        }
        let (a, b) = split(right[i], k - leftSize - 1)
        right[i] = a
        sum[i] -= sum[Int(b)]
        size[i] = Int32(k)
        if a >= 0 { parent[Int(a)] = t }
        parent[Int(b)] = -1
        return (t, b)
    }

    func merge(_ a: Int32, _ b: Int32) -> Int32 {
        if a < 0 { return b }
        if b < 0 { return a }
        let i = Int(a)
        let j = Int(b)
        if ordering[i].priority > ordering[j].priority {
            sum[i] += sum[j]
            size[i] += size[j]
            let child = merge(right[i], b)
            right[i] = child
            parent[Int(child)] = a
            return a
        }
        sum[j] += sum[i]
        size[j] += size[i]
        let child = merge(a, left[j])
        left[j] = child
        parent[Int(child)] = b
        return b
    }

    func setRoot(_ n: Int32) {
        root = n
        if n >= 0 { parent[Int(n)] = -1 }
    }

    func allocate(_ spec: RowSpec) -> Int32? {
        func claim(_ index: inout Int32) -> Bool {
            guard index < 0 else { return false }
            index = free.last ?? Int32(height.count)
            return true
        }
        guard claim(&slot[spec.key, default: -1]) else { return nil }
        serial &+= 1
        let rowHeight = Int32(clamping: max(0, spec.heightPx))
        if let reused = free.popLast() {
            let i = Int(reused)
            height[i] = rowHeight
            sum[i] = Int64(rowHeight)
            size[i] = 1
            left[i] = -1
            right[i] = -1
            parent[i] = -1
            key[i] = spec.key
            ordering[i] = Ordering(order: spec.order, priority: HeightTree.mix(serial))
            flags[i] = spec.flags
            return reused
        }
        let n = Int32(height.count)
        height.append(rowHeight)
        sum.append(Int64(rowHeight))
        size.append(1)
        left.append(-1)
        right.append(-1)
        parent.append(-1)
        key.append(spec.key)
        ordering.append(Ordering(order: spec.order, priority: HeightTree.mix(serial)))
        flags.append(spec.flags)
        return n
    }

    func reserve(total target: Int) {
        guard target > 0 else { return }
        if target > slot.capacity {
            slot.reserveCapacity(target)
        }
        if target > height.capacity {
            reserveNodes(target)
        }
    }

    func buildRun<C: Collection>(_ rows: C, onInsert: (RowSpec) -> Void = { _ in }) -> (root: Int32, count: Int) where C.Element == RowSpec {
        var top: Int32 = -1
        var added = 0
        for spec in rows {
            if added == 0, slot[spec.key] != nil { continue }
            guard let n = allocate(spec) else { continue }
            onInsert(spec)
            added += 1
            var last: Int32 = -1
            while top >= 0, ordering[Int(top)].priority < ordering[Int(n)].priority {
                pull(top, buildingRun: true)
                last = top
                top = parent[Int(top)]
            }
            left[Int(n)] = last
            if top >= 0 { right[Int(top)] = n }
            parent[Int(n)] = top
            top = n
        }
        var runRoot: Int32 = -1
        while top >= 0 {
            pull(top, buildingRun: true)
            runRoot = top
            top = parent[Int(top)]
        }
        return (runRoot, added)
    }

    func removeAll() {
        guard root >= 0 else { return }
        root = -1
        slot.removeAll(keepingCapacity: true)
        height.removeAll(keepingCapacity: true)
        sum.removeAll(keepingCapacity: true)
        size.removeAll(keepingCapacity: true)
        left.removeAll(keepingCapacity: true)
        right.removeAll(keepingCapacity: true)
        parent.removeAll(keepingCapacity: true)
        key.removeAll(keepingCapacity: true)
        ordering.removeAll(keepingCapacity: true)
        flags.removeAll(keepingCapacity: true)
        free.removeAll(keepingCapacity: true)
    }

    func recycle(_ node: Int32) {
        guard node >= 0 else { return }
        free.append(node)
    }

    func freeSubtree(_ t: Int32) {
        guard t >= 0 else { return }
        var cursor = free.count
        recycle(t)
        while cursor < free.count {
            let i = Int(free[cursor])
            cursor += 1
            slot.removeValue(forKey: key[i])
            recycle(left[i])
            recycle(right[i])
        }
    }

    func insert<C: Collection>(_ rows: C, at index: Int, onInsert: (RowSpec) -> Void) -> Int where C.Element == RowSpec {
        let (run, added) = buildRun(rows, onInsert: onInsert)
        guard run >= 0 else { return 0 }
        if index <= 0 {
            setRoot(merge(run, root))
        } else if index >= count {
            setRoot(merge(root, run))
        } else if added == 1 {
            attach(run, at: index)
        } else {
            let (a, b) = split(root, index)
            setRoot(merge(merge(a, run), b))
        }
        return added
    }

    func removeRange(_ lower: Int, _ upper: Int) {
        let from = min(max(lower, 0), count)
        let to = min(max(upper, from), count)
        guard to > from else { return }
        if to == from + 1, let single = node(atIndex: from) {
            detach(single.node)
            freeSubtree(single.node)
            return
        }
        let (a, bc) = split(root, from)
        let (b, c) = split(bc, to - from)
        setRoot(merge(a, c))
        freeSubtree(b)
    }

    func detach(_ n: Int32) {
        let i = Int(n)
        let p = parent[i]
        let replacement = merge(left[i], right[i])
        if p < 0 {
            setRoot(replacement)
        } else {
            if left[Int(p)] == n {
                left[Int(p)] = replacement
            } else {
                right[Int(p)] = replacement
            }
            if replacement >= 0 { parent[Int(replacement)] = p }
            let removed = Int64(height[i])
            func adjustPath(_ sums: inout ContiguousArray<Int64>, _ sizes: inout ContiguousArray<Int32>) {
                var node = p
                while node >= 0 {
                    let index = Int(node)
                    sums[index] -= removed
                    sizes[index] -= 1
                    node = parent[index]
                }
            }
            adjustPath(&sum, &size)
        }
        left[i] = -1
        right[i] = -1
        parent[i] = -1
        sum[i] = Int64(height[i])
        size[i] = 1
    }

    func attach(_ n: Int32, at index: Int) {
        let i = Int(n)
        let addedHeight = Int64(height[i])
        var subtree = root
        var rank = min(max(index, 0), count)
        var ancestor: Int32 = -1
        var goesLeft = false
        while subtree >= 0, ordering[Int(subtree)].priority > ordering[i].priority {
            let j = Int(subtree)
            size[j] += 1
            sum[j] += addedHeight
            ancestor = subtree
            let before = Int(sizeOf(left[j]))
            goesLeft = rank <= before
            if goesLeft {
                subtree = left[j]
            } else {
                rank -= before + 1
                subtree = right[j]
            }
        }
        if subtree >= 0 {
            let (a, b) = split(subtree, rank)
            left[i] = a
            right[i] = b
            pull(n)
        }
        parent[i] = ancestor
        if ancestor < 0 {
            root = n
        } else if goesLeft {
            left[Int(ancestor)] = n
        } else {
            right[Int(ancestor)] = n
        }
    }

    func setHeight(_ n: Int32, _ newHeight: Int32) {
        let i = Int(n)
        let delta = Int64(newHeight) - Int64(height[i])
        height[i] = newHeight
        guard delta != 0 else { return }
        func adjustPath(_ sums: inout ContiguousArray<Int64>) {
            var x = n
            while x >= 0 {
                sums[Int(x)] += delta
                x = parent[Int(x)]
            }
        }
        adjustPath(&sum)
    }

    func position(of n: Int32) -> (top: Int64, index: Int) {
        position(of: n, needsTop: true, needsIndex: true)
    }

    func top(of n: Int32) -> Int64 {
        position(of: n, needsTop: true, needsIndex: false).top
    }

    func index(of n: Int32) -> Int {
        position(of: n, needsTop: false, needsIndex: true).index
    }

    @inline(__always)
    private func position(of n: Int32, needsTop: Bool, needsIndex: Bool) -> (top: Int64, index: Int) {
        let before = left[Int(n)]
        var top = needsTop ? sumOf(before) : 0
        var index = needsIndex ? Int(sizeOf(before)) : 0
        var node = n
        while parent[Int(node)] >= 0 {
            let ancestor = parent[Int(node)]
            let leftChild = left[Int(ancestor)]
            if leftChild != node {
                if needsTop { top += sumOf(leftChild) + Int64(height[Int(ancestor)]) }
                if needsIndex { index += Int(sizeOf(leftChild)) + 1 }
            }
            node = ancestor
        }
        return (top, index)
    }

    func outermostNode(along children: ContiguousArray<Int32>) -> Int32? {
        var node = root
        guard node >= 0 else { return nil }
        while children[Int(node)] >= 0 {
            node = children[Int(node)]
        }
        return node
    }

    func node(atIndex target: Int) -> (node: Int32, top: Int64)? {
        guard target >= 0, target < count else { return nil }
        var n = root
        var base: Int64 = 0
        var remaining = target
        while n >= 0 {
            let i = Int(n)
            let leftSize = Int(sizeOf(left[i]))
            if remaining < leftSize {
                n = left[i]
            } else if remaining == leftSize {
                return (n, base + sumOf(left[i]))
            } else {
                base += sumOf(left[i]) + Int64(height[i])
                remaining -= leftSize + 1
                n = right[i]
            }
        }
        return nil
    }

    func node(atY y: Int64) -> (node: Int32, top: Int64, index: Int)? {
        guard y >= 0, y < total else { return nil }
        var n = root
        var base: Int64 = 0
        var index = 0
        while n >= 0 {
            let i = Int(n)
            let leftSum = sumOf(left[i])
            if y < base + leftSum {
                n = left[i]
                continue
            }
            let top = base + leftSum
            if y < top + Int64(height[i]) {
                return (n, top, index + Int(sizeOf(left[i])))
            }
            base = top + Int64(height[i])
            index += Int(sizeOf(left[i])) + 1
            n = right[i]
        }
        return nil
    }

    func successor(_ n: Int32) -> Int32 {
        let i = Int(n)
        if right[i] >= 0 {
            var x = right[i]
            while left[Int(x)] >= 0 {
                x = left[Int(x)]
            }
            return x
        }
        var x = n
        while parent[Int(x)] >= 0 {
            let p = parent[Int(x)]
            if left[Int(p)] == x { return p }
            x = p
        }
        return -1
    }

    func predecessor(_ n: Int32) -> Int32 {
        let i = Int(n)
        if left[i] >= 0 {
            var x = left[i]
            while right[Int(x)] >= 0 {
                x = right[Int(x)]
            }
            return x
        }
        var x = n
        while parent[Int(x)] >= 0 {
            let p = parent[Int(x)]
            if right[Int(p)] == x { return p }
            x = p
        }
        return -1
    }

    func lowerBound(_ probe: HistoryOrder) -> (node: Int32, top: Int64, index: Int)? {
        var n = root
        var base: Int64 = 0
        var index = 0
        var best: (node: Int32, top: Int64, index: Int)?
        while n >= 0 {
            let i = Int(n)
            if ordering[i].order >= probe {
                best = (n, base + sumOf(left[i]), index + Int(sizeOf(left[i])))
                n = left[i]
            } else {
                base += sumOf(left[i]) + Int64(height[i])
                index += Int(sizeOf(left[i])) + 1
                n = right[i]
            }
        }
        return best
    }

    func rescaleHeights(_ transform: (Int32) -> Int32) {
        var node = root
        var previous: Int32 = -1
        while node >= 0 {
            let i = Int(node)
            let up = parent[i]
            let l = left[i]
            let r = right[i]
            let next: Int32
            if previous == up, l >= 0 {
                next = l
            } else if previous != r, r >= 0 {
                next = r
            } else {
                let scaled = transform(height[i])
                height[i] = scaled
                sum[i] = sumOf(l) + Int64(scaled) + sumOf(r)
                next = up
            }
            previous = node
            node = next
        }
    }

    static func mix(_ value: UInt64) -> UInt32 {
        var z = value &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z = z ^ (z >> 31)
        return UInt32(truncatingIfNeeded: z >> 32)
    }
}
