@usableFromInline
package struct NewsStableDiff<Entry> {
    package let deleted: [Int]
    package let inserted: [(Int, Entry)]
    package let updated: [(Int, Entry)]

    @usableFromInline
    package init(deleted: [Int], inserted: [(Int, Entry)], updated: [(Int, Entry)]) {
        (self.deleted, self.inserted, self.updated) = (deleted, inserted, updated)
    }
}

@inlinable @inline(__always)
package func newsPartitionIndex(count: Int, _ isBefore: (Int) -> Bool) -> Int {
    var low = 0
    var high = count
    while low < high {
        let middle = (low + high) / 2
        if isBefore(middle) { low = middle + 1 } else { high = middle }
    }
    return low
}

@inlinable
package func newsStableDiff<Entry: Equatable>(left: [Entry], right: [Entry], id: (Entry) -> AnyHashable) -> NewsStableDiff<Entry> {
    var leftIndex: [AnyHashable: Int] = [:]
    leftIndex.reserveCapacity(left.count)
    for (index, entry) in left.enumerated() {
        leftIndex[id(entry)] = index
    }
    var common: [(right: Int, left: Int)] = []
    common.reserveCapacity(right.count)
    for (index, entry) in right.enumerated() {
        if let previous = leftIndex[id(entry)] {
            common.append((index, previous))
        }
    }
    let kept = newsLongestIncreasingRun(common.map(\.left))
    var keptLeft = Set<Int>()
    var keptRight: [Int: Int] = [:]
    for position in kept {
        keptLeft.insert(common[position].left)
        keptRight[common[position].right] = common[position].left
    }
    var deleted: [Int] = []
    for index in left.indices where !keptLeft.contains(index) {
        deleted.append(index)
    }
    var inserted: [(Int, Entry)] = []
    var updated: [(Int, Entry)] = []
    for (index, entry) in right.enumerated() {
        if let previous = keptRight[index] {
            if left[previous] != entry {
                updated.append((index, entry))
            }
        } else {
            inserted.append((index, entry))
        }
    }
    return NewsStableDiff(deleted: deleted, inserted: inserted, updated: updated)
}

@usableFromInline
func newsLongestIncreasingRun(_ values: [Int]) -> [Int] {
    guard !values.isEmpty else { return [] }
    var tails: [Int] = []
    var previous = [Int](repeating: -1, count: values.count)
    for (position, value) in values.enumerated() {
        let low = newsPartitionIndex(count: tails.count) { values[tails[$0]] < value }
        if low > 0 {
            previous[position] = tails[low - 1]
        }
        if low == tails.count {
            tails.append(position)
        } else {
            tails[low] = position
        }
    }
    var run: [Int] = []
    var cursor = tails[tails.count - 1]
    while cursor >= 0 {
        run.append(cursor)
        cursor = previous[cursor]
    }
    return run.reversed()
}
