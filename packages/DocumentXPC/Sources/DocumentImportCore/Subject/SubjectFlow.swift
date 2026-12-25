struct SubjectFlow {
    private static let none = -1
    private static let root = 8
    private let open: [UInt8]
    private let offsets: [Int]
    private var room: [Float]
    private var ends: [Float]
    private var parents: [Int8]
    private var isSource: [Bool]
    private var isFound: [Bool]
    private var marks: [Int]
    private var depths: [Int]
    private var time = 0
    private var queue: [Int] = []
    private var isQueued: [Bool]
    private var orphans: [Int] = []

    init(open: [UInt8], offsets: [Int], terminals: [Float], links: [Float]) {
        (self.open, self.offsets) = (open, offsets)
        (ends, room) = (terminals, links)
        parents = [Int8](repeating: -1, count: open.count)
        isSource = terminals.map { $0 > 0 }
        isFound = terminals.map { $0 != 0 }
        marks = [Int](repeating: 0, count: open.count)
        depths = [Int](repeating: 1, count: open.count)
        isQueued = isFound
        for index in 0 ..< open.count where isFound[index] {
            parents[index] = Int8(Self.root)
            queue.append(index)
        }
    }

    @inline(__always) private static func back(_ direction: Int) -> Int { direction ^ 4 }

    @inline(__always)
    private func neighbor(_ index: Int, _ direction: Int) -> Int? {
        open[index] >> UInt8(direction) & 1 == 1 ? index + offsets[direction] : nil
    }

    @inline(__always) private func capacity(_ index: Int, _ direction: Int, _ other: Int) -> Float { isSource[index] ? room[index * 8 + direction] : room[other * 8 + Self.back(direction)] }

    mutating func cut(isCancelled: () -> Bool) -> [Bool]? {
        var head = 0
        while head < queue.count {
            if head > 1 << 16 {
                queue.removeFirst(head)
                head = 0
            }
            let index = queue[head]
            guard isFound[index], let bridge = grown(index) else {
                isQueued[index] = false
                head += 1
                continue
            }
            time += 1
            if time & 255 == 0, isCancelled() { return nil }
            push(bridge.index, bridge.direction, bridge.other)
            adopt()
        }
        return isFound.indices.map { isFound[$0] && isSource[$0] }
    }

    private mutating func grown(_ index: Int) -> (index: Int, direction: Int, other: Int)? {
        for direction in 0 ..< 8 {
            guard let other = neighbor(index, direction), capacity(index, direction, other) > 0 else { continue }
            if !isFound[other] {
                (isFound[other], isSource[other], parents[other]) = (true, isSource[index], Int8(Self.back(direction)))
                (marks[other], depths[other]) = (marks[index], depths[index] + 1)
                wake(other)
            } else if isSource[other] != isSource[index] {
                return isSource[index] ? (index, direction, other) : (other, Self.back(direction), index)
            } else if marks[other] <= marks[index], depths[other] > depths[index] {
                (parents[other], marks[other], depths[other]) = (Int8(Self.back(direction)), marks[index], depths[index] + 1)
            }
        }
        return nil
    }

    private mutating func wake(_ index: Int) {
        guard !isQueued[index] else { return }
        isQueued[index] = true
        queue.append(index)
    }

    @inline(__always)
    private func above(_ index: Int) -> (direction: Int, other: Int)? {
        let direction = Int(parents[index])
        guard direction >= 0, direction < Self.root else { return nil }
        return (direction, index + offsets[direction])
    }

    private mutating func push(_ from: Int, _ direction: Int, _ to: Int) {
        var amount = room[from * 8 + direction]
        for start in [from, to] {
            var index = start
            while let (direction, other) = above(index) {
                amount = min(amount, start == from ? room[other * 8 + Self.back(direction)] : room[index * 8 + direction])
                index = other
            }
            amount = min(amount, abs(ends[index]))
        }
        room[from * 8 + direction] -= amount
        room[to * 8 + Self.back(direction)] += amount
        for start in [from, to] {
            var index = start
            while let (direction, other) = above(index) {
                let (down, up) = (other * 8 + Self.back(direction), index * 8 + direction)
                let (used, freed) = start == from ? (down, up) : (up, down)
                room[used] -= amount
                room[freed] += amount
                if room[used] <= 0 { orphan(index) }
                index = other
            }
            ends[index] -= start == from ? amount : -amount
            if start == from ? ends[index] <= 0 : ends[index] >= 0 {
                ends[index] = 0
                orphan(index)
            }
        }
    }

    private mutating func orphan(_ index: Int) {
        parents[index] = Int8(Self.none)
        orphans.append(index)
    }

    private mutating func depth(of start: Int) -> Int? {
        var index = start, total = 0
        while true {
            if marks[index] == time {
                total += depths[index]
                break
            }
            total += 1
            if Int(parents[index]) == Self.root {
                (marks[index], depths[index]) = (time, 1)
                break
            }
            guard let (_, other) = above(index) else { return nil }
            index = other
        }
        var depth = total
        index = start
        while marks[index] != time, let (_, other) = above(index) {
            (marks[index], depths[index]) = (time, depth)
            depth -= 1
            index = other
        }
        return total
    }

    private mutating func adopt() {
        while let index = orphans.popLast() {
            guard isFound[index] else { continue }
            var best: (direction: Int, depth: Int)?
            for direction in 0 ..< 8 {
                guard let other = neighbor(index, direction), isFound[other], isSource[other] == isSource[index], parents[other] != Int8(Self.none), capacity(other, Self.back(direction), index) > 0,
                      let depth = depth(of: other), depth < best?.depth ?? .max else { continue }
                best = (direction, depth)
            }
            if let best {
                (parents[index], marks[index], depths[index]) = (Int8(best.direction), time, best.depth + 1)
                continue
            }
            for direction in 0 ..< 8 {
                guard let other = neighbor(index, direction), isFound[other], isSource[other] == isSource[index] else { continue }
                if capacity(other, Self.back(direction), index) > 0 { wake(other) }
                if Int(parents[other]) == Self.back(direction) { orphan(other) }
            }
            isFound[index] = false
        }
    }
}
