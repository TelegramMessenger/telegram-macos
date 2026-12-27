import Foundation
import DocumentRecords
import PlatformServices

public final class DocumentContactCache {
    private let contacts: MemoryCache<Data, DocumentContact>

    public init(capacity: Int = 16, maximumBytes: Int = 1024 * 1024, lifetime: TimeInterval = 60) {
        contacts = MemoryCache(maximumCost: maximumBytes, maximumCount: capacity, idleTimeout: lifetime)
    }

    public func value(for data: Data, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> DocumentContact? {
        data.count <= DocumentLimits.maximumContactBytes ? contacts.value(forKey: data, now: now) : nil
    }

    public func store(_ value: DocumentContact?, for data: Data, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let value, value.isValid, !data.isEmpty, data.count <= DocumentLimits.maximumContactBytes else { return }
        contacts.insert(value, forKey: data, cost: data.count, now: now)
    }
}
