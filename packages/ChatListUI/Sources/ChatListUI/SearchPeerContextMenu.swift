import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import FeatureNavigation
import InputDataUI
import InAppSettings
import LoomCore

struct SearchPeerMenuState {
    let canOpenProfile: Bool, canManageChat: Bool, canPin: Bool, isMuted: Bool, isPinned: Bool
}

struct SearchPeerFolderState {
    let groupId: PeerGroupId?
    let isMuted: Bool, isUnread: Bool, isContact: Bool, hasUnreadMention: Bool
    let communityCategories: [PeerId: ChatListFilterPeerCategories]

    var pinGroupId: PeerGroupId { groupId ?? .root }
}

enum SearchPeerFolderUpdate: Equatable {
    case updated(ChatListFilterData)
    case includeLimitReached, excludeLimitReached, folderWouldBeEmpty, unchanged
}

extension ChatListFilter {
    var titlePrefixFileId: Int64? {
        for entity in entities where entity.range.lowerBound == 0 && !entity.range.isEmpty && entity.range.upperBound <= title.utf16.count {
            if case let .CustomEmoji(_, id) = entity.type { return id }
        }
        return nil
    }
}

func menuFolderPreferences(_ engine: TelegramEngine) -> Signal<(list: [ChatListFilter], showTags: Bool, files: [Int64: TelegramMediaFile]), NoError> {
    chatListFilterPreferences(engine: engine) |> mapToSignal { folders in
        let ids = folders.list.compactMap(\.titlePrefixFileId)
        return engine.stickers.resolveInlineStickersLocal(fileIds: ids) |> map { (folders.list, folders.showTags, $0) }
    }
}

func searchPeerFolderContains(_ filter: ChatListFilter, peer: Peer, state: SearchPeerFolderState) -> Bool {
    guard let predicate = chatListFilterPredicate(for: filter, communityCategories: state.communityCategories) else { return false }
    if predicate.pinnedPeerIds.contains(peer.id) { return true }
    guard state.groupId != nil || predicate.includePeerIds.contains(peer.id) else { return false }
    return predicate.includes(peer: peer, groupId: state.pinGroupId, isRemovedFromTotalUnreadCount: state.isMuted, isUnread: state.isUnread, isContact: state.isContact, messageCounterResult: state.hasUnreadMention)
}

func searchPeerFolderUpdate(_ filter: ChatListFilter, peer: Peer, state: SearchPeerFolderState, limit: Int) -> SearchPeerFolderUpdate {
    guard var data = filter.data else { return .unchanged }
    if searchPeerFolderContains(filter, peer: peer, state: state) {
        _ = data.includePeers.removePeer(peer.id)
        if !data.isShared, searchPeerFolderContains(filter.withUpdatedData(data), peer: peer, state: state) {
            guard data.excludePeers.contains(peer.id) || data.excludePeers.count < limit else { return .excludeLimitReached }
            _ = data.addExcludePeer(peerId: peer.id)
        }
    } else {
        data.excludePeers.removeAll(where: { $0 == peer.id })
        if !searchPeerFolderContains(filter.withUpdatedData(data), peer: peer, state: state) {
            guard data.includePeers.peers.contains(peer.id) || data.includePeers.peers.count < limit else { return .includeLimitReached }
            _ = data.addIncludePeer(peerId: peer.id)
        }
    }
    return .updated(data)
}

struct SearchPeerContextMenuSnapshot {
    let peer: Peer
    let state: SearchPeerMenuState
    let notificationPeerId: PeerId
    let folders: SearchPeerFolderState
}

func toggleTopicPinned(context: any AccountContextProtocol, peerId: PeerId, threadId: Int64) {
    _ = (context.engine.peers.toggleForumChannelTopicPinned(id: peerId, threadId: threadId) |> deliverOnMainQueue).start(error: { error in
        switch error {
        case let .limitReached(count):
            LoomAppUI.info(L.chatList.contextPinErrorTopics(count), for: context.window)
        default:
            LoomAppUI.info(L.unscoped.unknownError, for: context.window)
        }
    })
}

func searchPeerOpenProfileAction(adPeer: AdPeer?, markAdAction: @escaping (Data, Bool, Bool) -> Void, openProfile: @escaping () -> Void) -> () -> Void {
    return {
        if let adPeer { markAdAction(adPeer.opaqueId, false, false) }
        openProfile()
    }
}

func searchPeerNotificationPeerId(_ peer: Peer) -> PeerId {
    return peer.notificationSettingsPeerId ?? peer.id
}

func searchPeerFolderStateSignal(peerId: PeerId, fallbackPeer: Peer?, context: any AccountContextProtocol) -> Signal<(Peer, SearchPeerFolderState)?, NoError> {
    let categories: Signal<[PeerId: ChatListFilterPeerCategories], NoError> = fallbackPeer is TelegramCommunity ? (communityFilterCategories(account: context.account) |> take(1)) : .single([:])
    return combineLatest(context.engine.data.get(TelegramEngine.EngineData.Item.Messages.PeerReadCounters(id: peerId)), categories)
    |> mapToSignal { readCounters, communityCategories in
        context.engine.searchPeerFolderState(peerId, fallbackPeer: fallbackPeer, readCounters: readCounters, communityCategories: communityCategories, timestamp: context.timestamp)
    }
}

func searchPeerFolderChoices(context: any AccountContextProtocol, peer: Peer) -> Signal<[PeerFolderChoice], NoError> {
    let snapshot = searchPeerFolderStateSignal(peerId: peer.id, fallbackPeer: peer, context: context)
    return combineLatest(snapshot, chatListFilterPreferences(engine: context.engine)) |> take(1) |> map { current, filters in
        guard let (peer, state) = current else { return [] }
        return filters.list.compactMap { filter -> PeerFolderChoice? in
            guard case let .filter(id, _, _, data) = filter else { return nil }
            let included = searchPeerFolderContains(filter, peer: peer, state: state)
            return (filter.title, included, !included || !data.categories.isEmpty || data.includePeers.peers.count > 1, {
                applySearchPeerFolderClickUpdate(context: context, filterId: id, isIncluded: included, stateSignal: snapshot)
            })
        }
    }
}

func applySearchPeerFolderClickUpdate(context: any AccountContextProtocol, filterId: Int32, isIncluded: Bool, stateSignal: Signal<(Peer, SearchPeerFolderState)?, NoError>) {
    let limit = context.isPremium ? context.premiumLimits.dialog_filters_chats_limit_premium : context.premiumLimits.dialog_filters_chats_limit_default
    _ = (stateSignal |> mapToSignal { current -> Signal<SearchPeerFolderUpdate, NoError> in
        guard let (freshPeer, freshState) = current else { return .single(.unchanged) }
        return updateChatListFolder(context: context, filterId: { filterId }) { filter in
            searchPeerFolderClickUpdate(filter, peer: freshPeer, state: freshState, isIncluded: isIncluded, limit: limit)
        }
    } |> deliverOnMainQueue).start(next: { result in
        switch result {
        case .includeLimitReached:
            if context.isPremium {
                LoomAppUI.info(L.chatList.filterIncludeLimitReached, for: context.window)
            } else {
                AppActions.perform(.featureShowPremiumLimit, context, (.chatInFolders, nil))
            }
        case .excludeLimitReached:
            LoomAppUI.info(L.chatList.filterExcludeLimitReachedNew(limit), for: context.window)
        case .folderWouldBeEmpty:
            LoomAppUI.info(L.chatList.filterErrorEmpty, for: context.window)
        case .updated, .unchanged:
            break
        }
    })
}

func searchPeerContextMenuSnapshot(peer: Peer, context: any AccountContextProtocol, canPin: Bool) -> Signal<SearchPeerContextMenuSnapshot, NoError> {
    let peerId = peer.id
    let categories: Signal<[PeerId: ChatListFilterPeerCategories], NoError> = peer is TelegramCommunity ? (communityFilterCategories(account: context.account) |> take(1)) : .single([:])
    return combineLatest(context.engine.data.get(TelegramEngine.EngineData.Item.Messages.PeerReadCounters(id: peerId)), categories)
    |> mapToSignal { readCounters, communityCategories in
        context.engine.searchPeerMenuSnapshot(peer, canPin: canPin, readCounters: readCounters, communityCategories: communityCategories, timestamp: context.timestamp)
    }
}

struct SearchPeerMenuRemoval {
    let kind: String
    let perform: () -> Void
}

func searchPeerMenu(peer: Peer, context: any AccountContextProtocol, target: SearchControllerTarget? = nil, canPin: Bool = false, remove: SearchPeerMenuRemoval? = nil, adPeer: AdPeer? = nil, openInWindow: (() -> Void)? = nil) -> Signal<ChatListRowMenu?, NoError> {
    if case let .savedMessages(savedPeerId)? = target {
        let threadId = peer.id.toInt64()
        return context.engine.searchSavedThreadIsPinned(savedPeerId, threadId: threadId) |> map { isPinned -> ChatListRowMenu? in
            let record: [String: Value] = [
                "kind": .string("savedPeer"),
                "profile": .bool(peer.id != context.peerId),
                "user": .bool(peer is TelegramUser),
                "pinned": .bool(isPinned),
            ]
            return ChatListRowMenu(record: .record(LoomRecord(record)), perform: { id in
                switch ChatListRowMenu.action(id) {
                case "profile":
                    AppActions.perform(.chatListPushPeerInfo, context, (context.bindings.rootNavigation(), peer.id))
                case "pin":
                    toggleTopicPinned(context: context, peerId: savedPeerId, threadId: threadId)
                default:
                    break
                }
            })
        }
    }
    let peerId = peer.id
    let snapshotSignal = searchPeerContextMenuSnapshot(peer: peer, context: context, canPin: canPin)
    let readFacts = searchPeerReadFacts(context: context, peerId: peerId, target: target ?? .common(.root))
    return combineLatest(snapshotSignal, menuFolderPreferences(context.engine), readFacts)
    |> take(1)
    |> map { snapshot, filters, readFacts -> ChatListRowMenu? in
        let peer = snapshot.peer
        let state = snapshot.state
        let notificationPeerId = snapshot.notificationPeerId
        let storePeer = context.engine.storeSearchPeer(peer) |> map { _ in Void() } |> deliverOnMainQueue
        let freshFolderState = storePeer |> mapToSignal { _ in snapshotSignal } |> map { ($0.peer, $0.folders) as (Peer, SearchPeerFolderState)? }
        let openProfile = searchPeerOpenProfileAction(adPeer: adPeer, markAdAction: context.engine.messages.markAdAction, openProfile: {
            _ = storePeer.start(completed: {
                AppActions.perform(.chatListPushPeerInfo, context, (context.bindings.rootNavigation(), peer.id))
            })
        })
        let folderFilters = peerId.namespace == Namespaces.Peer.SecretChat ? [] : filters.list
        var record: [String: Value] = readFacts
        record["kind"] = .string("searchPeer")
        record["openInWindow"] = .bool(openInWindow != nil)
        record["profile"] = .bool(state.canOpenProfile)
        record["user"] = .bool(peer is TelegramUser)
        record["manage"] = .bool(state.canManageChat)
        record["muted"] = .bool(state.isMuted)
        record["canPin"] = .bool(state.canPin)
        record["pinned"] = .bool(state.isPinned)
        record["remove"] = remove.map { .string($0.kind) } ?? .null
        record["folders"] = .list(ChatListRowMenu.folderRecords(folderFilters, peer: peer, state: snapshot.folders, styled: false, showTags: filters.showTags, files: filters.files))
        return ChatListRowMenu(record: .record(LoomRecord(record)), perform: { id in
            switch ChatListRowMenu.action(id) {
            case "openInWindow":
                openInWindow?()
            case "profile":
                openProfile()
            case "read":
                ChatListRowItem.markAsRead(context: context, peerId: peerId)
            case "unread":
                ChatListRowItem.markAsUnread(context: context, peerId: peerId)
            case "mute":
                ChatListRowItem.toggleMuted(context: context, peerId: notificationPeerId, isMuted: state.isMuted, threadId: nil, threadData: nil)
            case "muteFor":
                guard let interval = ChatListRowMenu.argument(id)?.asInt else { return }
                _ = context.engine.peers.updatePeerMuteSetting(peerId: notificationPeerId, threadId: nil, muteInterval: Int32(clamping: interval)).start()
            case "muteUntil":
                AppActions.perform(.featureSelectDate, context, (context.window, nil, nil, .date(title: L.chatList.muteUntilTitle, doneTitle: L.chatList.muteUntilOK), nil, { date, _ in
                    let interval = Int32(clamping: Int64(max(0, date.timeIntervalSince1970 - Date().timeIntervalSince1970)))
                    _ = context.engine.peers.updatePeerMuteSetting(peerId: notificationPeerId, threadId: nil, muteInterval: interval).start()
                }, nil, nil))
            case "pin":
                _ = (storePeer |> mapToSignal { _ in snapshotSignal } |> deliverOnMainQueue).start(next: { current in
                    ChatListRowItem.togglePinned(context: context, peerId: peerId, mode: .chat, filter: .allChats, associatedGroupId: EngineChatList.Group(current.folders.pinGroupId))
                })
            case "folder":
                guard let filterId = ChatListRowMenu.argument(id)?.asInt,
                      let folder = folderFilters.first(where: { $0.folderSharingId == filterId }) else { return }
                let isIncluded = searchPeerFolderContains(folder, peer: peer, state: snapshot.folders)
                applySearchPeerFolderClickUpdate(context: context, filterId: Int32(clamping: filterId), isIncluded: isIncluded, stateSignal: freshFolderState)
            case "remove":
                remove?.perform()
            default:
                break
            }
        })
    }
}

func searchPeerFolderClickUpdate(_ filter: ChatListFilter, peer: Peer, state: SearchPeerFolderState, isIncluded: Bool, limit: Int) -> SearchPeerFolderUpdate {
    guard searchPeerFolderContains(filter, peer: peer, state: state) == isIncluded else { return .unchanged }
    let update = searchPeerFolderUpdate(filter, peer: peer, state: state, limit: limit)
    if case let .updated(data) = update, data.categories.isEmpty, data.includePeers.peers.isEmpty {
        return .folderWouldBeEmpty
    }
    return update
}

func updateChatListFolder(context: any AccountContextProtocol, filterId: @escaping () -> Int32, canUpdate: @escaping () -> Bool = { true }, update: @escaping (ChatListFilter) -> SearchPeerFolderUpdate) -> Signal<SearchPeerFolderUpdate, NoError> {
    let result = Atomic<SearchPeerFolderUpdate>(value: .unchanged)
    return context.engine.peers.updateChatListFiltersInteractively { filters in
        guard canUpdate(),
              let index = filters.firstIndex(where: { $0.folderSharingId == filterId() }) else { return filters }
        let change = update(filters[index])
        _ = result.swap(change)
        guard case let .updated(data) = change else { return filters }
        var filters = filters
        filters[index] = filters[index].withUpdatedData(data)
        return filters
    } |> map { _ in result.with { $0 } }
}
