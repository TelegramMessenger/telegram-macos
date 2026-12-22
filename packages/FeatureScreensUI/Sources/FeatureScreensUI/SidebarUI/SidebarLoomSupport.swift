import LoomUI; import Foundation
import LocalAnimations
import LoomCore
import LoomTelegram
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils

func sidebarFolderImage(_ name: String) -> LoomImage { TelegramVectorIcons.named(name)! }

func sidebarCategory(for peerId: PeerId) -> ChatListFilterPeerCategories? {
    guard peerId.namespace._internalGetInt32Value() == ChatListFilterPeerCategories.Namespace else { return nil }
    return ChatListFilterPeerCategories(rawValue: Int32(peerId.id._internalGetInt64Value()))
}

struct SidebarEmoji: Encodable {
    let offset: Int, length: Int, fileId: String
    init?(_ entity: MessageTextEntity) {
        guard case let .CustomEmoji(_, id) = entity.type, !entity.range.isEmpty else { return nil }
        offset = max(0, entity.range.lowerBound)
        guard entity.range.upperBound > offset else { return nil }
        length = entity.range.upperBound - offset
        fileId = String(id)
    }
}

func sidebarLoomValue<T: Encodable>(_ value: T) -> Value { (try? LoomValueEncoder.encode(value)) ?? .null }

extension FolderIcon { var settingsImage: String { "theme:" + emoticon.iconName + ":grayIcon" } }
