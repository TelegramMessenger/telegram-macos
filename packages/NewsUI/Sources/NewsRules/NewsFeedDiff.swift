import TelegramRust

package struct NewsChangeRow {
    let head, peer, extra: UInt64

    package static func post(peer: Int64, namespace: Int32, id: Int32, feedback: Bool = false) -> Self {
        Self(head: feedback ? 256 : 0, peer: UInt64(bitPattern: peer), extra: UInt64(UInt32(bitPattern: namespace)) | (UInt64(UInt32(bitPattern: id)) << 32))
    }

    package static func album(peer: Int64, key: Int64, feedback: Bool = false) -> Self {
        Self(head: feedback ? 257 : 1, peer: UInt64(bitPattern: peer), extra: UInt64(bitPattern: key))
    }

    package static let interests = Self(head: 2, peer: 0, extra: 0)
    package static let loading = Self(head: 3, peer: 0, extra: 0)
    package static let empty = Self(head: 4, peer: 0, extra: 0)
}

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
    var low = 0, high = count
    while low < high {
        let middle = (low + high) / 2
        if isBefore(middle) { low = middle + 1 } else { high = middle }
    }
    return low
}

func newsRunChanges(leftCount: Int, rightCount: Int, preservesPrepends: Bool, _ fill: (inout [UInt64]) -> Void) -> [UInt64] {
    var input: [UInt64] = []
    input.reserveCapacity(3 + (leftCount + rightCount) * 3)
    input.append(contentsOf: [UInt64(leftCount), UInt64(rightCount), preservesPrepends ? 1 : 0])
    fill(&input)
    var output = [UInt64](repeating: 0, count: 4 + leftCount + rightCount + min(leftCount, rightCount) * 2)
    guard telegram_news_changes(0, input, input.count * 8, &output, output.count * 8) == TELEGRAM_RUST_DONE else { return [] }
    return output
}

package func newsChanges<Entry: Equatable>(left: [Entry], right: [Entry], scroll: NewsScroll, preservesPrepends: Bool, row: (Entry) -> NewsChangeRow) -> (diff: NewsStableDiff<Entry>, scroll: NewsFeedScroll) {
    let checksOrder: Bool
    if case .keep = scroll { checksOrder = preservesPrepends } else { checksOrder = false }
    let out = newsRunChanges(leftCount: left.count, rightCount: right.count, preservesPrepends: checksOrder) { input in
        for entry in left { let r = row(entry); input.append(r.head); input.append(r.peer); input.append(r.extra) }
        for entry in right { let r = row(entry); input.append(r.head); input.append(r.peer); input.append(r.extra) }
    }
    let deletedCount = Int(out[0]), insertedCount = Int(out[1]), retainedCount = Int(out[2])
    let deleted = (0 ..< deletedCount).map { Int(out[4 + $0]) }
    let insStart = 4 + deletedCount
    let inserted = (0 ..< insertedCount).map { let j = Int(out[insStart + $0]); return (j, right[j]) }
    let retStart = insStart + insertedCount
    var updated: [(Int, Entry)] = []
    for k in 0 ..< retainedCount {
        let old = Int(out[retStart + k * 2]), new = Int(out[retStart + k * 2 + 1])
        if left[old] != right[new] { updated.append((new, right[new])) }
    }
    let feedScroll: NewsFeedScroll
    switch scroll {
    case .initial: feedScroll = .keep
    case .top: feedScroll = .top
    case let .bottom(id): feedScroll = .bottom(id)
    case .keep: feedScroll = out[3] != 0 ? .saveVisible : .keep
    }
    return (NewsStableDiff(deleted: deleted, inserted: inserted, updated: updated), feedScroll)
}

package func newsStableDiff<Entry: Equatable>(left: [Entry], right: [Entry], id: (Entry) -> AnyHashable) -> NewsStableDiff<Entry> {
    var codes: [AnyHashable: Int64] = [:]
    codes.reserveCapacity(left.count + right.count)
    var next: Int64 = 0
    return newsChanges(left: left, right: right, scroll: .initial, preservesPrepends: false) { entry in
        let key = id(entry)
        let code = codes[key] ?? { next += 1; codes[key] = next; return next }()
        return .album(peer: 0, key: code)
    }.diff
}
