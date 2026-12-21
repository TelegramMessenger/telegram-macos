import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public func shareFolderPremiumLimits(context: any AccountContextProtocol, current: ChatListFilter, links: [ExportedChatFolderLink]?) -> Signal<(limitFilters: Bool, limitInvites: Bool), NoError> {
    let limits = context.premiumLimits
    let filtersLimit = context.isPremium ? limits.communities_joined_limit_premium : limits.communities_joined_limit_default
    let invitesLimit = context.isPremium ? limits.community_invites_limit_premium : limits.community_invites_limit_default
    return chatListFilterPreferences(engine: context.engine) |> take(1) |> map {
        sidebarSharingLimits(filters: $0.list, current: current, links: links, isPremium: context.isPremium, filtersLimit: filtersLimit, invitesLimit: invitesLimit)
    }
}

private func mergedPeers(_ peers: [PeerId], existing: [PeerId], limit: Int, keepsUnlisted: (PeerId) -> Bool) -> [PeerId] {
    let selected = Set(peers)
    let unlisted = existing.filter { keepsUnlisted($0) && !selected.contains($0) }
    return Array((peers + unlisted).uniqueElements.prefix(limit))
}

func sidebarSharingLimits(filters: [ChatListFilter], current: ChatListFilter, links: [ExportedChatFolderLink]?, isPremium: Bool, filtersLimit: Int, invitesLimit: Int) -> (limitFilters: Bool, limitInvites: Bool) {
    let sharedCount = (current.data?.isShared == true && current.data?.hasSharedLinks == true) ? 0 : filters.filter { $0.data?.isShared == true }.count
    let limitFilters = sharedCount >= filtersLimit, invitesExceeded = (links?.count ?? 0) >= invitesLimit
    return (limitFilters: limitFilters, limitInvites: (!isPremium || !limitFilters) && invitesExceeded)
}

func sidebarMenuAddingPeers(_ data: ChatListFilterData, peerIds: [PeerId], keepsUnlisted: (PeerId) -> Bool = { _ in false }) -> ChatListFilterData {
    var data = data
    data.includePeers.setPeers(mergedPeers(peerIds, existing: data.includePeers.peers, limit: 100, keepsUnlisted: keepsUnlisted))
    data.excludePeers.removeAll(where: data.includePeers.peers.contains)
    return data
}
