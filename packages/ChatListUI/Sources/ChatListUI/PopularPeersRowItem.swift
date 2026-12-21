import Foundation
import Postbox
import SwiftSignalKit
import TelegramContext
import LoomCore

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

func popularPeerMenu(for type: PopularItemType, context: any AccountContextProtocol) -> Signal<ChatListRowMenu?, NoError> {
    switch type {
    case let .peer(peer, _, _):
        let remove = SearchPeerMenuRemoval(kind: "popular", perform: {
            _ = context.engine.peers.removeRecentPeer(peerId: peer.id).start()
        })
        return searchPeerMenu(peer: peer, context: context, remove: remove)
    case let .savedMessages(peer):
        return searchPeerReadFacts(context: context, peerId: peer.id) |> map { facts -> ChatListRowMenu? in
            var record = facts
            record["kind"] = .string("read")
            return ChatListRowMenu(record: .record(LoomRecord(record)), perform: { id in
                switch ChatListRowMenu.action(id) {
                case "read":
                    ChatListRowItem.markAsRead(context: context, peerId: peer.id)
                case "unread":
                    ChatListRowItem.markAsUnread(context: context, peerId: peer.id)
                default:
                    break
                }
            })
        }
    case .articles:
        return .single(nil)
    }
}
