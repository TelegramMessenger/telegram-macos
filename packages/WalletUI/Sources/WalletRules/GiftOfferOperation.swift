import Foundation

private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func with<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

package final class GiftOfferOperation {
    private static let active = Locked(Set<String>())
    private static let defaultsKey = "onchainGiftOfferSubmissions"
    private let key: String
    private let defaults: UserDefaults
    private var isActive = true

    package init?(account: Int64, scope: String, timestamp: @autoclosure () -> Int32, defaults: UserDefaults = .standard) {
        let key = "\(account):\(scope)"
        let stored = Self.holds(in: defaults).filter { $0.value > Int(timestamp()) }
        defaults.set(stored, forKey: Self.defaultsKey)
        guard stored[key] == nil else { return nil }
        guard Self.active.with({ $0.insert(key).inserted }) else { return nil }
        self.key = key
        self.defaults = defaults
    }

    private static func holds(in defaults: UserDefaults) -> [String: Int] {
        return defaults.dictionary(forKey: defaultsKey) as? [String: Int] ?? [:]
    }

    package func hold(until timestamp: Int32?) {
        var stored = Self.holds(in: defaults)
        stored[key] = timestamp.map(Int.init)
        defaults.set(stored, forKey: Self.defaultsKey)
    }

    package func finish() {
        self.hold(until: nil)
        self.release()
    }

    private func release() {
        guard self.isActive else { return }
        self.isActive = false
        _ = Self.active.with { $0.remove(key) }
    }

    deinit {
        self.release()
    }
}

package struct GiftOfferIntent: Hashable {
    private static let ids = Locked([GiftOfferIntent: (id: Int64, date: Date)]())

    let account: Int64
    let slug: String
    let amount: Int64
    let duration: Int32

    package init(account: Int64, slug: String, amount: Int64, duration: Int32) {
        self.account = account
        self.slug = slug
        self.amount = amount
        self.duration = duration
    }

    package var randomId: Int64 {
        let date = Date()
        return Self.ids.with { ids in
            if let known = ids[self] { return known.id }
            if ids.count >= 128, let oldest = ids.min(by: { $0.value.date < $1.value.date })?.key {
                ids.removeValue(forKey: oldest)
            }
            let id = Int64.random(in: 1...Int64.max)
            ids[self] = (id, date)
            return id
        }
    }

    package func forget() {
        _ = Self.ids.with { $0.removeValue(forKey: self) }
    }
}
