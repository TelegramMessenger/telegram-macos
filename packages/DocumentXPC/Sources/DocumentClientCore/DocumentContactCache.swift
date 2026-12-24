import Foundation
import DocumentRecords

public final class DocumentContactCache {
    private let lock = NSLock()
    private let capacity: Int
    private let maximumBytes: Int
    private let lifetime: TimeInterval
    private var bytes = 0
    private var values: [Data: (DocumentContact, TimeInterval)] = [:]

    public init(capacity: Int = 16, maximumBytes: Int = 1024 * 1024, lifetime: TimeInterval = 60) {
        self.capacity = max(1, capacity)
        self.maximumBytes = max(0, maximumBytes)
        self.lifetime = lifetime
    }

    public func value(for data: Data, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> DocumentContact? {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumContactBytes else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let entry = values[data] else { return nil }
        guard now - entry.1 < lifetime else {
            values.removeValue(forKey: data)
            bytes -= data.count
            return nil
        }
        values[data] = (entry.0, now)
        return entry.0
    }

    public func store(_ value: DocumentContact?, for data: Data, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let value, value.isValid, !data.isEmpty, data.count <= min(maximumBytes, DocumentLimits.maximumContactBytes) else { return }
        lock.lock()
        defer { lock.unlock() }
        if values[data] == nil {
            while values.count >= capacity || bytes > maximumBytes - data.count {
                guard let oldest = values.min(by: { $0.value.1 < $1.value.1 })?.key else { return }
                values.removeValue(forKey: oldest)
                bytes -= oldest.count
            }
            bytes += data.count
        }
        values[data] = (value, now)
    }
}
