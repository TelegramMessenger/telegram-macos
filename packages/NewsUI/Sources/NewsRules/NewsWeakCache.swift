import Foundation

package final class NewsWeakCache<Value: AnyObject> {
    private struct Slot { weak var value: Value? }
    private var slots: [String: Slot] = [:]
    private var nextSweep = 64
    private let lock = NSLock()

    package init() {}

    package subscript(key: String) -> Value? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return slots[key]?.value
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            if slots.count >= nextSweep {
                slots = slots.filter { $0.value.value != nil }
                nextSweep = max(64, slots.count * 2)
            }
            slots[key] = newValue.map { Slot(value: $0) }
        }
    }
}
