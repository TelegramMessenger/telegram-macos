import CaptureExclusion
import ChatInputPanel
import TelegramEngineBackend
import AppAnalytics
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import InputDataUI
import LoomApp; import LoomCore
import LoomTelegramAPI
import LoomUI
import PeerInfoRules
import PlatformServices
import SwiftSignalKit
import Foundation; import FoundationUtils
import TelegramContext
import TelegramCore
import TelegramLinks
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils

final class PeerMediaPages<Context: AccountContextProtocol>: LoomPageBackend {
    static func pushMyStories(context: Context) {
        let navigation = context.bindings.rootNavigation()
        let showing = (navigation.controller as? LoomScreenController).map { screen in
            PeerMediaMyStories.isCurrentPage(screenId: screen.screenId, screenAccount: screen.account, account: context, marker: myStoriesMarker(for: screen))
        } ?? false
        if case let .loom(page) = PeerMediaMyStories.destination(isShowingMyStories: showing, makeLoomPage: {
            LoomScreens.controller("peerinfo.media", context: context, state: ["peerId": .int(Int(context.peerId.toInt64())), "myStoriesOnly": true], native: ["mode": PeerMediaMyStories.mode]) as? LoomScreenController
        }) { LoomScreens.open(page, in: navigation) }
    }

    private static func myStoriesMarker(for screen: LoomScreenController) -> PeerMediaMyStories.Marker {
        screen.hostObject("peerMedia.myStories", make: PeerMediaMyStories.Marker.init)
    }

    private let context: Context
    private let peerId: EnginePeer.Id
    private let threadInfo: ThreadInfo?
    private let isProfileIntended: Bool
    private let isBot: Bool
    private let myStoriesOnly: Bool
    let owner: PeerMediaOwner
    private let starGiftsProfile: ProfileGiftsContext?
    private var origin: AnalyticsContext
    let interactions: ChatInteraction
    private lazy var storyListContext: StoryListContext = isBot
        ? BotPreviewStoryListContext(account: context.account, engine: context.engine, peerId: peerId, language: nil, assumeEmpty: false)
        : PeerStoryListContext(account: context.account, peerId: peerId, isArchived: false, folderId: nil)
    private let archiveStoryListContext: StoryListContext?
    private var snapshot: LoomRecord = [
        "tabCandidates": .list([]), "openingTab": .null, "request": .null,
        "bot": .bool(false), "channel": .bool(false), "profile": .bool(false),
        "mode": .null, "hasSearchablePage": .bool(false), "searching": .bool(false),
        "storySelecting": .bool(false), "hasMessageSelection": .bool(false), "selected": .null,
        "canDelete": .bool(false), "canForward": .bool(false),
        "counts": .list([]),
    ]
    private var started = false
    private let selectionDisposable = MetaDisposable()
    private lazy var state = ValuePromise<Value>(.record(snapshot), ignoreRepeated: true)
    private let searchDisposable = MetaDisposable()
    private var listSearches: [PeerMediaCollectionMode: any PeerMediaSearchable] = [:]
    private let tabsDisposable = MetaDisposable(), countersDisposable = MetaDisposable()
    var accountDirectory = false
    private let peerDisposable = MetaDisposable(), deleteDisposable = MetaDisposable()
    private let selectionMessagesDisposable = MetaDisposable()
    private var peer: EngineRawPeer?
    private var mode: PeerMediaCollectionMode?
    private var tabIds: [PeerMediaCollectionMode] = [] {
        didSet {
            guard tabIds != oldValue else { return }
            updateTabStripFacts()
        }
    }
    let directory: (id: Int32, tabs: Signal<PeerMediaTabsData, NoError>)?
    private var controllers: [PeerMediaCollectionMode: LoomScreenHost] = [:]
    private let gridTags: EngineMessage.Tags
    private let savedMessagesSearch = PeerMediaSavedSearch()
    private let savedSearch = PeerMediaSavedSearch()
    private let editing = ValuePromise<Bool>(false, ignoreRepeated: true)
    private var selectedIds: Set<EngineMessage.Id>?
    private var selecting = false
    private var isCaptureProtected = false
    private var captureToken: CaptureExclusionManager.Token?
    private weak var captureWindow: PlatformWindow?
    private weak var mediaScreen: LoomScreenController?
    private weak var giftsExternalArguments: (any PeerInfoGiftAlbums)?
    private let profileRowTheme = ValuePromise<PeerInfoRowTheme?>(nil, ignoreRepeated: true)
    private let profileTabs = Promise<PeerMediaTabsData>()
    private let directoryPreviews = ValuePromise<[PeerMediaTabsGift]>([], ignoreRepeated: true)
    var tabsValue: Signal<PeerMediaTabsData, NoError> { profileTabs.get() }
    let usesMediaDirectory: Bool
    let profileReady = Promise<Bool>()
    private let profileReadyPageMode = ValuePromise<PeerMediaCollectionMode?>(ignoreRepeated: true)
    private let onlineMemberCountDisposable = MetaDisposable()
    private let giftIconsDisposable = MetaDisposable()
    private var giftIcons: [PeerMediaTabsGift] = []
    private var profileAppearance: PeerInfoCardAppearance?
    private var tabsBar: PeerMediaLoomTabsBar? { isProfileIntended ? stripBar : nil }
    private weak var stripBar: PeerMediaLoomTabsBar?
    private weak var profileScreen: LoomScreenController?
    private weak var profileNavigationOwner: PeerInfoSession<Context>?
    private weak var profileKeyWindow: HandlerWindow?
    private var memberStatus: String?
    private var subtitleMode: PeerMediaCollectionMode?
    private var profileStatus: String?
    private var profileStatusSize: CGFloat?
    var embeddedSubtitleChanged: (() -> Void)?
    private(set) var isProfileBlockVisible = false
    private var isProfileActive = false
    private var isProfileScreenPresented = false
    private var profileSyncScheduled = false
    private let profileScroll = PeerMediaLoomProfileScroll()
    var currentMainPage: ((LoomScreenController?, Bool, Bool) -> Void)? {
        didSet {
            if mediaScreen?.isLoaded() == true {
                currentMainPage?(mainTable, false, false)
            }
        }
    }

    init(context: Context, peerId: EnginePeer.Id, threadInfo: ThreadInfo?, isBot: Bool, mode: PeerMediaCollectionMode?, analyticsContext: AnalyticsContext?, isProfileIntended: Bool, starGiftsProfile: ProfileGiftsContext?, myStoriesOnly: Bool, directory: (id: Int32, profile: PeerMediaPages<Context>?)?) {
        self.context = context
        self.peerId = peerId
        self.threadInfo = threadInfo
        self.isProfileIntended = isProfileIntended
        self.isBot = isBot
        self.myStoriesOnly = myStoriesOnly
        let owner = PeerMediaOwner(peerId, account: context.peerId, isBot: isBot, isThread: threadInfo != nil, isProfile: isProfileIntended)
        self.owner = owner
        self.starGiftsProfile = directory?.profile?.starGiftsProfile ?? starGiftsProfile
        self.gridTags = directory?.id == 10 ? .photo : directory?.id == 11 ? .video : .photoOrVideo
        self.usesMediaDirectory = owner.hasMediaDirectory && mode == nil && (LoomSkinHost.token("profileMediaList", screen: "peerinfo.root") ?? 0) != 0
        self.origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        self.interactions = ChatInteraction(chatLocation: .peer(peerId), context: context)
        self.interactions.inheritedAnalyticsContext = origin
        self.archiveStoryListContext = directory?.profile?.archiveStoryListContext ?? (owner.hasArchive
            ? PeerStoryListContext(account: context.account, peerId: peerId, isArchived: true, folderId: nil) : nil)
        self.directory = directory.map { entry in
            if let profile = entry.profile { return (entry.id, profile.tabsValue) }
            let mode = PeerMediaCollectionMode(rawValue: entry.id) ?? .photoOrVideo
            let tabs = taggedMediaCounts(context.engine, peerId, nil, true) |> map { PeerMediaTabsData(collections: [mode], loaded: true, counts: $0) }
            return (entry.id, tabs |> deliverOnMainQueue)
        }
        if let profile = directory?.profile, profile.owner.queryPlan().needsStories { self.storyListContext = profile.storyListContext }
        snapshot["profile"] = .bool(isProfileIntended)
        snapshot["own"] = .bool(peerId == context.peerId)
        snapshot["myStoriesOnly"] = .bool(false)
        snapshot["opening"] = mode.map { .int(Int($0.rawValue)) } ?? .null
        snapshot["openingTab"] = mode.map { .record(["id": .int(Int($0.rawValue)), "deadline": .double(ProcessInfo.processInfo.systemUptime + 3)]) } ?? .null
        if !myStoriesOnly { configureInteractions() }
    }

    deinit {
        for subscription in [tabsDisposable, countersDisposable, peerDisposable, searchDisposable, deleteDisposable,
                             selectionMessagesDisposable, selectionDisposable, onlineMemberCountDisposable, giftIconsDisposable] {
            subscription.dispose()
        }
        removeProfileKeyHandler()
        removeCaptureExclusion()
    }

    func openDirectory(_ id: Int32, push: (LoomScreenController) -> Void) {
        guard usesMediaDirectory || accountDirectory, let page = LoomScreens.controller("peerinfo.media", context: context,
            state: ["peerId": .int(Int(peerId.toInt64())), "isBot": .bool(isBot), "directoryId": .int(Int(id))],
            native: ["analytics": origin, "parent": self]) as? LoomScreenController else { return }
        push(page)
    }

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case .profileMedia = read.fields else { return nil }
        start()
        return (state.get() |> deliverOnMainQueue).start(next: { emit(LoomAppDataUpdate($0)) }).dispose
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .setMainTab(_, inputTab) = action.fields else { return false }
        let tabs: [String: TelegramProfileTab] = ["media": .media, "files": .files, "links": .links, "music": .music, "voice": .voice, "gifs": .gifs, "posts": .posts, "gifts": .gifts]
        if (peerId == context.peerId || peerId.namespace == Namespaces.Peer.CloudChannel), let tab = tabs[inputTab] {
            _ = context.engine.peers.setMainProfileTab(peerId: peerId, tab: tab).startStandalone()
        }
        return true
    }

    private func perform(_ value: Value) {
        guard case let .list(command) = value, let name = command.first?.asString else { return }
        let argument = command.count > 1 ? command[1] : nil
        switch name {
        case "select":
            guard let raw = argument?.asInt, let id = Int32(exactly: raw), let mode = PeerMediaCollectionMode(rawValue: id) else { return }
            if !isProfileIntended { didSelect(mode) }
        case "toggleSelection": toggleSelection()
        case "forwardSelected":
            if interactions.presentation.canInvokeBasicActions.forward {
                interactions.forwardSelectedMessages()
            } else {
                interactions.showRestrictionToast(MessageActionsRestriction.text(for: interactions.presentation))
            }
        case "more": showMore()
        case "deleteSelected": interactions.deleteSelectedMessages(morphRegion: nil)
        case "toggleSearch":
            mode.flatMap { searchable(for: $0) }?.toggleSearch()
        case "searchMembers":
            searchMembers()
        case "search":
            guard let mode, let searchable = searchable(for: mode) else { return }
            searchable.setSearchValue(.single(SearchState(state: .Focus, request: argument?.text ?? "", responder: true)))
        case "visible":
            if argument?.isTruthy == true {
                applyCaptureExclusion()
                if isCaptureProtected, captureToken == nil {
                    DispatchQueue.main.async { [weak self] in self?.applyCaptureExclusion() }
                }
            } else {
                closeSearch()
            }
        default: break
        }
    }

    func start() {
        guard !started else { return }
        started = true
        if myStoriesOnly { return startMyStories() }
        if !usesMediaDirectory { observeSelectionAndPeer() }
        if let directory {
            tabsDisposable.set(directory.tabs.start(next: { [weak self] data in
                guard let self, data.loaded else { return }
                self.set(["bot": .bool(self.isBot), "directoryIds": .list(data.collections.map { .int(Int($0.rawValue)) }),
                          "directoryCount": .int(Int(data.counts?[directory.id] ?? 0))])
            }))
            return
        }
        if isProfileIntended, !accountDirectory, owner.hasProfileGifts, let starGiftsProfile {
            let gifts = starGiftsProfile.state |> map { Array($0.gifts.prefix(3)) } |> distinctUntilChanged |> deliverOnMainQueue
            giftIconsDisposable.set(gifts.start(next: { [weak self] gifts in
                guard let self else { return }
                self.giftIcons = gifts.enumerated().compactMap { index, gift in
                    guard let file = peerMediaGiftIconFile(gift) else { return nil }
                    return PeerMediaTabsGift(id: gift.reference.map { String(UInt(bitPattern: $0.hashValue), radix: 36) } ?? "\(index)", file: file)
                }
                if self.usesMediaDirectory {
                    self.directoryPreviews.set(self.giftIcons)
                } else {
                    self.tabsBar?.set(gifts: self.giftIcons)
                }
            }))
        }
        let hasLoom = (context as? LoomUIContextProviding)?.loomUI != nil
        let hasCommonGroupsHook = LoomScreenRegistry.entry("profile.groupsincommon") != nil
        let tabs = peerMediaAvailableTabs(
            context: context, peerId: peerId, threadInfo: threadInfo, owner: owner, hasLoom: hasLoom, hasCommonGroupsPage: hasCommonGroupsHook,
            storyListContext: storyListContext, archiveStoryListContext: archiveStoryListContext, tagsList: Self.tagsList
        )
        let counters = peerMediaCounters(context: context, peerId: peerId, threadInfo: threadInfo, owner: owner, storyListContext: storyListContext, archiveStoryListContext: archiveStoryListContext, splitMedia: usesMediaDirectory) |> deliverOnMainQueue
        if accountDirectory || usesMediaDirectory {
            profileTabs.set(combineLatest(queue: .mainQueue(), tabs, counters, directoryPreviews.get()) |> map {
                PeerMediaTabsData(collections: peerMediaVisibleTabModes($0), loaded: $0.first?.hasLoaded ?? false, counts: $1, previews: $2)
            } |> distinctUntilChanged)
            if usesMediaDirectory { profileReady.set(.single(true)); return }
        }
        let peer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.MainPeer(id: peerId)) |> map { $0?._asPeer() }
        countersDisposable.set(counters.start(next: { [weak self] in self?.set(["counts": peerMediaCountFacts($0)]) }))
        tabsDisposable.set((combineLatest(queue: .mainQueue(), tabs, peer)).start(next: { [weak self] tabs, peer in
            guard let self else { return }
            let loaded = tabs.first?.hasLoaded ?? false
            let displayed: [PeerMediaTabAvailability] = self.accountDirectory ? [(.stories, true, loaded)] : tabs
            let modes = peerMediaVisibleTabModes(displayed)
            let previousSubtitle = self.profileSubtitle
            if loaded || !self.isProfileIntended {
                self.tabIds = modes
            }
            self.notifySubtitleChanged(from: previousSubtitle)
            self.set(peerMediaPageFacts(displayed, bot: peer?.isBot == true, channel: peer is TelegramChannel && peer?.isChannel == true,
                                        observedAt: self.snapshot["openingTab"] == .null ? 0 : ProcessInfo.processInfo.systemUptime))
            if loaded, modes.isEmpty, !self.isProfileIntended {
                self.clearVisibleMode()
            }
            if self.isProfileIntended {
                if loaded, !modes.isEmpty, let screen = self.mediaScreen, screen.isLoaded() {
                    screen.platformView?.updateNow()
                    self.prepareAttachedProfilePages()
                    self.syncProfilePage()
                }
                if !self.accountDirectory { self.profileTabs.set(.single(PeerMediaTabsData(collections: modes, loaded: loaded))) }
                if loaded, modes.isEmpty {
                    self.setProfileBlockVisible(false)
                    self.profileScreen?.view.removeFromSuperview()
                }
            }
        }))
    }

    private func observeSelectionAndPeer() {
        let selection = interactions.presentationUpdates
            |> map { Selection($0.value) }
            |> distinctUntilChanged
            |> deliverOnMainQueue
        selectionDisposable.set(selection.start(next: { [weak self] in self?.presentationChanged($0) }))
        let firstPeerView = ValuePromise<Bool>(ignoreRepeated: true)
        let peerViews = isProfileIntended ? context.engine.loomReadPeerView(peerId) : context.engine.loomProfileView(peerId: peerId)
        peerDisposable.set((peerViews |> deliverOnMainQueue).start(next: { [weak self] view in
            guard let self else { return }
            let peer = peerViewMainPeer(view)
            self.peer = peer
            self.updateTabStripFacts()
            self.interactions.update { $0.updatingHeader { $0.cachedData = view.cachedData } }
            if let peer { self.updateCaptureExclusion(peer.id.isSecretChat || peer.isCopyProtected(cachedData: view.cachedData)) }
            if self.isProfileIntended {
                self.updateProfilePeerStatus(view)
                firstPeerView.set(true)
            }
        }))
        if isProfileIntended { bindProfileReadiness(firstPeerView.get()) }
    }

    private func bindProfileReadiness(_ peerViewReady: Signal<Bool, NoError>) {
        let pageData = profileReadyPageMode.get() |> mapToSignal { [weak self] mode -> Signal<Bool, NoError> in
            guard let self, let mode, let page = self.controller(for: "\(mode.rawValue)") else { return .single(true) }
            page.loadViewIfNeeded(self.mediaScreen?.view.bounds ?? .zero)
            return page.ready.get()
        }
        let tabsLoaded = profileTabs.get() |> map { $0.loaded }
        profileReady.set(peerMediaProfileReadiness(peerView: peerViewReady, pageData: pageData, tabsLoaded: tabsLoaded))
    }

    private func startMyStories() {
        mode = PeerMediaMyStories.mode
        set(["myStoriesOnly": .bool(true), "mode": .int(Int(PeerMediaMyStories.mode.rawValue))])
        let count = PeerMediaMyStories.totalCount(from: storyListContext)
        let total = combineLatest(count, appearanceSignal) |> deliverOnMainQueue
        var revision = 0
        countersDisposable.set(total.start(next: { [weak self] count, _ in
            revision += 1
            self?.set(["storiesTotal": .int(count), "revision": .int(revision)])
        }))
    }

    private struct Selection: Equatable {
        let ids: Set<EngineMessage.Id>?
        let isSelecting: Bool
        let canDelete: Bool
        let canForward: Bool

        init(_ presentation: ChatPresentationInterfaceState) {
            ids = presentation.selectionState?.selectedIds
            isSelecting = presentation.isSelecting
            (canDelete, canForward) = presentation.canInvokeBasicActions
        }
    }

    private func presentationChanged(_ selection: Selection) {
        if selection.ids != selectedIds {
            selectedIds = selection.ids
            updateBasicActions(selection.ids)
        }
        if selection.isSelecting != selecting {
            selecting = selection.isSelecting
            selectingChanged(selection.isSelecting)
        }
        set([
            "hasMessageSelection": .bool(selection.ids != nil), "boxed": .bool(mediaScreen?.navigationController?.chromePlacement != nil),
            "selected": selection.ids.map { .int($0.count) } ?? .null,
            "canDelete": .bool(selection.canDelete),
            "canForward": .bool(selection.canForward),
        ])
    }

    private func updateBasicActions(_ ids: Set<EngineMessage.Id>?) {
        guard let ids, !ids.isEmpty else {
            selectionMessagesDisposable.set(nil)
            interactions.update { $0.withUpdatedBasicActions((false, false)) }
            return
        }
        let context = self.context
        var seen = Set<EngineMessage.Id>()
        selectionMessagesDisposable.set((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Messages(ids: ids)) |> deliverOnMainQueue).start(next: { [weak self] found in
            guard let interactions = self?.interactions else { return }
            let gone = seen.subtracting(found.keys)
            seen.formUnion(found.keys)
            if !gone.isEmpty { return interactions.update { $0.withUpdatedSelectedMessages(($0.selectionState?.selectedIds ?? []).subtracting(gone)) } }
            let actions = peerMediaBasicActions(found.values.map { $0._asMessage() }, selectedCount: ids.count, canDelete: { canDeleteMessage($0, account: context.account, chatLocation: interactions.chatLocation, mode: .history) && !isRichSharedMediaItem($0) }, canForward: { canForwardMessage($0, chatInteraction: interactions) })
            interactions.update { $0.withUpdatedBasicActions((actions.delete && !ids.contains(where: isExpandedSharedMediaMessageId), actions.forward)) }
        }))
    }

    private func selectingChanged(_ selecting: Bool) {
        PeerMediaMyStories.binding(controllers[.stories])?.toggleSelection()
        PeerMediaMyStories.binding(controllers[.archiveStories])?.toggleSelection()
        if let current = mode.flatMap({ controllers[$0] }), current.isLoaded(), let table = current as? LoomScreenController {
            table.pageScrollToTop(animated: true, completion: { [weak self] _ in
                self?.editing.set(selecting)
            })
        } else {
            editing.set(selecting)
        }
    }

    private func makeTabsBar(_ screen: LoomScreenController, directoryId: Int?) -> LoomSectionsBar {
        let bar = PeerMediaLoomTabsBar(account: myStoriesOnly ? nil : context.account, isProfileIntended: isProfileIntended)
        stripBar = bar
        if accountDirectory {
            bar.setAccountCounts(snapshot["counts"] ?? .list([]))
            if let height = bar.contentHeight { profileScroll.tabsHeight = height }
        }
        bar.setMainTab = { [weak self] id in self?.setMainTab(id) }
        updateTabStripFacts()
        if !myStoriesOnly && directoryId == nil && isProfileIntended {
            bar.positionChanged = { [weak self] in
                self?.prepareAttachedProfilePages()
                self?.scheduleProfileSync()
            }
        }
        if isProfileIntended {
            bar.headerOverflow = headerOverflow
            bar.isHeaderPinned = isProfileBlockVisible
            bar.profileAppearance = profileAppearance
            bar.selectProfileTab = { [weak self] index in
                if let self, self.accountDirectory, let id = Int32(exactly: index),
                   id == PeerMediaCollectionMode.gifts.rawValue || id == PeerMediaCollectionMode.archiveStories.rawValue {
                    self.openDirectory(id) { LoomScreens.open($0, in: self.mediaScreen?.navigationController ?? self.context.bindings.rootNavigation()) }
                    return
                }
                _ = self?.mediaScreen?.handle("profileTab", [.int(index)])
            }
            bar.scrollPage = { [weak self] event in
                guard let table = self?.mainTable else { return false }
                table.pageScrollWheel(with: event)
                return true
            }
            if !giftIcons.isEmpty { bar.set(gifts: giftIcons) }
        }
        bar.directoryHeader = directoryId.map { $0 == -5 ? 62 : 64 }
        return bar.mount(in: screen)
    }

    private func updateTabStripFacts() {
        stripBar?.set(tabs: tabIds, own: context.peerId == peerId,
                      canEdit: peerId.namespace == Namespaces.Peer.CloudChannel && peer?.groupAccess.canEditGroupInfo == true)
    }

    func attachProfileScreen(_ screen: LoomScreenController) {
        profileScreen = screen
        screen.platformView?.onWindowChange = { [weak self] change in
            if case .attachment = change { self?.profileViewDidMoveToWindow() }
        }
        profileViewDidMoveToWindow()
        screen.view.background = .clear
        screen.clipsContent = headerOverflow == nil
        screen.onStateUpdate = { [weak self] in
            guard let self else { return }
            self.profileNavigationOwner?.syncProfileNavigationBar()
            self.prepareAttachedProfilePages()
            self.scheduleProfileSync()
        }
        screen.barTitle = profileTitle ?? ""
        screen.barStatus = profileStatus
        profileNavigationOwner?.syncProfileNavigationBar()
        prepareAttachedProfilePages()
        scheduleProfileSync()
    }

    private var shownProfileMode: PeerMediaCollectionMode? {
        guard !tabIds.isEmpty, let id = mediaScreen?.selectedSectionId,
              let raw = Int32(id), let mode = PeerMediaCollectionMode(rawValue: raw),
              let controller = controllers[mode], controller.isLoaded(), controller.view.superview != nil else { return nil }
        return mode
    }

    var mainTable: LoomScreenController? {
        shownProfileMode.flatMap { controllers[$0] as? LoomScreenController }
    }

    var headerOverflow: CGFloat? {
        get { profileScroll.headerOverflow }
        set {
            guard newValue != profileScroll.headerOverflow else { return }
            profileScroll.headerOverflow = newValue
            tabsBar?.headerOverflow = newValue
            profileScreen?.clipsContent = newValue == nil
            if let screen = mediaScreen, screen.isLoaded() {
                screen.updateContainerContentInsets(screen.containerContentInsets)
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
            guard let page = controllers.values.first(where: { $0.isLoaded() && $0.view === view }) as? LoomScreenController else { continue }
            profileScroll.prepare(page)
        }
    }

    private func syncProfilePage() {
        profileSyncScheduled = false
        let next = shownProfileMode
        guard mode != next else { return }
        if let mode, let page = controllers[mode], page.isLoaded() {
            (page as? LoomScreenController)?.pageExternalScroll = nil
        }
        if let next {
            didSelect(next)
        } else {
            clearVisibleMode()
        }
    }

    func setMode(_ mode: PeerMediaCollectionMode) {
        set(["request": .record(["id": .int(Int(mode.rawValue)), "at": .double(ProcessInfo.processInfo.systemUptime)])])
    }

    func selectStoryAlbum(_ album: Int32) {
        PeerMediaMyStories.binding(controller(for: "\(PeerMediaCollectionMode.stories.rawValue)"))?.selectAlbum(album)
    }

    func selectGiftsAlbum(_ album: Int32) {
        guard owner.hasProfileGifts else { return }
        _ = controller(for: "\(PeerMediaCollectionMode.gifts.rawValue)")
        giftsExternalArguments?.setAlbum(album)
    }

    func escapeSelection() -> KeyHandlerResult {
        mediaScreen?.platformView?.handleTaking("escape") == true ? .invoked : .rejected
    }

    var unableToHide: Bool {
        !peerMediaProfileCanHide(searching: snapshot["searching"]?.isTruthy == true, selecting: selecting, mode: shownProfileMode, mediaIsAtTop: listSearches[.photoOrVideo]?.onTheTop ?? true)
    }

    func setProfileBlockVisible(_ visible: Bool) {
        guard isProfileBlockVisible != visible, let screen = mediaScreen, screen.isLoaded() else { return }
        isProfileBlockVisible = visible
        tabsBar?.isHeaderPinned = visible
        if visible {
            syncProfilePresentation(screen)
            if let profile = PeerInfoSession<Context>.binding(mediaScreen?.navigationController?.controller) {
                profileNavigationOwner = profile
                profileNavigationOwner?.syncProfileNavigationBar()
                profile.showNavigationBar(of: screen)
            }
        } else {
            for controller in controllers.values where controller.isLoaded() && controller.view.superview != nil {
                if let table = controller as? LoomScreenController, table.pageOffset.y != -table.pageInsets.top {
                    table.pageScroll(toY: -table.pageInsets.top)
                }
            }
            syncProfilePresentation(screen)
            profileNavigationOwner?.showNavigationBar(of: nil)
            profileNavigationOwner = nil
        }
    }

    func setProfileActive(_ active: Bool) {
        isProfileActive = active
        if let screen = mediaScreen {
            syncProfilePresentation(screen)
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
        let window = isProfileScreenPresented ? profileScreen?.platformView?.hostWindow as? HandlerWindow : nil
        guard profileKeyWindow !== window else { return }
        removeProfileKeyHandler()
        profileKeyWindow = window
        window?.set(.Tab, nil, with: self, priority: .modal) { [weak self] event in
            guard let view = self?.mediaScreen?.platformView else { return .rejected }
            return view.handleTaking("key", [.string("tab"), LoomPlatformView.keyModifiers(event.modifiers)]) ? .invoked : .rejected
        }
    }

    private func removeProfileKeyHandler() {
        profileKeyWindow?.removeAllHandlers(for: self)
        profileKeyWindow = nil
    }

    func setProfileAppearance(_ appearance: PeerInfoCardAppearance?) {
        guard profileAppearance != appearance else { return }
        profileAppearance = appearance
        let rowTheme = appearance?.mediaRowTheme
        set([
            "surface": peerMediaSelectionSurface(inProfile: isProfileIntended, rowTheme: rowTheme),
        ])
        profileRowTheme.set(rowTheme)
        tabsBar?.profileAppearance = appearance
        mediaScreen?.refreshSearchBandStyle()
        PeerMediaMyStories.binding(controllers[.stories])?.setProfileTheme(rowTheme?.colors)
        PeerMediaMyStories.binding(controllers[.archiveStories])?.setProfileTheme(rowTheme?.colors)
        giftsExternalArguments?.setProfileColors(rowTheme?.backgroundColor, rowTheme?.grayTextColor)
        profileNavigationOwner?.syncProfileNavigationBar()
        if profileScreen?.view.window == nil {
            mainTable?.platformView?.updateNow()
        }
    }

    private var profileTitle: String?

    var profileSubtitle: ProfileMediaSubtitle {
        ProfileMediaSubtitle(text: profileStatus ?? "", size: profileStatusSize, tabId: subtitleMode?.rawValue, tabIndex: subtitleMode.flatMap { tabIds.firstIndex(of: $0) })
    }

    private func applySubtitle(_ value: Value?) {
        guard case let .record(fields)? = value else { return }
        let text = fields["text"]?.asString
        guard isProfileIntended else {
            mediaScreen?.barStatus = text
            return
        }
        guard let raw = fields["mode"]?.asInt.flatMap({ Int32(exactly: $0) }), let mode = PeerMediaCollectionMode(rawValue: raw) else { return }
        if fields["member"]?.isTruthy == true {
            updateProfileSubtitle(memberStatus, size: LoomFont.normal(.short).pointSize, mode: mode)
        } else {
            updateProfileSubtitle(text, size: LoomFont.normal(.text).pointSize, mode: mode)
        }
    }

    private func updateProfileSubtitle(_ status: String?, size: CGFloat, mode: PeerMediaCollectionMode) {
        let previous = profileSubtitle
        if profileStatus != status {
            mediaScreen?.barStatus = status
        }
        profileStatus = status
        profileStatusSize = status.map { _ in size }
        subtitleMode = mode
        notifySubtitleChanged(from: previous)
    }

    private func notifySubtitleChanged(from previous: ProfileMediaSubtitle) {
        if isProfileBlockVisible && previous != profileSubtitle {
            embeddedSubtitleChanged?()
        }
    }

    private func updateProfilePeerStatus(_ peerView: EngineRawPeerView) {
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
            let status = stringStatus(for: peerView, context: context, onlineMemberCount: recent, memberCount: total)
            self.profileTitle = status.title
            self.mediaScreen?.barTitle = status.title
            self.memberStatus = status.status
            if self.mode == .members {
                self.updateProfileSubtitle(status.status, size: LoomFont.normal(.short).pointSize, mode: .members)
            }
        }))
    }

    func updateNavigation(_ navigation: LoomNavigationHost?) {
        for controller in controllers.values {
            controller.navigationController = navigation
        }
    }

    func inheritAnalyticsContext(_ inherited: AnalyticsContext) {
        inheritPeerMediaAnalyticsContext(engine: context.engine, peerId: peerId, current: origin, inherited: inherited, interactions: interactions, children: controllers.values) { updated in
            origin = updated
            mediaScreen?.analyticsContext = updated
        }
    }

    private func toggleSelection() {
        if myStoriesOnly {
            myStoriesController?.toggleSelection()
            return
        }
        if interactions.presentation.selectionState != nil {
            interactions.update { $0.withoutSelectionState() }
        } else {
            interactions.update { $0.withSelectionState() }
        }
    }

    private func startSelection() {
        guard interactions.presentation.selectionState == nil else { return }
        interactions.update { $0.withSelectionState() }
    }

    private func setMainTab(_ id: Int32) {
        guard context.peerId == peerId || (peerId.namespace == Namespaces.Peer.CloudChannel && peer?.groupAccess.canEditGroupInfo == true),
              tabIds.dropFirst().contains(where: { $0.rawValue == id && $0.profileTab != nil }) else { return }
        mediaScreen?.handle("setMainTab", [.int(Int(id))])
    }

    private func showMore() {
        if myStoriesOnly {
            _ = showMyStoriesMenu()
            return
        }
        guard let screen = mediaScreen else { return }
        let current = mode.flatMap { controllers[$0] }
        let pageItems: [ContextMenuItem]?
        if mode == .gifts {
            pageItems = giftsExternalArguments?.menuItems()
        } else if let stories = PeerMediaMyStories.binding(current) {
            pageItems = stories.profileMenuItems(select: { [weak self] in self?.startSelection() })
        } else {
            pageItems = nil
        }
        let items = LoomMenuHost.items("peer.info.actions.menu", bundle: .module, data: .record([
            "hasPageItems": .bool(pageItems?.isEmpty == false),
            "mode": mode.map { .int(Int($0.rawValue)) } ?? .null
        ]), handler: "media", custom: { _ in pageItems ?? [] }) { [weak self] id in
            if id.asString == "select" { self?.startSelection() }
        }
        guard !items.isEmpty else { return }
        screen.platformView?.showMenu(items)
    }

    private var myStoriesController: PeerMediaMyStoriesPage? {
        PeerMediaMyStories.page(in: controllers)
    }

    func attach(_ screen: LoomScreenController) {
        mediaScreen = screen
        let directoryId = directory.map { Int($0.id) }
        _ = screen.hostObject("page") { self }
        screen.onPublish = { [weak self] in self?.perform($0) }
        screen.isBarReal = owner.hasRealBar(isDirectory: directory != nil)
        screen.sectionControllerProvider = { [weak self, weak screen] id in
            let child = self?.controller(for: id)
            if directoryId != nil { screen?.sizingSection = child as? LoomScreenController }
            return child
        }
        screen.sectionsBarFactory = { [self] screen in makeTabsBar(screen, directoryId: directoryId) }

        screen.onEvent = { [weak self, weak screen] name, args in
            guard let self, let screen else { return }
            switch name {
            case "focusSearch": _ = screen.window?.makeFirstResponder(screen.firstResponder())
            case "searchTab":
                if let event = Platform.current.input.currentEvent, event.kind == .keyDown { Hosts.current.type(event, in: screen.firstResponder()) }
            case "subtitle":
                self.applySubtitle(args.first)
            case "myStoriesEscape":
                if self.myStoriesController?.escapeKeyAction() != .invoked {
                    screen.passKey()
                }
            case "storyEscape":
                if PeerMediaMyStories.binding(self.shownProfileMode.flatMap { self.controllers[$0] })?.escapeKeyAction() != .invoked {
                    screen.passKey()
                }
            case "ready":
                self.profileReadyPageMode.set(args.first?.asInt.flatMap(Int32.init(exactly:)).flatMap(PeerMediaCollectionMode.init(rawValue:)))
            case "page":
                self.currentMainPage?(self.mainTable, args.first == true, args.last == true)
            case "reselect":
                if let table = self.mainTable { self.currentMainPage?(table, true, args.first == true) }
            default:
                break
            }
        }
        if myStoriesOnly {
            Self.myStoriesMarker(for: screen).isMyStories = true
            screen.barButtonMenu = { [weak self] id in
                guard PeerMediaMyStories.menuButtonIds.contains(id) else { return false }
                return self?.showMyStoriesMenu() ?? false
            }
        }
    }

    private func showMyStoriesMenu() -> Bool {
        guard let stories = myStoriesController, let event = Platform.current.input.currentEvent, let anchor = mediaScreen?.navigationBarSurface ?? event.hostWindow?.contentHost else { return false }
        LoomMenuHost.present(PeerMediaMyStories.menu(for: stories), event: event, for: anchor)
        return true
    }

    private func set(_ values: [String: Value]) {
        if let counts = values["counts"], accountDirectory { tabsBar?.setAccountCounts(counts) }
        if let searching = values["searching"] { stripBar?.searching = searching.isTruthy }
        for (key, value) in values { snapshot[key] = value }
        state.set(.record(snapshot))
    }

    private func didSelect(_ mode: PeerMediaCollectionMode) {
        guard !myStoriesOnly, self.mode != mode else { return }
        if snapshot["searching"]?.isTruthy == true {
            searchDisposable.set(nil)
            closeSearch()
        }
        self.mode = mode
        let searchable = self.searchable(for: mode)
        mediaScreen?.searchIsLoading = false
        set([
            "mode": .int(Int(mode.rawValue)),
            "hasSearchablePage": .bool(searchable != nil),
            "searching": .bool(false),
            "hasMessageSelection": .bool(interactions.presentation.selectionState != nil),
        ])
        searchDisposable.set(searchable?.mediaSearchValue.start(next: { [weak self] value in
            guard let self else { return }
            self.mediaScreen?.searchIsLoading = value.isLoading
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
        mode = nil
        mediaScreen?.searchIsLoading = false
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
        if captureWindow !== profileScreen?.view.window {
            removeCaptureExclusion()
        }
        applyCaptureExclusion()
        updateProfileKeyHandler()
    }

    private func applyCaptureExclusion() {
        guard isCaptureProtected, captureToken == nil else { return }
        let screen = mediaScreen
        let view = isProfileIntended ? profileScreen?.view : screen?.view
        let window = isProfileIntended ? view?.window as? HandlerWindow : screen?.window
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
        let source: PeerPickerSource = peerId.namespace == Namespaces.Peer.CloudGroup ? .groupMembers(peerId: peerId) : .channelMembers(peerId: peerId, manager: context.peerChannelMemberCategoriesContextsManager, settings: [])
        _ = (LoomPeerPicker.present(window: context.window, context: context, title: L.selectPeers.titleSearchMembers, source: source, limit: 1) |> deliverOnMainQueue).start(next: {
            if let peerId = $0.first {
                PeerInfoSession<Context>.push(navigation: context.bindings.rootNavigation(), context: context, peerId: peerId)
            }
        })
    }

    private func searchable(for mode: PeerMediaCollectionMode) -> (any PeerMediaSearchable)? {
        switch mode {
        case .photoOrVideo, .gifs, .file, .webpage, .music, .voice, .saved:
            _ = controller(for: "\(mode.rawValue)")
            return mode == .saved ? savedSearch : listSearches[mode]
        case .savedMessages:
            return savedMessagesSearch
        default:
            return nil
        }
    }

    static var tagsList: [PeerMediaCollectionMode] {
        return [.members, .stories, .archiveStories, .photoOrVideo, .saved, .file, .webpage, .music, .voice, .gifs, .commonGroups, .similarChannels, .similarBots, .gifts]
    }

    func controller(for id: String) -> LoomScreenHost? {
        guard let raw = Int32(id), let mode = PeerMediaCollectionMode(rawValue: raw) else { return nil }
        guard !myStoriesOnly || mode == PeerMediaMyStories.mode else { return nil }
        if let controller = controllers[mode] { return controller }
        loadTab(mode)
        guard let controller = controllers[mode] else { return nil }
        if directory != nil { controller.readyOnce() }
        controller.analyticsContext = origin
        if isProfileIntended {
            controller.navigationController = mediaScreen?.navigationController
            if let screen = controller as? LoomScreenController {
                profileScroll.prepareInitialInsets(screen)
            }
        }
        return controller
    }

    private func loadTab(_ mode: PeerMediaCollectionMode) {
        let context = self.context
        let peerId = self.peerId
        let profileTheme = profileRowTheme.get()
        let native: [String: Any] = ["peerId": peerId, "embedded": isProfileIntended, "colors": profileTheme |> map { $0?.colors },
            "analytics": origin, "interaction": interactions, "thread": threadInfo as Any]
        switch mode {
        case .photoOrVideo, .gifs, .file, .webpage, .music, .voice:
            let photos = mode == .photoOrVideo || mode == .gifs
            let controller = LoomScreens.controller(photos ? "peermedia.photos" : "peermedia.list", context: context, native: native.merging(["tags": mode == .photoOrVideo ? gridTags : mode.tagsValue]) { _, value in value }) as? LoomScreenController
            let search: AnyObject? = controller?.hostObject("peermedia.search")
            listSearches[mode] = search as? any PeerMediaSearchable
            controllers[mode] = controller
        case .members:
            let members = LoomScreens.controller("peerinfo.groupmembers", context: context,
                native: ["members": ProfileMemberList(context: context, peerId: peerId, origin: origin, editing: editing.get(), colors: profileTheme)]) as? LoomScreenController
            members?.isEmbeddedPage = true
            members?.scrollElasticity = .none
            controllers[mode] = members
        case .stories, .archiveStories:
            let archived = mode == .archiveStories
            let availableContext = archived ? archiveStoryListContext : storyListContext
            guard let listContext = availableContext else { return }
            guard let page = LoomScreens.controller("stories.media.grid", context: context, state: ["archived": .bool(archived)], native: ["peerId": peerId, "list": listContext, "embedded": isProfileIntended]) as? LoomScreenController,
                  let stories = PeerMediaMyStories.binding(page) else { return }
            page.navigationController = mediaScreen?.navigationController
            if accountDirectory && !archived {
                page.set("accountPage", .bool(true))
                page.onScroll = { [weak page] offset, _ in page?.set("gridOffset", .double(Double(offset))) }
            }
            if myStoriesOnly || isProfileIntended { stories.onRefreshParent = { [weak self] in self?.currentMainPage?(self?.mainTable, true, true) } }
            if myStoriesOnly {
                stories.onSelectionChanged = { [weak self] selecting in
                    self?.set(["storySelecting": .bool(selecting)])
                }
            } else if isProfileIntended {
                stories.setProfileTheme(profileAppearance?.mediaRowTheme.colors)
            }
            if !myStoriesOnly {
                stories.parentToggleSelection = { [weak self] in
                    self?.toggleSelection()
                }
                if selecting {
                    stories.toggleSelection()
                }
            }
            controllers[mode] = page
        case .savedMessages:
            let saved = LoomScreens.controller("chatlist.savedpeers", context: context) as? LoomScreenController
            if let saved { savedMessagesSearch.attach(saved) }
            saved?.isEmbeddedPage = true
            controllers[mode] = saved
        case .saved, .polls:
            let page = LoomScreens.controller("chat.screen", context: context, state: ["profileTab": .string(mode == .saved ? "saved" : "polls")], native: native) as? LoomScreenController
            page?.isEmbeddedPage = true
            if mode == .saved, let page { savedSearch.attach(page) }
            controllers[mode] = page
        case .gifts:
            if !isProfileIntended || owner.hasProfileGifts, let gifts = LoomScreens.controller("stars.peer_gifts", context: context,
                state: ["peerId": .string(String(peerId.toInt64())), "embedded": .bool(isProfileIntended)], native: ["profile": starGiftsProfile as Any]) as? LoomScreenController {
                giftsExternalArguments = gifts.hosts.lazy.compactMap { $0 as? any PeerInfoGiftAlbums }.first
                if let theme = profileAppearance?.mediaRowTheme {
                    giftsExternalArguments?.setProfileColors(theme.backgroundColor, theme.grayTextColor)
                }
                controllers[mode] = gifts
                return
            }
            guard isProfileIntended else { return }
            let placeholder = LoomScreenHost()
            placeholder.readyOnce()
            controllers[mode] = placeholder
        case .commonGroups:
            controllers[mode] = LoomScreens.controller("profile.groupsincommon", context: context, state: ["peerId": .string(String(peerId.toInt64()))], native: ["title": "", "profileTheme": profileTheme, "analyticsContext": origin]) as? LoomScreenHost
        case .similarChannels, .similarBots:
            let bots = mode == .similarBots
            let similar = LoomScreens.controller(
                bots ? "peerinfo.similarbots" : "channel.similar",
                context: context,
                state: [bots ? "inProfile" : "transparent": .bool(isProfileIntended)],
                native: ["peerId": peerId, "profileTheme": profileTheme, "analyticsContext": origin]
            ) as? LoomScreenHost
            (similar as? LoomScreenController)?.isEmbeddedPage = true
            controllers[mode] = similar
        }
    }

    private func configureInteractions() {
        let context = self.context
        let peerId = self.peerId
        let threadInfo = self.threadInfo
        let openChat: (EnginePeer.Id, ChatFocusTarget?, ChatInitialAction?, AnalyticsContext) -> Void = { [weak self] id, focusTarget, action, analyticsContext in
            let location: ChatLocation, mode: ChatMode
            if let threadInfo = threadInfo, peerId == id {
                location = .thread(threadInfo.message)
                if threadInfo.message.isMonoforumPost {
                    mode = .history
                } else {
                    mode = .thread(mode: .topic(origin: threadInfo.message.effectiveTopId))
                }
            } else {
                location = .peer(id)
                mode = .history
            }
            let navigation = self?.mediaScreen?.navigationController ?? context.bindings.rootNavigation()
            PeerInfoAppActions.navigateToChatObserved(navigation, context, location, mode, focusTarget, threadInfo?.contextHolder, action: action, analyticsContext: analyticsContext)
        }
        let openInfo: (EnginePeer.Id, Bool, EngineMessage.Id?, ChatInitialAction?, AnalyticsContext) -> Void = { [weak self] peerId, toChat, postId, action, analyticsContext in
            if toChat {
                openChat(peerId, .init(messageId: postId), action, analyticsContext)
            } else {
                let navigation = self?.mediaScreen?.navigationController ?? context.bindings.rootNavigation()
                PeerInfoSession<Context>.push(navigation: navigation, context: context, peerId: peerId, threadInfo: threadInfo, analyticsContext: analyticsContext)
            }
        }
        interactions.forwardMessages = { messages in
            LoomScreens.present("share.modal", context: context, native: ["forward": messages])
        }
        interactions.focusMessageId = { _, target, _ in
            openChat(peerId, target, nil, Analytics.shared.unresolvedContext())
        }
        interactions.inlineAudioPlayer = { [weak self] controller in
            let navigation = self?.mediaScreen?.navigationController ?? context.bindings.rootNavigation()
            if let chat = navigation.stack.lazy.compactMap(chatSession).first { chat.chatInteraction.inlineAudioPlayer(controller) } else { controller.show() }
        }
        interactions.openInfo = { openInfo($0, $1, $2, $3, Analytics.shared.unresolvedContext()) }
        interactions.openInfoWithAnalytics = openInfo
        interactions.deleteMessages = { [weak self] messageIds, _ in
            guard let self, let peer = self.peer else { return }
            peerMediaDeleteMessages(context: context, peer: EnginePeer(peer), interactions: self.interactions, messageIds: messageIds, disposable: self.deleteDisposable)
        }
    }
}

func inheritPeerMediaAnalyticsContext(engine: TelegramEngine, peerId: EnginePeer.Id, current: AnalyticsContext?, inherited: AnalyticsContext, interactions: ChatInteraction, children: some Sequence<LoomScreenHost>, applyOrigin: (AnalyticsContext) -> Void) {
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

final class PeerMediaSavedSearch: PeerMediaSearchable {
    let onTheTop = true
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
            let active = state.state == .Focus
            guard !active || state.request.utf8.count <= 4_096 else { return }
            _ = self?.page?.handle("savedEditSearch", [.bool(active), .string(state.request), .bool(state.responder)])
        })
    }

    var mediaSearchValue: Signal<MediaSearchState, NoError> {
        value.get()
    }
}
