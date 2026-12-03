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
    var height: ContiguousArray<Int32> = []
    var sum: ContiguousArray<Int64> = []
    var size: ContiguousArray<Int32> = []
    var left: ContiguousArray<Int32> = []
    var right: ContiguousArray<Int32> = []
    var parent: ContiguousArray<Int32> = []
    var priority: ContiguousArray<UInt32> = []
    var key: ContiguousArray<RowKey> = []
    var order: ContiguousArray<HistoryOrder> = []
    var flags: ContiguousArray<RowFlags> = []
    var free: ContiguousArray<Int32> = []
    var slot: [RowKey: Int32]
    var root: Int32 = -1
    var serial: UInt64 = 0
    var edits: UInt64 = 0
    let lineage = HeightTreeLineage.shared.next()
    var scratch: ContiguousArray<Int32> = []
    var visits = 0
    var growths = 0

    init(reserving capacity: Int) {
        let reserved = max(0, capacity)
        height.reserveCapacity(reserved)
        sum.reserveCapacity(reserved)
        size.reserveCapacity(reserved)
        left.reserveCapacity(reserved)
        right.reserveCapacity(reserved)
        parent.reserveCapacity(reserved)
        priority.reserveCapacity(reserved)
        key.reserveCapacity(reserved)
        order.reserveCapacity(reserved)
        flags.reserveCapacity(reserved)
        free.reserveCapacity(reserved)
        scratch.reserveCapacity(64)
        slot = Dictionary(minimumCapacity: reserved)
    }

    func copy() -> HeightTree {
        let other = HeightTree(reserving: 0)
        other.height = height
        other.sum = sum
        other.size = size
        other.left = left
        other.right = right
        other.parent = parent
        other.priority = priority
        other.key = key
        other.order = order
        other.flags = flags
        other.free = free
        other.slot = slot
        other.root = root
        other.serial = serial
        other.edits = edits
        other.visits = visits
        other.growths = growths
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
    func pull(_ n: Int32) {
        let i = Int(n)
        let l = left[i]
        let r = right[i]
        sum[i] = sumOf(l) + Int64(height[i]) + sumOf(r)
        size[i] = sizeOf(l) + 1 + sizeOf(r)
        if l >= 0 { parent[Int(l)] = n }
        if r >= 0 { parent[Int(r)] = n }
    }

    func split(_ t: Int32, _ k: Int) -> (Int32, Int32) {
        guard t >= 0 else { return (-1, -1) }
        visits += 1
        let i = Int(t)
        let leftSize = Int(sizeOf(left[i]))
        if k <= leftSize {
            let (a, b) = split(left[i], k)
            left[i] = b
            pull(t)
            if a >= 0 { parent[Int(a)] = -1 }
            return (a, t)
        }
        let (a, b) = split(right[i], k - leftSize - 1)
        right[i] = a
        pull(t)
        if b >= 0 { parent[Int(b)] = -1 }
        return (t, b)
    }

    func merge(_ a: Int32, _ b: Int32) -> Int32 {
        if a < 0 { return b }
        if b < 0 { return a }
        visits += 1
        if priority[Int(a)] > priority[Int(b)] {
            right[Int(a)] = merge(right[Int(a)], b)
            pull(a)
            return a
        }
        left[Int(b)] = merge(a, left[Int(b)])
        pull(b)
        return b
    }

    func setRoot(_ n: Int32) {
        root = n
        if n >= 0 { parent[Int(n)] = -1 }
    }

    func allocate(_ spec: RowSpec) -> Int32 {
        serial &+= 1
        let rowHeight = Int32(clamping: max(0, spec.heightPx))
        if slot.count >= slot.capacity { growths += 1 }
        if let reused = free.popLast() {
            let i = Int(reused)
            height[i] = rowHeight
            sum[i] = Int64(rowHeight)
            size[i] = 1
            left[i] = -1
            right[i] = -1
            parent[i] = -1
            priority[i] = HeightTree.mix(serial)
            key[i] = spec.key
            order[i] = spec.order
            flags[i] = spec.flags
            slot[spec.key] = reused
            return reused
        }
        if height.count == height.capacity { growths += 1 }
        let n = Int32(height.count)
        height.append(rowHeight)
        sum.append(Int64(rowHeight))
        size.append(1)
        left.append(-1)
        right.append(-1)
        parent.append(-1)
        priority.append(HeightTree.mix(serial))
        key.append(spec.key)
        order.append(spec.order)
        flags.append(spec.flags)
        slot[spec.key] = n
        return n
    }

    func buildRun<C: Collection>(_ rows: C) -> (root: Int32, count: Int) where C.Element == RowSpec {
        scratch.removeAll(keepingCapacity: true)
        var added = 0
        for spec in rows {
            if slot[spec.key] != nil { continue }
            let n = allocate(spec)
            added += 1
            visits += 1
            var last: Int32 = -1
            while let top = scratch.last, priority[Int(top)] < priority[Int(n)] {
                scratch.removeLast()
                pull(top)
                last = top
                visits += 1
            }
            left[Int(n)] = last
            if let top = scratch.last { right[Int(top)] = n }
            scratch.append(n)
        }
        var runRoot: Int32 = -1
        while let top = scratch.popLast() {
            pull(top)
            runRoot = top
        }
        if runRoot >= 0 { parent[Int(runRoot)] = -1 }
        return (runRoot, added)
    }

    func freeSubtree(_ t: Int32) {
        guard t >= 0 else { return }
        scratch.removeAll(keepingCapacity: true)
        scratch.append(t)
        while let n = scratch.popLast() {
            visits += 1
            let i = Int(n)
            if left[i] >= 0 { scratch.append(left[i]) }
            if right[i] >= 0 { scratch.append(right[i]) }
            slot.removeValue(forKey: key[i])
            left[i] = -1
            right[i] = -1
            parent[i] = -1
            size[i] = 0
            sum[i] = 0
            if free.count == free.capacity { growths += 1 }
            free.append(n)
        }
    }

    func insert<C: Collection>(_ rows: C, at index: Int) -> Int where C.Element == RowSpec {
        let (run, added) = buildRun(rows)
        guard run >= 0 else { return 0 }
        let (a, b) = split(root, min(max(index, 0), count))
        setRoot(merge(merge(a, run), b))
        return added
    }

    func removeRange(_ lower: Int, _ upper: Int) {
        let from = min(max(lower, 0), count)
        let to = min(max(upper, from), count)
        guard to > from else { return }
        let (a, bc) = split(root, from)
        let (b, c) = split(bc, to - from)
        setRoot(merge(a, c))
        freeSubtree(b)
    }

    func detach(_ n: Int32, at index: Int) {
        let (a, bc) = split(root, index)
        let (single, c) = split(bc, 1)
        assert(single == n)
        setRoot(merge(a, c))
        let i = Int(n)
        left[i] = -1
        right[i] = -1
        parent[i] = -1
        pull(n)
    }

    func attach(_ n: Int32, at index: Int) {
        let (a, b) = split(root, min(max(index, 0), count))
        setRoot(merge(merge(a, n), b))
    }

    func setHeight(_ n: Int32, _ newHeight: Int32) {
        let i = Int(n)
        let delta = Int64(newHeight) - Int64(height[i])
        height[i] = newHeight
        guard delta != 0 else { return }
        var x = n
        while x >= 0 {
            sum[Int(x)] += delta
            x = parent[Int(x)]
            visits += 1
        }
    }

    func top(of n: Int32) -> Int64 {
        var y = sumOf(left[Int(n)])
        var x = n
        while parent[Int(x)] >= 0 {
            let p = parent[Int(x)]
            if right[Int(p)] == x {
                y += sumOf(left[Int(p)]) + Int64(height[Int(p)])
            }
            x = p
            visits += 1
        }
        return y
    }

    func index(of n: Int32) -> Int {
        var i = Int(sizeOf(left[Int(n)]))
        var x = n
        while parent[Int(x)] >= 0 {
            let p = parent[Int(x)]
            if right[Int(p)] == x {
                i += Int(sizeOf(left[Int(p)])) + 1
            }
            x = p
            visits += 1
        }
        return i
    }

    func node(atIndex target: Int) -> (node: Int32, top: Int64)? {
        guard target >= 0, target < count else { return nil }
        var n = root
        var base: Int64 = 0
        var remaining = target
        while n >= 0 {
            visits += 1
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
            visits += 1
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
            visits += 1
            while left[Int(x)] >= 0 {
                x = left[Int(x)]
                visits += 1
            }
            return x
        }
        var x = n
        while parent[Int(x)] >= 0 {
            let p = parent[Int(x)]
            visits += 1
            if left[Int(p)] == x { return p }
            x = p
        }
        return -1
    }

    func predecessor(_ n: Int32) -> Int32 {
        let i = Int(n)
        if left[i] >= 0 {
            var x = left[i]
            visits += 1
            while right[Int(x)] >= 0 {
                x = right[Int(x)]
                visits += 1
            }
            return x
        }
        var x = n
        while parent[Int(x)] >= 0 {
            let p = parent[Int(x)]
            visits += 1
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
            visits += 1
            let i = Int(n)
            if order[i] >= probe {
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
        guard root >= 0 else { return }
        scratch.removeAll(keepingCapacity: true)
        scratch.append(root)
        var cursor = 0
        while cursor < scratch.count {
            let n = scratch[cursor]
            let i = Int(n)
            visits += 1
            height[i] = transform(height[i])
            if left[i] >= 0 { scratch.append(left[i]) }
            if right[i] >= 0 { scratch.append(right[i]) }
            cursor += 1
        }
        for n in scratch.reversed() {
            pull(n)
        }
        parent[Int(root)] = -1
    }

    var depth: Int {
        guard root >= 0 else { return 0 }
        var deepest = 0
        var stack: [(Int32, Int)] = [(root, 1)]
        while let (n, d) = stack.popLast() {
            deepest = max(deepest, d)
            if left[Int(n)] >= 0 { stack.append((left[Int(n)], d + 1)) }
            if right[Int(n)] >= 0 { stack.append((right[Int(n)], d + 1)) }
        }
        return deepest
    }

    func validate() -> String? {
        var seen = 0
        if root >= 0, parent[Int(root)] != -1 { return "the root has a parent" }
        var stack: [Int32] = root >= 0 ? [root] : []
        while let n = stack.popLast() {
            let i = Int(n)
            seen += 1
            if seen > height.count { return "a cycle" }
            let l = left[i]
            let r = right[i]
            for child in [l, r] where child >= 0 {
                if parent[Int(child)] != n { return "slot \(child) does not point back to its parent \(n)" }
                if priority[Int(child)] > priority[i] { return "slot \(child) breaks the heap order under \(n)" }
                stack.append(child)
            }
            if sum[i] != sumOf(l) + Int64(height[i]) + sumOf(r) { return "slot \(n) has a stale sum" }
            if size[i] != sizeOf(l) + 1 + sizeOf(r) { return "slot \(n) has a stale size" }
            if slot[key[i]] != n { return "slot \(n) is not the slot of key \(key[i].raw)" }
            if height[i] < 0 { return "slot \(n) has a negative height" }
        }
        if seen != slot.count { return "\(seen) reachable slots, \(slot.count) keys" }
        if seen + free.count != height.count { return "\(seen) reachable and \(free.count) free slots, \(height.count) allocated" }
        return nil
    }

    static func mix(_ value: UInt64) -> UInt32 {
        var z = value &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z = z ^ (z >> 31)
        return UInt32(truncatingIfNeeded: z >> 32)
    }
}
