import Foundation
import TelegramRust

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

    package init?(account: Int64, scope: String, timestamp: @autoclosure () -> Int32, defaults: UserDefaults) {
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

package struct GiftOfferIntent {
    private static let ids = telegram_helper_rules(0, [70], 1).object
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

    private var key: [UInt8] {
        var key: [UInt8] = []
        key.append(littleEndian: account)
        key.append(littleEndian: amount)
        key.append(littleEndian: duration)
        return key
    }

    package var randomId: Int64? {
        var message = key
        message.append(littleEndian: Date().timeIntervalSinceReferenceDate.bitPattern)
        message.append(littleEndian: Int64.random(in: 1 ... Int64.max))
        message.append(contentsOf: slug.utf8)
        guard let ids = Self.ids, let bytes = walletRule(71, message, handle: ids) else { return nil }
        var reader = TelegramRustReader(bytes)
        return reader.u64().map(Int64.init(bitPattern:))
    }

    package func forget() {
        if let ids = Self.ids { _ = walletRule(72, key + slug.utf8, handle: ids) }
    }
}
