import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramUtils
import HiddenChats

private struct FocusBaseline: Equatable {
    let pins: [PeerId]
    let groups: [EngineChatList.GroupItem]
    let extras: [EngineChatList.AdditionalItem]
    let hasChats: Bool
}

private extension TelegramEngine {
    func focusScope(group: PeerGroupId, filter: ChatListFilter?) -> Signal<ChatListFocusScope, NoError> {
        guard group != .root || (filter?.data?.excludeArchived == true && filter?.data?.includePeers.peers.isEmpty == false) else {
            return .single(.root(archivePeerIds: nil))
        }
        return account.postbox.tailChatListView(groupId: Namespaces.PeerGroup.archive, count: Int(Int32.max) / 2,
                                                summaryComponents: ChatListEntrySummaryComponents(counterKinds: []))
        |> map { view, _ -> ChatListFocusScope in
            let ids = Set(view.entries.compactMap { entry -> PeerId? in
                guard case let .MessageEntry(data) = entry else { return nil }
                return data.renderedPeer.peerId
            })
            return group == .root ? .root(archivePeerIds: ids) : .archive(peerIds: ids)
        } |> distinctUntilChanged
    }

    func focusBaseline(_ view: ChatListViewUpdate, group: PeerGroupId, folder: Bool, selection: ChatListFocusSelection) -> Signal<FocusBaseline, NoError> {
        let hasChats = !view.list.isLoading && !view.list.items.isEmpty
        if folder { return .single(FocusBaseline(pins: [], groups: [], extras: [], hasChats: hasChats)) }
        let groups = view.list.groupItems.map { EngineChatList.GroupItem(id: $0.id, topMessage: nil, items: [], unreadCount: $0.unreadCount) }
        let extras = view.list.additionalItems.filter {
            selection.includes(peerId: $0.item.renderedPeer.peerId.toInt64())
        }
        return peers.getPinnedItemIds(location: .group(group)) |> map { pinned in
            let pins = pinned.compactMap { item -> PeerId? in
                guard case let .peer(id) = item else { return nil }
                return id
            }
            return FocusBaseline(pins: pins, groups: groups, extras: extras, hasChats: hasChats)
        }
    }
}

func focusHidesFolder(_ list: EngineChatList, hadChats: Bool) -> Bool {
    hadChats && list.items.isEmpty && !list.isLoading && !list.hasEarlier && !list.hasLater
}

func focusFilteredChatListView(location: ChatListControllerLocation, request: ChatListIndexRequest, filter: ChatListFilter?,
                               account: Account, visibility: HiddenChatsVisibility?, archive: Signal<HiddenChatsArchiveState, NoError>,
                               selection: ChatListFocusSelection?) -> Signal<(ChatListViewUpdate, Bool), NoError> {
    let effectiveFilter = visibility?.apply(to: filter) ?? filter
    let archiveState = Promise(initializeOnFirstAccess: archive)
    func visible(_ source: Signal<ChatListViewUpdate, NoError>) -> Signal<ChatListViewUpdate, NoError> {
        guard let visibility else { return source }
        return combineLatest(source, archiveState.get()) |> map { update, state in
            var update = update
            update.list = visibility.apply(to: update.list, archive: state)
            return update
        }
    }
    guard let selection, case let .chatList(group) = location else {
        return visible(chatListViewForLocation(chatListLocation: location, location: request, filter: effectiveFilter, account: account))
        |> map { ($0, false) }
    }
    let engine = TelegramEngine(account: account)
    let folder = effectiveFilter?.data != nil
    let baseline = visible(chatListViewForLocation(chatListLocation: location, location: .Initial(folder ? 1 : 50, nil), filter: effectiveFilter, account: account))
    |> mapToSignal { engine.focusBaseline($0, group: group, folder: folder, selection: selection) }
    |> distinctUntilChanged
    let support = Promise(initializeOnFirstAccess: baseline)
    let pins = support.get() |> map { $0.pins } |> distinctUntilChanged
    return combineLatest(pins, engine.focusScope(group: group, filter: effectiveFilter))
    |> mapToSignal { pinned, scope -> Signal<(ChatListViewUpdate, Bool), NoError> in
        let query = chatListViewForLocation(chatListLocation: .chatList(groupId: .root), location: request,
                                             filter: effectiveFilter, account: account, predicateTransform: {
            focusChatListPredicate($0, selection: selection, pinnedPeerIds: pinned, scope: scope)
        })
        return combineLatest(visible(query), support.get()) |> map { update, baseline in
            let list = update.list
            let items = list.items.filter { focusAllowsChatListPeer($0.renderedPeer.peerId, selection: selection, scope: scope) }
            var result = update
            result.list = EngineChatList(items: items, groupItems: baseline.groups, additionalItems: baseline.extras,
                                         hasEarlier: list.hasEarlier, hasLater: list.hasLater, isLoading: list.isLoading)
            let hidden = folder && visibility?.isPrivate != true && focusHidesFolder(result.list, hadChats: baseline.hasChats)
            return (result, hidden)
        }
    }
}
