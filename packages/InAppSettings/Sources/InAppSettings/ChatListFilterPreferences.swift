import SwiftSignalKit
import TelegramCore
import Foundation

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
    return combineLatest(queue: Queue(), badges, renderedTotalUnreadCount(accountManager: accountManager, engine: engine), excludedTotal) |> map { badges, total, excludedTotal in
        return ChatListFilterBadges(total: Int(max(total.0 - excludedTotal, 0)), filters: badges.filters)
    }
}

public enum ExcludedPeersHooks {
    public static var excludedPeerIds: ((Account) -> Signal<Set<EnginePeer.Id>, NoError>)?
}

public func excludedPeerIds(account: Account) -> Signal<Set<EnginePeer.Id>, NoError> {
    return ExcludedPeersHooks.excludedPeerIds?(account) ?? .single(Set())
}

public struct ExcludedUnreadCount: Equatable {
    public let count: Int32
    public let isRemovedFromTotal: Bool
    public let tags: EnginePeerSummaryCounterTags
}

private func excludedSummaryTags(_ peer: EngineRawPeer, isContact: Bool) -> EnginePeerSummaryCounterTags {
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

public func excludedUnreadCounts(account: Account, peerIds: Set<EnginePeer.Id>) -> Signal<[ExcludedUnreadCount], NoError> {
    if peerIds.isEmpty {
        return .single([])
    }
    let unreadItems = peerIds.map { EngineRawUnreadMessageCountsItem.peer(id: $0, handleThreads: true) } + [EngineRawUnreadMessageCountsItem.total(nil)]
    let notificationKey: EngineRawPostboxViewKey = .peerNotificationSettings(peerIds: peerIds)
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
                let isRemoved = PeerMuteRules.isMuted(transaction.getPeerNotificationSettings(id: peerId) as? TelegramPeerNotificationSettings, byDefault: !globalSettings.defaultIncludePeer(peer), serverNow: PeerMuteRules.serverNow())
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

func excludingPeers(_ filter: ChatListFilter, _ peerIds: Set<EnginePeer.Id>) -> ChatListFilter {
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
