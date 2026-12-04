import Cocoa
import TGUIKit
import Postbox
import SwiftSignalKit
import TelegramCore
import Localization
import TelegramContext
import LocalAnimations

public enum PopularItemType: Hashable {

    public func hash(into hasher: inout Hasher) {
        hasher.combine(0)
    }

    public static func == (lhs: PopularItemType, rhs: PopularItemType) -> Bool {
        switch lhs {
        case .savedMessages:
            if case .savedMessages = rhs {
                return true
            } else {
                return false
            }
        case let .articles(unreadCount):
            if case .articles(unreadCount) = rhs {
                return true
            } else {
                return false
            }
        case let .peer(lhsPeer, lhsBadge, lhsActive):
            if case let .peer(rhsPeer, rhsBadge, rhsActive) = rhs {
                return lhsPeer.isEqual(rhsPeer) && lhsBadge == rhsBadge && lhsActive == rhsActive
            } else {
                return false
            }
        }
    }

    case savedMessages(Peer)
    case articles(Int32)
    case peer(Peer, UnreadSearchBadge?, Bool)
}

func popularPeerMenuItems(for type: PopularItemType, context: any AccountContextProtocol) -> Signal<[ContextMenuItem], NoError> {
    switch type {
    case let .peer(peer, _, _):
        let deleteItem = ContextMenuItem(L.search.popularDelete, handler: {
            _ = context.engine.peers.removeRecentPeer(peerId: peer.id).start()
        }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value)
        return searchPeerContextMenuItems(peer: peer, context: context, remove: deleteItem)
    case let .savedMessages(peer):
        return searchPeerReadMenuItem(context: context, peerId: peer.id) |> map { readItem in
            return readItem.map { [$0] } ?? []
        }
    case .articles:
        return .single([])
    }
}
