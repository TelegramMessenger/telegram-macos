import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

typealias AppDataSignal = Signal<LoomAppDataUpdate, NoError>
typealias EngineItem = TelegramEngine.EngineData.Item

enum FastSettings {
    static let lastAgeVerification: TimeInterval? = nil
}

struct LoomAppDataAccountHooks {
    var accountManager: AccountManager<TelegramAccountManagerTypes>?
    var storageUsageHost: () -> StorageUsageHost? = { nil }
    var foldersHost: () -> FoldersHost? = { nil }
    var storeFolder: (TelegramEngine, ChatListFilter) -> Signal<Never, RequestUpdateChatListFilterError> = { _, _ in .complete() }
    var folderSharing: (TelegramEngine) -> any LoomFolderSharingRequests
    var sharedFolder: (LoomCall) -> SharedFolder? = { _ in nil }
    var folderLink: (LoomCall) -> FolderLink? = { _ in nil }
    let avatarName: (PeerId) -> String = { "peer:\($0.toInt64())" }
    let visibility: Signal<LoomTelegramReadVisibility, NoError> = .single(LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false, isVisible: { _ in true }))
    let entityRecords: ([MessageTextEntity], [MediaId: Media]) -> Value = { entities, _ in ClientFolderTitle.records(entities) }
    let textEntities: (String, Value) -> [MessageTextEntity] = ClientFolderTitle.entities
}

final class LoomAppDataAccountBackend {
    let engine: TelegramEngine
    let hooks: LoomAppDataAccountHooks
    let foldersStore = LoomAppDataFoldersStore()
    let storageUsageStore: LoomStorageUsageStore
    let dataStorageStore: LoomDataStorageState

    init(_ engine: TelegramEngine, _ hooks: LoomAppDataAccountHooks, storage: LoomStorageUsageStore = LoomStorageUsageStore(), totals: LoomDataStorageState = LoomDataStorageState()) {
        (self.engine, self.hooks, storageUsageStore, dataStorageStore) = (engine, hooks, storage, totals)
    }

    func complete<T, E>(_ call: LoomCall, _ signal: Signal<T, E>, value: @escaping (T) -> Value = { _ in .null }, error: @escaping (E) -> String = { _ in "failed" }, completed: @escaping () -> Value = { .null }) {
        call.waiveTimeout()
        call.onCancel((signal |> deliverOnMainQueue).start(next: { call.reply(value($0)) }, error: { call.fail(.string(error($0))) }, completed: { call.reply(completed()) }).dispose)
    }
}

struct LoomAppDataRecords {
    let accountPeerId: PeerId
    let avatarName: (PeerId) -> String
    let entityRecords: ([MessageTextEntity], [MediaId: Media]) -> Value

    static func peerId(_ value: Value) -> PeerId? { value.asString.flatMap(peerId) }

    static func peerId(_ value: String) -> PeerId? {
        guard let packed = Int64(value), (0 ..< (1 << 59)).contains(packed) else { return nil }
        return PeerId(packed)
    }

    func namedPeer(_ peer: EnginePeer, id: Int64, fields: [String: Value]) -> Value {
        func text(_ value: String?) -> Value { value.map { .string($0) } ?? .null }
        var result = fields
        (result["id"], result["avatar"]) = (.string(String(id)), .string(avatarName(peer.id)))
        if case let .user(user) = peer {
            result["user"] = ["firstName": text(user.firstName), "lastName": text(user.lastName), "phone": text(user.phone), "anonymous": .bool(user.id.isAnonymousSavedMessages)]
        } else {
            result["title"] = .string(loomPeerDisplayName(peer._asPeer()))
        }
        return .record(LoomRecord(result))
    }

    func peer(_ peer: EnginePeer, presence: EnginePeer.Presence?, enrich: (inout LoomRecord) -> Void) -> Value {
        var kind = "group"
        switch peer {
        case let .user(user): kind = user.botInfo == nil ? "user" : "bot"
        case let .channel(channel): if case .broadcast = channel.info { kind = "channel" }
        case .legacyGroup: break
        case .community: kind = "community"
        case .secretChat: kind = "secret"
        }
        var fields: LoomRecord = ["id": .peerKey(peer.id), "avatar": .string(avatarName(peer.id)), "title": .string(loomPeerDisplayName(peer._asPeer())), "kind": .string(kind), "isSelf": .bool(peer.id == accountPeerId)]
        enrich(&fields)
        return .record(fields)
    }
}

extension LoomAppDataUpdate {
    static let emptyUpdate = LoomAppDataUpdate(.null)
}

extension Value {
    static func peerKey(_ id: PeerId) -> Value { .string(String(id.toInt64())) }
}

extension ChatListFilter {
    var emoticon: String? {
        if case let .filter(_, _, emoticon, _) = self { return emoticon }
        return nil
    }
}

func loomPeerDisplayName(_ peer: Peer) -> String {
    switch peer {
    case let user as TelegramUser: return [user.firstName, user.lastName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    case let channel as TelegramChannel: return channel.title
    case let group as TelegramGroup: return group.title
    case let community as TelegramCommunity: return community.title
    default: return ""
    }
}

enum ClientFolderTitle {
    static func records(_ entities: [MessageTextEntity]) -> Value {
        .list(entities.compactMap { entity in
            guard case let .CustomEmoji(_, id) = entity.type else { return nil }
            return ["type": "customEmoji", "offset": .int(entity.range.lowerBound), "length": .int(entity.range.count), "fileId": .string(String(id))]
        })
    }

    static func entities(_ text: String, _ records: Value) -> [MessageTextEntity] {
        var symbols: [Int: Int] = [:], offset = 0
        for character in text {
            let length = character.utf16.count
            if let first = character.unicodeScalars.first, first.properties.isEmoji, first.value > 0xff || length > 1 { symbols[offset] = length }
            offset += length
        }
        return (records.asList ?? []).compactMap { record in
            let fields = record.fields
            guard fields?["type"] == "customEmoji", let start = fields?["offset"]?.asInt, let length = fields?["length"]?.asInt, let id = fields?["fileId"]?.asString.flatMap({ Int64($0) }), symbols[start] == length else { return nil }
            return MessageTextEntity(range: start ..< start + length, type: .CustomEmoji(stickerPack: nil, fileId: id))
        }
    }
}
