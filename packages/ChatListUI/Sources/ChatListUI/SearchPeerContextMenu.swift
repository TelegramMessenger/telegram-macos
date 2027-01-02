import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import PlatformServices
import FeatureNavigation
import InputDataUI
import InAppSettings
import LoomApp

struct SearchPeerFolderState {
    let groupId: EnginePeerGroupId?
    let isMuted: Bool, isUnread: Bool, isContact: Bool
    let hasUnreadMention: Bool?
    let communityCategories: [EnginePeer.Id: ChatListFilterPeerCategories]

    var pinGroupId: EnginePeerGroupId { groupId ?? .root }
    var listed: SearchPeerFolderState {
        .init(groupId: .root, isMuted: false, isUnread: true, isContact: isContact, hasUnreadMention: hasUnreadMention, communityCategories: communityCategories)
    }

    func contains(_ peer: EngineRawPeer, in filter: ChatListFilter) -> Bool {
        if filter.data?.includePeers.pinnedPeers.contains(peer.id) == true { return true }
        guard let predicate = chatListFilterPredicate(for: filter, communityCategories: communityCategories),
              groupId != nil || predicate.includePeerIds.contains(peer.id) else { return false }
        return predicate.includes(peer: peer, groupId: pinGroupId, isRemovedFromTotalUnreadCount: isMuted, isUnread: isUnread, isContact: isContact, messageCounterResult: hasUnreadMention)
    }
}

enum SearchPeerFolderUpdate: Equatable {
    case updated(ChatListFilterData)
    case includeLimitReached, excludeLimitReached, folderWouldBeEmpty, unchanged
}

extension ChatListFilter {
    func titleEmoji(context: any AccountContextProtocol, files: [Int64: TelegramMediaFile] = [:], artwork: inout [EmojiFrameRegistration]) -> (entities: Value, template: String?) {
        var template: String?
        let marks: [Value] = entities.compactMap { entity in
            guard case let .CustomEmoji(_, id) = entity.type, entity.range.lowerBound >= 0, !entity.range.isEmpty,
                  let frame = EmojiFrames.register(fileId: id, file: files[id], context: context) else { return nil }
            artwork.append(frame)
            let source = frame.source(.loop, still: !enableAnimations || context.isLite(.emoji) || Platform.current.accessibility.reduceMotion) + ":rate=30:tint"
            if entity.range.lowerBound == 0, let file = files[id], file.isCustomTemplateEmoji && file.isAnimatedSticker { template = source }
            return ["offset": .int(entity.range.lowerBound), "length": .int(entity.range.count), "type": "customEmoji", "fileId": .string(source)]
        }
        return (.list(marks), template)
    }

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

func searchPeerFolderUpdate(_ filter: ChatListFilter, peer: EnginePeer, state: SearchPeerFolderState, limit: Int) -> SearchPeerFolderUpdate {
    guard var data = filter.data else { return .unchanged }
    if state.contains(peer._asPeer(), in: filter) {
        _ = data.includePeers.removePeer(peer.id)
        if !data.isShared, state.contains(peer._asPeer(), in: filter.withUpdatedData(data)) {
            guard data.excludePeers.contains(peer.id) || data.excludePeers.count < limit else { return .excludeLimitReached }
            _ = data.addExcludePeer(peerId: peer.id)
        }
    } else {
        data.excludePeers.removeAll(where: { $0 == peer.id })
        if !state.contains(peer._asPeer(), in: filter.withUpdatedData(data)) {
            guard data.includePeers.peers.contains(peer.id) || data.includePeers.peers.count < limit else { return .includeLimitReached }
            _ = data.addIncludePeer(peerId: peer.id)
        }
    }
    return .updated(data)
}

struct SearchPeerContextMenuSnapshot {
    let peer: EnginePeer
    let hasChatIndex: Bool
    let notificationPeerId: EnginePeer.Id
    let folders: SearchPeerFolderState
}

func toggleTopicPinned(context: any AccountContextProtocol, peerId: EnginePeer.Id, threadId: Int64, shownPinned: Bool) {
    let pinned = context.engine.searchSavedThreadIsPinned(peerId, threadId: threadId) |> castError(SetForumChannelTopicPinnedError.self)
    let toggle = pinned |> mapToSignal { $0 == shownPinned ? context.engine.peers.toggleForumChannelTopicPinned(id: peerId, threadId: threadId) : .complete() }
    _ = (toggle |> deliverOnMainQueue).start(error: { error in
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

func searchPeerNotificationPeerId(_ peer: EnginePeer) -> EnginePeer.Id {
    return peer._asPeer().notificationSettingsPeerId ?? peer.id
}

func searchPeerFolderStateSignal(peerId: EnginePeer.Id, fallbackPeer: EnginePeer?, context: any AccountContextProtocol) -> Signal<SearchPeerContextMenuSnapshot?, NoError> {
    let categories: Signal<[EnginePeer.Id: ChatListFilterPeerCategories], NoError> = fallbackPeer?._asPeer() is TelegramCommunity ? (communityFilterCategories(account: context.account) |> take(1)) : .single([:])
    return combineLatest(context.engine.data.get(TelegramEngine.EngineData.Item.Messages.PeerReadCounters(id: peerId)), categories)
    |> mapToSignal { readCounters, communityCategories in
        context.engine.searchPeerFolderFacts(peerId, fallbackPeer: fallbackPeer, readCounters: readCounters, communityCategories: communityCategories, timestamp: context.timestamp)
    }
}

func searchPeerFolderChoices(context: any AccountContextProtocol, peer: EnginePeer) -> Signal<[PeerFolderChoice], NoError> {
    let snapshot = searchPeerFolderStateSignal(peerId: peer.id, fallbackPeer: peer, context: context)
    return combineLatest(snapshot, chatListFilterPreferences(engine: context.engine)) |> take(1) |> map { current, filters in
        guard let current else { return [] }
        return filters.list.compactMap { filter -> PeerFolderChoice? in
            guard case let .filter(id, _, _, data) = filter else { return nil }
            let included = current.folders.contains(current.peer._asPeer(), in: filter)
            return (filter.title, included, !included || !data.categories.isEmpty || data.includePeers.peers.count > 1, {
                applySearchPeerFolderClickUpdate(context: context, filterId: id, isIncluded: included, stateSignal: snapshot)
            })
        }
    }
}

func applySearchPeerFolderClickUpdate(context: any AccountContextProtocol, filterId: Int32, isIncluded: Bool, listed: Bool = false, stateSignal: Signal<SearchPeerContextMenuSnapshot?, NoError>) {
    let limit = context.limit(.folderChats)
    _ = (stateSignal |> mapToSignal { current -> Signal<SearchPeerFolderUpdate, NoError> in
        guard let current else { return .single(.unchanged) }
        return updateChatListFolder(context: context, filterId: { filterId }) { filter in
            searchPeerFolderClickUpdate(filter, peer: current.peer, state: listed ? current.folders.listed : current.folders, isIncluded: isIncluded, limit: limit)
        }
    } |> deliverOnMainQueue).start(next: { result in
        switch result {
        case .includeLimitReached:
            AppActions.perform(.featureShowPremiumLimit, context, (.chatInFolders, nil))
        case .excludeLimitReached:
            LoomAppUI.info(L.chatList.filterExcludeLimitReachedNew(limit), for: context.window)
        case .folderWouldBeEmpty:
            LoomAppUI.info(L.chatList.filterErrorEmpty, for: context.window)
        case .updated, .unchanged:
            break
        }
    })
}

enum SearchPeerMenuRemoval: String {
    case recent
    case popular
}

func searchPeerMenu(peer: EnginePeer, context: any AccountContextProtocol, target: SearchControllerTarget? = nil, canPin: Bool = false, remove: SearchPeerMenuRemoval? = nil, adPeer: AdPeer? = nil, openInWindow: (() -> Void)? = nil) -> Signal<ChatListRowMenu?, NoError> {
    if case let .savedMessages(savedPeerId)? = target {
        let threadId = peer.id.toInt64()
        return context.engine.searchSavedThreadIsPinned(savedPeerId, threadId: threadId) |> map { isPinned -> ChatListRowMenu? in
            let record: [String: Value] = [
                "kind": .string("savedPeer"),
                "profile": .bool(peer.id != context.peerId),
                "user": .bool(peer._asPeer() is TelegramUser),
                "pinned": .bool(isPinned),
                "direct": .bool(savedPeerId != context.peerId),
            ]
            return ChatListRowMenu(record: .record(LoomRecord(record)), perform: { id in
                switch ChatListRowMenu.action(id) {
                case "profile":
                    context.openProfile(peer.id)
                case "pin":
                    toggleTopicPinned(context: context, peerId: savedPeerId, threadId: threadId, shownPinned: isPinned)
                default:
                    break
                }
            })
        }
    }
    let peerId = peer.id
    let readFacts = searchPeerReadFacts(context: context, peerId: peerId)
    if remove == .popular, peerId == context.peerId {
        return readFacts |> map { facts -> ChatListRowMenu? in
            var record = facts
            record["kind"] = .string("read")
            return ChatListRowMenu(record: .record(LoomRecord(record)), perform: { id in
                ChatListRowItem.setUnread(ChatListRowMenu.action(id) == "unread", context: context, peerIds: [peerId])
            })
        }
    }
    let snapshotSignal = searchPeerFolderStateSignal(peerId: peerId, fallbackPeer: peer, context: context)
    let menuState = snapshotSignal |> mapToSignal { snapshot -> Signal<(SearchPeerContextMenuSnapshot, Bool), NoError> in
        guard let snapshot else { return .complete() }
        guard canPin else { return .single((snapshot, false)) }
        return context.engine.peers.getPinnedItemIds(location: .group(snapshot.folders.pinGroupId))
        |> map { (snapshot, $0.contains(.peer(peerId))) }
    }
    return combineLatest(menuState, menuFolderPreferences(context.engine), readFacts)
    |> take(1)
    |> map { menuState, filters, readFacts -> ChatListRowMenu? in
        let (snapshot, isPinned) = menuState
        let peer = snapshot.peer
        let notificationPeerId = snapshot.notificationPeerId
        let storePeer = context.engine.storeSearchPeer(peer._asPeer()) |> map { _ in Void() } |> deliverOnMainQueue
        let freshFolderState = storePeer |> mapToSignal { _ in snapshotSignal }
        let openProfile = searchPeerOpenProfileAction(adPeer: adPeer, markAdAction: context.engine.messages.markAdAction, openProfile: {
            _ = storePeer.start(completed: {
                context.openProfile(peer.id)
            })
        })
        let folderFilters = peerId.namespace == Namespaces.Peer.SecretChat ? [] : filters.list
        var record: [String: Value] = readFacts
        record["kind"] = .string("searchPeer")
        record["openInWindow"] = .bool(openInWindow != nil)
        record["own"] = .bool(peerId == context.peerId)
        record["user"] = .bool(peer._asPeer() is TelegramUser)
        record["hasChatIndex"] = .bool(snapshot.hasChatIndex)
        record["muted"] = .bool(snapshot.folders.isMuted)
        record["canPin"] = .bool(canPin)
        record["pinned"] = .bool(isPinned)
        record["remove"] = remove.map { .string($0.rawValue) } ?? .null
        var artwork: [EmojiFrameRegistration] = []
        record["folders"] = .list(ChatListRowMenu.folderRecords(folderFilters, peer: peer, state: snapshot.folders, styled: false, showTags: filters.showTags, files: filters.files, context: context, artwork: &artwork))
        return ChatListRowMenu(record: .record(LoomRecord(record)), perform: { id in
            switch ChatListRowMenu.action(id) {
            case "openInWindow":
                openInWindow?()
            case "profile":
                openProfile()
            case let action where action == "read" || action == "unread":
                ChatListRowItem.setUnread(action == "unread", context: context, peerIds: [peerId])
            case "mute":
                ChatListRowItem.toggleMuted(context: context, peerId: notificationPeerId, isMuted: snapshot.folders.isMuted, threadId: nil)
            case "muteFor", "muteUntil":
                ChatListRowMenu.mute(id, context: context, peerId: notificationPeerId, threadId: nil)
            case "pin":
                _ = (freshFolderState |> deliverOnMainQueue).start(next: { current in
                    guard let current else { return }
                    ChatListRowItem.togglePinned(context: context, peerId: peerId, shownPinned: isPinned, mode: .chat, filter: .allChats, associatedGroupId: EngineChatList.Group(current.folders.pinGroupId))
                })
            case "folder":
                guard let filterId = ChatListRowMenu.argument(id)?.asInt,
                      let folder = folderFilters.first(where: { $0.folderId == filterId }) else { return }
                let isIncluded = snapshot.folders.contains(peer._asPeer(), in: folder)
                applySearchPeerFolderClickUpdate(context: context, filterId: Int32(clamping: filterId), isIncluded: isIncluded, stateSignal: freshFolderState)
            case "remove":
                switch remove {
                case .popular: _ = context.engine.peers.removeRecentPeer(peerId: peerId).start()
                case .recent: _ = context.engine.peers.removeRecentlySearchedPeer(peerId: peerId).start()
                case nil: break
                }
            default:
                break
            }
        }, artwork: artwork)
    }
}

func searchPeerFolderClickUpdate(_ filter: ChatListFilter, peer: EnginePeer, state: SearchPeerFolderState, isIncluded: Bool, limit: Int) -> SearchPeerFolderUpdate {
    guard state.contains(peer._asPeer(), in: filter) == isIncluded else { return .unchanged }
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
              let index = filters.firstIndex(where: { $0.folderId == filterId() }) else { return filters }
        let change = update(filters[index])
        _ = result.swap(change)
        guard case let .updated(data) = change else { return filters }
        var filters = filters
        filters[index] = filters[index].withUpdatedData(data)
        return filters
    } |> map { _ in result.with { $0 } }
}
