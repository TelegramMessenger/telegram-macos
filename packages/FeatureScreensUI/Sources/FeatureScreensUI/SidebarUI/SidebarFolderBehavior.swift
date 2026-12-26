import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

public func shareFolderPremiumLimits(context: any AccountContextProtocol, current: ChatListFilter, links: [ExportedChatFolderLink]?) -> Signal<(limitFilters: Bool, limitInvites: Bool), NoError> {
    chatListFilterPreferences(engine: context.engine) |> take(1) |> map {
        folderSharingLimits($0.list, current: current, links: links, isPremium: context.isPremium, folderLimit: context.limit(.sharedFolders), linkLimit: context.limit(.folderLinks))
    }
}

func sidebarMenuAddingPeers(_ data: ChatListFilterData, peerIds: [PeerId], limit: Int, keepsUnlisted: (PeerId) -> Bool = { _ in false }) -> ChatListFilterData {
    var data = data
    let existing = data.includePeers.peers, selected = Set(peerIds)
    let unlisted = existing.filter { keepsUnlisted($0) && !selected.contains($0) }
    data.includePeers.setPeers(Array(peerIds.uniqueElements.prefix(max(limit, existing.count) - unlisted.count)) + unlisted)
    data.excludePeers.removeAll(where: data.includePeers.peers.contains)
    return data
}
