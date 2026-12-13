import Postbox
import TelegramCore

struct FocusFolderChatState {
    private let transaction: Transaction
    private let peer: Peer
    private let groupId: PeerGroupId
    private let isMuted: Bool
    private let isUnread: Bool
    private let isContact: Bool
    private var lastCounter: (kind: MessageCounterKind, hasRemaining: Bool)?

    init(transaction: Transaction, peer: Peer, groupId: PeerGroupId, globalSettings: PostboxGlobalNotificationSettings) {
        self.transaction = transaction
        self.peer = peer
        self.groupId = groupId
        let notificationSettingsPeerId = peer.notificationSettingsPeerId ?? peer.id
        isUnread = transaction.isChatListPeerUnread(peer)
        isContact = transaction.isPeerContact(peerId: notificationSettingsPeerId)
        isMuted = resolvedIsRemovedFromTotalUnreadCount(globalSettings: globalSettings, peer: peer, peerSettings: transaction.getPeerNotificationSettings(id: notificationSettingsPeerId))
    }

    init?(transaction: Transaction, peerId: PeerId, hiddenPeerIds: Set<PeerId>) {
        guard let peer = transaction.getPeer(peerId),
              isPublicFocusPeer(peer, hiddenPeerIds: hiddenPeerIds),
              let (groupId, _) = transaction.getPeerChatListIndex(peerId),
              groupId == .root || groupId == Namespaces.PeerGroup.archive else {
            return nil
        }
        self.init(transaction: transaction, peer: peer, groupId: groupId, globalSettings: transaction.getGlobalNotificationSettings())
    }

    mutating func belongs(to predicate: ChatListFilterPredicate?) -> Bool {
        guard let predicate = predicate else { return true }
        if predicate.pinnedPeerIds.contains(peer.id) {
            return true
        }
        let hasRemaining = hasRemainingMessages(for: predicate.messageCounterKind)
        return predicate.includes(peer: peer, groupId: groupId, isRemovedFromTotalUnreadCount: isMuted, isUnread: isUnread, isContact: isContact, messageCounterResult: hasRemaining)
    }

    private mutating func hasRemainingMessages(for kind: MessageCounterKind?) -> Bool? {
        guard let kind else { return nil }
        if let lastCounter, lastCounter.kind == kind {
            return lastCounter.hasRemaining
        }
        let key = MessageCounterKey(peerId: peer.id, threadId: nil, kind: kind)
        let hasRemaining = (transaction.getMessageCounterStats(key)?.count ?? 0) > 0
        lastCounter = (kind, hasRemaining)
        return hasRemaining
    }
}
