import Foundation

final class PlatformObserverRegistry<Entry> {
    let lock = NSLock()
    private(set) var entries: [UInt64: Entry] = [:]
    private var nextID: UInt64 = 1
    var all: [UInt64] { lock.withLock { entries.keys.sorted() } }

    func register(_ entry: Entry) -> PlatformObservation {
        let id = lock.withLock {
            let id = nextID
            nextID &+= 1
            if nextID == 0 { nextID = 1 }
            entries[id] = entry
            return id
        }
        return PlatformBlockObservation { [weak self] in self?.remove(id) }
    }

    func matching(_ include: (Entry) -> Bool) -> [UInt64] {
        entries.compactMap { include($0.value) ? $0.key : nil }.sorted()
    }

    func deliver(_ ids: [UInt64], _ invoke: (Entry) -> Void) {
        for id in ids {
            if let entry = lock.withLock({ entries[id] }) { invoke(entry) }
        }
    }

    private func remove(_ id: UInt64) {
        let removed = lock.withLock { entries.removeValue(forKey: id) }
        withExtendedLifetime(removed) {}
    }
}
