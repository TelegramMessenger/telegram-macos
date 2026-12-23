import Foundation

public struct DocumentFailurePolicy {
    public protocol Store: AnyObject {
        var currentGeneration: UInt64? { get }
        func recentKeys() -> (keys: [Data], generation: UInt64)?
        func contains(_ key: Data) -> Bool?
        func hasAnyPoison() -> Bool?
        func record(_ key: Data) -> Bool
    }

    public static let maximumEntries = 4096
    public static let maximumLegacyBytes = 1 + maximumEntries * 32
    private let store: Store?
    private var poisoned = Set<Data>()
    private var order: [Data] = []
    private var volatilePoison = Set<Data>()
    private var nextSlot = 0
    private var completeGeneration: UInt64?

    public init(store: Store?) {
        self.store = store
        if let loaded = store?.recentKeys() {
            order = Array(loaded.keys.prefix(Self.maximumEntries).reversed())
            poisoned = Set(order)
            if loaded.keys.count < Self.maximumEntries {
                completeGeneration = loaded.generation
            }
        }
    }

    public static func acceptsLegacySize(_ size: Int64) -> Bool {
        size >= 1 && size <= maximumLegacyBytes && (size - 1) % 32 == 0
    }

    public mutating func importLegacy(_ bytes: [UInt8]) -> Bool {
        guard Self.acceptsLegacySize(Int64(bytes.count)), bytes[0] <= 1 else { return false }
        for offset in stride(from: 1, to: bytes.count, by: 32) {
            record(Data(bytes[offset ..< offset + 32]))
        }
        return volatilePoison.isEmpty
    }

    public func contains(_ key: Data) -> Bool {
        guard key.count == 32 else { return false }
        if volatilePoison.contains(key) {
            if store?.contains(key) == false { _ = store?.record(key) }
            return true
        }
        if poisoned.contains(key) { return true }
        guard let store else { return false }
        if let completeGeneration, order.count < Self.maximumEntries, store.currentGeneration == completeGeneration {
            return false
        }
        return store.contains(key) == true
    }

    public var hasAnyPoison: Bool {
        if !poisoned.isEmpty || !volatilePoison.isEmpty { return true }
        guard let store else { return false }
        return store.hasAnyPoison() != false
    }

    public mutating func record(_ key: Data) {
        guard key.count == 32 else { return }
        let wasComplete = volatilePoison.isEmpty && completeGeneration != nil && order.count < Self.maximumEntries && store?.currentGeneration == completeGeneration
        if let store {
            let pendingKeys = volatilePoison.contains(key) ? [key] : Array(volatilePoison.prefix(8))
            for pending in pendingKeys {
                guard store.record(pending) else { break }
                volatilePoison.remove(pending)
            }
        }
        guard !poisoned.contains(key), !volatilePoison.contains(key), store?.contains(key) != true else { return }
        let persisted = store?.record(key) == true
        if !persisted { volatilePoison.insert(key) }
        poisoned.insert(key)
        if order.count == Self.maximumEntries {
            poisoned.remove(order[nextSlot])
            order[nextSlot] = key
            nextSlot = (nextSlot + 1) % Self.maximumEntries
            completeGeneration = nil
        } else {
            order.append(key)
            if wasComplete, persisted, order.count < Self.maximumEntries {
                completeGeneration = store?.currentGeneration
            } else {
                completeGeneration = nil
            }
        }
    }
}
