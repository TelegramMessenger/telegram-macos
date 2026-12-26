import Foundation

final class PlatformObserverRegistry<Entry> {
    let lock = NSLock()
    private(set) var entries: [UInt64: Entry] = [:]
    private var nextID: UInt64 = 1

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

    private func remove(_ id: UInt64) {
        let removed = lock.withLock { entries.removeValue(forKey: id) }
        withExtendedLifetime(removed) {}
    }
}
