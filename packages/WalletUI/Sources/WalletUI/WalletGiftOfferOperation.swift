import Foundation
import SwiftSignalKit

final class GiftOfferOperation {
    private static let active = Atomic(value: Set<String>())
    private static let defaultsKey = "onchainGiftOfferSubmissions"
    private let key: String
    private let defaults: UserDefaults
    private var isActive = true

    init?(account: Int64, scope: String, timestamp: @autoclosure () -> Int32, defaults: UserDefaults = .standard) {
        let key = "\(account):\(scope)"
        let stored = Self.holds(in: defaults).filter { $0.value > Int(timestamp()) }
        defaults.set(stored, forKey: Self.defaultsKey)
        guard stored[key] == nil else { return nil }
        var acquired = false
        _ = Self.active.modify { keys in
            var keys = keys
            acquired = keys.insert(key).inserted
            return keys
        }
        guard acquired else { return nil }
        self.key = key
        self.defaults = defaults
    }

    private static func holds(in defaults: UserDefaults) -> [String: Int] {
        return defaults.dictionary(forKey: defaultsKey) as? [String: Int] ?? [:]
    }

    func hold(until timestamp: Int32?) {
        var stored = Self.holds(in: defaults)
        stored[key] = timestamp.map(Int.init)
        defaults.set(stored, forKey: Self.defaultsKey)
    }

    func finish() {
        self.hold(until: nil)
        self.release()
    }

    private func release() {
        guard self.isActive else { return }
        self.isActive = false
        _ = Self.active.modify { keys in
            var keys = keys
            keys.remove(key)
            return keys
        }
    }

    deinit {
        self.release()
    }
}

struct GiftOfferIntent: Hashable {
    private static let ids = Atomic(value: [GiftOfferIntent: (id: Int64, date: Date)]())

    let account: Int64
    let slug: String
    let amount: Int64
    let duration: Int32

    var randomId: Int64 {
        let date = Date()
        return Self.ids.modify { current in
            var ids = current
            if ids[self] == nil {
                if ids.count >= 128, let oldest = ids.min(by: { $0.value.date < $1.value.date })?.key {
                    ids.removeValue(forKey: oldest)
                }
                ids[self] = (Int64.random(in: 1...Int64.max), date)
            }
            return ids
        }[self]!.id
    }

    func forget() {
        _ = Self.ids.modify { current in
            var ids = current
            ids.removeValue(forKey: self)
            return ids
        }
    }
}
