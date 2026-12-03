import Postbox
import SwiftSignalKit
import TelegramCore
import Postbox
import Cocoa


public extension ChatListFilter {
   

    var isFullfilled: Bool {
        switch self {
        case .allChats:
            return true
        case let .filter(_, _, _, data):
            return data.categories == .all && data.includePeers.peers.isEmpty && data.excludePeers.isEmpty && !data.excludeMuted && !data.excludeRead && data.excludeArchived
        }
    }
    var isEmpty: Bool {
        switch self {
        case .allChats:
            return false
        case let .filter(_, _, _, data):
            return data.categories.isEmpty && data.includePeers.peers.isEmpty && data.excludePeers.isEmpty && !data.excludeMuted && !data.excludeRead
        }
    }
   
    
    static func new(excludeIds: [Int32]) -> ChatListFilter {
        var id:Int32! = nil
        while id == nil {
            let tempId = abs(Int32(bitPattern: arc4random())) % 255
            if tempId != 0 && tempId != 1 && !excludeIds.contains(tempId) {
                id = tempId
            }
        }
        return .filter(id: id, title: .init(text: "", entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))
    }
}




public struct ChatListFoldersSettings: Codable {
    
    public let sidebar: Bool
    public let interacted: Bool
    public static var defaultValue: ChatListFoldersSettings {
        return ChatListFoldersSettings(sidebar: false, interacted: false)
    }
    
    public init(sidebar: Bool, interacted: Bool) {
        self.sidebar = sidebar
        self.interacted = interacted
    }
    
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.sidebar = try container.decode(Int32.self, forKey: "t") == 1
        self.interacted = try container.decodeIfPresent(Int32.self, forKey: "i") == 1
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(Int32(self.sidebar ? 1 : 0), forKey: "t")
        try container.encode(Int32(self.interacted ? 1 : 0), forKey: "i")
    }
    
    public func withUpdatedSidebar(_ sidebar: Bool) -> ChatListFoldersSettings {
        return ChatListFoldersSettings(sidebar: sidebar, interacted: self.interacted)
    }
    public func withUpdatedSidebarInteracted(_ interacted: Bool) -> ChatListFoldersSettings {
        return ChatListFoldersSettings(sidebar: self.sidebar, interacted: interacted)
    }
}



public func chatListFolderSettings(_ postbox: Postbox) -> Signal<ChatListFoldersSettings, NoError> {
    return postbox.preferencesView(keys:  [ApplicationSpecificPreferencesKeys.chatListSettings]) |> map { view in
        return view.values[ApplicationSpecificPreferencesKeys.chatListSettings]?.get(ChatListFoldersSettings.self) ?? ChatListFoldersSettings.defaultValue
    }
}

public func updateChatListFolderSettings(_ postbox: Postbox, _ f: @escaping(ChatListFoldersSettings) -> ChatListFoldersSettings) -> Signal<Never, NoError> {
    return postbox.transaction { transaction in
        transaction.updatePreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatListSettings, { entry in
            let current = entry?.get(ChatListFoldersSettings.self) ?? ChatListFoldersSettings.defaultValue
            let updated = f(current)
            return PreferencesEntry(updated)
        })
    } |> ignoreValues
}



public struct ChatListFolders : Equatable {
    public let list: [ChatListFilter]
    public let sidebar: Bool
    public let showTags: Bool
    public init(list: [ChatListFilter], sidebar: Bool, showTags: Bool) {
        self.list = list
        self.sidebar = sidebar
        self.showTags = showTags
    }
    
    public var isEmpty: Bool {
        return list.isEmpty || (list.count == 1 && list[0] == .allChats)
    }
}

public func chatListFilterPreferences(engine: TelegramEngine) -> Signal<ChatListFolders, NoError> {
    let showTags = engine.data.subscribe(TelegramEngine.EngineData.Item.ChatList.FiltersDisplayTags())

    return combineLatest(engine.peers.updatedChatListFilters(), chatListFolderSettings(engine.account.postbox), showTags) |> map {
        return ChatListFolders(list: $0, sidebar: $1.sidebar, showTags: $2)
    }
}

public struct ChatListFilterBadge : Equatable {
    public let filter: ChatListFilter
    public let count: Int
    public let hasUnmutedUnread: Bool
}
public struct ChatListFilterBadges : Equatable {
    public let total:Int
    public let filters:[ChatListFilterBadge]
    public init(total: Int, filters: [ChatListFilterBadge]) {
        self.total = total
        self.filters = filters
    }
    public func count(for filter: ChatListFilter?) -> ChatListFilterBadge? {
        return filters.first(where: { $0.filter.id == filter?.id })
    }
}

private final class SharedChatListFilterItemsContext {
    weak var account: Account?
    let value = ValuePromise<ChatListFilterBadges>(ignoreRepeated: false)
    let disposable = MetaDisposable()
    var subscribers: Int = 0
    init(account: Account) {
        self.account = account
    }
}

private let sharedChatListFilterItemsQueue = Queue(name: "SharedChatListFilterItems")
private var sharedChatListFilterItemsContexts: [AccountRecordId: SharedChatListFilterItemsContext] = [:]

public func chatListFilterItems(engine: TelegramEngine, accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<ChatListFilterBadges, NoError> {
    let account = engine.account
    let accountId = account.id
    return Signal { subscriber in
        let disposable = MetaDisposable()
        var acquired: SharedChatListFilterItemsContext?
        sharedChatListFilterItemsQueue.async {
            let context: SharedChatListFilterItemsContext
            if let current = sharedChatListFilterItemsContexts[accountId], current.account === account {
                context = current
            } else {
                context = SharedChatListFilterItemsContext(account: account)
                sharedChatListFilterItemsContexts[accountId] = context
                context.disposable.set(makeChatListFilterItems(engine: engine, accountManager: accountManager).start(next: { [weak context] value in
                    context?.value.set(value)
                }))
            }
            context.subscribers += 1
            acquired = context
            disposable.set(context.value.get().start(next: { value in
                subscriber.putNext(value)
            }))
        }
        return ActionDisposable {
            disposable.dispose()
            sharedChatListFilterItemsQueue.async {
                guard let context = acquired else {
                    return
                }
                acquired = nil
                context.subscribers -= 1
                if context.subscribers == 0 {
                    context.disposable.dispose()
                    if sharedChatListFilterItemsContexts[accountId] === context {
                        sharedChatListFilterItemsContexts.removeValue(forKey: accountId)
                    }
                }
            }
        }
    }
}

private func makeChatListFilterItems(engine: TelegramEngine, accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<ChatListFilterBadges, NoError> {
    
    let settings = appNotificationSettings(accountManager: accountManager) |> distinctUntilChanged(isEqual: { lhs, rhs in
        return lhs.badgeEnabled == rhs.badgeEnabled
    })
    let excluded = excludedPeerIds(account: engine.account) |> distinctUntilChanged
    let badges = combineLatest(engine.peers.updatedChatListFilters(), settings, excluded)
        |> mapToSignal { filters, inAppSettings, excluded -> Signal<(Int, [(ChatListFilter, Int, Bool)]), NoError> in
            
            if !inAppSettings.badgeEnabled {
                return .single((0, []))
            }
            
            return chatListFilterBadgeCounts(engine: engine, filters: excluded.isEmpty ? filters : filters.map { excludingPeers($0, excluded) })
        } |> map { value -> ChatListFilterBadges in
            return ChatListFilterBadges(total: value.0, filters: value.1.map { ChatListFilterBadge(filter: $0.0, count: max(0, $0.1), hasUnmutedUnread: $0.2) })
        }
    let excludedTotal = combineLatest(excluded |> mapToSignal { excludedUnreadCounts(account: engine.account, peerIds: $0) }, appNotificationSettings(accountManager: accountManager)) |> map { counts, inAppSettings in
        return excludedUnreadValue(counts, inAppSettings: inAppSettings)
    }
    return combineLatest(queue: Queue(), badges, renderedTotalUnreadCount(accountManager: accountManager, postbox: engine.account.postbox), excludedTotal) |> map { badges, total, excludedTotal in
        return ChatListFilterBadges(total: Int(max(total.0 - excludedTotal, 0)), filters: badges.filters)
    }
}

public enum ExcludedPeersHooks {
    public static var excludedPeerIds: ((Account) -> Signal<Set<PeerId>, NoError>)?
}

public func excludedPeerIds(account: Account) -> Signal<Set<PeerId>, NoError> {
    return ExcludedPeersHooks.excludedPeerIds?(account) ?? .single(Set())
}

public struct ExcludedUnreadCount: Equatable {
    public let count: Int32
    public let isRemovedFromTotal: Bool
    public let tags: PeerSummaryCounterTags
}

private func excludedSummaryTags(_ peer: Peer, isContact: Bool) -> PeerSummaryCounterTags {
    if let user = peer as? TelegramUser {
        if user.botInfo != nil {
            return .bot
        }
        return isContact ? .contact : .nonContact
    } else if peer is TelegramGroup {
        return .group
    } else if peer is TelegramSecretChat {
        return isContact ? .contact : .nonContact
    } else if let channel = peer as? TelegramChannel {
        switch channel.info {
        case .broadcast:
            return .channel
        case .group:
            return .group
        }
    }
    return .nonContact
}

public func excludedUnreadCounts(account: Account, peerIds: Set<PeerId>) -> Signal<[ExcludedUnreadCount], NoError> {
    if peerIds.isEmpty {
        return .single([])
    }
    let unreadItems = peerIds.map { UnreadMessageCountsItem.peer(id: $0, handleThreads: true) } + [UnreadMessageCountsItem.total(nil)]
    let notificationKey: PostboxViewKey = .peerNotificationSettings(peerIds: peerIds)
    return combineLatest(account.postbox.unreadMessageCountsView(items: unreadItems), account.postbox.combinedView(keys: [notificationKey]))
    |> mapToSignal { unread, _ -> Signal<[ExcludedUnreadCount], NoError> in
        return account.postbox.transaction { transaction -> [ExcludedUnreadCount] in
            let globalSettings = transaction.getGlobalNotificationSettings()
            return peerIds.compactMap { peerId -> ExcludedUnreadCount? in
                let messageCount = unread.count(for: .peer(id: peerId, handleThreads: true)) ?? 0
                let markedUnread = transaction.getCombinedPeerReadState(peerId)?.markedUnread ?? false
                let count = max(messageCount, markedUnread ? 1 : 0)
                guard count > 0 else {
                    return nil
                }
                guard let (groupId, _) = transaction.getPeerChatListIndex(peerId), groupId == .root else {
                    return nil
                }
                guard let peer = transaction.getPeer(peerId) else {
                    return nil
                }
                let contactPeerId = (peer as? TelegramSecretChat)?.regularPeerId ?? peerId
                let tags = excludedSummaryTags(peer, isContact: transaction.isPeerContact(peerId: contactPeerId))
                let isRemoved = resolvedIsRemovedFromTotalUnreadCount(globalSettings: globalSettings, peer: peer, peerSettings: transaction.getPeerNotificationSettings(id: peerId))
                return ExcludedUnreadCount(count: count, isRemovedFromTotal: isRemoved, tags: tags)
            }
        }
    }
    |> distinctUntilChanged
}

public func excludedUnreadValue(_ counts: [ExcludedUnreadCount], inAppSettings: InAppNotificationSettings) -> Int32 {
    var value: Int32 = 0
    for item in counts {
        if !item.tags.isEmpty && inAppSettings.totalUnreadCountIncludeTags.intersection(item.tags).isEmpty {
            continue
        }
        let removable: Bool
        switch inAppSettings.totalUnreadCountDisplayStyle {
        case .raw:
            removable = true
        case .filtered:
            removable = !item.isRemovedFromTotal
        }
        if removable {
            switch inAppSettings.totalUnreadCountDisplayCategory {
            case .chats:
                value += 1
            case .messages:
                value += item.count
            }
        }
    }
    return value
}

public func excludingPeers(_ filter: ChatListFilter, _ peerIds: Set<PeerId>) -> ChatListFilter {
    guard !peerIds.isEmpty, case let .filter(id, title, emoticon, data) = filter else {
        return filter
    }
    var updated = data
    var includePeers = updated.includePeers
    for peerId in includePeers.pinnedPeers where peerIds.contains(peerId) {
        includePeers.removePinnedPeer(peerId)
    }
    includePeers.setPeers(includePeers.peers.filter { !peerIds.contains($0) })
    updated.includePeers = includePeers
    let alreadyExcluded = Set(updated.excludePeers)
    updated.excludePeers.append(contentsOf: peerIds.filter { !alreadyExcluded.contains($0) }.sorted())
    return .filter(id: id, title: title, emoticon: emoticon, data: updated)
}
