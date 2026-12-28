import PlatformServices
import FoundationUtils
import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import InAppSettings
import TelegramMedia
import TelegramContext
import FeatureNavigation
import TelegramTheme
import TelegramUtils
import Strings
import ChatHistoryModel
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomNavigation; import LoomUI
import AppAnalytics
import TelegramMediaImages

import LockdownDialogs

let chatListHighlightKeys: [(KeyboardKey, String)] = [
    (.UpArrow, "up"), (.DownArrow, "down"), (.PageUp, "pageUp"), (.PageDown, "pageDown"), (.Home, "home"), (.End, "end")
]

public final class ChatListSession<Context: AccountContextProtocol>: PeerListSession<Context>, ChatListControllerKind {

    private let folderUpdatesDisposable = MetaDisposable()
    private var folderPager: ChatListFolderPager?
    private var folderSwipe = ChatListFolderSwipe()

    public override func selectFilter(_ filter: ChatListFilter) {
        updateFilter { $0.withUpdatedFilter(filter) }
    }

    public func updateFilter(_ f:(FilterData)->FilterData) {

        let previousData = stateValue.with { $0.filterData }
        let data = f(previousData)
        let selectsAnotherFolder = previousData.filter.folderId != data.filter.folderId

        if !ChatListAgentsFolder.isAgents(data.filter), chatListFolderSelectionIsLocked(data, selectsAnotherFolder: selectsAnotherFolder, isPremium: context.isPremium, freeLimit: context.premiumLimits.value(.folders, premium: false)) {
            AppActions.perform(.featureShowPremiumLimit, context, (.folders, nil))
            return
        }

        if selectsAnotherFolder { pendingMove = nil; loomRows?.cancelSelection() }
        let changedPage = selectsAnotherFolder && folderPager?.activate(data.filter) == true
        if selectsAnotherFolder, let loomRows {
            _ = activeLoomPreparation.swap((data.filter.folderId, loomRows.preparation))
        }

        var changedFolder = false
        var changedPolledFolder = false

        changeState { previous in
            var current = f(previous.filterData)
            if previous.filterData.filter.folderId != current.filter.folderId {
                let page = changedPage ? loomRows?.shownPagingSnapshot : nil
                let request: ChatListIndexRequest = switch page?.query.request {
                case let .Index(index, _): .Index(index, nil)
                case let .Initial(count, _): .Initial(count, nil)
                case nil: .Initial(max(Int(context.window.frame.height / ChatListLoomRows.rowHeight) + 3, 12), nil)
                }
                current = current.withUpdatedRequest(request, removeAnimation: false).withUpdatedIsTop(page?.list.hasLater != true)
                changedFolder = true
            }
            if chatListFolderUpdatesPollId(for: previous.filterData.filter) != chatListFolderUpdatesPollId(for: current.filter) {
                changedPolledFolder = true
            }
            previous.filterData = current
        }

        if changedFolder {
            self.loomRows?.closeIdleReveal()
            loomRows?.cancelPendingLoadMore()
            if !changedPage { loomRows?.scrollToTop() }
            self.pane.searchView.change(state: .None,  true)
        }
        if changedPolledFolder {
            if let folderId = chatListFolderUpdatesPollId(for: data.filter) {
                self.folderUpdatesDisposable.set(context.engine.peers.pollChatFolderUpdates(folderId: folderId).start())
            } else {
                self.folderUpdatesDisposable.set(nil)
            }
        }

        page?.barTitle = self.defaultBarTitle
    }

    private let first = Atomic(value:true)
    private let animated = Atomic(value: false)
    private let subscriptions = DisposableSet()
    private let animateGroupNextTransition:Atomic<EngineChatList.Group?> = Atomic(value: nil)

    private let downloadsSummary: DownloadsSummary?

    private let suggestAutoarchiveDisposable = MetaDisposable()

    private var didSuggestAutoarchive: Bool = false

    private var preloadStorySubscriptionsDisposable: Disposable?
    private var preloadStoryResourceDisposables: [MediaId: Disposable] = [:]
    private var lockdownMediaObserver: NSObjectProtocol?

    private let subContext: StarsSubscriptionsContext?

    private(set) var loomRows: ChatListLoomBody?
    private let activeLoomPreparation = Atomic<(folderId: Int32, preparation: ChatListLoomBody.Preparation)?>(value: nil)
    private lazy var rowActions = makeListArguments()
    private var makeLoomItem: ((AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow)?

    override func attach() {
        super.attach()
        #if DEBUG
        NotificationCenter.default.post(name: Notification.Name("LaunchTimeline.mark"), object: "chatList.viewDidLoad")
        #endif

        setupStoryPreloading()
        setupLoomList(arguments: rowActions)
        setupGlobalPeerHighlight()

        let feed = ChatListFeed(context: context, mode: mode, state: stateUpdater,
                                subscriptions: subContext, nextGroup: animateGroupNextTransition)
        let initialSize = self.atomicSize
        let context = self.context
        let scrollUp = self.first
        let animated = self.animated
        let activeLoomPreparation = self.activeLoomPreparation
        let makeLoomItem = self.makeLoomItem!
        let previousLayout = Atomic<SplitViewState>(value: context.layout)
        var scroll: TableScrollState? = nil
        var appliedLoomTopRequest: ChatListIndexRequest?

        let list = feed.entries(for: filterSignal) |> mapToQueue { value, entries, state -> Signal<Void, NoError> in
            let filterData = value.1
            let folderId = filterData.filter.folderId
            guard let active = activeLoomPreparation.with({ $0 }), active.folderId == folderId else { return .complete() }
            let update = value.0
            let transition = resolveChatListScrollTransition(
                ignoreFlags: scrollUp.swap(false),
                layoutUpdated: previousLayout.swap(context.layout) != context.layout,
                requestTimestamp: state.filterData.requestTimestamp,
                now: PlatformClock.now,
                initialAnimated: animated.swap(true),
                updateScroll: update.scroll,
                hasLater: update.list.hasLater,
                isLoading: update.list.isLoading,
                filterRequest: filterData.request,
                currentScroll: &scroll,
                appliedTopRequest: &appliedLoomTopRequest
            )
            let pagingSnapshot = ChatListPagingSnapshot(query: filterData.query, list: update.list)
            active.preparation.prepare(entries.reversed(), width: initialSize.with { $0 }.width, folderId: folderId, pagingSnapshot: pagingSnapshot, animated: transition.animated, scrollToTop: transition.scrollToTop, makeItem: makeLoomItem)
            return .single(Void())
        }

        subscriptions.add((list |> deliverOnMainQueue).start(next: { [weak self] in
            self?.applyPreparedRows()
        }))

        setupFolderPager(feed: feed)
        setupFilterSubscription()
        setupOverlaySubscriptions()
    }

    private func setupStoryPreloading() {
        let preferHighQualityStories: Signal<Bool, NoError> = combineLatest(
            context.sharedContext.baseApplicationSettings |> map(\.highQualityStories) |> distinctUntilChanged,
            context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        ) |> map { setting, peer in setting && (peer?.isPremium ?? false) } |> distinctUntilChanged

        lockdownMediaObserver = NotificationCenter.default.addObserver(forName: LockdownContentPolicy.lockdownChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self, LockdownContentPolicy.restrictsAutomaticMedia(scope: .extended) else { return }
            self.preloadStoryResourceDisposables.values.forEach { $0.dispose() }
            self.preloadStoryResourceDisposables.removeAll()
        }
        preloadStorySubscriptionsDisposable = (context.engine.messages.preloadStorySubscriptions(isHidden: mode.groupId == .archive, preferHighQuality: preferHighQualityStories) |> deliverOnMainQueue).start(next: { [weak self] resources in
            guard let self, !LockdownContentPolicy.restrictsAutomaticMedia(scope: .extended) else { return }
            var validIds = Set<MediaId>()
            for (_, info) in resources.sorted(by: { $0.value.priority < $1.value.priority }) {
                guard let mediaId = info.media.id else { continue }
                validIds.insert(mediaId)
                if self.preloadStoryResourceDisposables[mediaId] == nil {
                    self.preloadStoryResourceDisposables[mediaId] = (AppActions.perform(.featurePreloadStoryMedia, self.context, info) ?? .complete()).startStrict()
                }
            }
            for (id, disposable) in self.preloadStoryResourceDisposables where !validIds.contains(id) {
                disposable.dispose()
                self.preloadStoryResourceDisposables.removeValue(forKey: id)
            }
        })
    }

    private func makeListArguments() -> ChatListRowActions {
        let context = self.context
        let mode = self.mode
        return ChatListRowActions(context: context, openFilterSettings: { filter in
            let editable = if case .filter = filter { !ChatListAgentsFolder.isAgents(filter) } else { false }
            LoomScreens.open(editable ? "settings.folders.folder" : "settings.folders", context: context, native: editable ? ["environment": context, "filter": filter] : ["environment": context])
        }, createTopic: {
            if case let .forum(peerId, _, _) = mode { context.openCreateForumTopic(peerId) }
        }, applySharedFolderUpdates: { [weak self] updates in
            if let filter = self?.filterValue.filter, filter.folderId == updates.folderId {
                LoomScreens.present("folder.sharing", context: context, native: ["content": JoinCloudFolderMode.joinChats(updates: updates, content: updates.chatFolderLinkContents, filter: filter)])
            }
        }, openStory: { initialId, singlePeer, isHidden in
            context.showStories(initialId, isHidden: isHidden, singlePeer: singlePeer)
        })
    }

    private func setupLoomList(arguments: ChatListRowActions) {
        let initialSize = self.atomicSize
        let groupId = self.mode.groupId
        let mode = self.mode
        let makeLoomItem: (AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow = { entry in
            makeChatListEntryItem(entry, arguments: arguments, initialSize: initialSize.with { $0 }, groupId: groupId, listMode: mode)
        }
        self.makeLoomItem = makeLoomItem
        guard let loomRows = ChatListLoomBody(context: context, groupId: groupId, savedMessages: mode.isSavedMessages) else { return }
        activateList(loomRows, filter: filterValue.filter)
        pane.listOverlay = LoomHostedControl(loomRows.screen.view, opacity: true)
        if mode == .plain {
            let pager = ChatListFolderPager(context: context, list: loomRows)
            folderPager = pager
            pager.canPage = { [weak self] location in self?.canPageFolders(at: location) == true }
            pager.select = { [weak self] filter in self?.selectFolderBySwipe(filter) == true }
            pager.activateList = { [weak self] body, filter in self?.activateList(body, filter: filter) }
            pager.onPosition = { [weak self] position, animated in
                self?.loomRows?.closeIdleReveal()
                self?.pane.updateFolderPagingPosition(position, animated: animated)
            }
        }
        pane.forwardLoomListScroll = { [weak self] event in
            guard let view = self?.loomRows?.screen.loomView, let scroll = view.firstScroll() else { return false }
            view.scroll(event, in: scroll)
            return true
        }
        moveListSelection = { [weak self] direction, wraps in self?.moveLoomSelection(direction, wraps: wraps) ?? false }
        pane.onListInsets = { [weak loomRows, weak folderPager] top, bottom, animated in
            if let folderPager {
                folderPager.updateInsets(top: top, bottom: bottom, animated: animated)
            } else {
                loomRows?.setSpace(height: top, animated: animated)
                loomRows?.setBottomInset(bottom)
            }
        }
        pane.updateScrollerInset(animated: false)
    }

    private func setupGlobalPeerHighlight() {
        let previousLocation = Atomic<ChatLocation?>(value: nil)
        subscriptions.add((context.globalPeerHandler.get() |> deliverOnMainQueue).start(next: { [weak self] location in
            if previousLocation.swap(location) != location {
                self?.loomRows?.closeIdleReveal()
            }
            self?.removeHighlightEvents()
            self?.updateHighlightEvents(location != nil)
            if location == nil, self?.window != nil { self?.setHighlightEvents() }
        }))
    }

    private func setupFolderPager(feed: ChatListFeed) {
        guard let folderPager, let makeLoomItem else { return }
        let initialSize = self.atomicSize
        folderPager.loadPreview = { filter, body in
            let height = initialSize.with { $0 }.height
            let request = ChatListIndexRequest.Initial(max(Int(height / ChatListLoomRows.rowHeight) + 3, 12), nil)
            let prepared = feed.entries(for: .single(FilterData(filter: filter, request: request)), preview: true)
            |> mapToQueue { [weak preparation = body.preparation] value, entries, _ -> Signal<Void, NoError> in
                let folderId = filter.folderId
                let snapshot = ChatListPagingSnapshot(query: value.1.query, list: value.0.list)
                preparation?.prepare(entries.reversed(), width: initialSize.with { $0 }.width, folderId: folderId, pagingSnapshot: snapshot, animated: false, makeItem: makeLoomItem)
                return .single(Void())
            }
            return (prepared |> deliverOnMainQueue).start(next: { [weak body] in body?.flush() })
        }
        let pagingState = (stateUpdater |> deliverOnMainQueue) |> map { [weak self] state -> ChatListFolderPager.Folders? in
            guard let self, let data = self.swipeableFolders(in: state) else { return nil }
            let tabs = Array(data.tabs.prefix { filter in
                !chatListFolderSelectionIsLocked(data.withUpdatedFilter(filter), selectsAnotherFolder: filter != data.filter, isPremium: self.context.isPremium, freeLimit: self.context.premiumLimits.value(.folders, premium: false))
            })
            guard tabs.count > 1, tabs.contains(data.filter) else { return nil }
            return ChatListFolderPager.Folders(tabs: tabs, selected: data.filter)
        }
        subscriptions.add((pagingState |> distinctUntilChanged).start(next: { [weak self, weak folderPager] folders in
            guard let self, let folderPager, let loomRows = self.loomRows else { return }
            folderPager.update(folders: folders?.tabs ?? [], selected: folders?.selected)
            let overlay = folderPager.section?.view ?? loomRows.screen.view
            if self.pane.listOverlay?.view !== overlay {
                self.pane.listOverlay = LoomHostedControl(overlay, opacity: true)
            }
        }))
    }

    private func handleRequestMore(direction: ScrollDirection, view: EngineChatList) {
        let (index, isTop) = nextChatListPageRequest(direction: direction, view: view)
        guard let index, filterValue.request != .Index(index, nil) else { return }
        loomRows?.closeIdleReveal()
        _ = animated.swap(false)
        updateFilter { $0.withUpdatedRequest(.Index(index, nil), removeAnimation: true).withUpdatedIsTop(isTop) }
    }

    private func setupFilterSubscription() {
        let filterView = chatListFilterPreferences(engine: context.engine) |> deliverOnMainQueue |> distinctUntilChanged
        let filterBadges = chatListFilterItems(engine: context.engine, accountManager: context.sharedContext.accountManager) |> deliverOnMainQueue |> distinctUntilChanged
        switch mode {
        case let .filter(filterId):
            subscriptions.add(combineLatest(filterView, filterBadges).start(next: { [weak self] filters, badges in
                var shouldBack = false
                self?.updateFilter { current in
                    let updated = filters.list.first { $0.folderId == filterId }
                    if updated == nil { shouldBack = true }
                    return current.withUpdatedFilter(updated).withUpdatedBadges(badges).withUpdatedTabs([])
                }
                if shouldBack { self?.navigationController?.back() }
            }))
        case .folder:
            subscriptions.add(filterView.start(next: { [weak self] filters in
                self?.updateFilter { $0.withUpdatedTabs(filters.list).withUpdatedSidebar(filters.sidebar).withUpdatedShowTags(filters.showTags) }
            }))
        default:
            var first = true
            let hasAgents: Signal<Bool, NoError> = mode == .plain
                ? (.single(false) |> then((AppActions.perform(.chatListAIChats, context, ()) ?? .single([])) |> map { !$0.isEmpty })) |> distinctUntilChanged |> deliverOnMainQueue
                : .single(false)
            subscriptions.add(combineLatest(filterView, filterBadges, hasAgents).start(next: { [weak self] filters, badges, hasAgents in
                let tabs = ChatListAgentsFolder.tabs(filters.list, hasAgents: hasAgents && !filters.sidebar)
                self?.updateFilter { current in
                    let updated = first ? nil : tabs.first { $0.folderId == current.filter.folderId }
                    return current.withUpdatedTabs(tabs).withUpdatedSidebar(filters.sidebar).withUpdatedShowTags(filters.showTags).withUpdatedFilter(updated).withUpdatedBadges(badges)
                }
                first = false
            }))
        }
    }

    private func setupOverlaySubscriptions() {
        if let downloadsSummary {
            let context = self.context
            let openDownloads: () -> Void = { [weak self] in
                self?.makeDownloadSearch()
            }
            subscriptions.add(downloadsSummary.state.start(next: { [weak self] state in
                self?.pane.updateDownloads(state, context: context, open: openDownloads, animated: true)
            }))
            let pendingRemovals = PendingChatRemovals.get(context)
            subscriptions.add((pendingRemovals.toast |> deliverOnMainQueue).start(next: { [weak self, pendingRemovals] toast in
                self?.pane.updateRemovalUndo(toast, context: context, undo: { [weak pendingRemovals] in
                    pendingRemovals?.undo()
                }, animated: true)
            }))
        }
    }

    private func toggleArchive(_ status: ItemHideStatus) {
        updateHiddenItemsState { current in
            var next = current
            let raw = self.commands.decide("archiveStatus", .int(current.archive.rawValue), .int(status.rawValue))
            next.archive = raw.asInt.flatMap(ItemHideStatus.init(rawValue:)) ?? current.archive
            return next
        }
    }

    public func collapseOrExpandArchive() { toggleArchive(.collapsed) }
    public func toggleHideArchive() { toggleArchive(.hidden(true)) }

    public func hidePromoItem(_ peerId: PeerId) {
        updateHiddenItemsState { var next = $0; next.promo.insert(peerId); return next }
        _ = hideAccountPromoInfoChat(account: context.account, peerId: peerId).start()
    }

    public func setAnimateGroupNextTransition(_ groupId: EngineChatList.Group) {
        _ = self.animateGroupNextTransition.swap(groupId)

    }

    public override func listContains(_ id: UIChatListEntryId) -> Bool {
        return loomRows?.has(id) ?? false
    }

    private var pendingMove: (key: String, until: TimeInterval)?

    public override func listChangeSelection(_ id: UIChatListEntryId?) {
        loomRows?.selectNavigationEntry(id)
        if id == nil || pendingMove?.key == loomRows?.selectedKey { pendingMove = nil }
    }

    static func selectsBeforeOpen(_ item: ChatListRow) -> Bool {
        item is HTMLDemoChatListRowItem || item.stableId == AnyHashable(UIChatListEntryId.auction)
    }

    private func prepareLoomSelection(_ key: String, item: ChatListRow, in loomRows: ChatListLoomBody, moveUntil: TimeInterval? = nil) {
        guard !context.bindings.rootNavigation().asksWhenReplaced else { return }
        pendingMove = nil
        if Self.selectsBeforeOpen(item) {
            loomRows.select(key)
        } else if item is ChatListRowItem {
            pendingMove = moveUntil.map { (key, $0) }
            loomRows.cancelSelection()
        }
    }

    private func openLoomRow(_ key: String) {
        guard let loomRows, let makeLoomItem, let item = loomRows.item(for: key, makeItem: makeLoomItem),
              selectionWillChange(item: item, byClick: true) else { return }
        let isNew = loomRows.selectedKey != key
        prepareLoomSelection(key, item: item, in: loomRows)
        selectionDidChange(row: -1, item: item, isNew: isNew)
    }

    private func moveLoomSelection(_ direction: Int, wraps: Bool) -> Bool {
        guard let loomRows, let makeLoomItem else {
            return false
        }
        let rows = loomRows.order.filter { loomRows.isChatRow($0) }
        let now = PlatformClock.now
        let selection = ChatListKeyboardSelection.move(
            rows: rows, selected: pendingMove.flatMap { $0.until > now ? $0.key : nil } ?? loomRows.selectedKey, direction: direction, wraps: wraps,
            in: loomRows.screen.loomView, topInset: pane.navigationHeight
        ) { key -> (item: ChatListRow, isNew: Bool)? in
            guard let item = loomRows.item(for: key, makeItem: makeLoomItem), selectionWillChange(item: item, byClick: false) else {
                return nil
            }
            let isNew = loomRows.selectedKey != key
            prepareLoomSelection(key, item: item, in: loomRows, moveUntil: now + 1)
            return (item, isNew)
        }
        if let selection {
            selectionDidChange(row: -1, item: selection.item, isNew: selection.isNew)
        }
        return true
    }

    private let loomMenuDisposable = MetaDisposable()

    private func dropOnLoomRow(_ key: String, files: [String], pasteboard: String) {
        guard !LoomModals.blocksContent(in: context.window), let loomRows, let makeLoomItem, let item = loomRows.item(for: key, makeItem: makeLoomItem) as? ChatListRowItem,
              let peer = item.peer, peer.canSendAnyMessage(threadData: item.mode.threadData), let chatLocation = item.chatLocation else { return }
        let context = self.context
        let board = Platform.current.pasteboard(named: pasteboard)
        if let tiff = board.data(forType: .tiff) {
            _ = (putToTemp(imageData: tiff) |> deliverOnMainQueue).start(next: { path in
                context.openChat(chatLocation, action: .files(list: [path], behavior: .automatic))
            })
        } else {
            context.openChat(chatLocation, action: .files(list: files, behavior: .automatic))
        }
    }

    private func menuOptions(_ rows: ChatListLoomBody, view: LoomView, key: String, event: PlatformInputEvent, peers: [Peer] = []) -> LoomMenuOptions {
        var options = LoomMenuOptions(event: event, anchor: view.popoverAnchor(id: key))
        options.style = LoomMenuDocument.style(presentation.colors)
        ChatListRowLoomMenu.configureMedia(in: &options, for: peers, context: context)
        options.onShow = { [weak rows] in rows?.setContextMenuRow(key, visible: true) }
        options.onClose = { [weak rows] in rows?.setContextMenuRow(key, visible: false) }
        return options
    }

    private func showLoomRowMenu(_ key: String, event: PlatformInputEvent?) {
        guard let loomRows, let makeLoomItem, let item = loomRows.item(for: key, makeItem: makeLoomItem), let event = event ?? Platform.current.input.currentEvent else {
            return
        }
        if let row = item as? ChatListRowItem, !row.hasCustomMenu {
            loomMenuDisposable.set((row.loomMenu() |> deliverOnMainQueue |> take(1)).start(next: { [weak self, weak loomRows] menu in
                guard let self, let loomRows, let menu, let loomView = loomRows.screen.loomView else { return }
                let options = self.menuOptions(loomRows, view: loomView, key: key, event: event)
                loomRows.rowMenu.present(menu, in: loomView, options: options) { record in
                    _ = loomRows.screen.handle("rowMenu", [record, .string(key)])
                }
            }))
            return
        }
        if case let .birthdays(birthdays)? = loomRows.entries[key]?.entry, !birthdays.isEmpty, let view = loomRows.screen.loomView {
            loomMenuDisposable.set(nil)
            let peers = birthdays.map { $0.peer._asPeer() }
            let menu = ChatListRowMenu.birthdays(peers, accountId: context.peerId) { [weak self] id in
                guard let context = self?.context else { return }
                confirmLockdownChatNavigation(context: context, peerId: id) {
                    if let controller = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(id.toInt64())), "additional": .bool(true)]) as? LoomScreenController {
                        context.bindings.rootNavigation().push(controller)
                    }
                }
            }
            let options = menuOptions(loomRows, view: view, key: key, event: event, peers: peers)
            loomRows.rowMenu.present(menu, in: view, options: options) { _ = loomRows.screen.handle("rowMenuItems", [$0]) }
            return
        }
        let menus = item.menuItems()
        loomMenuDisposable.set((menus |> deliverOnMainQueue |> take(1)).start(next: { [weak self, weak loomRows] items in
            guard let self, let loomRows, let loomView = loomRows.screen.loomView else { return }
            let options = self.menuOptions(loomRows, view: loomView, key: key, event: event)
            loomRows.rowMenu.present(items, in: loomView, options: options) { records in
                _ = loomRows.screen.handle("rowMenuItems", [records])
            }
        }))
    }

    private func activateList(_ loomRows: ChatListLoomBody, filter: ChatListFilter) {
        if let previous = self.loomRows, previous !== loomRows {
            previous.cancelPendingLoadMore()
            previous.closeIdleReveal()
            previous.onAutohide = nil
            previous.onScrollEvent = nil
            previous.onScrolled = nil
            previous.onScrolledAway = nil
            previous.onLiveScrollEnd = nil
            previous.onLoadMore = nil
            previous.onMissedPage = nil
            previous.makeItem = nil
            loomRows.copyNavigationSelection(from: previous)
        }

        self.loomRows = loomRows
        self.storyRevealBody = loomRows
        loomRows.rowActions = rowActions
        loomRows.makeItem = makeLoomItem
        _ = activeLoomPreparation.swap((filter.folderId, loomRows.preparation))
        loomRows.screen.loomView?.allowsRevealDirection = { [weak self] direction in
            guard let self, self.context.layout != .minimisize else { return false }
            return direction < 0 || self.mode.isPlain && self.mode.groupId != .archive && !self.mode.isForum
        }
        loomRows.onOpen = { [weak self] in self?.openLoomRow($0) }
        loomRows.onMenu = { [weak self] in self?.showLoomRowMenu($0, event: $1) }
        loomRows.onReorder = { [weak self, weak loomRows] moved, reference, down in
            guard let self, let loomRows else { return nil }
            if case let .forum(peerId, _, _) = self.mode {
                let threads = loomRows.pinnedKeys.compactMap { key -> Int64? in
                    guard let entry = loomRows.pinnedEntry(for: key),
                          case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = entry,
                          item.threadData != nil, case let .forum(id) = item.id else { return nil }
                    return id
                }
                _ = self.first.swap(true)
                return .topics(peer: peerId.toInt64(), threads: threads)
            }
            guard let entry = loomRows.pinnedEntry(for: moved) else { return nil }
            let anchor = loomRows.pinnedEntry(for: reference)?.index.messageIndex.id.peerId.toInt64()
            let folder: Int32? = if case let .filter(id, _, _, _) = self.filterValue.filter { id } else { nil }
            _ = self.first.swap(true)
            return .chat(folder: folder, archived: self.mode.groupId == .archive, peer: entry.index.messageIndex.id.peerId.toInt64(), anchor: anchor, after: down)
        }
        loomRows.onAutohide = { [weak self] autohide, hidden in
            self?.updateHiddenItemsState { current in
                var current = current
                if autohide.archive {
                    current.archive = .hidden(hidden)
                } else {
                    current.generalTopic = .hidden(hidden)
                }
                return current
            }
        }
        loomRows.onDrop = { [weak self] in self?.dropOnLoomRow($0, files: $1, pasteboard: $2) }
        loomRows.onScrollEvent = { [weak self] in self?.processScroll($0) ?? false }
        loomRows.onScrolled = { [weak self] in self?.processScroll() }
        loomRows.onScrolledAway = { [weak self] in self?.pane.scrolledAway = $0 }
        loomRows.onLiveScrollEnd = { [weak self] in self?.storyRevealDidEndLiveScroll() }
        loomRows.onMissedPage = { [weak self] missed, shown in
            guard let self, self.filterValue.query == missed else { return }
            self.updateFilter { $0.withUpdatedRequest(shown.request, removeAnimation: true) }
        }
        loomRows.onLoadMore = { [weak self] direction in
            guard let self,
                  let snapshot = self.loomRows?.shownPagingSnapshot,
                  snapshot.query == self.filterValue.query else {
                return
            }
            self.handleRequestMore(direction: direction, view: snapshot.list)
        }
    }

    private func applyPreparedRows() {
        loomRows?.flush()
        readyOnce()
        guard let loomRows, page?.isOnScreen == true else { return }
        let snapshot = loomRows.shownPagingSnapshot
        if let snapshot, !snapshot.list.isLoading, !snapshot.list.hasLater, !filterValue.isTop, snapshot.query == filterValue.query {
            updateFilter { $0.withUpdatedIsTop(true) }
        }
        let preloads = switch mode { case .plain, .folder: snapshot?.list.hasLater == false; default: false }
        context.account.viewTracker.chatListPreloadItems.set(.single(preloads ? Set(loomRows.preload) : []) |> delay(0.2, queue: prepareQueue))
    }

    public override func updateSwipingState(_ state: LoomSwipeTracker, controller: LoomScreenHost, isPrevious: Bool) {
        super.updateSwipingState(state, controller: controller, isPrevious: isPrevious)
        guard isPrevious, controller.stake.keepLeft > 0, let loomRows else {
            return
        }
        switch state.phase {
        case .began, .changed:
            loomRows.setHideProgress(getSwipeProgress() ?? 0, settle: false)
        case .committed:
            loomRows.setHideProgress(1, settle: true)
        case .cancelled:
            loomRows.setHideProgress(0, settle: true)
        }
    }

    public override func scrollup(force: Bool = false) {
        let later = loomRows?.shownPagingSnapshot?.list.hasLater
        switch commands.decide("scrollUp", .string(mode.shellMode), .bool(force), .bool(hasSearchSection),
                               .bool(loomRows?.isAtTop ?? true), later.map(Value.bool) ?? .null).text {
        case "scroll" where later != true: loomRows?.scrollToTop()
        case "cancel":
            changeState {
                $0.clearSearchTags()
                $0.searchState = .None
            }
            pane.searchView.change(state: .None, true)
        case "back": navigationController?.back()
        case "scroll", "reload":
            _ = first.swap(true)
            updateFilter { $0.withUpdatedRequest(.Initial(50, .up(true)), removeAnimation: true).withUpdatedIsTop(true) }
        case "stories":
            if !revealStoriesState(), filterValue.filter != .allChats { updateFilter { $0.withUpdatedFilter(nil) } }
            updateFilter { $0.withUpdatedIsTop(true) }
        case "top":
            loomRows?.scrollToTop()
            updateFilter { $0.withUpdatedIsTop(true) }
        default: break
        }
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        subContext?.load(force: true)

        self.suggestAutoarchiveDisposable.set(combineLatest(queue: .mainQueue(), context.sharedContext.isPasscodeLocked, context.isKeyWindow, context.engine.notices.getServerProvidedSuggestions()).start(next: { [weak self] locked, isKeyWindow, values in
                guard let strongSelf = self, let navigation = strongSelf.navigationController,
                      !strongSelf.didSuggestAutoarchive, values.contains(.autoarchivePopular),
                      isKeyWindow, navigation.stack.count <= 1, !locked else { return }
                strongSelf.didSuggestAutoarchive = true

                let context = strongSelf.context
                _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.autoarchivePopular.id).startStandalone()

                LoomAppUI.ask(L.alert.hideNewChatsText, title: L.alert.hideNewChatsHeader, ok: L.alert.hideNewChatsOK, cancel: L.alert.hideNewChatsCancel, for: context.window) { answer in
                    if answer.ok { context.openLink("tg://settings/privacy") }
                }

            }))

        if loomRows != nil {
            context.window.set(.scroll, with: self, priority: .high) { [weak self] event in
                self?.handleChatListWheel(event) == true ? .invoked : .rejected
            }
        }

        if context.bindings.rootNavigation().stack.count == 1 {
            setHighlightEvents()
        }
    }

    private func swipeableFolders(in state: PeerListState) -> FilterData? {
        commands.configure(state, swiping: false)
        return commands.panels["paging"] ? state.filterData : nil
    }

    private func canPageFolders(at location: NSPoint) -> Bool {
        guard let pager = pane.listOverlay?.view else { return false }
        let point = pager.convert(location, from: nil)
        guard let state, self.swipeableFolders(in: state) != nil, !context.window.inLiveSwiping,
              !context.window.hasSheet, !LoomModals.has(in: context.window), !LoomPopovers.has(in: context.window), !LoomMenuPresenter.isShown,
              pager.bounds.contains(point), folderSwipe.startsInCenter(x: point.x, bounds: pager.bounds),
              let hit = window?.host(at: location), hit === pager || hit.isWithin(pager) else { return false }
        return !sequence(first: hit, next: \.parentHost).contains { ($0 as? LoomHorizontalScrollConsumer)?.consumesHorizontalScroll(atWindowPoint: location) == true }
    }

    private func handleChatListWheel(_ event: PlatformInputEvent) -> Bool {
        guard let loomView = loomRows?.screen.loomView else { return false }
        var point: CGPoint?
        var startsInCenter = false
        if event.scrollPhase == .began || event.scrollPhase == .mayBegin {
            let location = event.locationInWindow
            if let hit = window?.host(at: location), hit === loomView || hit.isWithin(loomView) {
                point = loomView.convert(location, from: nil)
            }
            if event.scrollPhase == .began, event.hasPreciseScrollingDeltas, folderPager != nil {
                startsInCenter = canPageFolders(at: location)
            }
        }
        if folderSwipe.consumesUnpagedScroll(phase: event.scrollPhase, momentum: event.momentumScrollPhase, dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, startsInCenter: startsInCenter) {
            _ = processScroll(event)
            return true
        }
        return loomView.handlesReveal(event, at: point)
    }

    private func selectFolderBySwipe(_ folder: ChatListFilter) -> Bool {
        guard let state, let folders = self.swipeableFolders(in: state), folders.tabs.contains(folder) else { return false }
        Analytics.shared.send(AnalyticsEvents.chatListFolderSelect(folderKind: folder == .allChats ? .allChats : .custom, via: .swipe))
        selectFilter(folder)
        return filterValue.filter == folder
    }

    private func setHighlightEvents() {
        removeHighlightEvents()
        guard loomRows != nil, let makeLoomItem else { return }
        for (key, name) in chatListHighlightKeys {
            context.window.set(key, nil, with: self, priority: .low) { [weak self] event in
                guard let self, let rows = self.loomRows, let view = rows.screen.loomView else { return .rejected }
                guard event.modifiers.isDisjoint(with: [.option, .command, .control, .shift]),
                      !self.context.window.hasTextResponder, !LoomModals.has(in: self.context.window),
                      !self.hasSearchSection, view.window != nil, !view.isHiddenOrHasHiddenAncestor else { return .rejected }
                let page = key == .PageUp || key == .PageDown ? rows.visiblePage(in: view) : 0
                guard let step = self.commands.decide("highlightStep", .string(name), .int(rows.order.count), .int(page), .bool(rows.highlightedKey != nil), .bool(view.firstScroll()?.scrollOffset.y ?? 0 <= 0)).asInt else { return .rejected }
                rows.moveHighlight(step, in: view) { id in
                    guard let item = rows.item(for: id, makeItem: makeLoomItem) else { return false }
                    return self.selectionWillChange(item: item, byClick: false)
                }
                return .invoked
            }
        }
    }

    private func removeHighlightEvents() {
        loomRows?.highlight(nil)
        for (key, _) in chatListHighlightKeys { context.window.remove(key, nil, of: self) }
    }

    private func openShortcut(_ index: Int) {
        guard let rows = loomRows else { return }
        let keys = rows.order
        let leading = keys.prefix { !rows.isChatRow($0) || rows.isHiddenRow($0) }.count
        guard let i = commands.decide("shortcut", .int(index), .int(leading)).asInt, keys.indices.contains(i) else { return }
        if !rows.consumeShortcutForReveal(on: keys[i]) {
            openLoomRow(keys[i])
            if let view = rows.screen.loomView { ChatListKeyboardSelection.reveal(keys[i], in: view, topInset: pane.navigationHeight) }
        }
    }

    public func openChat(_ index: Int, force: Bool = false) {
        if commands.decide("directShortcut", .string(mode.shellMode), .bool(force)).isTruthy {
            openShortcut(index)
            return
        }
        _ = (chatListFilterPreferences(engine: context.engine) |> deliverOnMainQueue |> take(1)).start(next: { [weak self] filters in
            guard let self else { return }
            guard !filters.isEmpty, filters.list.indices.contains(index) else { self.openShortcut(index); return }
            let filter = filters.list[index]
            let reselected = self.filterValue.filter.folderId == filter.folderId
            if !reselected {
                Analytics.shared.send(AnalyticsEvents.chatListFolderSelect(folderKind: filter == .allChats ? .allChats : .custom, via: .shortcut))
            }
            self.context.mainShell?.selectChatFilter(filter.folderId)
            if reselected { self.scrollup(force: true) }
        })
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        folderSwipe = ChatListFolderSwipe()

        loomRows?.screen.loomView?.closeReveal()

        suggestAutoarchiveDisposable.set(nil)
    }


    deinit {
        subscriptions.dispose()
        loomMenuDisposable.dispose()
        suggestAutoarchiveDisposable.dispose()
        folderUpdatesDisposable.dispose()
        preloadStorySubscriptionsDisposable?.dispose()
        if let lockdownMediaObserver {
            NotificationCenter.default.removeObserver(lockdownMediaObserver)
        }
        preloadStoryResourceDisposables.values.forEach { $0.dispose() }
    }

    private var defaultBarTitle: String {
        commands.decide("navigationTitle", .string(mode.shellMode), .string(filterValue.filter.title), .string(localizedString("Telegram.ChatListController"))).text
    }

    private func returnKeyAction() -> KeyHandlerResult {
        if let loomRows, let key = loomRows.highlightedKey, commands.decide("returnList", .bool(context.window.hasTextResponder)).isTruthy {
            openLoomRow(key)
            return .invoked
        }
        return .rejected
    }

    public override func escapeKeyAction() -> KeyHandlerResult {
        if loomRows?.cancelSelection() == true { return .invoked }
        switch commands.decide("escapeList", .string(mode.shellMode), .bool(navigationController != nil),
                               .bool(filterValue.isFirst), .bool(loomRows?.highlightedKey != nil), .bool(context.layout == .minimisize)).text {
        case "back": navigationController?.back()
        case "first":
            Analytics.shared.send(AnalyticsEvents.chatListFolderSelect(folderKind: (filterValue.tabs.first ?? .allChats) == .allChats ? .allChats : .custom, via: .shortcut))
            updateFilter { $0.withUpdatedFilter(nil) }
        case "clear": loomRows?.highlight(nil)
        default: return super.escapeKeyAction()
        }
        return .invoked
    }

    public init(_ context: Context, modal:Bool = false, mode: PeerListMode = .plain) {

        subContext = mode == .plain ? context.engine.payments.peerStarsSubscriptionsContext(starsContext: nil, missingBalance: true) : nil
        switch mode {
        case .folder, .plain, .filter:
            downloadsSummary = DownloadsSummary(accountFetchManager(for: context) as! FetchManagerImpl, context: context)
        case .forum, .savedMessagesChats, .community:
            downloadsSummary = nil
        }
        super.init(context, followGlobal: !modal, mode: mode, searchOptions: [.messages, .chats])

    }

    override func configure(_ page: LoomScreenController) {
        page.hostedReturn = { [weak self] in self?.returnKeyAction() ?? .rejected }
        page.hostedSwipeAllowed = { [weak self] in self?.supportSwipes ?? false }
        page.barTitle = defaultBarTitle
        switch mode {
        case .plain, .filter, .folder(.root): page.analyticsScreen = .chatList
        case .folder(.archive): page.analyticsScreen = .chatListArchive
        case .forum: page.analyticsScreen = .chatForumTopics
        case .savedMessagesChats: page.analyticsScreen = .chatSavedChats
        case .community: break
        }
    }

    private func selectionWillChange(item: ChatListRow, byClick: Bool) -> Bool {
        guard let item = item as? ChatListRowItem else {
            return item.stableId != AnyHashable(UIChatListEntryId.systemDeprecated) && item.stableId != AnyHashable(UIChatListEntryId.suspicious)
        }
        let key = ChatListLoomRows.key(item.entryId)
        let reselect: () -> Void = { [weak self] in self?.openLoomRow(key) }
        if (context.bindings.rootNavigation().controller as? LoomScreenController)?.asksBeforeLeaving(isReplaced: false, then: reselect) == true { return false }

        if let peer = item.peer, peer.isCommunity {
            if byClick, let controller = LoomScreens.controller("chatlist.community", context: context, state: ["communityId": .string(String(peer.id.toInt64()))]) as? LoomScreenHost {
                loomRows?.pulseFocus(key)
                if navigationController?.controller !== page { navigationController?.back(animated: false) }
                navigationController?.push(controller)
            }
            return false
        }
        if item.groupId != .root {
            if byClick {
                loomRows?.pulseFocus(key)
                open(with: item.entryId)
            }
            return false
        }
        if item.isForum || (item.peerId == context.peerId && item.displayAsTopics) {
            guard byClick else { return true }
            if !item.isForum { loomRows?.pulseFocus(key) }
            open(with: item.entryId, openAsTopics: item.displayAsTopics)
            return false
        }
        if let peerId = item.peerId, (AppActions.perform(.featureExternalContext, context, peerId) ?? nil) != nil {
            open(with: item.entryId, openAsTopics: item.displayAsTopics)
            return false
        }
        return true
    }

    private func selectionDidChange(row: Int, item: ChatListRow, isNew: Bool) {
        let instant = row == -1 && loomRows != nil
        guard let item = item as? ChatListRowItem else { return }
        if !isNew, !(item.isForum && !item.isTopic), AppActions.perform(.chatHandleReselect, context, instant) == true { return }
        context.updateGlobalPeer()
        let action: ChatInitialAction? = if case let .ad(info) = item.pinnedType { .ad(info.promoInfo.content) } else { nil }
        open(with: item.entryId, initialAction: action, openAsTopics: item.displayAsTopics, instantSelection: instant)
    }

    private var supportSwipes: Bool {
        guard let window = self.window else {
            return false
        }
        let point = window.pointerLocation
        guard let view = page?.view else { return false }
        let hitTestView = view.hitTest(view.convert(point, from: nil))
        return !LoomSwipeTracker.isConsumed(at: point, startingAt: hitTestView, parent: \.superview)
    }

}
