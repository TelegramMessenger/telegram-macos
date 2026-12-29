import PlatformServices; import Foundation
import FoundationUtils
import TelegramCore
import SwiftSignalKit
import InAppSettings
import TelegramMedia
import TelegramContext
import TelegramTheme
import TelegramUtils
import HiddenChats
import FeatureNavigation
import HTMLBubbles
import InputDataUI
import ChatHistoryModel
import ChatModeTypes
import AppAnalytics; import Strings
import LoomCore
import LoomUI

extension StoryRevealModel {
    var interfaceState: StoryListChatListRowItem.InterfaceState {
        switch self.presentation {
        case .revealed:
            return .revealed
        case .concealed:
            return .concealed
        case let .moving(fraction, opening, tracking):
            return .progress(fraction, opening ? .concealed : .revealed, tracking)
        }
    }
}

typealias PeerListSelectionKey = (key: KeyboardKey, modifiers: PlatformModifierFlags, direction: Int, wraps: Bool, priority: HandlerPriority)

func peerListSelectionKeys(searchesPeople: Bool) -> [PeerListSelectionKey] {
    var keys: [PeerListSelectionKey] = [(.UpArrow, .option, -1, true, .medium), (.DownArrow, .option, 1, true, .medium),
                                              (.Tab, .control, 1, false, .modal), (.Tab, [.control, .shift], -1, false, .modal)]
    #if !os(macOS)
    keys += [(.PageUp, .command, -1, true, .medium), (.PageDown, .command, 1, true, .medium)]
    #endif
    if searchesPeople { keys += [(.UpArrow, [], -1, false, .supreme), (.DownArrow, [], 1, false, .supreme), (.Return, [], 0, false, .supreme)] }
    return keys
}

public class PeerListSession<Context: AccountContextProtocol> {
    public let context: Context
    public let pane = PeerListPane()
    public private(set) weak var page: LoomScreenController?
    public var navigationController: LoomNavigationHost? { page?.navigationController }
    var window: PlatformWindow? { page?.window }
    var frame: NSRect { pane.frame }
    private var containerContentInsets: NSEdgeInsets { page?.containerContentInsets ?? NSEdgeInsets() }
    private func isLoaded() -> Bool { page?.isLoaded() == true }
    private var attached = false
    private var statusPopover: LoomPopoverHandle?
    private var atomicFrame = Atomic(value: NSSize.zero)
    var atomicSize: Atomic<NSSize> { page?.atomicSize ?? atomicFrame }

    public static func binding(_ controller: LoomScreenHost?) -> PeerListSession<Context>? {
        (controller as? LoomScreenController)?.hostObject("chatlist.pane")
    }

    public func makePage() -> LoomScreenHost {
        if let page { return page }
        let options = commands.decide("navigationOptions", .string(mode.shellMode), .bool(mode.isFullForum), .bool(isContacts), LoomSkinHost.chatTokens)
        guard let page = LoomScreens.controller("chatlist.pane", context: context, state: ["contacts": .bool(isContacts), "title": .string(isContacts ? "PeerList.Title.Contacts" : ""), "boxed": .bool(isContacts && LoomSkinHost.presents("contacts.list")), "navigation": options], native: ["pane": pane]) as? LoomScreenController else { return LoomScreenHost() }
        retainsForumRail = ChatListSlots(options)["retainRail"]
        if retainsForumRail, case let .forum(id, _, _) = mode { forumPeerData.set(context.engine.chatListForum(id)) }
        self.page = page
        page.hostedTextInputResponder = { [weak self] in self?.searchesPeople == true ? self?.pane.searchView.input : nil }
        _ = page.hostObject("chatlist.pane") { self }
        if isContacts { page.analyticsScreen = .contacts }
        configure(page)
        page.hostedEscape = { [weak self] in self?.escapeKeyAction() ?? .rejected }
        page.hostedSwipe = { [weak self] state, other, previous in
            self?.updateSwipingState(state, controller: other, isPrevious: previous)
        }
        page.hostedTransition = { [weak self] other, style, next in
            if next { self?.setToNextController(other, style: style) }
            else { self?.setToPreviousController(other, style: style) }
        }
        page.hostedTopInset = { [weak self] in
            guard let self, let state = self.state else { return 0 }
            self.commands.configure(state, swiping: false)
            return self.commands.panels.number("stake")
        }
        page.onEvent = { [weak self, weak page] event, args in
            guard let self, let page else { return }
            switch event {
            case "attach":
                guard !self.attached else { return }
                self.attached = true
                self.attach()
                self.actionsDisposable.add(appearanceSignal.start(next: { [weak self] _ in
                    self?.pane.appearanceChanged()
                }))
            case "resize": self.pane.updateLayout(page.bounds.size)
            case "prepare": self.viewWillAppear(page.appearanceAnimated)
            case "activate": self.viewDidAppear(page.appearanceAnimated)
            case "hide": self.viewWillDisappear(page.appearanceAnimated)
            case "suspend": self.contactsList?.viewDidDisappear(page.appearanceAnimated)
            case "focus": self.focusSearch(animated: true, text: args.first?.asString)
            case "scroll": self.scrollup()
            case "insets": self.updateContainerContentInsets(page.containerContentInsets)
            case "siblingSearch": self.searchSiblingController()?.handle("searchCover", args)
            case "leaveSearch":
                if let key = args.first?.asString, let tabs = self.searchTabs, let section = self.searchSection { self.retiringSearch = (key, tabs, section) }
                self.searchTabs?.handle("leave")
            case "release":
                guard let key = args.first?.asString else { return }
                if self.retiringSearch?.key == key { self.retiringSearch = nil }
                self.pane.releaseSearch(key)
            default: break
            }
        }
        return page
    }

    func configure(_ page: LoomScreenController) {}

    func readyOnce() { page?.set("ready", .bool(true)) }
    let commands = ChatListShell()
    private lazy var htmlDemoContents = HTMLDemoChatCache()

    public let stateValue: Atomic<PeerListState>
    private let stateSignal: ValuePromise<PeerListState>
    public var stateUpdater: Signal<PeerListState, NoError> {
        return stateSignal.get()
    }

    public var filterSignal : Signal<FilterData, NoError> {
        return self.stateSignal.get() |> map { $0.filterData }
    }
    public var filterValue: FilterData {
        return self.stateValue.with { $0.filterData }
    }

    private let forumPeerData: Promise<PeerListState.ForumData?> = Promise(nil)
    public let storyList: Signal<EngineStorySubscriptions, NoError>?

    private let progressDisposable = MetaDisposable()
    private let searchReady = MetaDisposable()
    private let forumAction = MetaDisposable()
    private let actionsDisposable = DisposableSet()
    private let followGlobal:Bool
    private let searchOptions: AppSearchOptions

    private var searchPages: (tags: [Tag], container: ScreenSections, presented: Bool)?
    private var searchSection: ScreenSections? { searchPages?.container }
    var hasSearchSection: Bool { searchPages != nil }
    private var searchTabs: LoomEmbeddedScreen?
    private var retiringSearch: (key: String, tabs: LoomEmbeddedScreen, section: ScreenSections)?
    private let topicIconsDisposable = MetaDisposable()

    private let appearMode: ValuePromise<PeerListState.AppearMode> = ValuePromise(.normal, ignoreRepeated: true)

    public let mode:PeerListMode

    public func updateState(_ f:(PeerListState)->PeerListState) -> Void {
        self.stateSignal.set(self.stateValue.modify(f))
    }

    func changeState(_ f: (inout PeerListState) -> Void) {
        updateState { var current = $0; f(&current); return current }
    }

    public func selectFilter(_ filter: ChatListFilter) {
        changeState { $0.filterData = $0.filterData.withUpdatedFilter(filter) }
    }

    public func updateHiddenItemsState(_ f:(PeerListHiddenItems)->PeerListHiddenItems) {

        changeState { $0.hiddenItems = f($0.hiddenItems) }

        let value = self.stateValue.with { $0.hiddenItems.archive }
        FastSettings.archiveStatus = value

    }

    public let topics: ForumChannelTopics?
    public let isContacts: Bool
    var moveListSelection: ((Int, Bool) -> Bool)?
    private var contactsList: LoomScreenController?
    private var searchesPeople: Bool { isContacts && page?.navigationController?.modal != nil }
    private let contactsLayoutDisposable = MetaDisposable()

    public init(_ context: Context, isContacts: Bool = false, followGlobal:Bool = true, mode: PeerListMode = .plain, searchOptions: AppSearchOptions = [.chats, .messages]) {
        self.followGlobal = followGlobal
        self.mode = mode
        self.stateValue = Atomic(value: .initialize(isContacts))
        self.stateSignal = ValuePromise(.initialize(isContacts), ignoreRepeated: true)

        self.isContacts = isContacts
        self.searchOptions = searchOptions
        switch mode {
        case let .forum(peerId, _, _):
            self.topics = ForumChannelTopics(account: context.account, peerId: peerId)
        default:
            self.topics = nil
        }
        if mode.isPlain && !isContacts {
            self.storyList = combineLatest(context.engine.messages.storySubscriptions(isHidden: mode.groupId == .archive), HiddenChatsContext.context(for: context.account).visibility) |> map { stories, visibility in
                return visibility.apply(to: stories)
            }
        } else {
            self.storyList = nil
        }
        self.context = context

        if case let .forum(peerId, _, _) = mode, mode.isFullForum {
            forumPeerData.set(context.engine.chatListForum(peerId))
        }

    }

    public func scrollup(force: Bool = false) {
        contactsList?.pageScrollToTop(animated: true) { _ in }
    }

    private func installContactsList() {
        guard let list = LoomScreens.controller("contacts.list", context: context) as? LoomScreenController else {
            readyOnce()
            return
        }
        contactsList = list
        list.isEmbeddedPage = true
        list.navigationController = navigationController
        list.loadViewIfNeeded()
        if let loomView = list.loomView {
            ChatListDropTarget.register(loomView) { [weak list] point in
                list?.loomView?.chatListDropTarget(atWindowPoint: point) { id in
                    guard let id = Int64(id), let peer = (list?.images as? any LoomPeerAvatarSource)?.peer(EnginePeer.Id(id)) else { return nil }
                    return .peer(peer)
                }
            }
        }
        let opensOnPress = stateUpdater |> map { $0.splitState != .single } |> distinctUntilChanged |> deliverOnMainQueue
        contactsLayoutDisposable.set(opensOnPress.start(next: { [weak list] opensOnPress in
            guard let list else { return }
            list.set("openOnPress", .bool(opensOnPress))
            list.loomView?.updateNow()
        }))
        pane.listOverlay = LoomHostedControl(list.view, opacity: true)
        list.updateContainerContentInsets(containerContentInsets)
        actionsDisposable.add((list.ready.get() |> deliverOnMainQueue).start(next: { [weak self] ready in
            self?.page?.set("ready", .bool(ready))
        }))
        pane.searchView.externalScroll = { [weak list] event in
            list?.pageScrollWheel(with: event)
        }
        moveListSelection = { [weak list] direction, wraps in
            list?.handle("moveSelection", [.int(direction), .bool(wraps)]) == true
        }
    }

    deinit {
        progressDisposable.dispose()
        forumAction.dispose()
        searchReady.dispose()
        topicIconsDisposable.dispose()
        actionsDisposable.dispose()
        contactsLayoutDisposable.dispose()
    }

    public func setFolderSidebarWindowControlsInset(_ inset: CGFloat?) { pane.folderSidebarWindowControlsInset = inset }
    public func setWindowButtonsInset(_ inset: CGFloat) { pane.windowButtonsInset = inset }

    public func makeDownloadSearch() {
        pane.searchView.change(state: .Focus, true)
        guard let section = searchSection, searchPages?.tags.contains(.downloads) == true else { return }
        if searchOverlay { callbacks?.selectSearchTag(.downloads); return }
        _ = (section.selected.ready.get() |> filter { $0 } |> take(1)).startStandalone(next: { [weak self] _ in
            self?.selectSearchSection(.downloads, animated: false)
        })
    }

    public func updateHighlightEvents(_ hasChat: Bool) {
        for page in searchSection?.pages ?? [] where page.isLoaded() {
            ChatListSearchSession<Context>.binding(page)?.updateHighlightEvents(hasChat)
        }
    }

    public func makeHashtag(_ hashtag: PeerListState.Hashtag, cached: CachedSearchMessages? = nil) {
        changeState { current in
            current.hashtag = hashtag
            current.selectedTag = hashtag.mode
            current.searchQuery = hashtag.text
        }

        self.pane.searchView.setString(hashtag.text)

        guard hashtag.peer == nil else { return }
        if let cached { searchController(.hashtagPublicPosts)?.setCachedMessages(cached, query: hashtag.text) }
        callbacks?.selectSearchTag(.hashtagPublicPosts)
    }

    public static func openSearch(in navigation: LoomNavigationHost, context: Context, source: LoomScreenController, query: String, peerId: String?, isSuperTag: Bool, cached: CachedSearchMessages?) {
        let peer = peerId.flatMap(Int64.init).flatMap { (source.images as? any LoomPeerAvatarSource)?.peer(EnginePeer.Id($0)) }.map { EnginePeer($0) }
        if let page = navigation.controller as? LoomScreenController, page.screenId == "chatlist.community" {
            CommunityDialogs.openGlobalSearch(in: page, context: context, query: query, peer: peer, cached: cached, isSuperTag: isSuperTag)
        } else {
            let current = binding(navigation.controller)
            let root = navigation.empty
            let host = current?.mode == .folder(.archive) ? current : binding(root) ?? binding(MainTabContainerHost.active(in: root))
            host?.globalSearch(query, peer: peer, cached: cached, isSuperTag: isSuperTag)
        }
    }

    private func globalSearch(_ query: String, peer: EnginePeer?, cached: CachedSearchMessages?, isSuperTag: Bool) {
        guard !query.isEmpty else { pane.searchView.change(state: .Focus, true); return }
        let invoke = { [weak self] in
            guard let self else { return }
            let broadcast: Bool
            if case let .channel(channel) = peer, case .broadcast = channel.info { broadcast = true } else { broadcast = false }
            let mode = self.commands.decide("chooseHashtag", .bool(peer != nil), .bool(broadcast),
                                            .bool(peer?.addressName?.isEmpty == false), .bool(isSuperTag))
            self.makeHashtag(.init(mode: mode.asInt == -5 ? .hashtagPublicPosts : .hashtagThisChat, peer: peer, text: query), cached: cached)
            self.pane.searchView.change(state: .Focus, false)
        }
        switch context.layout {
        case .single: context.bindings.rootNavigation().back()
        case .minimisize: context.bindings.needFullsize()
        default: invoke(); return
        }
        Queue.mainQueue().justDispatch(invoke)
    }

    func attach() {
        updateContainerContentInsets(containerContentInsets)
        let context = self.context
        actionsDisposable.add(context.engine.peers.requestGlobalRecommendedChannelsIfNeeded().startStrict())
        pane.onTitleClick { [weak self] in self?.toggleStoriesState() }
        actionsDisposable.add((context.cancelGlobalSearch.get() |> deliverOnMainQueue).start(next: { [weak self] animated in
            self?.pane.searchView.cancel(animated)
        }))

        if followGlobal {
            actionsDisposable.add(combineLatest(queue: .mainQueue(), context.globalPeerHandler.get(), context.globalForumId.get()).start(next: { [weak self] location, forumId in
                guard let self else { return }
                self.changeSelection(location, globalForumId: forumId)
                if location == nil, !self.pane.searchView.isEmpty {
                    _ = self.context.window.makeFirstResponder(self.pane.searchView.input)
                }
            }))
        }

        let updateState: ((PeerListState) -> PeerListState) -> Void = { [weak self] in self?.updateState($0) }

        bindStateSignals(context: context, mode: mode, isContacts: isContacts, updateState: updateState)
        bindViewCallbacks(context: context, stateValue: stateValue, updateState: updateState)

        let arguments = makeArguments(context: context)
        self.callbacks = arguments

        let stateSignal = self.stateSignal.get() |> distinctUntilChanged(isEqual: { lhs, rhs in
            var lhs = lhs
            lhs.activities = rhs.activities
            return lhs == rhs
        })
        let previousState: Atomic<PeerListState?> = Atomic(value: nil)
        actionsDisposable.add((stateSignal |> deliverOnMainQueue).start(next: { [weak self] state in
            LayerBatch.begin()
            self?.updateState(state, previous: previousState.swap(state), arguments: arguments)
            LayerBatch.commit()
        }))
        if isContacts { installContactsList() }
    }

    private func bindStateSignals(context: any AccountContextProtocol, mode: PeerListMode, isContacts: Bool, updateState: @escaping ((PeerListState) -> PeerListState) -> Void) {
        let proxy = combineLatest(context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.proxySettings]), context.sharedContext.accountManager.accessChallengeData())
            |> mapToSignal { shared, access in context.account.network.connectionStatus |> map { (shared.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? ProxySettings.defaultSettings, $0, access.data != .none) } }
        let peer = context.engine.chatListAccountPeer(context.peerId)
        let inputActivities: Signal<PeerListState.InputActivities, NoError> = isContacts ? .single(.init(activities: [:])) : context.engine.chatListActivities()
        let isFull: Bool = if case let .forum(_, value, _) = mode { value } else { true }
        let storyState: Signal<EngineStorySubscriptions?, NoError> = self.storyList.map { $0 |> map(Optional.init) } ?? .single(nil)
        let hasDownloads = Self.hasDownloadsSignal(context: context)
        let hasOpenMiniApps = AppActions.perform(.featureHasOpenMiniApps, context) ?? .single(false)

        actionsDisposable.add(combineLatest(queue: .mainQueue(), proxy, context.layoutValue, peer, self.forumPeerData.get(), inputActivities, storyState, appearMode.get(), appearanceSignal, hasOpenMiniApps, hasDownloads).start(next: { pref, layout, peer, forumPeer, inputActivities, storyState, appearMode, appearance, hasOpenMiniApps, hasDownloads in
            updateState { value in
                var current = value
                (current.proxySettings, current.connectionStatus, current.hasPasscode) = pref
                current.splitState = layout
                current.controllerAppear = isFull ? .normal : .short
                current.peer = peer
                current.forumPeer = forumPeer
                current.mode = mode
                current.activities = inputActivities
                current.stories = storyState
                current.appear = layout == .minimisize ? .normal : appearMode
                current.isContacts = isContacts
                current.presentation = appearance.presentation
                current.hasOpenMiniApps = hasOpenMiniApps
                current.hasDownloads = hasDownloads
                return current
            }
        }))
    }

    private func pushRootController(_ controller: LoomScreenHost) {
        let navigation = context.bindings.rootNavigation()
        navigation.push(controller, navigation.stack.count > 1)
    }

    private typealias Tag = PeerListState.SelectedSearchTag

    private func searchController(_ tag: Tag) -> ChatListSearchSession<Context>? {
        guard let pages = searchPages, let index = pages.tags.firstIndex(of: tag) else { return nil }
        return ChatListSearchSession<Context>.binding(pages.container.pages[index])
    }

    private var searchOverlay: Bool { LoomSkinHost.token("searchOverlay", screen: "chatlist.pane") == 1 }
    private func selectSearchSection(_ selected: Tag, animated: Bool = true) {
        guard let pages = searchPages, let index = pages.tags.firstIndex(of: selected) else { return }
        let overlay = searchOverlay
        let current = pages.tags[pages.container.pager.selectedIndex]
        let slide = !overlay || commands.decide("slideSearch", .int(Int(current.rawValue)), .int(Int(selected.rawValue)), .string(state?.searchQuery ?? "")).isTruthy
        pages.container.send(overlay ? "selectNow" : "select", index, animated && slide && !Platform.current.accessibility.reduceMotion)
        if overlay { searchController(selected)?.request(with: state?.searchQuery) }
    }

    private func bindViewCallbacks(context: any AccountContextProtocol, stateValue: Atomic<PeerListState>, updateState: @escaping ((PeerListState) -> PeerListState) -> Void) {
        pane.openProxy = { [weak self] in
            if (self?.context.bindings.rootNavigation().controller as? LoomScreenController)?.screenId == "proxy.list" { return }
            let push: (LoomScreenHost) -> Void = { [weak self] in self?.pushRootController($0) }
            if let controller = LoomScreens.controller("proxy.list", context: context, native: ["pushController": push]) as? LoomScreenHost {
                self?.pushRootController(controller)
            }
        }
        pane.openCurrentProfile = { peerId in
            context.openProfile(peerId)
        }
        pane.openStatus = { [weak self] view, anchor in
            guard case let .user(peer)? = stateValue.with({ $0.peer }), self?.statusPopover?.isActive != true else { return }
            if let controller = LoomScreens.controller("premium.status", context: context, state: ["mode": .string("status")], native: ["peer": peer]) as? LoomScreenHost {
                controller.barHeight = 0
                controller._frameRect = NSMakeRect(0, 0, 350, 300)
                self?.statusPopover = LoomPopovers.show(controller, in: view, element: anchor, edge: .maxY, inset: NSMakePoint(-80, -35), isStatic: true, animation: .reveal)
            }
        }
        let updateSearch: (SearchState) -> Void = { [weak self] state in
            let reset = self?.commands.decide("editSearch", .string(state.request), .bool(self?.state?.hashtag != nil)).isTruthy == true
            self?.changeState { current in
                current.searchState = state.state
                current.searchQuery = state.request
                if reset { current.clearSearchTags() }
            }
            if self?.searchesPeople == true { self?.contactsList?.set("query", .string(state.request)) }
            if let self {
                if state.state == .None {
                    HiddenChatsEntry.shared.cancel()
                } else {
                    HiddenChatsEntry.shared.evaluate(query: state.request, account: self.context.account, origin: self.pane.searchView.searchView)
                }
            }
            if state.state == .Focus || self?.searchOverlay != true { self?.selectSearchSection(self?.state?.selectedTag ?? .chats) }
        }
        pane.searchView.searchInteractions = SearchInteractions({ [weak self] state, animated in
            updateSearch(state)
            switch state.state {
            case .Focus: self?.showSearchController(animated: animated)
            case .None: self?.hideSearchController(animated: animated)
            }
        }, updateSearch, responderModified: { [weak self] state in
            self?.context.isInGlobalSearch = state.responder
        })
    }

    private func makeArguments(context: any AccountContextProtocol) -> PeerListActions {
        PeerListActions(context: context, openStory: { initialId, singlePeer, isHidden in
            context.showStories(initialId, isHidden: isHidden, singlePeer: singlePeer)
        }, getStoryInterfaceState: { [weak self] in
            self?.storyInterfaceState ?? .empty
        }, revealStoriesState: { [weak self] in
            self?.revealStoriesState()
        }, setupFilter: { [weak self] filter in
            let reselected = self?.filterValue.filter.folderId == filter.folderId
            if !reselected {
                Analytics.shared.send(AnalyticsEvents.chatListFolderSelect(folderKind: filter == .allChats ? .allChats : .custom, via: .click))
            }
            self?.navigationController?.back()
            self?.selectFilter(filter)
            if reselected { self?.scrollup(force: true) }
        }, tabsMenuItems: { filter, unreadCount, allMuted in
            ChatListAgentsFolder.isAgents(filter) ? [] : (AppActions.perform(.chatListFilterContextMenuItems, context, (filter, unreadCount, allMuted)) ?? [])
        }, getController: { [weak self] in self?.page }, navigationBarLeftPosition: { [weak self] in
            guard let state = self?.state else { return 0 }
            return peersListNavigationBarLeftPosition(sidebar: state.filterData.sidebar, isFilterEmpty: state.filterData.isEmpty, mode: state.mode, splitState: state.splitState)
        }, contextMenu: { [weak self] in
            let state = self?.state
            let kind = self?.pane.shell.panels.text("menu") ?? "chats"
            var record: [String: Value] = ["kind": .string(kind)]
            var plugins = ChatListRowMenuPlugins([])
            if kind == "forum", let peer = state?.forumPeer {
                let rootController = context.bindings.rootNavigation().controller
                let chatController = (rootController as? LoomScreenController)?.pageSession as? any ChatPane
                let infoController = chatListProfile(rootController)
                let topicController = rootController as? LoomScreenController
                if self?.pane.shell.panels["topicBar"] == true {
                    let group = peer.peer, access = group.groupAccess
                    record["topicCount"] = .int((self as? ChatListSession<Context>)?.loomRows?.entries.keys.filter { $0.hasPrefix("ct") }.count ?? 0)
                    record["creator"] = .bool(access.isCreator)
                    record["admin"] = .bool(group.adminRights != nil)
                    record["edit"] = .bool(access.canEditGroupInfo)
                    record["invite"] = .bool(access.canAddMembers)
                    record["video"] = .bool(access.canMakeVoiceChat)
                    record["member"] = .bool(group.participationStatus == .member)
                    record["left"] = .bool(group.participationStatus == .left)
                }
                record["infoShown"] = .bool(infoController != nil && infoController?.peerId == peer.peer.id && infoController?.threadInfo == nil)
                record["sidebar"] = .bool(peer.peer.flags.contains(.displayForumAsSidebar))
                record["chatShown"] = .bool(chatController != nil && chatController?.chatLocation == .peer(peer.peer.id))
                record["createsTopics"] = .bool(peer.peer.hasPermission(.manageTopics) || peer.peer.hasPermission(.createTopics))
                record["topicShown"] = .bool(topicController?.screenId == "forum.topic")
            } else if kind == "chats" {
                plugins = ChatListRowMenuPlugins(ChatListPluginHooks.headerMenu?(context) ?? [])
                record["privateHidden"] = .bool(HiddenChatsContext.context(for: context.account).isPrivate)
                record["plugins"] = plugins.records
            }
            return ChatListRowMenu(record: .record(LoomRecord(record)), perform: { [weak self] id in
                switch ChatListRowMenu.action(id) {
                case "forumAction":
                    if let peer = state?.forumPeer, let action = ChatListRowMenu.argument(id)?.asString {
                        let cached = peer.peerView.cachedData as? CachedChannelData; self?.forumAction.set(AppActions.perform(.featureForumAction, context, (peer.peer.id, (cached?.activeCall, cached?.callJoinPeerId), action)))
                    }
                case "forumInfo":
                    if let peerId = state?.forumPeer?.peer.id { ForumUI.openInfo(peerId, context: context) }
                case "forumShowAsMessages":
                    if let peerId = state?.forumPeer?.peer.id {
                        if self?.retainsForumRail == true, self?.navigationController?.controller === self?.page { self?.navigationController?.back() }
                        self?.open(with: .chatId(.chatList(peerId), peerId, -1), forceAnimated: true)
                        _ = context.engine.peers.updateForumViewAsMessages(peerId: peerId, value: true).start()
                    }
                case "forumNewTopic":
                    if let peerId = state?.forumPeer?.peer.id { context.openCreateForumTopic(peerId) }
                case "newContact": LoomScreens.open("contacts.add", context: context, presentation: .modal)
                case "archiveGuide": LoomScreens.open("settings.archive.guide", context: context, presentation: .modal)
                case "forumSearch", "archiveSearch": self?.focusSearch(animated: true)
                case "archiveSettings":
                    if let controller = LoomScreens.controller("settings.archive", context: context) as? LoomScreenHost { self?.pushRootController(controller) }
                case "hiddenChatsAdd": HiddenChatsEntry.shared.addChats?(context.account)
                case "newStory": AppActions.perform(.featureShowStoryCreator, context, (context.window, nil, nil))
                case "newGroup": if let context = self?.context { context.composeCreateGroup() }
                case "newSecretChat": if let context = self?.context { context.composeCreateSecretChat() }
                case "newChannel": if let context = self?.context { context.composeCreateChannel() }
                case "plugin": plugins.pick(id)
                default: break
                }
            })
        }, selectSearchTag: { [weak self] selected in
            guard let self else { return }
            let reset = self.commands.decide("selectTag", .int(Int(self.state?.selectedTag.rawValue ?? 0)), .int(Int(selected.rawValue))).isTruthy
            changeState { current in
                current.selectedTag = selected
                if reset { current.clearSearchTags() }
            }
            self.selectSearchSection(selected)
        }, setPeerAsTag: { [weak self] peer in
            self?.updateState { var current = $0; current.peerTag = peer; return current }
        })
    }

    private static func hasDownloadsSignal(context: any AccountContextProtocol) -> Signal<Bool, NoError> {
        let visibility = HiddenChatsContext.context(for: context.account).visibility
        let hasRecent = combineLatest(context.engine.recentDownloadSnapshot(), visibility) |> map { items, visibility in
            items.contains { visibility.isVisible($0.message.id.peerId) }
        }
        let hasDownloading = combineLatest((accountFetchManager(for: context) as! FetchManagerImpl).entriesSummary, visibility) |> map { entries, visibility in
            entries.contains { entry in
                if case let .messageId(id) = entry.id.locationKey { return visibility.isVisible(id.peerId) }
                return true
            }
        }
        return combineLatest(hasRecent, hasDownloading) |> map { $0 || $1 }
    }

    public var state: PeerListState? {
        return self.stateValue.with { $0 }
    }

    private func updateState(_ state: PeerListState, previous: PeerListState?, arguments: PeerListActions) {

        if previous?.forumPeer != state.forumPeer {
            let peer = state.forumPeer?.peer
            let asTabs = peer.map { $0.displayForumAsTabs(splitState: state.splitState) && peerIsChannelForum($0) } ?? false
            guard mode.drawsForumChange(hasForum: peer != nil, asTabs: asTabs, leave: { navigationController?.back() }) else { return }
        }
        if previous?.splitState != state.splitState {
            if state.splitState == .minimisize, pane.searchView.state == .Focus {
                pane.searchView.change(state: .None, false)
            }
            pane.updateLayout(frame.size)
        }

        let animated = window != nil && state.splitState == previous?.splitState && !context.window.inLiveResize

        self.pane.updateState(state, arguments: arguments, animated: animated)

        if state.forumPeer?.peer.participationStatus == .left, previous?.forumPeer?.peer.participationStatus == .member {
            navigationController?.back()
        }
        if let pages = searchPages, state.searchState == .Focus || !searchOverlay {
            for (tag, page) in zip(pages.tags, pages.container.pages) {
                guard let controller = ChatListSearchSession<Context>.binding(page) else { continue }
                controller.updateSearchTags(tag.searchTags(state.peerTag?.id, hashtag: state.hashtag))
                if tag == state.selectedTag { controller.request(with: state.searchQuery) }
            }
        }
        configurePeerSearchTabs(searchTabs, state: state, pages: searchPages?.tags)
    }

    private var callbacks: PeerListActions?

    private var previousLocation: ChatLocation?
    private var previousAIChat: Int32?

    public func listContains(_ id: UIChatListEntryId) -> Bool { false }
    public func listChangeSelection(_ id: UIChatListEntryId?) {}

    public func changeSelection(_ location: ChatLocation?, globalForumId: EnginePeer.Id?) {
        guard !isContacts else { return }
        let aiChat = location.flatMap { AppActions.perform(.chatListOpenedAIChat, context, $0.peerId) ?? nil }
        if previousLocation != location || previousAIChat != aiChat {
            previousLocation = location
            previousAIChat = aiChat
            listChangeSelection(location.map { selection($0, aiChat: aiChat) })
        }
        if location == nil, window != nil { installKeyboardSelectionHandlers() }
        updateHighlight(globalForumId ?? (location?.threadId != nil ? location?.peerId : nil))
    }

    private func selection(_ location: ChatLocation, aiChat: Int32?) -> UIChatListEntryId {
        if let aiChat {
            let row = UIChatListEntryId.aiChat(aiChat)
            return !listContains(row) && listContains(.aiAssistant) ? .aiAssistant : row
        }
        let peer = location.peerId
        let mono: Bool
        if case let .thread(data) = location { mono = data.isMonoforumPost } else { mono = false }
        let row: UIChatListEntryId
        switch (commands.decide("selection", .string(mode.shellMode), .bool(location.threadId != nil), .bool(mono)).text, location) {
        case ("empty", _): row = .empty
        case ("topic", .thread(let data)): row = .chatId(.forum(data.threadId), peer, -1)
        case ("saved", .thread(let data)):
            let saved = EnginePeer.Id(data.threadId)
            row = .chatId(.chatList(saved), saved, -1)
        case ("forum", _): row = .forum(peer)
        default: row = .chatId(.chatList(peer), peer, -1)
        }
        return !listContains(row) && listContains(.forum(peer)) ? .forum(peer) : row
    }

    private func searchSiblingController() -> LoomScreenController? {
        guard let nav = navigationController else { return nil }
        let other = nav.controller === page ? nav.previousController : nav.previousController === page ? nav.controller : nil
        guard let other = other as? LoomScreenController, other !== page, let peers = Self.binding(other) else { return nil }
        return other.stake.keepLeft > 0 || peers.mode.isForumLike || peers.mode.isCommunity ? other : nil
    }

    private func showSearchController(animated: Bool) {

        guard searchSection == nil, !searchesPeople, let state else { return }
        self.completeUndefiedStates(animated: true)
        let rect = self.pane.searchViewRect
        let search = pane.shell.search(state)
        let target: SearchControllerTarget
        switch (search.target, mode) {
        case ("topics", _):
            guard let id = state.forumPeer?.peer.id else { return }
            target = .forum(id)
        case ("saved", .savedMessagesChats(let id)): target = .savedMessages(id)
        case ("archivedChats", .folder(.archive)): target = .common(Namespaces.PeerGroup.archive)
        case ("community", .community(let id)): target = .community(id)
        default: target = .common(.root)
        }
        let searchCommunityId = search.target == "root" ? nil : mode.communityId

        let tags: [Tag] = [.chats] + search.sections
        var items: [LoomScreenHost] = []
        for tag in tags {
            if tag == .downloads {
                guard let page = LoomScreens.controller("chatlist.downloads", context: context, native: ["search": pane.searchView.searchValue |> map { $0.request }]) as? LoomScreenController else { return }
                items.append(page)
                continue
            }
            let session = ChatListSearchSession<Context>(context: context, open: { [weak self] id, messageId, close in
                if let id { self?.open(with: id, messageId: messageId, close: close) }
                else { self?.pane.searchView.cancel(true) }
            }, options: tag == .chats ? searchOptions : tag.searchOptions, target: target, communityId: searchCommunityId,
                tags: tag == .chats ? .init(messageTags: nil, peerTag: nil) : tag.searchTags(state.peerTag?.id, hashtag: state.hashtag))
            guard let screen = LoomScreens.controller("chatlist.search", context: context, native: ["results": session.loomSearch]) as? LoomScreenController else { return }
            session.attach(screen)
            if tag == .chats {
                session.setPeerAsTag = { [weak self] peer in
                    self?.pane.searchView.setString("")
                    self?.callbacks?.setPeerAsTag(peer)
                }
            }
            session.owningSearchField = pane.searchView
            screen.navigationController = navigationController
            items.append(screen)
        }

        guard searchSection == nil else { return }
        let index = tags.firstIndex(of: state.selectedTag) ?? 0
        let searchSection = ScreenSections(items, selected: index, frame: rect)
        searchSection.updateInsets(containerContentInsets)
        searchSection.send("mount")
        searchSection.onSelect = { [weak self, weak searchSection] index in
            guard let self, let pages = self.searchPages, pages.container === searchSection, pages.tags.indices.contains(index) else { return }
            let tag = pages.tags[index]
            if !self.searchOverlay || self.state?.selectedTag != tag { self.callbacks?.selectSearchTag(tag) }
            let loading = self.searchController(tag)?.isLoading.get() ?? .single(false)
            self.progressDisposable.set((loading |> deliverOnMainQueue).start(next: { [weak self] in self?.pane.searchView.isLoading = $0 }))
        }

        self.searchPages = (tags, searchSection, false)
        searchSection.onSelect?(index)

        searchReady.set((searchSection.selected.ready.get() |> take(1) |> deliverOnMainQueue).start(next: { [weak searchSection, weak self] _ in
            if let searchSection, let self, self.searchSection === searchSection {
                let tabs = makePeerSearchTabs(context: self.context, section: searchSection.pager, frame: self.pane.searchViewRect)
                let slot = LoomHostedControl(tabs?.view ?? searchSection.pager.view, opacity: true, motion: self.searchOverlay)
                let ids = LoomCore.Value.list(tags.map { .string(String($0.rawValue)) })
                let moveTab: ((Bool, Int) -> Void)? = tabs.map { panel in { [weak panel] back, page in _ = panel?.handle("moveTab", [.bool(back), ids, .int(page)]) } }
                var mounted = false
                tabs?.onEvent = { [weak self, weak searchSection, weak slot] action, args in
                    guard let self, let searchSection, self.searchSection === searchSection else { return }
                    if action == "mountOverlay", let slot { mounted = true; self.pane.presentSearch(slot, animated: true); return }
                    if action == "entered" { searchSection.appear(true, on: self.page, onTab: moveTab); return }
                    if action == "selectPage", let index = args.first?.asInt { searchSection.send("select", index, true); return }
                    guard let id = args.first?.asString else { return }
                    if action == "selectTab", let raw = Int32(id), let tag = Tag(rawValue: raw) {
                        self.callbacks?.selectSearchTag(tag)
                    } else if action == "selectIcon", case .forum = target, id.isEmpty || Int64(id) != nil {
                        ChatListSearchSession<Context>.binding(searchSection.pages.first)?.updateForumTopicIcon(Int64(id))
                    }
                }
                configurePeerSearchTabs(tabs, state: self.state ?? state, pages: tags)
                if let tabs, case let .forum(peerId) = target {
                    self.topicIconsDisposable.set(forumSearchTopicIconIDs(context: self.context, peerId: peerId).startStrict(next: { [weak tabs] fileIds in
                        tabs?.handle("receiveIcons", [.list(fileIds.map { .string(String($0)) })])
                    }))
                }
                if animated, let tabs {
                    tabs.handle("enter", [LoomSkinHost.chat?.tokens ?? .null])
                } else {
                    if !animated { self.completeUndefiedStates(animated: false) }
                    searchSection.appear(animated, on: self.page, onTab: moveTab)
                }
                self.searchTabs = tabs
                if !mounted { self.pane.presentSearch(slot, animated: animated) }
                self.searchPages?.presented = true
            }
        }))
    }

    private func hideSearchController(animated: Bool) {
        searchReady.set(nil)
        topicIconsDisposable.set(nil)
        if let searchSection, searchPages?.presented == true {
            searchSection.leave(animated)
            searchSection.send("hidden", nil, true)
            pane.closeSearch(animated: animated && searchTabs != nil)
            self.searchTabs = nil
        }

        self.searchPages = nil
        self.callbacks?.selectSearchTag(.chats)

        self.progressDisposable.set(nil)
        self.pane.searchView.isLoading = false

    }

    public func focusSearch(animated: Bool, text: String? = nil) {
        if pane.searchView.state == .Focus { _ = context.window.makeFirstResponder(pane.searchView.input) }
        pane.searchView.change(state: .Focus, animated)
        if let text { pane.searchView.setString(text) }
    }

    public func escapeKeyAction() -> KeyHandlerResult {
        let field = pane.searchView
        switch commands.decide("escapeSearch", .bool(context.layout == .minimisize), .bool(field.state == .Focus),
                               .string(field.query), .bool(state?.peerTag != nil || state?.hashtag != nil), .bool(Platform.hasBackButton || page?.navigationController?.modal != nil)).text {
        case "focus": field.toggle()
        case "close": field.change(state: .None, true)
        case "clear": callbacks?.selectSearchTag(.chats)
        case "ignore": break
        default: return .rejected
        }
        return .invoked
    }

    public var currentSearchTags: SearchTags? {
        guard let pages = searchPages, let state else { return nil }
        return pages.tags[pages.container.pager.selectedIndex].searchTags(state.peerTag?.id, hashtag: state.hashtag)
    }

    public func open(with entryId: UIChatListEntryId, messageId:EngineMessage.Id? = nil, initialAction: ChatInitialAction? = nil, close:Bool = true, addition: Bool = false, forceAnimated: Bool = false, threadId: Int64? = nil, openAsTopics: Bool = false, fullWidthTopics: Bool = false, instantSelection: Bool = false) ->Void {

        let navigation = context.bindings.rootNavigation()
        let selectionStyle: ViewControllerStyle? = (instantSelection || context.layout != .single) ? ViewControllerStyle.none : nil

        let tags = currentSearchTags
        let addition = addition || (tags?.peerTag != nil && tags?.messageTags != nil)
        let close = close && tags?.isEmpty != false

        switch entryId {
        case let .chatId(.chatList(peerId), _, _):
            let wasCurrentPage = navigationController?.controller === page
            if openAsTopics {
                ForumUI.open(peerId, addition: false, context: context, threadId: threadId, fullWidth: fullWidthTopics, navigationStyle: selectionStyle)
            } else if mode.isSavedMessages {
                _ = (ForumUI.openSavedMessages(peerId.toInt64(), context: context, messageId: messageId, initialAction: initialAction, navigationStyle: selectionStyle) |> take(1)).start()
            } else {
                let focused = messageId.map {
                    AppActions.perform(.chatFocusMessage, context, (peerId, .init(messageId: $0, string: nil), true, false)) == true
                } ?? false
                if !focused {
                    let animated = context.layout == .single || (forceAnimated && !instantSelection)
                    context.openChat(.peer(peerId), in: navigation, focus: .init(messageId: messageId), action: initialAction, additional: addition, animated: animated, style: animated ? .push : ViewControllerStyle.none, instant: instantSelection)
                }
            }
            if !wasCurrentPage {
                navigationController?.back(animated: !instantSelection)
            }
        case let .chatId(.forum(threadId), peerId, _):
            _ = (ForumUI.openTopic(threadId, peerId: peerId, context: context, messageId: messageId, navigationStyle: selectionStyle) |> take(1)).start()
        case let .groupId(groupId):
            self.navigationController?.push(ChatListSession(context, modal: false, mode: .folder(groupId)).makePage(), !instantSelection)
        case let .forum(peerId):
            let current = Self.binding(navigationController?.controller)
            if case .forum(peerId, _, _) = current?.mode {
                navigationController?.back(animated: !instantSelection)
            } else {
                if current?.mode.isForum == true {
                    navigationController?.back(animated: !instantSelection)
                }
                changeState { $0.clearSearchTags() }
                self.pane.searchView.cancelSearch()
                self.pane.searchView.change(state: .None, !instantSelection)
                ForumUI.open(peerId, addition: false, context: context, threadId: threadId, navigationStyle: selectionStyle)
            }
        case .aiAssistant:
            AppActions.perform(.chatListOpenAIAssistant, context, !instantSelection)
        case let .aiChat(id):
            AppActions.perform(.chatListOpenAIChat, context, (id, !instantSelection))
        case let .htmlDemo(id):
            if let chat = HTMLDemoCatalog.chat(id) {
                let contents = htmlDemoContents.contents(chat: chat, accountPeerId: context.peerId, accountName: (context.myPeer as? TelegramUser)?.firstName ?? "You")
                contents.openDemoRival = { [context] in
                    _ = (context.sharedContext.activeAccountsWithInfo |> take(1) |> deliverOnMainQueue).start(next: { accounts in
                        if let account = accounts.accounts.first(where: { $0.account.id != context.account.id }) {
                            context.sharedContext.openAccount(id: account.account.id)
                        }
                    })
                }
                contents.openExternalLink = { LinkHooks.openExternalLink($0, true) }
                if let controller = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(context.peerId.toInt64())), "additional": .bool(true)], native: ["contents": contents]) as? LoomScreenController {
                    navigation.replacing { navigation.push(controller, !instantSelection, clearStack: true) }
                }
            }
        case .systemDeprecated, .sharedFolderUpdated, .empty, .loading, .space, .suspicious, .custom, .auction, .birthdays, .grace:
            break
        }
        if close {
            self.pane.searchView.cancel(!instantSelection)
        }
    }

    private var activeLoomSearch: ChatListSearchSession<Context>? {
        guard pane.searchView.state == .Focus, let section = searchSection,
              section.pages.indices.contains(section.pager.selectedIndex),
              let search = ChatListSearchSession<Context>.binding(section.selected),
              search.hasInteractiveLoomResults else { return nil }
        return search
    }

    public func updateContainerContentInsets(_ insets: NSEdgeInsets) {
        guard isLoaded() else {
            return
        }
        pane.contentBottomInset = insets.bottom
        searchSection?.updateInsets(insets)
        contactsList?.updateContainerContentInsets(insets)
    }

    func leaveChat(_ animated: Bool) { if animated, context.layout == .single { context.globalPeerHandler.set(.single(nil)) } }

    private func installKeyboardSelectionHandlers() {
        guard let page else { return }
        context.window.set(.Escape, nil, with: self, priority: .low) { [weak self] _ in self?.escapeKeyAction() ?? .invokeNext }
        context.window.set(.Return, nil, with: self, priority: .low) { [weak self] _ in self?.page?.returnKeyAction() ?? .invokeNext }
        for (key, modifiers, direction, wraps, priority) in peerListSelectionKeys(searchesPeople: searchesPeople) {
            context.window.set(key, modifiers, with: self, priority: priority, LoomModals.pageKey(in: context.window, of: page) { [weak self] _ in
                if let search = self?.activeLoomSearch {
                    search.moveLoomSearchSelection(direction, wraps: wraps)
                } else if let self, self.pane.searchView.state == .None || self.searchesPeople {
                    #if !os(macOS)
                    if self.searchesPeople { (self.pane.searchView.input as? LoomViewInput)?.view?.updateNow() }
                    #endif
                    _ = self.moveListSelection?(direction, wraps)
                }
                return .invoked
            })
        }
        if searchesPeople { context.window.set(.Escape, nil, with: self, priority: .supreme, LoomModals.pageKey(in: context.window, of: page) { [weak self] _ in self?.pane.searchView.state == .Focus && self?.pane.searchView.query.isEmpty == true && self?.page?.navigationController?.modal?.close() != nil ? .invoked : .rejected }) }
    }

    public func viewDidAppear(_ animated: Bool) {
        pane.cameIntoSight()
        leaveChat(animated)
        context.window.set(.All, nil, with: self, priority: .supreme) { [weak self] event in
            guard let self, let window = self.window else { return .rejected }
            let navigation = self.context.bindings.rootNavigation()
            guard FeatureNavigationHooks.isEmptyChatController(navigation.controller), self.searchSection == nil,
                  !self.context.window.isEditingText, event.modifiers.isDisjoint(with: [.command, .control]),
                  !LoomModals.has(in: window), !LoomMenuPresenter.isShown else { return .rejected }
            let printable = event.characters?.unicodeScalars.first.map { $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value) } ?? false
            if printable, FeatureNavigationHooks.emptyChatTakesTyping(navigation.controller) { return .invokeNext }
            if case .plain = self.mode, let first = event.charactersIgnoringModifiers?.unicodeScalars.first, CharacterSet.alphanumerics.contains(first) {
                self.pane.searchView.change(state: .Focus, true)
                return .invokeNext
            }
            return .rejected
        }

        installKeyboardSelectionHandlers()
        contactsList?.viewDidAppear(animated)
    }

    private(set) var retainsForumRail = false

    public func setToNextController(_ controller: LoomScreenHost, style: ViewControllerStyle) {
        guard style == .push else { return }
        swipeState = nil
        completeUndefiedStates(animated: true)
        appearMode.set(controller.stake.keepLeft > 0 ? .short : .normal)
        if case let .forum(peerId, _, _) = Self.binding(controller)?.mode {
            updateHighlight(peerId)
        } else {
            updateHighlight(context.globalLocationId?.peerId)
        }
    }

    public func setToPreviousController(_ _: LoomScreenHost, style: ViewControllerStyle) {
        guard style == .pop || style == .none else { return }
        swipeState = nil
        appearMode.set(.normal)
        updateHighlight(context.globalLocationId?.peerId)
    }

    private func updateHighlight(_ peerId: EnginePeer.Id?) {
        guard !mode.isForumLike else { return }
        changeState { current in
            current.selectedForum = peerId
            if peerId == nil { current.forumPeer = nil }
        }
        forumPeerData.set(peerId.map(context.engine.chatListForum) ?? .single(nil))
    }

    public func viewWillDisappear(_ animated: Bool) {
        context.window.removeAllHandlers(for: self)
        if mode.isForumLike { context.globalForumId.set(nil) }
        contactsList?.set("visible", .bool(false))
        contactsList?.viewWillDisappear(animated)
    }
    public func viewWillAppear(_ animated: Bool) {
        switch mode {
        case let .forum(peerId, _, _): context.globalForumId.set(peerId)
        case .savedMessagesChats: context.globalForumId.set(context.peerId)
        default: break
        }
        contactsList?.viewWillAppear(animated)
        contactsList?.set("visible", .bool(true))
    }

    public private(set) var swipeState: LoomSwipeTracker?

    public func getSwipeProgress() -> CGFloat? {
        guard let swipeState, swipeState.phase != .cancelled else { return nil }
        return pane.shell.swipeProgress(swipeState.distance, width: frame.width)
    }

    public func updateSwipingState(_ state: LoomSwipeTracker, controller: LoomScreenHost, isPrevious: Bool) -> Void {

        guard isPrevious, controller.stake.keepLeft > 0 else { return }
        pane.updateSwipingState(state, controller: controller)
        swipeState = state
    }

    var storyInterfaceState: StoryListChatListRowItem.InterfaceState {
        pane.shell.panels["hasStories"] ? storyReveal.interfaceState : .empty
    }

    let storyReveal = StoryRevealModel()

    var storyRevealBody: StoryRevealBody? {
        didSet { self.storyRevealDriver.table = storyRevealBody }
    }

    private var hasStorySpace: Bool {
        return storyRevealBody?.hasStorySpace ?? false
    }

    func scrollStoryRevealToTop() {
        storyRevealBody?.revealScroll(to: 0)
    }

    func storyRevealDidEndLiveScroll() {
        self.storyRevealDriver.finishIfPartial()
    }

    private(set) lazy var storyRevealDriver: StoryRevealDriver = {
        let driver = StoryRevealDriver(table: self.storyRevealBody, model: self.storyReveal)
        driver.didChange = { [weak self] previous, tracking in
            self?.storyRevealDidChange(from: previous, tracking: tracking)
        }
        return driver
    }()

    private var storyRevealAllowed: Bool {
        return pane.shell.panels["hasStories"] && self.canStoryOverscroll && self.searchSection == nil
    }

    private func storyRevealDidChange(from previous: CGFloat, tracking: Bool) {
        if tracking, self.storyReveal.fraction >= 1, previous < 1 {
            Platform.current.haptics.perform(.levelChange, performanceTime: .drawCompleted)
        }
        self.relayoutStoryReveal()
    }

    func relayoutStoryReveal() {
        guard let storyRevealBody, storyRevealBody.hasStorySpace else { return }
        withoutLayerActions { self.pane.updateLayout(frame.size) }
    }

    func setStoriesRevealed(_ revealed: Bool, animated: Bool) {
        self.storyRevealDriver.setRevealed(revealed, animated: animated)
    }

    public var canStoryOverscroll: Bool { pane.shell.panels["overscroll"] }

    func processScroll() {
        guard self.storyRevealAllowed else {
            return
        }
        self.storyRevealDriver.tableDidScroll()
    }

    public func processScroll(_ event: PlatformInputEvent) -> Bool {
        let allowed = self.storyRevealAllowed
        self.storyRevealDriver.setEnabled(allowed)
        guard allowed else {
            return false
        }
        let input = StoryRevealModel.input(event, time: StoryRevealDriver.eventTime(event, now: PlatformClock.now))
        return self.storyRevealDriver.handle(input)
    }

    public func toggleStoriesState() {

        if case let .forum(peerId, _, _) = self.mode {
            context.openProfile(peerId)
            return
        }

        if searchSection != nil {
            return
        }

        guard self.hasStorySpace, storyInterfaceState != .empty else {
            return
        }
        let target = self.storyReveal.spring?.target ?? (self.storyReveal.glide != nil ? 0 : nil)
        let opening = target.map { $0 < 1 } ?? (self.storyReveal.fraction < 1)
        self.scrollStoryRevealToTop()
        self.setStoriesRevealed(opening, animated: true)
    }

    @discardableResult open func revealStoriesState() -> Bool {
        guard self.hasStorySpace, storyInterfaceState != .empty else {
            return false
        }
        if self.storyInterfaceState != .revealed {
            self.pane.searchView.cancel(true)
            self.scrollStoryRevealToTop()
            self.setStoriesRevealed(true, animated: true)
            return true
        }
        return false
    }

    public func completeUndefiedStates(animated: Bool) {
        guard self.hasStorySpace, storyInterfaceState != .empty else {
            return
        }
        if self.storyReveal.fraction > 0 || self.storyReveal.isAnimating {
            if (self.storyRevealBody?.revealOffset ?? 0) <= StoryRevealModel.topTolerance {
                self.scrollStoryRevealToTop()
            }
            self.setStoriesRevealed(false, animated: animated)
        }
    }
}

func chatListBinding(_ controller: LoomScreenHost?) -> ChatListControllerKind? {
    let binding: AnyObject? = (controller as? LoomScreenController)?.hostObject("chatlist.pane")
    return binding as? ChatListControllerKind
}

func chatListProfile(_ controller: LoomScreenHost) -> ChatListPeerInfoController? {
    let binding: AnyObject? = (controller as? LoomScreenController)?.hostObject("peerinfo.root")
    return binding as? ChatListPeerInfoController
}
