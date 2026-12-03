import Foundation

struct HiddenArrivals {
    private var keys: ContiguousArray<RowKey> = []
    private var head = 0

    var count: Int { keys.count - head }

    mutating func append(_ key: RowKey, limit: Int) {
        guard count < limit else { return }
        keys.append(key)
    }

    mutating func removeAll() {
        guard !keys.isEmpty else { return }
        keys.removeAll(keepingCapacity: true)
        head = 0
    }

    mutating func rename(_ key: RowKey, to newKey: RowKey) {
        for i in head..<keys.count where keys[i] == key {
            keys[i] = newKey
        }
    }

    mutating func popSeen(isHidden: (RowKey) -> Bool) {
        while head < keys.count, !isHidden(keys[head]) {
            head += 1
        }
        if head == keys.count {
            removeAll()
        } else if head > 64 && head * 2 > keys.count {
            keys.removeFirst(head)
            head = 0
        }
    }
}
