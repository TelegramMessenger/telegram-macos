import HiddenChats
import InAppSettings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public func shareFolderPremiumLimits(context: any AccountContextProtocol, current: ChatListFilter, links: [ExportedChatFolderLink]?) -> Signal<(limitFilters: Bool, limitInvites: Bool), NoError> {
    chatListFilterPreferences(engine: context.engine) |> take(1) |> map {
        folderSharingLimits($0.list, current: current, links: links, isPremium: context.isPremium, folderLimit: context.limit(.sharedFolders), linkLimit: context.limit(.folderLinks))
    }
}

func folderSharingLimits(_ filters: [ChatListFilter], current: ChatListFilter, links: [ExportedChatFolderLink]?, isPremium: Bool, folderLimit: Int, linkLimit: Int) -> (limitFilters: Bool, limitInvites: Bool) {
    let shared = current.data?.isShared == true && current.data?.hasSharedLinks == true ? 0 : filters.filter { $0.data?.isShared == true }.count
    return (shared >= folderLimit, (!isPremium || shared < folderLimit) && (links?.count ?? 0) >= linkLimit)
}

let folderCategories: [(name: String, value: ChatListFilterPeerCategories)] = [
    ("contacts", .contacts), ("nonContacts", .nonContacts), ("groups", .groups), ("channels", .channels), ("bots", .bots),
    ("excludeMuted", .excludeMuted), ("excludeRead", .excludeRead), ("excludeArchived", .excludeArchived),
]

extension ChatListFilterData {
    var allCategories: ChatListFilterPeerCategories {
        get {
            var all = categories
            if excludeMuted { all.insert(.excludeMuted) }
            if excludeRead { all.insert(.excludeRead) }
            if excludeArchived { all.insert(.excludeArchived) }
            return all
        }
        set {
            categories = newValue.intersection(.all)
            (excludeMuted, excludeRead, excludeArchived) = (newValue.contains(.excludeMuted), newValue.contains(.excludeRead), newValue.contains(.excludeArchived))
        }
    }
}

func sidebarMenuAddingPeers(_ data: ChatListFilterData, peerIds: [EnginePeer.Id], limit: Int, include: Bool = true, keepsUnlisted: (EnginePeer.Id) -> Bool = { _ in false }) -> ChatListFilterData {
    var data = data
    let existing = include ? data.includePeers.peers : data.excludePeers, selected = Set(peerIds)
    let unlisted = existing.filter { keepsUnlisted($0) && !selected.contains($0) }
    let peers = Array(peerIds.uniqueElements.prefix(max(limit, existing.count) - unlisted.count)) + unlisted
    data.includePeers.setPeers(include ? peers : data.includePeers.peers.filter { !peers.contains($0) })
    data.excludePeers = include ? data.excludePeers.filter { !peers.contains($0) } : peers
    return data
}

extension SidebarUIEnvironment {
    func pickFolderPeers(_ data: ChatListFilterData, context: any AccountContextProtocol, categories: [ChatListFilterPeerCategories] = [], include: Bool = true, picked: @escaping (@escaping (ChatListFilterData) -> ChatListFilterData) -> Signal<Never, NoError>) {
        let hidden = HiddenChatsContext.context(for: context.account), limit = context.limit(.folderChats), existing = include ? data.includePeers.peers : data.excludePeers
        let shown = existing.filter(hidden.current.allowsActivity(from:)), offered = categories.map(TelegramFilterCategory.init(category:))
        let selected = categories.filter(data.allCategories.contains).map { TelegramFilterCategory(category: $0).id }
        selectPeers(defaultSelectedIds: Set(shown + selected), categories: include && data.isShared ? [] : offered, limit: max(limit - (existing.count - shown.count), 1),
                    limitReachedText: include ? L.chatList.filterIncludeLimitReachedNew(limit) : L.chatList.filterExcludeLimitReachedNew(limit)) { ids in
            picked { data in
                var data = sidebarMenuAddingPeers(data, peerIds: ids.filter { sidebarCategory(for: $0) == nil }, limit: limit, include: include, keepsUnlisted: { !hidden.current.isVisible($0) })
                data.allCategories = data.allCategories.subtracting(.init(categories)).union(.init(ids.compactMap(sidebarCategory(for:))))
                return data
            }
        }
    }
}

func visibleFolders(_ environment: SidebarUIEnvironment, account: Account) -> Signal<(categories: [EnginePeer.Id: ChatListFilterPeerCategories], shown: (ChatListFilter?) -> ChatListFilter?), NoError> {
    combineLatest(environment.communityCategories, HiddenChatsContext.context(for: account).visibility) |> map { categories, visibility in
        (categories, { visibility.isPrivate ? $0 : visibility.apply(to: $0) })
    }
}
