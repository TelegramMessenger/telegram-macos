import Foundation
import TelegramCore
import SwiftSignalKit
import TelegramContext
import LoomCore

public enum PopularItemType: Hashable {

    public func hash(into hasher: inout Hasher) {
        hasher.combine(0)
    }

    public static func == (lhs: PopularItemType, rhs: PopularItemType) -> Bool {
        switch (lhs, rhs) {
        case (.savedMessages, .savedMessages): return true
        case let (.articles(left), .articles(right)): return left == right
        case let (.peer(left, leftBadge, leftActive), .peer(right, rightBadge, rightActive)):
            return left == right && leftBadge == rightBadge && leftActive == rightActive
        default: return false
        }
    }

    case savedMessages(EnginePeer)
    case articles(Int32)
    case peer(EnginePeer, UnreadSearchBadge?, Bool)
}

func popularPeerMenu(for type: PopularItemType, context: any AccountContextProtocol) -> Signal<ChatListRowMenu?, NoError> {
    switch type {
    case let .peer(peer, _, _):
        let remove = SearchPeerMenuRemoval(kind: "popular", perform: {
            _ = context.engine.peers.removeRecentPeer(peerId: peer.id).start()
        })
        return searchPeerMenu(peer: peer._asPeer(), context: context, remove: remove)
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
