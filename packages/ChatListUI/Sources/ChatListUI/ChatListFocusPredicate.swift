import Postbox
import TelegramCore

enum ChatListFocusScope: Equatable {
    case root(archivePeerIds: Set<PeerId>?)
    case archive(peerIds: Set<PeerId>)

    func group(for id: PeerId) -> PeerGroupId {
        switch self {
        case let .root(archivePeerIds):
            return archivePeerIds?.contains(id) == true ? Namespaces.PeerGroup.archive : .root
        case .archive:
            return Namespaces.PeerGroup.archive
        }
    }
}

func focusAllowsChatListPeer(_ peerId: PeerId, selection: ChatListFocusSelection, scope: ChatListFocusScope) -> Bool {
    if case let .archive(peerIds) = scope, !peerIds.contains(peerId) { return false }
    return selection.includes(peerId: peerId.toInt64())
}

func focusChatListPredicate(_ base: ChatListFilterPredicate?, selection: ChatListFocusSelection, pinnedPeerIds: [PeerId], scope: ChatListFocusScope) -> ChatListFilterPredicate {
    var groups = base?.includeAdditionalPeerGroupIds ?? []
    switch scope {
    case .archive:
        groups = [Namespaces.PeerGroup.archive]
    case .root(.some) where base?.includePeerIds.isEmpty == false && !groups.contains(Namespaces.PeerGroup.archive):
        groups.append(Namespaces.PeerGroup.archive)
    default:
        break
    }
    let pins = (base?.pinnedPeerIds ?? pinnedPeerIds).filter {
        focusAllowsChatListPeer($0, selection: selection, scope: scope)
    }
    return ChatListFilterPredicate(
        includePeerIds: [], excludePeerIds: [], pinnedPeerIds: pins,
        messageCounterKind: base?.messageCounterKind, includeAdditionalPeerGroupIds: groups,
        include: { peer, muted, unread, contact, counter in
            guard focusAllowsChatListPeer(peer.id, selection: selection, scope: scope) else { return false }
            return base?.includes(peer: peer, groupId: scope.group(for: peer.id), isRemovedFromTotalUnreadCount: muted,
                                  isUnread: unread, isContact: contact, messageCounterResult: counter) ?? true
        }
    )
}
