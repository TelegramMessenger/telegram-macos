import Foundation
import FocusFilterCore
import Localization
import Postbox
import TelegramCore
import TelegramUtils

func focusCatalogTitle(_ peer: Peer) -> String {
    if let user = peer as? TelegramUser {
        let name = [user.firstName, user.lastName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        return name.isEmpty ? strings().peerDeletedUser : name
    }
    return peer.displayTitle
}

private func focusChatTitle(_ peer: Peer, transaction: Transaction) -> String {
    guard peer.id.namespace == Namespaces.Peer.SecretChat else { return focusCatalogTitle(peer) }
    guard let userId = peer.associatedPeerId, let user = transaction.getPeer(userId) as? TelegramUser else {
        return strings().composeSelectSecretChat
    }
    return focusCatalogTitle(user)
}

func focusTelegramChatId(_ peerId: PeerId) -> Int64? {
    let id = peerId.id._internalGetInt64Value()
    switch peerId.namespace {
    case Namespaces.Peer.CloudUser:
        return (1...0xffffffffff).contains(id) ? id : nil
    case Namespaces.Peer.CloudGroup:
        return (1...999_999_999_999).contains(id) ? -id : nil
    case Namespaces.Peer.CloudChannel:
        guard (1...997_852_516_352).contains(id) || (1_002_147_483_649...3_000_000_000_000).contains(id) else { return nil }
        return -(1_000_000_000_000 + id)
    case Namespaces.Peer.SecretChat:
        return (Int64(Int32.min)...Int64(Int32.max)).contains(id) ? id - 2_000_000_000_000 : nil
    default:
        return nil
    }
}

func focusAccountCatalog(transaction: Transaction, accountId: Int64, filters: [ChatListFilter], communityCategories: [PeerId: ChatListFilterPeerCategories], hiddenPeerIds: Set<PeerId>) -> FocusFilterCatalog {
    let groups: [PeerGroupId] = [.root, Namespaces.PeerGroup.archive]
    var peers: [PeerId: (peer: Peer, groupId: PeerGroupId)] = [:]
    for groupId in groups {
        for peer in transaction.getChatListPeers(groupId: groupId, filterPredicate: nil, additionalFilter: nil) where isPublicFocusPeer(peer, hiddenPeerIds: hiddenPeerIds) {
            peers[peer.id] = (peer, groupId)
        }
    }
    let chats = peers.values.map { entry in
        FocusCatalogChat(id: FocusChatIdentifier(accountId: accountId, peerId: entry.peer.id.toInt64()), title: focusChatTitle(entry.peer, transaction: transaction), isArchived: entry.groupId == Namespaces.PeerGroup.archive, telegramChatId: focusTelegramChatId(entry.peer.id))
    }.sorted { $0.id.peerId < $1.id.peerId }
    let folders = focusCatalogFolders(transaction: transaction, accountId: accountId, peers: peers, filters: filters, communityCategories: communityCategories)
    return FocusFilterCatalog(chats: chats, folders: folders)
}

private func focusCatalogFolders(transaction: Transaction, accountId: Int64, peers: [PeerId: (peer: Peer, groupId: PeerGroupId)], filters: [ChatListFilter], communityCategories: [PeerId: ChatListFilterPeerCategories]) -> [FocusCatalogFolder] {
    var members = Array(repeating: Set<Int64>(), count: filters.count)
    var dynamicFolders: [(index: Int, predicate: ChatListFilterPredicate)] = []
    lazy var allPeerIds = Set(peers.keys.lazy.map { $0.toInt64() })
    for (index, filter) in filters.enumerated() {
        if let predicate = chatListFilterPredicate(for: filter, communityCategories: communityCategories) {
            dynamicFolders.append((index, predicate))
        } else {
            members[index] = allPeerIds
        }
    }
    if !dynamicFolders.isEmpty {
        let globalSettings = transaction.getGlobalNotificationSettings()
        for entry in peers.values {
            var state = FocusFolderChatState(transaction: transaction, peer: entry.peer, groupId: entry.groupId, globalSettings: globalSettings)
            for folder in dynamicFolders where state.belongs(to: folder.predicate) {
                members[folder.index].insert(entry.peer.id.toInt64())
            }
        }
    }
    return zip(filters, members).map { filter, peerIds in
        FocusCatalogFolder(id: FocusFolderIdentifier(accountId: accountId, folderId: filter.id), title: filter.title, peerIds: peerIds)
    }.sorted { $0.id.folderId < $1.id.folderId }
}

func isPublicFocusPeer(_ peer: Peer, hiddenPeerIds: Set<PeerId>) -> Bool {
    if hiddenPeerIds.isEmpty { return true }
    guard !hiddenPeerIds.contains(peer.id) else { return false }
    if let associatedId = peer.associatedPeerId {
        return !hiddenPeerIds.contains(associatedId)
    }
    return true
}
