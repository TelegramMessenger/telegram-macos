import Foundation

final class WalletCollectibleArtworkRetention<Key: Hashable> {
    struct Expired: Equatable {
        var images: [Key] = []
        var entries: [Key] = []
    }

    private struct Record {
        var subscribers: Int = 0
        var lastUse: CFAbsoluteTime
        var hasImages: Bool = false
    }

    let imageIdleTimeout: TimeInterval
    let entryIdleTimeout: TimeInterval
    private let clock: () -> CFAbsoluteTime
    private var records: [Key: Record] = [:]

    init(imageIdleTimeout: TimeInterval, entryIdleTimeout: TimeInterval, clock: @escaping () -> CFAbsoluteTime = CFAbsoluteTimeGetCurrent) {
        self.imageIdleTimeout = imageIdleTimeout
        self.entryIdleTimeout = max(imageIdleTimeout, entryIdleTimeout)
        self.clock = clock
    }

    var isEmpty: Bool {
        return records.isEmpty
    }

    func subscribers(_ key: Key) -> Int {
        return records[key]?.subscribers ?? 0
    }

    func touch(_ key: Key) {
        let now = clock()
        if records[key] == nil {
            records[key] = Record(lastUse: now)
        } else {
            records[key]?.lastUse = now
        }
    }

    func noteImages(_ key: Key) {
        touch(key)
        records[key]?.hasImages = true
    }

    func subscribe(_ key: Key) {
        touch(key)
        records[key]?.subscribers += 1
    }

    func unsubscribe(_ key: Key) {
        guard let record = records[key] else {
            return
        }
        records[key]?.subscribers = max(0, record.subscribers - 1)
        records[key]?.lastUse = clock()
    }

    func expire() -> Expired {
        let now = clock()
        var result = Expired()
        for (key, record) in records where record.subscribers == 0 {
            let idle = now - record.lastUse
            if idle >= entryIdleTimeout {
                result.entries.append(key)
            } else if record.hasImages && idle >= imageIdleTimeout {
                result.images.append(key)
            }
        }
        for key in result.entries {
            records.removeValue(forKey: key)
        }
        for key in result.images {
            records[key]?.hasImages = false
        }
        return result
    }
}
