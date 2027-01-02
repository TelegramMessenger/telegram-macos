import LoomTelegram
import TelegramCore
import TelegramUtils

func sidebarCategory(for peerId: EnginePeer.Id) -> ChatListFilterPeerCategories? {
    guard peerId.namespace._internalGetInt32Value() == ChatListFilterPeerCategories.Namespace else { return nil }
    return ChatListFilterPeerCategories(rawValue: Int32(peerId.id._internalGetInt64Value()))
}

struct SidebarEmoji: LoomEncodableRecord {
    let offset: Int, length: Int, fileId: String
    init?(_ entity: MessageTextEntity) {
        guard case let .CustomEmoji(_, id) = entity.type, !entity.range.isEmpty else { return nil }
        offset = max(0, entity.range.lowerBound)
        guard entity.range.upperBound > offset else { return nil }
        length = entity.range.upperBound - offset
        fileId = String(id)
    }
}
