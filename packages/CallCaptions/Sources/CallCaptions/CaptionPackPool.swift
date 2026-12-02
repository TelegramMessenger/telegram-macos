import Foundation

final class CaptionPackPool<Key: Hashable> {
    struct Provider {
        let open: ([String], @escaping (RoutedCaptionStreamUpdate) -> Void) -> RoutedCaptionStream
        let close: () -> Void
    }

    typealias Cancel = () -> Void
    typealias Start = (Key, @escaping (Provider?) -> Void) -> Cancel
    typealias Complete = (CaptionPackLease?) -> Void

    private final class Entry {
        let id = UUID()
        var provider: Provider?
        var users = Set<UUID>()
        var callbacks: [UUID: Complete] = [:]
        var cancel: Cancel?

        deinit {
            cancel?()
            provider?.close()
        }
    }

    let queue: DispatchQueue
    private let limit: Int
    private var entries: [Key: Entry] = [:]
    private var stopped = false

    init(queue: DispatchQueue, limit: Int = 5) {
        self.queue = queue
        self.limit = limit
    }

    func acquire(_ key: Key, start: Start, complete: @escaping Complete) -> Cancel {
        dispatchPrecondition(condition: .onQueue(queue))
        let entry: Entry
        let newEntry: Bool
        if stopped {
            complete(nil)
            return {}
        } else if let existing = entries[key] {
            entry = existing
            newEntry = false
        } else if entries.count < limit {
            entry = Entry()
            entries[key] = entry
            newEntry = true
        } else {
            complete(nil)
            return {}
        }
        let user = UUID()
        if let provider = entry.provider {
            complete(lease(key, entry: entry, user: user, provider: provider))
        } else {
            entry.callbacks[user] = complete
        }
        let id = entry.id
        if newEntry {
            let queue = self.queue
            entry.cancel = start(key) { [weak self] provider in
                queue.async { [weak self] in
                    guard let self, let entry = self.entries[key], entry.id == id else {
                        provider?.close()
                        return
                    }
                    entry.cancel = nil
                    entry.provider = provider
                    let callbacks = entry.callbacks
                    entry.callbacks.removeAll()
                    guard let provider else {
                        self.entries.removeValue(forKey: key)
                        callbacks.values.forEach { $0(nil) }
                        return
                    }
                    let deliveries = callbacks.map { user, callback in (callback, self.lease(key, entry: entry, user: user, provider: provider)) }
                    for (callback, lease) in deliveries {
                        callback(self.entries[key]?.id == id ? lease : nil)
                    }
                }
            }
        }
        return { [weak self] in
            self?.queue.async { [weak self] in self?.release(key, entryId: id, user: user, pendingOnly: true) }
        }
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(queue))
        stopped = true
        let pending = entries.values.flatMap { $0.callbacks.values }
        entries.removeAll()
        pending.forEach { $0(nil) }
    }

    private func lease(_ key: Key, entry: Entry, user: UUID, provider: Provider) -> CaptionPackLease {
        entry.users.insert(user)
        let id = entry.id
        return CaptionPackLease(open: provider.open) { [weak self] in
            self?.queue.async { [weak self] in self?.release(key, entryId: id, user: user, pendingOnly: false) }
        }
    }

    private func release(_ key: Key, entryId: UUID, user: UUID, pendingOnly: Bool) {
        guard let entry = entries[key], entry.id == entryId else { return }
        entry.callbacks.removeValue(forKey: user)
        if !pendingOnly { entry.users.remove(user) }
        if entry.users.isEmpty && entry.callbacks.isEmpty {
            entries.removeValue(forKey: key)
        }
    }
}
