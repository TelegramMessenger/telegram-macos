import TelegramCore
import TelegramTheme
import Postbox
import SwiftSignalKit

extension ChatListFilter {
    var title: String {
        switch self {
        case .allChats:
            return L.chatList.filterAllChats
        case let .filter(_, title, _, _):
            return title.text
        }
    }

    var entities: [MessageTextEntity] {
        switch self {
        case .allChats:
            return []
        case let .filter(_, title, _, _):
            return title.entities
        }
    }

    var folderSharingId: Int32 {
        switch self {
        case .allChats:
            return -1
        case let .filter(id, _, _, _):
            return id
        }
    }

}

public func peerCanBeSharedInFolder(_ peer: Peer) -> Bool {
    if peer.isChannel || peer.isSupergroup || peer.isGigagroup || peer.isGroup {
        if let channel = peer as? TelegramChannel {
            if channel.flags.contains(.requestToJoin) {
                return false
            }
        }
        return peer.addressName != nil || peer.groupAccess.canCreateInviteLink
    }
    return false
}
