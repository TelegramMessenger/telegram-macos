import Postbox
import TelegramCore

struct FocusFolderChatState {
    private let transaction: Transaction
    private let peer: Peer
    private let groupId: PeerGroupId
    private let isMuted: Bool
    private let isUnread: Bool
    private let isContact: Bool
    private var lastSummary: (calculation: ChatListMessageTagSummaryResultCalculation, hasRemaining: Bool)?

    init(transaction: Transaction, peer: Peer, groupId: PeerGroupId, globalSettings: PostboxGlobalNotificationSettings) {
        self.transaction = transaction
        self.peer = peer
        self.groupId = groupId
        let notificationSettingsPeerId = peer.notificationSettingsPeerId ?? peer.id
        isUnread = transaction.isChatListPeerUnread(peer)
        isContact = transaction.isPeerContact(peerId: notificationSettingsPeerId)
        isMuted = resolvedIsRemovedFromTotalUnreadCount(globalSettings: globalSettings, peer: peer, peerSettings: transaction.getPeerNotificationSettings(id: notificationSettingsPeerId))
    }

    init?(transaction: Transaction, peerId: PeerId) {
        guard let peer = transaction.getPeer(peerId),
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
        let hasRemaining = messageTagSummary(predicate.messageTagSummary)
        return predicate.includes(peer: peer, groupId: groupId, isRemovedFromTotalUnreadCount: isMuted, isUnread: isUnread, isContact: isContact, messageTagSummaryResult: hasRemaining)
    }

    private mutating func messageTagSummary(_ calculation: ChatListMessageTagSummaryResultCalculation?) -> Bool? {
        guard let calculation else { return nil }
        if let lastSummary, lastSummary.calculation.readsSameCounts(as: calculation) {
            return lastSummary.hasRemaining
        }
        let addCount = transaction.getMessageTagSummary(peerId: peer.id, threadId: nil, tagMask: calculation.addCount.tag, namespace: calculation.addCount.namespace, customTag: nil)?.count ?? 0
        let subtractCount = transaction.getPendingMessageActionsSummary(peerId: peer.id, type: calculation.subtractCount.type, namespace: calculation.subtractCount.namespace) ?? 0
        let hasRemaining = addCount - subtractCount > 0
        lastSummary = (calculation, hasRemaining)
        return hasRemaining
    }
}

private extension ChatListMessageTagSummaryResultCalculation {
    func readsSameCounts(as other: Self) -> Bool {
        addCount.tag == other.addCount.tag && addCount.namespace == other.addCount.namespace
            && subtractCount.type == other.subtractCount.type && subtractCount.namespace == other.subtractCount.namespace
    }
}
