import TelegramCore
import TelegramUtils

extension ChatListFilter {
    public func contains(_ peer: EngineRawPeer, groupId: EnginePeerGroupId, isRemovedFromTotalUnreadCount: Bool, isUnread: Bool, isContact: Bool, communityCategories: [EnginePeer.Id: ChatListFilterPeerCategories]) -> Bool {
        if data?.includePeers.pinnedPeers.contains(peer.id) == true { return true }
        if let predicate = chatListFilterPredicate(for: self, communityCategories: communityCategories) {
            return predicate.includes(peer: peer, groupId: groupId, isRemovedFromTotalUnreadCount: isRemovedFromTotalUnreadCount, isUnread: isUnread, isContact: isContact, messageCounterResult: nil)
        }
        return false
    }
}
