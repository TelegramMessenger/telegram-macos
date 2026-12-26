import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public func shareFolderPremiumLimits(context: any AccountContextProtocol, current: ChatListFilter, links: [ExportedChatFolderLink]?) -> Signal<(limitFilters: Bool, limitInvites: Bool), NoError> {
    let limits = context.premiumLimits
    let filtersLimit = context.isPremium ? limits.communities_joined_limit_premium : limits.communities_joined_limit_default
    let invitesLimit = context.isPremium ? limits.community_invites_limit_premium : limits.community_invites_limit_default
    return chatListFilterPreferences(engine: context.engine) |> take(1) |> map {
        sidebarSharingLimits(filters: $0.list, current: current, links: links, isPremium: context.isPremium, filtersLimit: filtersLimit, invitesLimit: invitesLimit)
    }
}

func sidebarSharingLimits(filters: [ChatListFilter], current: ChatListFilter, links: [ExportedChatFolderLink]?, isPremium: Bool, filtersLimit: Int, invitesLimit: Int) -> (limitFilters: Bool, limitInvites: Bool) {
    let sharedCount = (current.data?.isShared == true && current.data?.hasSharedLinks == true) ? 0 : filters.filter { $0.data?.isShared == true }.count
    let limitFilters = sharedCount >= filtersLimit, invitesExceeded = (links?.count ?? 0) >= invitesLimit
    return (limitFilters: limitFilters, limitInvites: (!isPremium || !limitFilters) && invitesExceeded)
}

func sidebarMenuAddingPeers(_ data: ChatListFilterData, peerIds: [PeerId], limit: Int, keepsUnlisted: (PeerId) -> Bool = { _ in false }) -> ChatListFilterData {
    var data = data
    let existing = data.includePeers.peers, selected = Set(peerIds)
    let unlisted = existing.filter { keepsUnlisted($0) && !selected.contains($0) }
    data.includePeers.setPeers(Array(peerIds.uniqueElements.prefix(max(limit, existing.count) - unlisted.count)) + unlisted)
    data.excludePeers.removeAll(where: data.includePeers.peers.contains)
    return data
}
