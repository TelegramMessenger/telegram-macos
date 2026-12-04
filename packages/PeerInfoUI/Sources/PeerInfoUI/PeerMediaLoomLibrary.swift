import Cocoa
import AppAnalytics
import CaptureExclusion
import ChatHistoryModel
import ChatListUI
import ChatModeTypes
import ChatUI
import InputDataUI
import InlineStickerLayer
import LocalAnimations
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import MessageUtils
import PeerMediaUI
import SelectPeersUI
import ShareUI
import Postbox
import StarsUI
import StoriesUI
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramLinks
import TelegramTheme
import TelegramUtils

final class PeerMediaLoomLibrary<Context: AccountContextProtocol> {
    private struct ProfileBarStyle: Equatable {
        let theme: ObjectIdentifier
        let language: ObjectIdentifier
        let whiteIcons: Bool
        let whiteDoneTitle: Bool
        let editColor: NSColor?
        let tint: NSColor?
    }

    static var screenId: String { PeerMediaMyStories.screenId }

    static func pushMyStories(context: Context) {
        let navigation = context.bindings.rootNavigation()
        switch PeerMediaMyStories.destination(isShowingMyStories: isShowingMyStories(navigation.controller, context: context), makeLoomPage: {
            makePeerMediaLoomPage(context: context, peerId: context.peerId, threadInfo: nil, isBot: false, mode: PeerMediaMyStories.mode, analyticsContext: nil, myStoriesOnly: true)?.screen
        }) {
        case .current, .unavailable:
            break
        case let .loom(page):
            navigation.push(page)
        }
    }

    private static func isShowingMyStories(_ controller: ViewController?, context: Context) -> Bool {
        guard let screen = controller as? LoomScreenController else { return false }
        return PeerMediaMyStories.isCurrentPage(screenId: screen.screenId, screenAccount: screen.account, account: context, marker: myStoriesMarker(for: screen))
    }

    private static func myStoriesMarker(for screen: LoomScreenController) -> PeerMediaMyStories.Marker {
        screen.hostObject("peerMedia.myStories", make: PeerMediaMyStories.Marker.init)
    }

    private let context: Context
    private let peerId: PeerId
    private let threadInfo: ThreadInfo?
    private let isProfileIntended: Bool
    private let myStoriesOnly: Bool
    private let profileHasGifts: Bool
    private let starGiftsProfile: ProfileGiftsContext?
    private var origin: AnalyticsContext
    let interactions: ChatInteraction
    private let storyListContext: StoryListContext
    private let archiveStoryListContext: StoryListContext?
    private var snapshot: LoomRecord = [
        "ids": .list([]), "loaded": .bool(false), "initial": .null, "fallback": .null,
        "bot": .bool(false), "channel": .bool(false), "profile": .bool(false),
        "mode": .null, "hasSearchablePage": .bool(false), "searching": .bool(false),
        "storySelecting": .bool(false), "hasMessageSelection": .bool(false), "selected": .null,
        "reporting": .bool(false), "canDelete": .bool(false), "canForward": .bool(false),
        "supportsEditing": .bool(false), "supportsMessageSelection": .bool(false), "actions": .list([]),
    ]
    private var started = false
    private let selectionDisposable = MetaDisposable()
    private let chromeDisposable = MetaDisposable()
    private lazy var state = ValuePromise<Value>(.record(snapshot), ignoreRepeated: true)
    private let searchDisposable = MetaDisposable()
    private var listSearches: [PeerMediaCollectionMode: PeerMediaListSearch] = [:]
    private let tabsDisposable = MetaDisposable()
    private let countersDisposable = MetaDisposable()
    private let modeValue = ValuePromise<PeerMediaCollectionMode?>(nil, ignoreRepeated: true)
    var subtitleChanged: ((String?) -> Void)?
    var title: String {
        if myStoriesOnly { return PeerMediaMyStories.title }
        return isOwnPeer ? L.peer.savedMessages : L.peerMedia.sharedMedia
    }
    var isBarReal: Bool { peerMediaIsBarReal(isOwnPeer: isOwnPeer, isProfileIntended: isProfileIntended) }
    var allowsPaging: Bool {
        !selecting && snapshot["searching"]?.isTruthy != true
    }
    private var isOwnPeer: Bool { peerId == context.peerId }
    private let peerDisposable = MetaDisposable()
    private let deleteDisposable = MetaDisposable()
    private let selectionMessagesDisposable = MetaDisposable()
    private var peer: Peer?
    private var mode: PeerMediaCollectionMode?
    private var tabIds: [PeerMediaCollectionMode] = []
    private let openingMode: PeerMediaCollectionMode?
    private var pendingInitialMode: PeerMediaPendingTab?
    private var pendingProfileMode: PeerMediaCollectionMode?
    private var appliedProfileFallback: PeerMediaCollectionMode?
    private var appliedProfileTabIds: [String]?
    private var controllers: [PeerMediaCollectionMode: ViewController] = [:]
    private let neighborPreparation = PeerMediaNeighborPreparation()
    private var didStartInitialPrewarm = false
    private var scheduledPrewarm: (shown: PeerMediaCollectionMode, next: PeerMediaCollectionMode)?
    private let mediaGridPage = PeerMediaPhotosPage()
    private let gifsPage = PeerMediaPhotosPage()
    private let savedMessagesSearch = SavedPeersMediaSearch()
    private let savedSearch = PeerMediaSavedSearch()
    private let editing = ValuePromise<Bool>(false, ignoreRepeated: true)
    private var canEditMembers = false
    private var selectedIds: Set<MessageId>?
    private var selecting = false
    private var isCaptureProtected = false
    private var captureToken: CaptureExclusionManager.Token?
    private weak var captureWindow: NSWindow?
    var navigationProvider: () -> NavigationViewController? = { nil }
    var screenProvider: () -> LoomScreenController? = { nil }
    private var giftsExternalArguments: PeerMediaGiftsExternalArguments?
    private let profileRowTheme = ValuePromise<PeerInfoRowTheme?>(nil, ignoreRepeated: true)
    private let profileTabs = Promise<PeerMediaTabsData>()
    var tabsValue: Signal<PeerMediaTabsData, NoError> { profileTabs.get() |> distinctUntilChanged }
    let profileReady = Promise<Bool>()
    private let profileReadyPageMode = ValuePromise<PeerMediaCollectionMode?>(ignoreRepeated: true)
    private let onlineMemberCountDisposable = MetaDisposable()
    private let giftIconsDisposable = MetaDisposable()
    private var giftIcons: [GlassTabsView.Icon] = []
    private var profileAppearance: PeerInfoCardAppearance?
    private var selectionImages: PeerMediaSelectionImages?
    private var appliedBarStyle: ProfileBarStyle?
    private weak var styledSearchButton: ImageButton?
    private weak var styledActionButton: ImageButton?
    private weak var tabsBar: PeerMediaLoomTabsBar?
    private weak var profileView: View?
    private weak var profileNavigationOwner: PeerInfoController<Context>?
    private weak var profileKeyWindow: Window?
    private let profileKeyOwner = NSObject()
    private var memberStatus: NSAttributedString?
    private var profileCounts: [PeerMediaCollectionMode: Int32] = [:]
    private var subtitleMode: PeerMediaCollectionMode?
    private var profileStatus: NSAttributedString?
    var embeddedSubtitleChanged: (() -> Void)?
    private(set) var isProfileBlockVisible = false
    private var isProfileActive = false
    private var isProfileScreenPresented = false
    private var profileSyncScheduled = false
    private let profileScroll = PeerMediaLoomProfileScroll()
    private let profilePageControllers = NSMapTable<NSView, ViewController>.weakToWeakObjects()
    var currentMainPage: ((PageScrollable?, Bool, Bool) -> Void)? {
        didSet {
            if screenProvider()?.isLoaded() == true {
                currentMainPage?(mainTable, false, false)
            }
        }
    }

    init(context: Context, peerId: PeerId, threadInfo: ThreadInfo?, isBot: Bool, mode: PeerMediaCollectionMode?, analyticsContext: AnalyticsContext?, isProfileIntended: Bool, starGiftsProfile: ProfileGiftsContext?, myStoriesOnly: Bool) {
        self.context = context
        self.peerId = peerId
        self.threadInfo = threadInfo
        self.isProfileIntended = isProfileIntended
        self.myStoriesOnly = myStoriesOnly
        self.profileHasGifts = peerMediaProfileHasGifts(namespace: peerId.namespace, isBot: isBot)
        self.starGiftsProfile = starGiftsProfile
        self.openingMode = mode
        self.pendingInitialMode = mode.map { PeerMediaPendingTab(mode: $0, until: CACurrentMediaTime() + 3) }
        self.origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        self.interactions = ChatInteraction(chatLocation: .peer(peerId), context: context)
        self.interactions.inheritedAnalyticsContext = origin
        if isBot {
            self.storyListContext = BotPreviewStoryListContext(account: context.account, engine: context.engine, peerId: peerId, language: nil, assumeEmpty: false)
        } else {
            self.storyListContext = PeerStoryListContext(account: context.account, peerId: peerId, isArchived: false, folderId: nil)
        }
        if peerMediaProfileHasArchive(isProfileIntended: isProfileIntended, isOwnPeer: peerId == context.peerId, isThread: threadInfo != nil) {
            self.archiveStoryListContext = PeerStoryListContext(account: context.account, peerId: peerId, isArchived: true, folderId: nil)
        } else {
            self.archiveStoryListContext = nil
        }
        snapshot["profile"] = .bool(isProfileIntended)
        snapshot["myStoriesOnly"] = .bool(false)
        if !myStoriesOnly {
            configureInteractions()
        }
    }

    deinit {
        tabsDisposable.dispose()
        countersDisposable.dispose()
        peerDisposable.dispose()
        searchDisposable.dispose()
        deleteDisposable.dispose()
        selectionMessagesDisposable.dispose()
        selectionDisposable.dispose()
        chromeDisposable.dispose()
        onlineMemberCountDisposable.dispose()
        giftIconsDisposable.dispose()
        removeProfileKeyHandler()
        removeCaptureExclusion()
    }

    func make() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.peerMedia])
        libraries.implementSource("peerMedia.tabs") { [weak self] _, _, update in
            guard let self else { return {} }
            self.start()
            let disposable = self.state.get().start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementAction("peerMedia.select") { [weak self] args, _ in
            guard let self, let raw = args.first?.asInt, let id = Int32(exactly: raw), let mode = PeerMediaCollectionMode(rawValue: id) else { return }
            if self.isProfileIntended {
                if peerMediaProfileSectionIsUserChoice(currentIds: self.declaredSectionIds, appliedIds: self.appliedProfileTabIds) {
                    self.clearProfileModeRequest()
                }
            } else {
                self.didSelect(mode)
            }
        }
        libraries.implementAction("peerMedia.toggleSelection") { [weak self] _, _ in
            self?.toggleSelection()
        }
        libraries.implementAction("peerMedia.forwardSelected") { [weak self] _, _ in
            guard let self else { return }
            let presentation = self.interactions.presentation
            if !presentation.canInvokeBasicActions.forward {
                self.interactions.showRestrictionToast(MessageActionsPanelView.restrictionText(for: presentation))
            } else {
                self.interactions.forwardSelectedMessages()
            }
        }
        libraries.implementAction("peerMedia.more") { [weak self] _, _ in
            self?.showMore()
        }
        libraries.implementAction("peerMedia.deleteSelected") { [weak self] _, _ in
            self?.interactions.deleteSelectedMessages()
        }
        libraries.implementAction("peerMedia.toggleSearch") { [weak self] _, _ in
            guard let self else { return }
            self.cancelInitialPrewarm()
            switch peerMediaSearchKind(self.mode) {
            case .members:
                self.searchMembers()
            case .page:
                self.mode.flatMap { self.searchable(for: $0) }?.toggleSearch()
            case .none:
                break
            }
        }
        libraries.implementAction("peerMedia.search") { [weak self] args, _ in
            guard let self, let mode = self.mode, let searchable = self.searchable(for: mode) else { return }
            searchable.setSearchValue(.single(SearchState(state: .Focus, request: args.first?.text ?? "", responder: true)))
        }
        libraries.implementAction("peerMedia.visible") { [weak self] args, _ in
            guard let self else { return }
            if args.first?.isTruthy == true {
                self.scheduleNeighborPreparation()
                self.applyCaptureExclusion()
                if self.isCaptureProtected, self.captureToken == nil {
                    DispatchQueue.main.async { [weak self] in
                        self?.applyCaptureExclusion()
                    }
                }
            } else {
                self.suspendInitialPrewarm()
                self.closeSearch()
            }
        }
        return libraries
    }

    private func start() {
        guard !started else { return }
        started = true
        if myStoriesOnly {
            startMyStories()
            return
        }
        let selection = interactions.presentationUpdates
            |> map { Selection($0.value) }
            |> distinctUntilChanged
            |> deliverOnMainQueue
        selectionDisposable.set(selection.start(next: { [weak self] selection in
            self?.presentationChanged(selection)
        }))
        let peerId = self.peerId
        let firstPeerView = ValuePromise<Bool>(ignoreRepeated: true)
        let peerViews = isProfileIntended ? context.account.viewTracker.peerView(peerId) : context.account.postbox.peerView(id: peerId)
        peerDisposable.set((peerViews |> deliverOnMainQueue).start(next: { [weak self] view in
            guard let self else { return }
            let peer = peerViewMainPeer(view)
            self.peer = peer
            if let peer {
                self.updateCaptureExclusion(peer.id.isSecretChat || peer.isCopyProtected(cachedData: view.cachedData))
            }
            if self.isProfileIntended {
                self.updateProfilePeerStatus(view)
                firstPeerView.set(true)
            }
        }))
        if isProfileIntended {
            bindProfileReadiness(firstPeerView.get())
        }
        if isProfileIntended, let starGiftsProfile {
            let gifts = starGiftsProfile.state |> map { Array($0.gifts.prefix(3)) } |> distinctUntilChanged |> deliverOnMainQueue
            giftIconsDisposable.set(gifts.start(next: { [weak self] gifts in
                guard let self else { return }
                self.giftIcons = gifts.enumerated().compactMap { index, gift in
                    guard let file = peerMediaGiftIconFile(gift) else { return nil }
                    return GlassTabsView.Icon(id: gift.reference.map(AnyHashable.init) ?? AnyHashable(index), file: file)
                }
                self.updateGiftIcons(animated: true)
            }))
        }
        let hasLoom = (context as? LoomUIContextProviding)?.loomUI != nil
        let hasCommonGroupsHook = AppActions.isRegistered(.peerInfoMakeGroupsInCommonController)
        let tabs = peerMediaAvailableTabs(
            context: context, peerId: peerId, threadInfo: threadInfo, isProfileIntended: isProfileIntended,
            hasMembersPage: !isProfileIntended || hasLoom, hasCommonGroups: !isProfileIntended || hasCommonGroupsHook,
            hasSimilarChannels: !isProfileIntended || hasLoom, hasSimilarBots: !isProfileIntended || hasLoom,
            hasSaved: peerId != context.peerId && (!isProfileIntended || hasLoom), storyListContext: storyListContext,
            archiveStoryListContext: archiveStoryListContext, tagsList: Self.tagsList
        )
        let peer = context.account.postbox.peerView(id: peerId) |> map { peerViewMainPeer($0) }
        let counters = combineLatest(queue: .mainQueue(), modeValue.get(), peerMediaCounters(context: context, peerId: peerId, threadInfo: threadInfo, storyListContext: storyListContext, archiveStoryListContext: archiveStoryListContext))
        countersDisposable.set(counters.start(next: { [weak self] mode, result in
            guard let self else { return }
            if self.isProfileIntended {
                self.profileCounts = result
            }
            guard let mode else { return }
            switch peerMediaSubtitleSource(mode: mode, count: result[mode].flatMap(Int.init), isBot: self.peer?.isBot == true, inProfile: self.isProfileIntended) {
            case .memberStatus:
                self.updateProfileSubtitle(self.memberStatus, mode: mode)
            case let .counter(text):
                if self.isProfileIntended {
                    self.updateProfileSubtitle(.initialize(string: text, color: theme.colors.grayText, font: .normal(.text)), mode: mode)
                } else {
                    self.subtitleChanged?(text)
                }
            case .unchanged:
                break
            }
        }))
        let initialMode = pendingInitialMode?.mode
        tabsDisposable.set((combineLatest(queue: .mainQueue(), tabs, peer)).start(next: { [weak self] tabs, peer in
            guard let self else { return }
            let modes = peerMediaVisibleTabModes(tabs)
            let loaded = tabs.first?.hasLoaded ?? false
            let previousSubtitle = self.profileSubtitle
            if loaded || !self.isProfileIntended {
                self.tabIds = modes
            }
            self.notifySubtitleChanged(from: previousSubtitle)
            let initial = peerMediaInitialTab(self.pendingInitialMode, now: CACurrentMediaTime(), loaded: loaded, modes: modes)
            self.pendingInitialMode = initial.pending
            let requested = self.pendingProfileMode ?? self.mode
            let fallback = peerMediaProfileFallback(from: requested, available: modes)
            self.set([
                "ids": .list(modes.map { .int(Int($0.rawValue)) }),
                "loaded": .bool(loaded),
                "bot": .bool(peer?.isBot == true),
                "channel": .bool(peer is TelegramChannel && peer?.isChannel == true),
                "initial": initial.initial.map { .int(Int($0.rawValue)) } ?? .null,
                "fallback": fallback.map { .int(Int($0.rawValue)) } ?? .null,
            ])
            if loaded, modes.isEmpty, !self.isProfileIntended {
                self.clearVisibleMode()
                self.subtitleChanged?(nil)
            }
            if self.isProfileIntended {
                if loaded, !modes.isEmpty, let screen = self.screenProvider(), screen.isLoaded() {
                    screen.loomView?.updateNow()
                    self.prepareAttachedProfilePages()
                    self.syncProfilePage()
                }
                let readyMode = peerMediaProfileReadyMode(requested: requested, initial: initialMode, fallback: fallback, available: modes)
                self.profileReadyPageMode.set(readyMode)
                self.profileTabs.set(.single(PeerMediaTabsData(collections: modes, loaded: loaded)))
                if loaded, modes.isEmpty {
                    self.setProfileBlockVisible(false)
                    self.profileView?.removeFromSuperview()
                }
            }
        }))
    }

    private func bindProfileReadiness(_ peerViewReady: Signal<Bool, NoError>) {
        let pageData = profileReadyPageMode.get() |> mapToSignal { [weak self] mode -> Signal<Bool, NoError> in
            guard let self, let mode, let page = self.controller(for: "\(mode.rawValue)") else { return .single(true) }
            page.loadViewIfNeeded(self.screenProvider()?.view.bounds ?? .zero)
            return page.ready.get()
        }
        let tabsLoaded = profileTabs.get() |> map { $0.loaded }
        profileReady.set(peerMediaProfileReadiness(peerView: peerViewReady, pageData: pageData, tabsLoaded: tabsLoaded))
    }

    private func startMyStories() {
        mode = PeerMediaMyStories.mode
        set(["myStoriesOnly": .bool(true), "mode": .int(Int(PeerMediaMyStories.mode.rawValue))])
        let count = PeerMediaMyStories.totalCount(from: storyListContext)
        let subtitle = combineLatest(count, appearanceSignal) |> deliverOnMainQueue
        countersDisposable.set(subtitle.start(next: { [weak self] count, _ in
            guard let self else { return }
            if let screen = self.screenProvider(), screen.titleText != self.title {
                screen.titleText = self.title
            }
            self.subtitleChanged?(PeerMediaMyStories.subtitle(count: count))
        }))
    }

    private struct Selection: Equatable {
        let ids: Set<MessageId>?
        let isSelecting: Bool
        let isReporting: Bool
        let canDelete: Bool
        let canForward: Bool

        init(_ presentation: ChatPresentationInterfaceState) {
            ids = presentation.selectionState?.selectedIds
            isSelecting = presentation.isSelecting
            isReporting = presentation.reportMode != nil
            canDelete = presentation.canInvokeBasicActions.delete
            canForward = presentation.canInvokeBasicActions.forward
        }
    }

    private func presentationChanged(_ selection: Selection) {
        guard selection == Selection(interactions.presentation) else { return }
        if selection.isSelecting && !supportsEditing {
            stopSelection()
            return
        }
        if selection.ids != selectedIds {
            selectedIds = selection.ids
            updateBasicActions(selection.ids)
        }
        if selection.isSelecting != selecting {
            selecting = selection.isSelecting
            if selection.isSelecting { cancelInitialPrewarm() }
            selectingChanged(selection.isSelecting)
        }
        set([
            "hasMessageSelection": .bool(selection.ids != nil),
            "selected": selection.ids.map { .int($0.count) } ?? .null,
            "reporting": .bool(selection.isReporting),
            "canDelete": .bool(selection.canDelete),
            "canForward": .bool(selection.canForward),
        ])
    }

    private func updateBasicActions(_ ids: Set<MessageId>?) {
        guard let ids, !ids.isEmpty else {
            selectionMessagesDisposable.set(nil)
            interactions.update { $0.withUpdatedBasicActions((false, false)) }
            return
        }
        let context = self.context
        selectionMessagesDisposable.set((context.account.postbox.messagesAtIds(Array(ids)) |> deliverOnMainQueue).start(next: { [weak self] messages in
            guard let self else { return }
            let interactions = self.interactions
            let actions = peerMediaBasicActions(messages, selectedCount: ids.count, canDelete: { canDeleteMessage($0, account: context.account, chatLocation: interactions.chatLocation, mode: .history) }, canForward: { canForwardMessage($0, chatInteraction: interactions) })
            interactions.update { $0.withUpdatedBasicActions(actions) }
        }))
    }

    private func selectingChanged(_ selecting: Bool) {
        (mode.flatMap { controllers[$0] } as? StoryMediaController<Context>)?.toggleSelection()
        if !selecting {
            editing.set(false)
        }
        if let current = mode.flatMap({ controllers[$0] }), current.isLoaded(), let table = pageScrollable(current) {
            table.pageScrollToTop(animated: true, completion: { [weak self] _ in
                guard let self else { return }
                self.editing.set(self.interactions.presentation.isSelecting && self.mode == .members && self.canEditMembers)
            })
        } else {
            editing.set(selecting && mode == .members && canEditMembers)
        }
    }

    private func stopSelection() {
        interactions.update { $0.withoutSelectionState() }
        presentationChanged(Selection(interactions.presentation))
    }

    private func pageScrollable(_ controller: ViewController) -> PageScrollable? {
        if let page = controller as? LoomScreenController {
            return page
        }
        return (controller.view as? StoryMediaView)?.tableView
    }

    func makeTabsBar(_ screen: LoomScreenController) -> PeerMediaLoomTabsBar {
        let showsTabs = PeerMediaMyStories.showsTabs(myStoriesOnly: myStoriesOnly)
        let bar = PeerMediaLoomTabsBar(controller: screen, tabs: showsTabs ? .visible(context.account) : .hidden, inContent: true, isProfileIntended: isProfileIntended, menuItems: { [weak self] index in
            self?.tabMenuItems(index) ?? []
        })
        if showsTabs {
            bar.tabPressed = { [weak self] in self?.cancelInitialPrewarm() }
            bar.positionChanged = { [weak self] in
                guard let self else { return }
                self.scheduleNeighborPreparation()
                if self.isProfileIntended {
                    self.prepareAttachedProfilePages()
                    self.scheduleProfileSync()
                }
            }
        }
        if isProfileIntended {
            tabsBar = bar
            bar.headerOverflow = headerOverflow
            bar.isHeaderPinned = isProfileBlockVisible
            bar.profileAppearance = profileAppearance
            bar.tabsView.tintColor = profileAppearance?.fill.withAlphaComponent(0.88)
            bar.selectProfileTab = { [weak self] index in
                guard let self, self.tabIds.indices.contains(index) else { return }
                self.clearProfileModeRequest()
                self.requestProfileMode(self.tabIds[index], clickedTab: true)
            }
            bar.scrollPage = { [weak self] event in
                guard let table = self?.mainTable else { return false }
                table.pageScrollWheel(with: event)
                return true
            }
            updateGiftIcons(animated: false)
        }
        return bar
    }

    private func updateGiftIcons(animated: Bool) {
        tabsBar?.setGiftIcons(giftIcons, at: tabIds.firstIndex(of: .gifts), animated: animated)
    }

    func attachProfileView(_ view: PeerMediaLoomProfileView, screen: LoomScreenController) {
        profileView = view
        view.didMoveToWindow = { [weak self] in
            self?.profileViewDidMoveToWindow()
        }
        profileViewDidMoveToWindow()
        view.layer?.masksToBounds = headerOverflow == nil
        screen.view.background = .clear
        screen.view.layer?.masksToBounds = false
        screen.loomView?.backgroundToken = "clear"
        screen.onStateUpdate = { [weak self] in
            guard let self else { return }
            self.appliedProfileTabIds = self.declaredSectionIds
            self.updateProfileBarButtons()
            self.prepareAttachedProfilePages()
            self.scheduleProfileSync()
            self.scheduleNeighborPreparation()
        }
        screen.centerBarView.text = profileTitle
        screen.centerBarView.status = profileStatus
        updateProfileBarButtons()
        prepareAttachedProfilePages()
        scheduleProfileSync()
        scheduleNeighborPreparation()
    }

    private var shownProfileMode: PeerMediaCollectionMode? {
        guard !tabIds.isEmpty, let id = screenProvider()?.selectedSectionId,
              let raw = Int32(id), let mode = PeerMediaCollectionMode(rawValue: raw),
              let controller = controllers[mode], controller.isLoaded(), controller.view.superview != nil else { return nil }
        return mode
    }

    private var declaredSectionIds: [String]? {
        guard case let .record(tabs)? = screenProvider()?.loomView?.runtime.value(of: "tabs") else { return nil }
        return tabs["ids"]?.asList?.compactMap(\.asString)
    }

    var mainTable: PageScrollable? {
        shownProfileMode.flatMap { controllers[$0] }.flatMap(pageScrollable)
    }

    var headerOverflow: CGFloat? {
        get { profileScroll.headerOverflow }
        set {
            guard newValue != profileScroll.headerOverflow else { return }
            profileScroll.headerOverflow = newValue
            tabsBar?.headerOverflow = newValue
            profileView?.layer?.masksToBounds = newValue == nil
            if let screen = screenProvider(), screen.isLoaded() {
                screen.updateContainerContentInsets(screen.containerContentInsets, transition: .immediate)
            }
            for case let page as LoomScreenController in controllers.values where !page.isLoaded() {
                profileScroll.prepareInitialInsets(page)
            }
            prepareAttachedProfilePages()
            scheduleProfileSync()
        }
    }

    private func scheduleProfileSync() {
        guard !profileSyncScheduled else { return }
        profileSyncScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.syncProfilePage()
        }
    }

    private func prepareAttachedProfilePages() {
        for view in tabsBar?.attachedPageViews ?? [] {
            let page: ViewController
            if let known = profilePageControllers.object(forKey: view) {
                page = known
            } else {
                guard let attached = controllers.values.first(where: { $0.isLoaded() && $0.view === view }) else { continue }
                profilePageControllers.setObject(attached, forKey: view)
                page = attached
            }
            prepareProfilePage(page)
        }
    }

    private func prepareProfilePage(_ page: ViewController) {
        if let table = pageScrollable(page) {
            profileScroll.prepare(page.view, table: table)
        }
    }

    private func syncProfilePage() {
        profileSyncScheduled = false
        updateGiftIcons(animated: false)
        applyPendingProfileMode()
        let next = shownProfileMode
        let previous = mode
        guard previous != next else { return }
        if let previous, let page = controllers[previous], page.isLoaded() {
            pageScrollable(page)?.pageExternalScroll = nil
        }
        let change = peerMediaProfilePageChange(from: previous, to: next, tabs: tabIds)
        currentMainPage?(mainTable, change.animated, change.updated)
        if let next {
            didSelect(next)
        } else {
            clearVisibleMode()
        }
    }

    private func clearProfileModeRequest() {
        pendingInitialMode = nil
        pendingProfileMode = nil
        appliedProfileFallback = nil
    }

    func setMode(_ mode: PeerMediaCollectionMode) {
        clearProfileModeRequest()
        pendingProfileMode = mode
        applyPendingProfileMode()
    }

    private func applyPendingProfileMode() {
        guard let pendingProfileMode else { return }
        let resolution = peerMediaProfileMode(pendingProfileMode, loaded: snapshot["loaded"]?.isTruthy == true, available: tabIds)
        guard let selected = resolution.selected, selected != appliedProfileFallback,
              let ids = declaredSectionIds,
              ids == tabIds.map({ "\($0.rawValue)" }) else { return }
        self.pendingProfileMode = resolution.pending
        appliedProfileFallback = resolution.pending == nil ? nil : selected
        requestProfileMode(selected, clickedTab: false)
    }

    private func requestProfileMode(_ mode: PeerMediaCollectionMode, clickedTab: Bool) {
        guard tabIds.contains(mode) else { return }
        if mode == shownProfileMode {
            let table = mainTable
            if let reselect = peerMediaProfileReselect(mode, shown: mode, clickedTab: clickedTab, hasTable: table != nil) {
                currentMainPage?(table, reselect.animated, reselect.updated)
            }
        }
        guard let screen = screenProvider() else { return }
        if let selected = screen.selectedSectionId, selected != "\(mode.rawValue)", pendingProfileMode == nil {
            screen.selectSection(id: "\(mode.rawValue)")
        } else {
            _ = screen.handle("profileMode", [.int(Int(mode.rawValue))])
        }
    }

    func selectStoryAlbum(_ album: Int32) {
        (controller(for: "\(PeerMediaCollectionMode.stories.rawValue)") as? StoryMediaController<Context>)?.selectAlbum(album)
    }

    func selectGiftsAlbum(_ album: Int32) {
        guard profileHasGifts else { return }
        _ = controller(for: "\(PeerMediaCollectionMode.gifts.rawValue)")
        giftsExternalArguments?.setAlbum(album)
    }

    func escapeSelection() -> KeyHandlerResult {
        let stories = shownProfileMode.flatMap { controllers[$0] } as? StoryMediaController<Context>
        switch peerMediaProfileEscape(selecting: interactions.presentation.isSelecting, showingStoryPage: stories != nil) {
        case .clearSelection:
            interactions.update { $0.withoutSelectionState() }
            return .invoked
        case .storyPage:
            return stories?.escapeKeyAction() ?? .rejected
        case .pass:
            return .rejected
        }
    }

    var unableToHide: Bool {
        !peerMediaProfileCanHide(searching: snapshot["searching"]?.isTruthy == true, selecting: selecting, mode: shownProfileMode, mediaIsAtTop: mediaGridPage.onTheTop)
    }

    func setProfileBlockVisible(_ visible: Bool) {
        guard isProfileBlockVisible != visible, let screen = screenProvider(), screen.isLoaded() else { return }
        isProfileBlockVisible = visible
        tabsBar?.isHeaderPinned = visible
        if visible {
            syncProfilePresentation(screen)
            scheduleNeighborPreparation()
            if let profile = navigationProvider()?.controller as? PeerInfoController<Context> {
                profileNavigationOwner = profile
                updateProfileBarButtons()
                profile.swapNavigationBar(leftView: screen.leftBarView, centerView: screen.centerBarView, rightView: screen.rightBarView, animation: .none)
            }
        } else {
            suspendInitialPrewarm()
            for controller in controllers.values where controller.isLoaded() && controller.view.superview != nil {
                if let table = pageScrollable(controller), table.pageOffset.y != -table.pageInsets.top {
                    table.pageScroll(toY: -table.pageInsets.top)
                }
            }
            syncProfilePresentation(screen)
            if let profile = profileNavigationOwner, navigationProvider()?.controller === profile {
                profile.swapNavigationBar(leftView: profile.leftBarView, centerView: profile.centerBarView, rightView: profile.rightBarView, animation: .none)
            }
            profileNavigationOwner = nil
        }
    }

    func setProfileActive(_ active: Bool) {
        isProfileActive = active
        if let screen = screenProvider() {
            syncProfilePresentation(screen)
        }
        if active {
            scheduleNeighborPreparation()
        } else {
            suspendInitialPrewarm()
        }
    }

    private func syncProfilePresentation(_ screen: LoomScreenController) {
        let presented = isProfileActive && isProfileBlockVisible
        guard isProfileScreenPresented != presented else { return }
        isProfileScreenPresented = presented
        if presented {
            screen.viewWillAppear(false)
            screen.viewDidAppear(false)
            updateProfileKeyHandler()
        } else {
            removeProfileKeyHandler()
            screen.viewWillDisappear(false)
            screen.viewDidDisappear(false)
        }
    }

    private func updateProfileKeyHandler() {
        let window = isProfileScreenPresented ? profileView?.window as? Window : nil
        guard profileKeyWindow !== window else { return }
        removeProfileKeyHandler()
        profileKeyWindow = window
        window?.set(handler: { [weak self] event in
            guard let self else { return .rejected }
            return peerMediaTabResult(modifierFlags: event.modifierFlags, searching: self.snapshot["searching"]?.isTruthy == true)
        }, with: profileKeyOwner, for: .Tab, priority: .modal)
    }

    private func removeProfileKeyHandler() {
        profileKeyWindow?.remove(object: profileKeyOwner, for: .Tab)
        profileKeyWindow = nil
    }

    func setProfileAppearance(_ appearance: PeerInfoCardAppearance?) {
        guard profileAppearance != appearance else { return }
        profileAppearance = appearance
        let rowTheme = appearance?.mediaRowTheme
        set([
            "surface": peerMediaSelectionSurface(inProfile: isProfileIntended, rowTheme: rowTheme),
            "selectionIcons": selectionIconLayout(isProfileIntended ? rowTheme?.textColor : nil),
        ])
        profileRowTheme.set(rowTheme)
        tabsBar?.profileAppearance = appearance
        tabsBar?.tabsView.tintColor = appearance?.fill.withAlphaComponent(0.88)
        screenProvider()?.refreshSearchBandStyle()
        (controllers[.stories] as? StoryMediaController<Context>)?.setProfileTheme(rowTheme?.storyMediaColors)
        (controllers[.archiveStories] as? StoryMediaController<Context>)?.setProfileTheme(rowTheme?.storyMediaColors)
        giftsExternalArguments?.setProfileColors(rowTheme?.backgroundColor, rowTheme?.grayTextColor)
        updateProfileBarButtons()
        if profileView?.window == nil {
            mainTable?.pageReload()
        }
    }

    private func selectionIconLayout(_ foreground: NSColor?) -> Value {
        guard let foreground, let screen = screenProvider() else { return .null }
        if let selectionImages {
            return selectionImages.layout(for: foreground)
        }
        let source = PeerMediaSelectionImages(fallback: screen.images ?? (context as? LoomUIContextProviding)?.loomImages)
        selectionImages = source
        screen.images = source
        return source.layout(for: foreground)
    }

    private func updateProfileBarButtons() {
        guard let screen = screenProvider() else { return }
        let bars = screen.barButtonViews
        if !myStoriesOnly { _ = actionMenuButton() }
        let search = bars["search"] as? ImageButton
        let action = (bars["edit"] ?? bars["more"] ?? bars["select"]) as? ImageButton
        let currentTheme = theme
        let colored = profileAppearance != nil
        let tint = profileNavigationOwner?.editButton?.glassTintColor
        let style = ProfileBarStyle(
            theme: ObjectIdentifier(currentTheme), language: ObjectIdentifier(appAppearance.language), whiteIcons: colored,
            whiteDoneTitle: profileNavigationOwner == nil ? colored : tint != nil,
            editColor: bars["edit"] == nil ? nil : profileAppearance?.mediaRowTheme.textColor ?? currentTheme.colors.text, tint: tint
        )
        let sameSearch = styledSearchButton === search
        let sameAction = styledActionButton === action
        let previous = appliedBarStyle
        guard previous != style || !sameSearch || !sameAction else { return }
        styledSearchButton = search
        styledActionButton = action
        appliedBarStyle = style
        let appearanceChanged = previous?.theme != style.theme || previous?.language != style.language
        let iconsChanged = appearanceChanged || previous?.whiteIcons != style.whiteIcons
        if let search, iconsChanged || !sameSearch {
            let icon = currentTheme.icons.chatSearch
            search.set(image: style.whiteIcons ? icon.highlight(color: .white) : icon, for: .Normal)
        }
        if let done = action as? TextButton {
            if appearanceChanged || previous?.whiteDoneTitle != style.whiteDoneTitle || !sameAction {
                done.set(color: style.whiteDoneTitle ? .white : currentTheme.colors.text, for: .Normal)
            }
        } else if let action, iconsChanged || previous?.editColor != style.editColor || !sameAction {
            if let color = style.editColor {
                action.set(image: currentTheme.icons.composeNewChat.highlight(color: color), for: .Normal)
            } else {
                let icon = currentTheme.icons.chatActions
                action.set(image: style.whiteIcons ? icon.highlight(color: .white) : icon, for: .Normal)
            }
        }
        if appearanceChanged || previous?.tint != tint || !sameSearch || !sameAction {
            for button in [search, action].compactMap({ $0 }) {
                button.glassTintColor = tint
                (button.additionalGlassEffectView as? LiquidGlassView)?.customTint = tint
            }
        }
    }

    private var profileTitle: NSAttributedString?

    var profileSubtitle: ProfileMediaSubtitle {
        ProfileMediaSubtitle(text: profileStatus ?? NSAttributedString(string: ""), tabId: subtitleMode?.rawValue, tabIndex: subtitleMode.flatMap { tabIds.firstIndex(of: $0) })
    }

    private func updateProfileSubtitle(_ status: NSAttributedString?, mode: PeerMediaCollectionMode) {
        let previous = profileSubtitle
        if profileStatus != status {
            screenProvider()?.centerBarView?.status = status
        }
        profileStatus = status
        subtitleMode = mode
        notifySubtitleChanged(from: previous)
    }

    private func notifySubtitleChanged(from previous: ProfileMediaSubtitle) {
        if isProfileBlockVisible && previous != profileSubtitle {
            embeddedSubtitleChanged?()
        }
    }

    private func updateProfilePeerStatus(_ peerView: PeerView) {
        let context = self.context
        let online: Signal<(total: Int32?, recent: Int32), NoError>
        if let cached = peerView.cachedData as? CachedChannelData, let peer, peer.isGroup || peer.isSupergroup || peer.isGigagroup {
            let manager = context.peerChannelMemberCategoriesContextsManager
            if peerMediaProfileUsesRecentOnlineCount(memberCount: cached.participantsSummary.memberCount) {
                online = manager.recentOnline(peerId: peerId) |> map { (nil, $0) }
            } else {
                online = manager.recentOnlineSmallCounts(peerId: peerId) |> map { ($0.total, $0.recent) }
            }
        } else {
            online = .single((nil, 0))
        }
        onlineMemberCountDisposable.set((online |> deliverOnMainQueue).start(next: { [weak self] total, recent in
            guard let self else { return }
            let status = stringStatus(for: peerView, context: context, theme: PeerStatusStringTheme(titleFont: .medium(.title)), onlineMemberCount: recent, memberCount: total)
            self.profileTitle = status.title
            self.screenProvider()?.centerBarView?.text = status.title
            self.memberStatus = status.status
            if self.mode == .members {
                self.updateProfileSubtitle(status.status, mode: .members)
            }
        }))
    }

    func updateNavigation(_ navigation: NavigationViewController?) {
        for controller in controllers.values {
            controller.navigationController = navigation
        }
    }

    func inheritAnalyticsContext(_ inherited: AnalyticsContext) {
        inheritPeerMediaAnalyticsContext(engine: context.engine, peerId: peerId, current: origin, inherited: inherited, interactions: interactions, children: controllers.values) { updated in
            origin = updated
            screenProvider()?.analyticsContext = updated
        }
    }

    private func toggleSelection() {
        if myStoriesOnly {
            PeerMediaMyStories.toggleSelection(in: controllers)
            return
        }
        if interactions.presentation.selectionState != nil {
            stopSelection()
        } else {
            startSelection()
        }
    }

    private func startSelection() {
        guard supportsEditing, interactions.presentation.selectionState == nil else { return }
        interactions.update { $0.withSelectionState() }
        presentationChanged(Selection(interactions.presentation))
    }

    private var supportsEditing: Bool {
        guard let mode, let current = controllers[mode] else { return false }
        return peerMediaSupportsMessageSelection(mode) || (mode == .members && canEditMembers) || current is StoryMediaController<Context>
    }

    private func updateMembersEditingAvailability(_ value: Bool) {
        guard canEditMembers != value else { return }
        canEditMembers = value
        if mode == .members {
            if !value { stopSelection() }
            updateActions()
        }
    }

    private func menuItems() -> [ContextMenuItem] {
        if myStoriesOnly {
            return myStoriesController.map { PeerMediaMyStories.menu(for: $0).contextItems } ?? []
        }
        let current = mode.flatMap { controllers[$0] }
        let items: [ContextMenuItem]
        if mode == .gifts {
            items = giftsExternalArguments?.menuItems() ?? []
        } else if let stories = current as? StoryMediaController<Context> {
            items = stories.profileMenuItems(select: { [weak self] in self?.startSelection() })
        } else {
            items = current?.menuItems() ?? []
        }
        if !items.isEmpty { return items }
        guard supportsEditing else { return [] }
        return [ContextMenuItem(L.chat.contextEdit1, handler: { [weak self] in
            self?.startSelection()
        }, itemImage: MenuAnimation.menu_edit.value)]
    }

    private func updateActions() {
        set([
            "supportsEditing": .bool(supportsEditing),
            "supportsMessageSelection": .bool(peerMediaSupportsMessageSelection(mode)),
            "actions": .list(menuItems().map { item in
                .record(["separator": .bool(item.isSeparatorItem), "edit": .bool(item.title == L.chat.contextEdit1),
                         "enabled": .bool(item.isEnabled), "handler": .bool(item.handler != nil), "submenu": .bool(item.submenu != nil)])
            }),
        ])
    }

    func tabMenuItems(_ index: Int) -> [ContextMenuItem] {
        guard let profileTab = peerMediaMainTab(index: index, tabs: tabIds, isOwnPeer: context.peerId == peerId, canEditGroupInfo: peer?.groupAccess.canEditGroupInfo == true) else { return [] }
        let context = self.context
        let peerId = self.peerId
        return [ContextMenuItem(L.profileTab.contextMenuSetAsMain, handler: {
            _ = context.engine.peers.setMainProfileTab(peerId: peerId, tab: profileTab).start()
        })]
    }

    private func showMore() {
        if myStoriesOnly {
            myStoriesMenuButton("more")?.showContextMenu()
            return
        }
        let items = menuItems()
        guard items.contains(where: { !$0.isSeparatorItem }) else { return }
        if let button = actionMenuButton() {
            _ = button.accessibilityPerformShowMenu()
        } else {
            screenProvider()?.showMenu(items)
        }
    }

    private func actionMenuButton() -> Control? {
        guard let bars = screenProvider()?.barButtonViews, let button = (bars["more"] ?? bars["edit"]) as? Control else { return nil }
        if button.contextMenu == nil {
            button.contextMenu = { [weak self] in
                guard let self, !self.interactions.presentation.isSelecting else { return nil }
                let items = self.menuItems()
                guard items.contains(where: { !$0.isSeparatorItem }) else { return nil }
                let menu = ContextMenu(betterInside: true)
                for item in items { menu.addItem(item) }
                return menu
            }
        }
        return button
    }

    private var myStoriesController: PeerMediaMyStoriesPage? {
        PeerMediaMyStories.page(in: controllers)
    }

    func bindChrome(to screen: LoomScreenController) {
        chromeDisposable.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.screenProvider()?.isLoaded() == true else { return }
                self.updateActions()
                self.appliedBarStyle = nil
                self.updateProfileBarButtons()
            }
        }))
        screen.onEvent = { [weak self, weak screen] name, args in
            guard let self, let screen else { return }
            switch name {
            case "directEdit":
                guard !self.myStoriesOnly, !self.interactions.presentation.isSelecting else { return }
                if let item = peerMediaDirectEditItem(self.menuItems(), supportsEditing: self.supportsEditing) {
                    item.handler?()
                } else {
                    self.updateActions()
                    self.showMore()
                }
            case "tab":
                Self.handleTab(searching: args.first?.isTruthy == true, on: screen)
            case "myStoriesEscape":
                if PeerMediaMyStories.escapeOutcome(self.myStoriesController?.escapeKeyAction()) == .pass {
                    screen.passKey()
                }
            default:
                break
            }
        }
        if myStoriesOnly {
            Self.myStoriesMarker(for: screen).isMyStories = true
            screen.onStateUpdate = { [weak self] in
                for id in PeerMediaMyStories.menuButtonIds {
                    _ = self?.myStoriesMenuButton(id)
                }
            }
        } else if !isProfileIntended {
            screen.onStateUpdate = { [weak self] in
                self?.updateProfileBarButtons()
                self?.scheduleNeighborPreparation()
            }
        }
    }

    private static func handleTab(searching: Bool, on screen: LoomScreenController) {
        guard let event = NSApp.currentEvent, event.type == .keyDown, event.keyCode == peerMediaTabKeyCode else {
            screen.passKey()
            return
        }
        switch peerMediaTabResult(modifierFlags: event.modifierFlags, searching: searching) {
        case .rejected:
            screen.passKey()
        case .invokeNext:
            (screen.firstResponder() as? SearchTextField)?.keyDown(with: event)
        case .invoked:
            break
        }
    }

    private func myStoriesMenuButton(_ id: String) -> Control? {
        guard let button = screenProvider()?.barButtonViews[id] as? Control else { return nil }
        if button.contextMenu == nil {
            button.contextMenu = { [weak self] in
                guard let stories = self?.myStoriesController else { return nil }
                return PeerMediaMyStories.menu(for: stories)
            }
        }
        return button
    }

    private func set(_ values: [String: Value]) {
        for (key, value) in values {
            snapshot[key] = value
        }
        state.set(.record(snapshot))
    }

    private func didSelect(_ mode: PeerMediaCollectionMode) {
        guard !myStoriesOnly, self.mode != mode else { return }
        if snapshot["searching"]?.isTruthy == true {
            searchDisposable.set(nil)
            closeSearch()
        }
        if !(peerMediaSupportsMessageSelection(self.mode) && peerMediaSupportsMessageSelection(mode)) {
            stopSelection()
        }
        self.mode = mode
        _ = controller(for: "\(mode.rawValue)")
        updateActions()
        if isProfileIntended, pendingProfileMode == nil {
            profileReadyPageMode.set(mode)
        }
        modeValue.set(mode)
        let searchable = self.searchable(for: mode)
        screenProvider()?.searchIsLoading = false
        set([
            "mode": .int(Int(mode.rawValue)),
            "hasSearchablePage": .bool(searchable != nil),
            "searching": .bool(false),
            "hasMessageSelection": .bool(interactions.presentation.selectionState != nil),
        ])
        searchDisposable.set(searchable?.mediaSearchValue.start(next: { [weak self] value in
            guard let self else { return }
            self.screenProvider()?.searchIsLoading = value.isLoading
            let searching = value.state.state == .Focus
            if self.snapshot["searching"]?.isTruthy != searching {
                self.set(["searching": .bool(searching)])
            }
        }))
    }

    private func closeSearch() {
        guard let mode, let searchable = searchable(for: mode) else { return }
        searchable.setSearchValue(.single(SearchState(state: .None, request: nil)))
    }

    private func clearVisibleMode() {
        guard mode != nil else { return }
        searchDisposable.set(nil)
        closeSearch()
        stopSelection()
        mode = nil
        updateActions()
        modeValue.set(nil)
        screenProvider()?.searchIsLoading = false
        set(["mode": .null, "hasSearchablePage": .bool(false), "searching": .bool(false), "hasMessageSelection": .bool(false)])
    }

    private func updateCaptureExclusion(_ isProtected: Bool) {
        isCaptureProtected = isProtected
        if isProtected {
            applyCaptureExclusion()
        } else {
            removeCaptureExclusion()
        }
    }

    private func profileViewDidMoveToWindow() {
        if captureWindow !== profileView?.window {
            removeCaptureExclusion()
        }
        applyCaptureExclusion()
        updateProfileKeyHandler()
    }

    private func applyCaptureExclusion() {
        guard isCaptureProtected, captureToken == nil else { return }
        let screen = screenProvider()
        let view = isProfileIntended ? profileView : screen?.view
        let window = isProfileIntended ? view?.window : screen?.window
        guard let view, let window else { return }
        captureToken = accountCaptureExclusionManager(for: context)?.addExclusion(for: window, view: view)
        captureWindow = window
    }

    private func removeCaptureExclusion() {
        if let token = captureToken, let window = captureWindow {
            accountCaptureExclusionManager(for: context)?.removeExclusion(token, for: window)
        }
        captureToken = nil
        captureWindow = nil
    }

    private func searchMembers() {
        let context = self.context
        let peerId = self.peerId
        let behavior: SelectPeersBehavior = peerId.namespace == Namespaces.Peer.CloudGroup ? SelectGroupMembersBehavior(peerId: peerId, limit: 1, settings: []) : SelectChannelMembersBehavior(peerId: peerId, peerChannelMemberContextsManager: context.peerChannelMemberCategoriesContextsManager, limit: 1, settings: [])
        _ = (selectModalPeers(window: context.window, context: context, title: L.selectPeers.titleSearchMembers, behavior: behavior) |> deliverOnMainQueue |> map { $0.first }).start(next: { peerId in
            if let peerId {
                PeerInfoController<Context>.push(navigation: context.bindings.rootNavigation(), context: context, peerId: peerId)
            }
        })
    }

    private func searchable(for mode: PeerMediaCollectionMode) -> (any PeerMediaSearchable)? {
        switch mode {
        case .photoOrVideo:
            return mediaGridPage
        case .gifs:
            return gifsPage
        case .file, .webpage, .music, .voice:
            _ = controller(for: "\(mode.rawValue)")
            return listSearches[mode]
        case .savedMessages:
            return savedMessagesSearch
        case .saved:
            _ = controller(for: "\(mode.rawValue)")
            return savedSearch
        default:
            return nil
        }
    }

    static var tagsList: [PeerMediaCollectionMode] {
        return [.members, .stories, .archiveStories, .photoOrVideo, .saved, .file, .webpage, .music, .voice, .gifs, .commonGroups, .similarChannels, .similarBots, .gifts]
    }

    private func cancelInitialPrewarm() {
        didStartInitialPrewarm = true
        suspendInitialPrewarm()
    }

    private func suspendInitialPrewarm() {
        scheduledPrewarm = nil
        neighborPreparation.cancel()
    }

    private func scheduleNeighborPreparation() {
        guard !didStartInitialPrewarm, allowsPaging, !myStoriesOnly,
              !isProfileIntended || isProfileScreenPresented,
              let id = screenProvider()?.selectedSectionId,
              let raw = Int32(id), let mode = PeerMediaCollectionMode(rawValue: raw),
              openingMode.map({ $0 == mode || !tabIds.contains($0) }) != false,
              let page = controllers[mode], page.isLoaded(), let container = page.view.superview,
              let window = container.window, !container.bounds.isEmpty,
              let next = peerMediaNextLikelyTab(after: mode, in: tabIds),
              scheduledPrewarm?.shown != mode || scheduledPrewarm?.next != next,
              let nextPage = controllers[next] else { return }
        scheduledPrewarm = (mode, next)
        neighborPreparation.schedule(after: page, in: window, prepareProfileLayout: isProfileIntended, onInteraction: { [weak self] in
            self?.didStartInitialPrewarm = true
            self?.scheduledPrewarm = nil
        }) { [weak self, weak container, weak window] step in
            guard let self else { return false }
            guard let container, let window, let screen = self.screenProvider(), self.allowsPaging,
                  !self.isProfileIntended || self.isProfileScreenPresented, container.window === window,
                  screen.selectedSectionId == id, !container.bounds.isEmpty,
                  peerMediaNextLikelyTab(after: mode, in: self.tabIds) == next else {
                self.scheduledPrewarm = nil
                return false
            }
            switch step {
            case .load:
                self.didStartInitialPrewarm = true
                nextPage.loadViewIfNeeded(container.bounds)
            case .layout:
                self.profilePageControllers.setObject(nextPage, forKey: nextPage.view)
                self.prepareProfilePage(nextPage)
                if let count = self.profileCounts[next],
                   let text = peerMediaCounterText(next, count: Int(count), isBot: self.peer?.isBot == true) {
                    self.prepareCounterText(text, scale: window.backingScaleFactor)
                }
            case .mount:
                screen.prepareSection(id: "\(next.rawValue)")
            }
            return true
        }
    }

    private func prepareCounterText(_ text: String, scale: CGFloat) {
        DispatchQueue.global(qos: .utility).async {
            let font = NSFont.systemFont(ofSize: FontSize.text, weight: .regular)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]) as CFAttributedString)
            let width = Int(ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) * scale)) + 8
            let height = Int(ceil((CTFontGetAscent(font) + CTFontGetDescent(font)) * scale)) + 8
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
            context.setAllowsFontSubpixelPositioning(true)
            context.setShouldSubpixelPositionFonts(true)
            context.setShouldSmoothFonts(false)
            context.scaleBy(x: scale, y: scale)
            context.textPosition = CGPoint(x: 2, y: CTFontGetDescent(font) + 2)
            CTLineDraw(line, context)
        }
    }

    func controller(for id: String) -> ViewController? {
        guard let raw = Int32(id), let mode = PeerMediaCollectionMode(rawValue: raw) else { return nil }
        guard !myStoriesOnly || mode == PeerMediaMyStories.mode else { return nil }
        if let controller = controllers[mode] {
            return controller
        }
        guard let controller = makeController(mode) else { return nil }
        controllers[mode] = controller
        if let page = controller as? LoomScreenController {
            let updated = page.onStateUpdate
            page.onStateUpdate = { [weak self, weak page] in
                updated?()
                guard let self, let page else { return }
                if mode == .members {
                    self.updateMembersEditingAvailability(page.loomView?.runtime.value(of: "canEdit")?.isTruthy == true)
                }
                if self.mode == mode { self.updateActions() }
            }
        }
        if self.mode == mode { updateActions() }
        controller.analyticsContext = origin
        if isProfileIntended {
            controller.navigationController = navigationProvider()
            if let screen = controller as? LoomScreenController {
                profileScroll.prepareInitialInsets(screen)
            }
        }
        return controller
    }

    private func makeController(_ mode: PeerMediaCollectionMode) -> ViewController? {
        let context = self.context
        let peerId = self.peerId
        let profileTheme = profileRowTheme.get()
        let mediaColors: Signal<PeerMediaProfileColors?, NoError> = profileTheme |> map { theme in
            theme.map { PeerMediaProfileColors(backgroundColor: $0.backgroundColor, textColor: $0.textColor, accentColor: $0.accentColor, borderColor: $0.borderColor, grayForeground: $0.grayForeground, grayTextColor: $0.grayTextColor, selectedImage: $0.selectedImage, unselectedImage: $0.unselectedImage) }
        }
        switch mode {
        case .photoOrVideo:
            return PeerMediaPhotosController(context: context, chatInteraction: interactions, threadInfo: threadInfo, peerId: peerId, tags: .photoOrVideo, isEmbeddedInProfile: isProfileIntended, page: mediaGridPage, profileTheme: mediaColors)
        case .gifs:
            return PeerMediaPhotosController(context: context, chatInteraction: interactions, threadInfo: threadInfo, peerId: peerId, tags: .gif, isEmbeddedInProfile: isProfileIntended, page: gifsPage, profileTheme: mediaColors)
        case .file, .webpage, .music, .voice:
            let search = PeerMediaListSearch()
            listSearches[mode] = search
            let controller = PeerMediaListLoomController(context: context, peerId: peerId, threadInfo: threadInfo, tags: mode.tagsValue, chatInteraction: interactions, search: search, profileTheme: mediaColors, analyticsContext: origin)
            controller?.isEmbeddedPage = true
            controller?.pageElasticity = .none
            return controller
        case .members:
            let members = PeerMediaGroupMembersController(context: context, peerId: peerId, editing: editing.get(), profileTheme: profileTheme, analyticsContext: origin)
            members?.isEmbeddedPage = true
            members?.pageElasticity = .none
            return members
        case .stories, .archiveStories:
            let archived = mode == .archiveStories
            let availableContext = archived ? archiveStoryListContext : storyListContext
            guard let listContext = availableContext else { return nil }
            let stories = StoryMediaController(context: context, peerId: peerId, listContext: listContext, isArchived: archived, isEmbeddedInProfile: isProfileIntended)
            stories.navigationController = navigationProvider()
            stories.menuItemsUpdated = { [weak self, weak stories] in
                guard let self, let stories, self.mode == mode, self.controllers[mode] === stories else { return }
                self.updateActions()
            }
            if myStoriesOnly {
                stories.parentController = self
                stories.onSelectionChanged = { [weak self] selecting in
                    self?.set(["storySelecting": .bool(selecting)])
                }
            } else if isProfileIntended {
                stories.parentController = self
                stories.setProfileTheme(profileAppearance?.mediaRowTheme.storyMediaColors)
            }
            if !myStoriesOnly {
                stories.parentToggleSelection = { [weak self] in
                    guard let self, self.mode == mode else { return }
                    self.toggleSelection()
                }
                if self.mode == mode && selecting {
                    stories.toggleSelection()
                }
            }
            return stories
        case .savedMessages:
            let saved = SavedPeersController(context: context, search: savedMessagesSearch)
            saved?.isEmbeddedPage = true
            return saved
        case .saved:
            let saved = PeerMediaSavedMessagesController(context: context, peerId: peerId, isEmbeddedInProfile: isProfileIntended, profileTheme: mediaColors, analyticsContext: origin)
            saved?.isEmbeddedPage = true
            if let saved {
                savedSearch.attach(saved)
            }
            return saved
        case .gifts:
            if isProfileIntended {
                return peerMediaProfileGiftsPage(isEligible: profileHasGifts, makeGifts: makeGiftsController)
            }
            return makeGiftsController()
        case .polls:
            let polls = PeerMediaPollsController(context: context, peerId: peerId, isEmbeddedInProfile: isProfileIntended, profileTheme: mediaColors, analyticsContext: origin)
            polls?.isEmbeddedPage = true
            return polls
        case .commonGroups:
            let common = PeerInfoAppActions.makeGroupsInCommonControllerObserved(context, peerId, profileTheme: profileTheme, analyticsContext: origin)
            return common
        case .similarChannels:
            let similar = SimilarChannelsController(context: context, peerId: peerId, recommendedChannels: nil, profileTheme: profileTheme, analyticsContext: origin, transparent: isProfileIntended)
            (similar as? LoomScreenController)?.isEmbeddedPage = true
            return similar
        case .similarBots:
            let similar = LoomScreens.controller(
                "peerinfo.similarbots",
                context: context,
                state: ["inProfile": .bool(isProfileIntended)],
                native: [
                    "peerId": peerId,
                    "profileTheme": profileTheme,
                    "analyticsContext": origin,
                ]
            )
            (similar as? LoomScreenController)?.isEmbeddedPage = true
            return similar
        }
    }

    private func makeGiftsController() -> ViewController? {
        var external: PeerMediaGiftsExternalArguments?
        let gifts = PeerMediaGiftsController(context: context, peerId: peerId, starGiftsProfile: starGiftsProfile, isEmbeddedInProfile: isProfileIntended, externalArguments: { external = $0 })
        giftsExternalArguments = external
        if let rowTheme = profileAppearance?.mediaRowTheme {
            external?.setProfileColors(rowTheme.backgroundColor, rowTheme.grayTextColor)
        }
        return gifts
    }

    private func configureInteractions() {
        let context = self.context
        let peerId = self.peerId
        let threadInfo = self.threadInfo
        interactions.forwardMessages = { messages in
            if let modal = ShareModalController(ForwardMessagesObject(context, messages: messages)) {
                showModal(with: modal, for: context.window)
            }
        }
        let openChat: (PeerId, ChatFocusTarget?, AnalyticsContext) -> Void = { [weak self] id, focusTarget, analyticsContext in
            let location: ChatLocation
            let mode: ChatMode
            if let threadInfo = threadInfo, peerId == id {
                location = .thread(threadInfo.message)
                if threadInfo.isMonoforumPost {
                    mode = .history
                } else {
                    mode = .thread(mode: .topic(origin: threadInfo.message.effectiveTopId))
                }
            } else {
                location = .peer(id)
                mode = .history
            }
            let navigation = peerMediaNavigation(self?.navigationProvider(), fallback: { context.bindings.rootNavigation() })
            PeerInfoAppActions.navigateToChatObserved(navigation, context, location, mode, focusTarget, threadInfo?.contextHolder, analyticsContext: analyticsContext)
        }
        interactions.focusMessageId = { _, focusMessageId, _ in
            openChat(peerId, focusMessageId, Analytics.shared.unresolvedContext())
        }
        interactions.inlineAudioPlayer = { [weak self] controller in
            let navigation = peerMediaNavigation(self?.navigationProvider(), fallback: { context.bindings.rootNavigation() })
            if let chat = navigation.first({ $0 is ChatController<Context> }) as? ChatController<Context> {
                chat.showInlineAudioPlayer(controller)
            } else {
                PeerInfoUIHooks.shared.showInlineAudioPlayer(controller, context)
            }
        }
        let openInfo: (PeerId, Bool, MessageId?, ChatInitialAction?, AnalyticsContext) -> Void = { [weak self] peerId, toChat, postId, _, analyticsContext in
            if toChat {
                openChat(peerId, .init(messageId: postId), analyticsContext)
            } else {
                let navigation = peerMediaNavigation(self?.navigationProvider(), fallback: { context.bindings.rootNavigation() })
                PeerInfoController<Context>.push(navigation: navigation, context: context, peerId: peerId, threadInfo: threadInfo, analyticsContext: analyticsContext)
            }
        }
        interactions.openInfo = { peerId, toChat, postId, action in
            openInfo(peerId, toChat, postId, action, Analytics.shared.unresolvedContext())
        }
        interactions.openInfoWithAnalytics = openInfo
        interactions.deleteMessages = { [weak self] messageIds, _ in
            guard let self, let peer = self.peer else { return }
            peerMediaDeleteMessages(context: context, peer: peer, peerId: peerId, interactions: self.interactions, messageIds: messageIds, disposable: self.deleteDisposable)
        }
    }
}

func inheritPeerMediaAnalyticsContext(engine: TelegramEngine, peerId: PeerId, current: AnalyticsContext?, inherited: AnalyticsContext, interactions: ChatInteraction, children: some Sequence<ViewController>, applyOrigin: (AnalyticsContext) -> Void) {
    let source: AnalyticsContext
    if let current, current.isExcluded || !inherited.isExcluded {
        source = current
    } else {
        source = inherited
    }
    let origin = Analytics.shared.captureContext(engine: engine, peerId: peerId, inherited: source)
    if origin.isExcluded {
        current?.scope?.exclude()
        interactions.inheritedAnalyticsContext?.scope?.exclude()
    }
    applyOrigin(origin)
    interactions.inheritedAnalyticsContext = origin
    for controller in children {
        if origin.isExcluded { controller.analyticsContext?.scope?.exclude() }
        if let current = controller.analyticsContext, current.isExcluded || (!origin.isExcluded && current.scope?.isValid != true) {
            controller.analyticsContext = Analytics.shared.captureContext(engine: engine, peerId: peerId, inherited: current)
        } else {
            controller.analyticsContext = origin
        }
    }
}

extension StoryMediaController: PeerMediaMyStoriesPage {}

extension PeerMediaLoomLibrary: StoryMediaParentController, StoryMediaParentView {
    var genericView: PeerMediaLoomLibrary<Context> { self }

    func changeState() {
        toggleSelection()
    }
}

final class PeerMediaNeighborPreparation {
    enum Step {
        case load, layout, mount
    }

    private static let interactionEvents: NSEvent.EventTypeMask = [
        .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel,
        .gesture, .beginGesture, .swipe, .magnify, .rotate, .pressure
    ]
    private static let minimumTimeBetweenSteps = 1.0 / 60.0
    private static var idleAfter: CFTimeInterval = 0
    static var clock: () -> CFTimeInterval = CACurrentMediaTime
    static func resetIdleDeadline() {
        idleAfter = 0
    }

    private let readyDisposable = MetaDisposable()
    private let quietPeriod: TimeInterval
    private var cancelDelay: (() -> Void)?
    private var idleObserver: CFRunLoopObserver?
    private var interactionMonitor: Any?
    private var prepareProfileLayout = false
    private var prepare: ((Step) -> Bool)?
    var scheduleDelay: (TimeInterval, @escaping () -> Void) -> () -> Void = { interval, fire in
        let timer = Foundation.Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { _ in
            fire()
        }
        return { timer.invalidate() }
    }

    init(quietPeriod: TimeInterval = 0.75) {
        self.quietPeriod = quietPeriod
    }

    deinit {
        cancel()
        readyDisposable.dispose()
    }

    func schedule(after page: ViewController, in window: NSWindow, prepareProfileLayout: Bool, onInteraction: (() -> Void)? = nil, prepare: @escaping (Step) -> Bool) {
        cancel()
        self.prepare = prepare
        self.prepareProfileLayout = prepareProfileLayout
        Self.idleAfter = max(Self.idleAfter, Self.clock() + quietPeriod)
        interactionMonitor = NSEvent.addLocalMonitorForEvents(matching: Self.interactionEvents) { [weak self, weak window] event in
            if let window, event.window === window || (event.window == nil && window.isKeyWindow) {
                self?.cancel()
                onInteraction?()
            }
            return event
        }
        readyDisposable.set((page.ready.get() |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _ in
            guard let self, self.prepare != nil else { return }
            Self.idleAfter = max(Self.idleAfter, Self.clock() + self.quietPeriod)
            self.waitForIdle(.load, after: self.quietPeriod)
        }))
    }

    func cancel() {
        guard prepare != nil else { return }
        prepare = nil
        readyDisposable.set(nil)
        cancelDelay?()
        cancelDelay = nil
        if let idleObserver {
            CFRunLoopObserverInvalidate(idleObserver)
            self.idleObserver = nil
        }
        if let interactionMonitor {
            NSEvent.removeMonitor(interactionMonitor)
            self.interactionMonitor = nil
        }
    }

    private func waitForIdle(_ step: Step, after interval: TimeInterval) {
        cancelDelay?()
        cancelDelay = scheduleDelay(interval) { [weak self] in
            guard let self else { return }
            self.cancelDelay = nil
            let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, Int.max) { [weak self] _, _ in
                guard let self else { return }
                self.idleObserver = nil
                let remaining = Self.idleAfter - Self.clock()
                if remaining > 0 {
                    self.waitForIdle(step, after: remaining)
                    return
                }
                guard self.prepare?(step) == true, self.prepare != nil else {
                    self.cancel()
                    return
                }
                Self.idleAfter = max(Self.idleAfter, Self.clock() + Self.minimumTimeBetweenSteps)
                switch step {
                case .load:
                    self.waitForIdle(.mount, after: Self.minimumTimeBetweenSteps)
                case .mount where self.prepareProfileLayout:
                    self.waitForIdle(.layout, after: Self.minimumTimeBetweenSteps)
                case .layout, .mount:
                    self.cancel()
                }
            }
            self.idleObserver = observer
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .defaultMode)
        }
    }
}

final class PeerMediaSavedSearch: PeerMediaSearchable {
    private weak var page: LoomScreenController?
    private let value = ValuePromise<MediaSearchState>(MediaSearchState(state: SearchState(state: .None, request: nil), animated: false, isLoading: false), ignoreRepeated: true)

    func attach(_ page: LoomScreenController) {
        self.page = page
        page.observe("search") { [weak self] value in
            self?.update(value)
        }
    }

    private func update(_ value: Value) {
        let fields: LoomRecord
        if case let .record(record) = value { fields = record } else { fields = LoomRecord() }
        let state = SearchState(state: fields["active"]?.isTruthy == true ? .Focus : .None, request: fields["query"]?.asString, responder: fields["responder"]?.isTruthy == true)
        self.value.set(MediaSearchState(state: state, animated: true, isLoading: false))
    }

    func toggleSearch() {
        _ = page?.handle("savedToggleSearch")
    }

    func setSearchValue(_ value: Signal<SearchState, NoError>) {
        _ = (value |> take(1)).start(next: { [weak self] state in
            _ = self?.page?.handle("savedEditSearch", [.bool(state.state == .Focus), .string(state.request), .bool(state.responder)])
        })
    }

    var mediaSearchValue: Signal<MediaSearchState, NoError> {
        value.get()
    }
}

final class PeerMediaSelectionImages: LoomImageSource {
    private struct Artwork {
        let assets: [String: (image: NSImage, ink: NSColor)]
        let layouts: [NSColor: Value]

        init(delete: NSImage, forward: NSImage) {
            var assets: [String: (image: NSImage, ink: NSColor)] = [:]
            var layouts: [NSColor: Value] = [:]
            for (suffix, ink) in [("black", NSColor.black), ("white", NSColor.white)] {
                let deleteName = "peerMediaSelection:delete:\(suffix)"
                let forwardName = "peerMediaSelection:forward:\(suffix)"
                assets[deleteName] = (delete, ink)
                assets[forwardName] = (forward, ink)
                layouts[ink] = .record([
                    "delete": Self.layout(named: deleteName, image: delete),
                    "forward": Self.layout(named: forwardName, image: forward),
                ])
            }
            self.assets = assets
            self.layouts = layouts
        }

        private static func layout(named name: String, image: NSImage) -> Value {
            .record(["name": .string(name), "width": .double(Double(image.size.width)), "height": .double(Double(image.size.height))])
        }
    }

    private static let registeredArtwork = Artwork(
        delete: TelegramThemeHooks.shared.image(.iconMessageActionPanelDelete),
        forward: TelegramThemeHooks.shared.image(.iconMessageActionPanelForward)
    )

    private let fallback: LoomImageSource?
    private let artwork: Artwork

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
        self.artwork = Self.registeredArtwork
    }

    init(fallback: LoomImageSource?, delete: NSImage, forward: NSImage) {
        self.fallback = fallback
        self.artwork = Artwork(delete: delete, forward: forward)
    }

    func layout(for foreground: NSColor) -> Value {
        artwork.layouts[foreground] ?? .null
    }

    func handles(_ name: String) -> Bool {
        artwork.assets[name] != nil || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        artwork.assets[name] == nil && fallback?.appliesTransforms(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let asset = artwork.assets[name] else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        update(asset.image.precomposed(asset.ink), false)
        return nil
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if artwork.assets[name] != nil { return loadImage(name, size: size, scale: scale, update: update) }
        guard let fallback else { return nil }
        return fallback.loadImage(name, size: size, scale: scale, options: options, update: update)
    }
}

private extension PeerInfoRowTheme {
    var storyMediaColors: StoryMediaColors {
        StoryMediaColors(textColor: textColor, grayTextColor: grayTextColor, accentColor: accentColor, backgroundColor: backgroundColor, selectedImage: selectedImage)
    }
}
