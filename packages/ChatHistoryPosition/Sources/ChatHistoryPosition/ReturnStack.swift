import Foundation

struct ReturnStack {
    private(set) var entries: [ReturnEntry] = []

    mutating func push(_ entry: ReturnEntry, limit: Int) {
        entries.append(entry)
        if entries.count > max(1, limit) { entries.removeFirst(entries.count - max(1, limit)) }
    }

    mutating func pop() -> ReturnEntry? {
        entries.popLast()
    }

    mutating func prune(atOrBefore order: HistoryOrder?) {
        guard let order = order, !entries.isEmpty else { return }
        if entries.contains(where: { $0.order <= order }) {
            entries.removeAll { $0.order <= order }
        }
    }

    mutating func rename(_ key: RowKey, to newKey: RowKey) {
        for i in entries.indices where entries[i].key == key {
            entries[i].key = newKey
        }
    }

    mutating func removeAll() {
        if !entries.isEmpty { entries.removeAll() }
    }

    var depth: Int { entries.count }
}
