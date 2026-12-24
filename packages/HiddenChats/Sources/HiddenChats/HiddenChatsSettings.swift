import Foundation
import Postbox
import TelegramCore
import SwiftSignalKit

public struct HiddenChatsMainSession: Equatable {
    public let peerId: PeerId
    public let start: Int32
    public var end: Int32

    public init(peerId: PeerId, start: Int32, end: Int32) {
        self.peerId = peerId
        self.start = start
        self.end = end
    }

    public func contains(_ timestamp: Int32) -> Bool {
        return timestamp >= self.start && timestamp <= self.end
    }
}

public struct HiddenChatsSettings: Codable, Equatable {
    public static let mainSessionLimit = 256

    public static let releasedLimit = 1024
    public static let mainMessageLimit = 2048

    public var peerIds: [PeerId]
    public var mainSessions: [HiddenChatsMainSession]
    public var releasedPeerIds: [PeerId]
    public var mainMessageIds: [MessageId]

    public init(peerIds: [PeerId], mainSessions: [HiddenChatsMainSession] = [], releasedPeerIds: [PeerId] = [], mainMessageIds: [MessageId] = []) {
        self.peerIds = peerIds
        self.mainSessions = mainSessions
        self.releasedPeerIds = releasedPeerIds
        self.mainMessageIds = mainMessageIds
    }

    public static let empty = HiddenChatsSettings(peerIds: [])

    private enum CodingKeys: String, CodingKey {
        case peerIds = "p"
        case sessionPeerIds = "sp"
        case sessionStarts = "ss"
        case sessionEnds = "se"
        case releasedPeerIds = "r"
        case messagePeerIds = "mp"
        case messageIds = "mi"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try container.decodeIfPresent([Int64].self, forKey: .peerIds) ?? []
        self.peerIds = raw.map { PeerId($0) }
        let sessionPeerIds = try container.decodeIfPresent([Int64].self, forKey: .sessionPeerIds) ?? []
        let sessionStarts = try container.decodeIfPresent([Int32].self, forKey: .sessionStarts) ?? []
        let sessionEnds = try container.decodeIfPresent([Int32].self, forKey: .sessionEnds) ?? []
        let count = min(sessionPeerIds.count, sessionStarts.count, sessionEnds.count)
        self.mainSessions = (0 ..< count).map { HiddenChatsMainSession(peerId: PeerId(sessionPeerIds[$0]), start: sessionStarts[$0], end: sessionEnds[$0]) }
        self.releasedPeerIds = (try container.decodeIfPresent([Int64].self, forKey: .releasedPeerIds) ?? []).map { PeerId($0) }
        let messagePeerIds = try container.decodeIfPresent([Int64].self, forKey: .messagePeerIds) ?? []
        let messageIds = try container.decodeIfPresent([Int32].self, forKey: .messageIds) ?? []
        self.mainMessageIds = zip(messagePeerIds, messageIds).map { MessageId(peerId: PeerId($0.0), namespace: Namespaces.Message.Cloud, id: $0.1) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.peerIds.map { $0.toInt64() }, forKey: .peerIds)
        if !self.mainSessions.isEmpty {
            try container.encode(self.mainSessions.map { $0.peerId.toInt64() }, forKey: .sessionPeerIds)
            try container.encode(self.mainSessions.map { $0.start }, forKey: .sessionStarts)
            try container.encode(self.mainSessions.map { $0.end }, forKey: .sessionEnds)
        }
        if !self.releasedPeerIds.isEmpty {
            try container.encode(self.releasedPeerIds.map { $0.toInt64() }, forKey: .releasedPeerIds)
        }
        if !self.mainMessageIds.isEmpty {
            try container.encode(self.mainMessageIds.map { $0.peerId.toInt64() }, forKey: .messagePeerIds)
            try container.encode(self.mainMessageIds.map { $0.id }, forKey: .messageIds)
        }
    }

    public func adding(_ peerIds: [PeerId]) -> HiddenChatsSettings {
        var result = self.peerIds
        for peerId in peerIds where !result.contains(peerId) {
            result.append(peerId)
        }
        let added = Set(peerIds)
        return HiddenChatsSettings(peerIds: result, mainSessions: self.mainSessions, releasedPeerIds: self.releasedPeerIds.filter { !added.contains($0) }, mainMessageIds: self.mainMessageIds)
    }

    public func removing(_ peerIds: [PeerId]) -> HiddenChatsSettings {
        let removed = Set(peerIds)
        return HiddenChatsSettings(peerIds: self.peerIds.filter { !removed.contains($0) }, mainSessions: self.mainSessions.filter { !removed.contains($0.peerId) }, releasedPeerIds: self.releasedPeerIds, mainMessageIds: self.mainMessageIds.filter { !removed.contains($0.peerId) })
    }

    public func recordingMainMessages(_ messageIds: [MessageId]) -> HiddenChatsSettings {
        let hidden = Set(self.peerIds)
        var known = Set(self.mainMessageIds)
        var result = self.mainMessageIds
        for messageId in messageIds where messageId.namespace == Namespaces.Message.Cloud && hidden.contains(messageId.peerId) && !known.contains(messageId) {
            result.append(messageId)
            known.insert(messageId)
        }
        if result.count > HiddenChatsSettings.mainMessageLimit {
            result.removeFirst(result.count - HiddenChatsSettings.mainMessageLimit)
        }
        return HiddenChatsSettings(peerIds: self.peerIds, mainSessions: self.mainSessions, releasedPeerIds: self.releasedPeerIds, mainMessageIds: result)
    }

    public func releasing(_ peerId: PeerId) -> HiddenChatsSettings {
        var updated = self.removing([peerId])
        if !updated.releasedPeerIds.contains(peerId) {
            updated.releasedPeerIds.append(peerId)
        }
        if updated.releasedPeerIds.count > HiddenChatsSettings.releasedLimit {
            updated.releasedPeerIds.removeFirst(updated.releasedPeerIds.count - HiddenChatsSettings.releasedLimit)
        }
        return updated
    }

    public func recordingMainSession(_ session: HiddenChatsMainSession) -> HiddenChatsSettings {
        guard self.peerIds.contains(session.peerId) else {
            return self
        }
        var sessions = self.mainSessions
        if let index = sessions.firstIndex(where: { $0.peerId == session.peerId && $0.start == session.start }) {
            sessions[index].end = max(sessions[index].end, session.end)
        } else {
            sessions.append(session)
        }
        if sessions.count > HiddenChatsSettings.mainSessionLimit {
            sessions.sort(by: { $0.start < $1.start })
            sessions.removeFirst(sessions.count - HiddenChatsSettings.mainSessionLimit)
        }
        return HiddenChatsSettings(peerIds: self.peerIds, mainSessions: sessions, releasedPeerIds: self.releasedPeerIds, mainMessageIds: self.mainMessageIds)
    }

    public func closingMainSessions(at timestamp: Int32) -> HiddenChatsSettings {
        var sessions = self.mainSessions
        for index in sessions.indices where sessions[index].end > timestamp && sessions[index].start <= timestamp {
            sessions[index].end = timestamp
        }
        return HiddenChatsSettings(peerIds: self.peerIds, mainSessions: sessions, releasedPeerIds: self.releasedPeerIds, mainMessageIds: self.mainMessageIds)
    }
}

public struct HiddenChatsAccountEntry: Codable, Equatable {
    public let userId: Int64
    public let settings: HiddenChatsSettings

    public init(userId: Int64, settings: HiddenChatsSettings) {
        self.userId = userId
        self.settings = settings
    }

    private enum CodingKeys: String, CodingKey {
        case userId = "u"
        case settings = "s"
    }
}

public struct HiddenChatsSharedData: Codable, Equatable {
    public var entries: [HiddenChatsAccountEntry]

    public init(entries: [HiddenChatsAccountEntry]) {
        self.entries = entries
    }

    private enum CodingKeys: String, CodingKey {
        case entries = "e"
    }

    public func settings(for userId: PeerId) -> HiddenChatsSettings {
        return self.entries.first(where: { $0.userId == userId.toInt64() })?.settings ?? .empty
    }

    public func updating(_ userId: PeerId, _ f: (HiddenChatsSettings) -> HiddenChatsSettings) -> HiddenChatsSharedData {
        var entries = self.entries.filter { $0.userId != userId.toInt64() }
        entries.append(HiddenChatsAccountEntry(userId: userId.toInt64(), settings: f(self.settings(for: userId))))
        return HiddenChatsSharedData(entries: entries)
    }
}

extension HiddenChatsSettings {
    public var isEmpty: Bool {
        return self.peerIds.isEmpty && self.releasedPeerIds.isEmpty
    }
}

struct HiddenSpaceOccupancy: Codable, Equatable {
    var slots: [Int32]

    init(slots: [Int32]) {
        self.slots = slots
    }

    private enum CodingKeys: String, CodingKey {
        case slots = "s"
    }
}

public enum HiddenChatsStorage {
    static let key = applicationSpecificPreferencesKey(1101)
    static let occupancyKey = applicationSpecificPreferencesKey(1102)

    public static func occupiedSlots(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<Set<Int>, NoError> {
        return accountManager.sharedData(keys: [HiddenChatsStorage.occupancyKey])
        |> map { view -> Set<Int> in
            let slots = view.entries[HiddenChatsStorage.occupancyKey]?.get(HiddenSpaceOccupancy.self)?.slots ?? []
            return Set(slots.map { Int($0) })
        }
        |> distinctUntilChanged
    }

    static func confirmedAbsent(accountManager: AccountManager<TelegramAccountManagerTypes>, postbox: Postbox, userId: PeerId) -> Signal<Bool, NoError> {
        let legacyAbsent = postbox.preferencesView(keys: [key])
        |> map { $0.values[key] == nil }
        let sharedAbsent = accountManager.sharedData(keys: [key, occupancyKey])
        |> map { view -> Bool in
            if let entry = view.entries[key] {
                guard let shared = entry.get(HiddenChatsSharedData.self),
                      !shared.entries.contains(where: { $0.userId == userId.toInt64() }) else {
                    return false
                }
            }
            if let entry = view.entries[occupancyKey] {
                return entry.get(HiddenSpaceOccupancy.self)?.slots.isEmpty == true
            }
            let metadata = URL(fileURLWithPath: accountManager.basePath, isDirectory: true)
            guard metadata.lastPathComponent == "accounts-metadata" else { return false }
            let path = metadata.deletingLastPathComponent().appendingPathComponent("hidden-space", isDirectory: true).path
            do {
                _ = try FileManager.default.attributesOfItem(atPath: path)
                return false
            } catch {
                let error = error as NSError
                return error.domain == NSCocoaErrorDomain && (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError)
            }
        }
        return combineLatest(legacyAbsent, sharedAbsent)
        |> map { $0 && $1 }
        |> distinctUntilChanged
    }

    public static func updateOccupiedSlots(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (Set<Int>) -> Set<Int>) -> Signal<Never, NoError> {
        return accountManager.transaction { transaction -> Void in
            transaction.updateSharedData(HiddenChatsStorage.occupancyKey, { entry in
                let current = Set((entry?.get(HiddenSpaceOccupancy.self)?.slots ?? []).map { Int($0) })
                return PreferencesEntry(HiddenSpaceOccupancy(slots: f(current).sorted().map { Int32($0) }))
            })
        }
        |> ignoreValues
    }

    public static var accountManager: AccountManager<TelegramAccountManagerTypes>? {
        didSet {
            guard let accountManager = accountManager else {
                return
            }
            let cached = HiddenChatsStorage.cachedSharedData
            HiddenChatsStorage.cacheDisposable.set(accountManager.sharedData(keys: [HiddenChatsStorage.key]).start(next: { view in
                _ = cached.swap(view.entries[HiddenChatsStorage.key]?.get(HiddenChatsSharedData.self) ?? HiddenChatsSharedData(entries: []))
            }))
        }
    }

    private static let cachedSharedData = Atomic<HiddenChatsSharedData?>(value: nil)
    private static let cacheDisposable = MetaDisposable()

    public static func cachedSettings(userId: PeerId) -> HiddenChatsSettings? {
        guard let shared = HiddenChatsStorage.cachedSharedData.with({ $0 }) else {
            return nil
        }
        guard shared.entries.contains(where: { $0.userId == userId.toInt64() }) else {
            return nil
        }
        return shared.settings(for: userId)
    }

    public static func sharedSettings(accountManager: AccountManager<TelegramAccountManagerTypes>, userId: PeerId) -> Signal<HiddenChatsSettings, NoError> {
        return accountManager.sharedData(keys: [HiddenChatsStorage.key])
        |> map { view -> HiddenChatsSettings in
            return (view.entries[HiddenChatsStorage.key]?.get(HiddenChatsSharedData.self) ?? HiddenChatsSharedData(entries: [])).settings(for: userId)
        }
        |> distinctUntilChanged
    }

    public static func settings(postbox: Postbox, userId: PeerId) -> Signal<HiddenChatsSettings, NoError> {
        guard let accountManager = HiddenChatsStorage.accountManager else {
            return HiddenChatsStorage.postboxSettings(postbox: postbox)
        }
        return HiddenChatsStorage.migrate(postbox: postbox, userId: userId, accountManager: accountManager)
        |> mapToSignal { _ -> Signal<HiddenChatsSettings, NoError> in
            return HiddenChatsStorage.sharedSettings(accountManager: accountManager, userId: userId)
        }
    }

    public static func update(postbox: Postbox, userId: PeerId, _ f: @escaping (HiddenChatsSettings) -> HiddenChatsSettings) -> Signal<Never, NoError> {
        guard let accountManager = HiddenChatsStorage.accountManager else {
            return HiddenChatsStorage.updatePostbox(postbox: postbox, f)
        }
        return accountManager.transaction { transaction -> Void in
            transaction.updateSharedData(HiddenChatsStorage.key, { entry in
                let current = entry?.get(HiddenChatsSharedData.self) ?? HiddenChatsSharedData(entries: [])
                return PreferencesEntry(current.updating(userId, f))
            })
        }
        |> ignoreValues
    }

    private static func migrate(postbox: Postbox, userId: PeerId, accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<Void, NoError> {
        return postbox.transaction { transaction -> HiddenChatsSettings? in
            return transaction.getPreferencesEntry(key: HiddenChatsStorage.key)?.get(HiddenChatsSettings.self)
        }
        |> mapToSignal { legacy -> Signal<Void, NoError> in
            guard let legacy = legacy, !legacy.isEmpty else {
                return .single(Void())
            }
            return accountManager.transaction { transaction -> Void in
                transaction.updateSharedData(HiddenChatsStorage.key, { entry in
                    let current = entry?.get(HiddenChatsSharedData.self) ?? HiddenChatsSharedData(entries: [])
                    if current.entries.contains(where: { $0.userId == userId.toInt64() }) {
                        return entry
                    }
                    return PreferencesEntry(current.updating(userId, { _ in legacy }))
                })
            }
        }
    }

    private static func postboxSettings(postbox: Postbox) -> Signal<HiddenChatsSettings, NoError> {
        return postbox.preferencesView(keys: [HiddenChatsStorage.key])
        |> map { view -> HiddenChatsSettings in
            return view.values[HiddenChatsStorage.key]?.get(HiddenChatsSettings.self) ?? .empty
        }
        |> distinctUntilChanged
    }

    private static func updatePostbox(postbox: Postbox, _ f: @escaping (HiddenChatsSettings) -> HiddenChatsSettings) -> Signal<Never, NoError> {
        return postbox.transaction { transaction -> Void in
            transaction.updatePreferencesEntry(key: HiddenChatsStorage.key, { entry in
                let current = entry?.get(HiddenChatsSettings.self) ?? .empty
                let updated = f(current)
                if updated.isEmpty {
                    return nil
                }
                return PreferencesEntry(updated)
            })
        }
        |> ignoreValues
    }
}
