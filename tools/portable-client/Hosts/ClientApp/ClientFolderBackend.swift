import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

struct LoomAppDataAccountHooks {
    var foldersHost: () -> FoldersHost?
    var storeFolder: (TelegramEngine, ChatListFilter) -> Signal<Never, RequestUpdateChatListFilterError>
    let visibility: Signal<LoomTelegramReadVisibility, NoError> = .single(LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false, isVisible: { _ in true }))
    let entityRecords: ([MessageTextEntity], [MediaId: Media]) -> Value = { entities, _ in ClientFolderTitle.records(entities) }
    let textEntities: (String, Value) -> [MessageTextEntity] = ClientFolderTitle.entities
}

final class LoomAppDataAccountBackend {
    let engine: TelegramEngine
    let hooks: LoomAppDataAccountHooks
    let foldersStore = LoomAppDataFoldersStore()

    init(_ engine: TelegramEngine, _ hooks: LoomAppDataAccountHooks) { (self.engine, self.hooks) = (engine, hooks) }
}

enum LoomAppDataRecords {
    static func peerId(_ value: String) -> PeerId? {
        guard let packed = Int64(value), (0 ..< (1 << 59)).contains(packed) else { return nil }
        return PeerId(packed)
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
