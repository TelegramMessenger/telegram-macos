import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

extension LoomAppDataAccountHooks {
    init(_ avatars: ClientAvatars, sharing requests: any LoomFolderSharingRequests) {
        self.init(visibility: .single(LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false, isVisible: { _ in true })))
        (present, folderSharing) = ({ peers, _ in peers.forEach { _ = avatars.name($0) } }, { _ in requests })
        stickerName = ClientMedia.stickerName
        (entityRecords, textEntities) = ({ entities, _ in ClientFolderTitle.records(entities) }, ClientFolderTitle.entities)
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
