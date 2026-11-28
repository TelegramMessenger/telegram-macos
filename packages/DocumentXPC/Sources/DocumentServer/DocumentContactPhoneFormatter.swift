import Foundation
import DocumentXPC

final class DocumentContactPhoneFormatter {
    private let lock = NSLock()
    private let capacity: Int
    private let maximumUnits: Int
    private let nativeFormat: (String) -> String?
    private var values: [String: (value: String, order: UInt64, cost: Int)] = [:]
    private var order: UInt64 = 0
    private var units = 0

    init(capacity: Int = 128, maximumUnits: Int = 32768, nativeFormat: @escaping (String) -> String?) {
        self.capacity = max(1, capacity)
        self.maximumUnits = max(0, maximumUnits)
        self.nativeFormat = nativeFormat
    }

    func format(_ source: String) -> DocumentPhone? {
        let inputUnits = source.utf16.prefix(4097).count
        guard inputUnits <= 4096 else { return nil }
        lock.lock()
        defer { lock.unlock() }
        order &+= 1
        if let entry = values[source] {
            values[source] = (entry.value, order, entry.cost)
            return DocumentPhone(formatted: entry.value)
        }
        guard let formatted = nativeFormat(source) else { return nil }
        let outputUnits = formatted.utf16.prefix(4097).count
        guard outputUnits <= 4096 else { return nil }
        let cost = inputUnits + outputUnits
        if cost <= maximumUnits {
            while values.count >= capacity || units > maximumUnits - cost {
                guard let oldest = values.min(by: { $0.value.order < $1.value.order }) else { break }
                values.removeValue(forKey: oldest.key)
                units -= oldest.value.cost
            }
            values[source] = (formatted, order, cost)
            units += cost
        }
        return DocumentPhone(formatted: formatted)
    }
}
