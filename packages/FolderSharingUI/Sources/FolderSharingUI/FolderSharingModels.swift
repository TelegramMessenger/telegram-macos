import TelegramCore
import TelegramTheme
import Postbox
import Localization
import SwiftSignalKit

extension ChatListFilter {
    var data: ChatListFilterData? {
        switch self {
        case .allChats:
            return nil
        case let .filter(_, _, _, data):
            return data
        }
    }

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

func folderSharingPeerView(peerId: PeerId, postbox: Postbox) -> Signal<Peer?, NoError> {
    return postbox.combinedView(keys: [.basicPeer(peerId)]) |> map { view in
        return (view.views[.basicPeer(peerId)] as? BasicPeerView)?.peer
    }
}

public func peerCanBeSharedInFolder(_ peer: Peer, filter: ChatListFilter? = nil) -> Bool {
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
