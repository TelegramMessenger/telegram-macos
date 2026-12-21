import LoomTelegramAPI
import AppAnalytics
import FoundationUtils
import ChatModeTypes
import Cocoa
import InAppSettings
import InlineStickerLayer
import FeatureNavigation
import InputDataUI
import InputView
import LoomCore
import LoomTelegram
import LoomUI
import ObjcUtils
import Postbox
import Strings
import SwiftSignalKit
import LoomAppKit; import ColorEquality
import TelegramContext
import TelegramCore
import LottiePlayer
import TelegramMedia
import TelegramTheme
import TelegramUtils

public final class EmojiesPanel {
    enum Change {
        case chat
        case selection
    }

    public private(set) var interactions: EntertainmentInteractions?
    public private(set) var peerId: PeerId?
    private(set) var supergroupId: PeerId?
    public private(set) var selectedItems: [EmojiesSectionRowItem.SelectedItem]
    public private(set) var externalTopic: (title: String, iconColor: Int32)?
    public var closeCurrent: (() -> Void)?
    var onUpdate: ((Change) -> Void)?
    var carryReactions: (([(StickerFrame, CGRect)]) -> [String: ReactionCarry])?

    public init(selectedItems: [EmojiesSectionRowItem.SelectedItem] = []) {
        self.selectedItems = selectedItems
    }

    public func update(with interactions: EntertainmentInteractions?, chatInteraction: any ChatInteractionProtocol) {
        self.interactions = interactions
        self.peerId = chatInteraction.peerId
        if let peer = chatInteraction.peer, peer.isSupergroup {
            self.supergroupId = peer.id
        } else {
            self.supergroupId = nil
        }
        onUpdate?(.chat)
    }

    public func setSelectedItems(_ selectedItems: [EmojiesSectionRowItem.SelectedItem]) {
        self.selectedItems = selectedItems
        onUpdate?(.selection)
    }

    public func setSelectedItem(_ selectedItem: EmojiesSectionRowItem.SelectedItem?) {
        setSelectedItems(selectedItem.map { [$0] } ?? [])
    }

    public func setExternalForumTitle(_ title: String, iconColor: Int32 = 0, selectedItem: EmojiesSectionRowItem.SelectedItem? = nil) {
        externalTopic = (title, iconColor)
        setSelectedItem(selectedItem)
    }
}

extension EmojiesLoomSession {
    struct Built {
        let session: EmojiesLoomSession
        let state: [String: Value]
        let libraries: LoomLibraries
        let layers: LoomHostedLayerFactory
        let images: LoomImageSource?
        let analyticsScreen: AnalyticsScreen?
    }

    struct Options {
        var presentation: TelegramPresentationTheme?
        var tint: CGColor?
        var tintHex: String?
        var ignorePremium: Bool
        var orderedTags: [RecentReactionItem]?
        var glass: Bool
        var glassSurface: Bool
        var bottomInset: CGFloat
        var popupMaterial: String = ""
        var defersFullSetUntilShown: Bool
        var staticEmojiFilter: ((String) -> Bool)?
    }

    static func make(context: any AccountContextProtocol, mode: EmojiesControllerMode, panel: EmojiesPanel, options: Options) -> Built {
        let session = EmojiesLoomSession(context: context, mode: mode, panel: panel, options: options)
        if !options.popupMaterial.isEmpty {
            panel.carryReactions = { [weak session] frames in
                session?.carryReactions(frames) ?? [:]
            }
        }
        let libraries = LoomLibraries([LoomTelegramLibraries.app])
        LoomEmojiCommand.install(libraries, time: CACurrentMediaTime, controlClick: {
            Platform.current.input.currentEvent?.modifiers.contains(.control) == true
        }, selection: session.subscribeSelection, section: { offset, call in
            session.view = (call.origin as? LoomView) ?? session.view
            return session.visibleSection(offset: CGFloat(offset))
        }, perform: session.apply)
        let layers: LoomHostedLayerFactory = { [weak session] element in
            session?.makeHostedLayer(for: element)
        }
        let images = (context as? LoomUIContextProviding)?.loomImages
        let analyticsScreen = session.analyticsScreen
        let surface = PanelEmojiCatalog.pickerSurface(popupMaterial: options.popupMaterial, glassSurface: options.glassSurface)
        return Built(session: session, state: surface.merging(["popupMaterial": .string(options.popupMaterial)]) { $1 }, libraries: libraries, layers: layers, images: images, analyticsScreen: analyticsScreen)
    }
}

private struct EmojiesMediaSpec {
    enum Kind {
        case file(TelegramMediaFile, Bool)
        case item(EmojiesItem, Bool)
        case emojiId(Int64, Bool)
        case categoryId(Int64)
    }
    let kind: Kind
}

public final class EmojiesLoomSession {
    public typealias Page = (Bool, [TelegramMediaFile], FoundStickerSets, EmojiSearchContext)
    public typealias Group = (StickerPackCollectionInfo, [StickerPackItem])
    public typealias Keywords = (String, Bool) -> Signal<[String], NoError>
    public typealias Files = ([ItemCollectionId: Set<MediaId>], @escaping ([MediaId: TelegramMediaFile]) -> Void) -> () -> Void
    public typealias Lists = (media: [String: [RecentMediaItem]], reactions: [String: [RecentReactionItem]], gifts: [RecentStarGiftItem])
    public typealias Pack = (info: StickerPackCollectionInfo, first: StickerPackItem?, count: Int, items: [StickerPackItem])
    public typealias Slice = (items: [StickerPackItem], count: Int, premium: Bool)
    public typealias Collections = (observe: ([String], Int?, Bool) -> Signal<([Pack], Lists), NoError>,
        page: ([(ItemCollectionId, Bool, Int?)]) -> Signal<[Slice], NoError>,
        recent: ([MediaId], [ItemCollectionId], Double) -> Signal<[MediaId: StickerPackItem], NoError>,
        search: ([String], [ItemCollectionId]) -> Signal<[StickerPackItem], NoError>,
        contents: (ItemCollectionId) -> Signal<[StickerPackItem], NoError>, data: (TelegramMediaFile) -> Signal<Data?, NoError>,
        thumbnail: (StickerPackCollectionInfo) -> TelegramMediaFile?)
    public typealias Feed = (collections: Collections, files: Files, keywords: Keywords, group: (PeerId) -> Signal<Group?, NoError>, recent: () -> Signal<RecentUsedEmoji, NoError>,
        featured: () -> Signal<[FeaturedStickerPackItem], NoError>, categories: (EmojiSearchCategories.Kind) -> Signal<EmojiSearchCategories?, NoError>,
        effects: () -> Signal<AvailableMessageEffects?, NoError>, peer: () -> Signal<Peer?, NoError>,
        pack: (StickerPackReference) -> Signal<[StickerPackItem], NoError>, search: (String?, [String], String) -> Signal<Page, NoError>)
    public var binding: (observe: (LoomCall, Feed, @escaping (Value) -> Void) -> () -> Void,
        query: (String, String) -> Void, more: () -> Void, file: (String) -> MediaId?,
        resolve: (String, @escaping (TelegramMediaFile, Bool) -> Void) -> Void,
        pack: (String) -> (StickerPackCollectionInfo, [StickerPackItem]?, Int)?) {
        (observe, updateSearch, loadMoreSearch, { self.lookupItem($0)?.fileId }, { key, receive in
            self.withItemFile(key) { [weak self] _, file in receive(file, self?.context.isPremium == true) }
        }, prepareInstall)
    }
    private var group: ((PeerId) -> Signal<Group?, NoError>)?

    private func apply(_ command: LoomEmojiCommand, _ call: LoomCall) {
        switch command {
        case let .visibility(event):
            view = (call.origin as? LoomView) ?? view
            visibility(event)
        case let .scroll(target): scrollTo(target: target, call: call)
        case let .focus(focused): setSearchFocused(focused, origin: call.origin as? LoomView)
        case let .reveal(id): revealSection(revealId: id)
        case let .insert(text, id): sendUnicode(text, elementId: id, call: call)
        case let .custom(item, pack, timeout, id): sendAnimated(itemId: item, packId: pack, timeout: timeout, elementId: id, call: call)
        case let .large(item, id): sendLarge(itemId: item, elementId: id, call: call)
        case let .copy(item, pack, text, animated): copyItem(itemId: item, packId: pack, text: text, animated: animated)
        case .peek: peek(call: call)
        case let .drag(kind, item, ended): dragItem(kind: kind, itemId: item, ended: ended, call: call)
        case let .openSet(pack): viewSet(packId: pack)
        case let .exportSet(action, pack): devPackAction(action: action, packId: pack)
        case let .exportItem(action, item): devItemAction(action: action, itemId: item)
        case .close: panel.closeCurrent?()
        }
    }

    struct SectionModel: Equatable {
        var info: StickerPackCollectionInfo
        var items: [EmojiesItem]
        var installed: Bool
        var groupEmojiPack: Bool = false
        var count: Int? = nil
        var hasPremium: Bool? = nil
        var firstItem: StickerPackItem? = nil
        var windowToken: Int? = nil
        var windowSource: EmojiPanelWindowRef.Source = .installed

        static func ==(lhs: SectionModel, rhs: SectionModel) -> Bool {
            lhs.info == rhs.info
                && lhs.count == rhs.count
                && lhs.hasPremium == rhs.hasPremium
                && lhs.windowToken == rhs.windowToken
                && lhs.windowSource == rhs.windowSource
                && lhs.firstItem?.file.fileId == rhs.firstItem?.file.fileId
                && lhs.installed == rhs.installed
                && lhs.items == rhs.items
                && lhs.groupEmojiPack == rhs.groupEmojiPack
        }
    }

    struct MessageEffectData: Equatable {
        let customText: String?
        let stickerText: String?
        let hasAnimation: Bool
        let item: EmojiesItem

        init(_ effect: AvailableMessageEffects.MessageEffect) {
            let file = effect.effectSticker._parse()
            self.customText = file.customEmojiText
            self.stickerText = file.stickerText
            self.hasAnimation = effect.effectAnimation != nil
            self.item = EmojiesItem(file: file)
        }
    }

    struct Snapshot: Equatable {
        var sections: [SectionModel] = []
        var itemsDict: [MediaId: EmojiesItem] = [:]
        var peer: PeerEquatable?
        var revealed: [String: Bool] = [:]
        var search: [String]? = nil
        var searchLoading = false
        var searchFiles: [TelegramMediaFile] = []
        var searchSections: [SectionModel] = []
        var searchContext: EmojiSearchContext?
        var reactions: AvailableReactions? = nil
        var recentStatusItems: [RecentMediaItem] = []
        var forumTopicItems: [StickerPackItem] = []
        var featuredStatusItems: [RecentMediaItem] = []
        var recentReactionsItems: [RecentReactionItem] = []
        var topReactionsItems: [RecentReactionItem] = []
        var featuredBackgroundIconEmojiItems: [RecentMediaItem] = []
        var featuredChannelStatusEmojiItems: [RecentMediaItem] = []
        var uniqueStarGiftsItems: [RecentStarGiftItem] = []
        var recent: RecentUsedEmoji = .defaultSettings
        var messageEffects: [MessageEffectData] = []
        var iconStatusEmoji: [TelegramMediaFile] = []
        var searchCategories: EmojiSearchCategories?
        var selectedCategoryId: String = ""
        var availableReactions: AvailableReactions?
        var isGlass: Bool = false
        var showsGlassSurface: Bool = false
        var bottomInset: CGFloat = 0
        var windowed: EmojiPanelWindowedContent? = nil
        var windowedGroup: SectionModel? = nil
        var searchLocalItems: [StickerPackItem]? = nil
        var externalTopicTitle: String = ""
        var externalTopicIconColor: Int32 = 0
        var hasData: Bool = false
        var canDrag: Bool = false
        var canSendLarge: Bool = false
        var isSelfChat: Bool = false
        var filterRevision: Int = 0
        var themeRevision: Int = 0
        var unicodeSegments: [EmojiSegment: [String]]? = nil

        static func ==(lhs: Snapshot, rhs: Snapshot) -> Bool {
            lhs.sections == rhs.sections
                && lhs.peer == rhs.peer
                && lhs.revealed == rhs.revealed
                && lhs.search == rhs.search
                && lhs.searchLoading == rhs.searchLoading
                && lhs.searchFiles == rhs.searchFiles
                && lhs.searchSections == rhs.searchSections
                && lhs.reactions == rhs.reactions
                && lhs.recentStatusItems.count == rhs.recentStatusItems.count
                && lhs.forumTopicItems.count == rhs.forumTopicItems.count
                && lhs.featuredStatusItems.count == rhs.featuredStatusItems.count
                && lhs.recentReactionsItems.count == rhs.recentReactionsItems.count
                && lhs.topReactionsItems.count == rhs.topReactionsItems.count
                && lhs.uniqueStarGiftsItems.count == rhs.uniqueStarGiftsItems.count
                && lhs.recent == rhs.recent
                && lhs.messageEffects == rhs.messageEffects
                && lhs.iconStatusEmoji.count == rhs.iconStatusEmoji.count
                && lhs.searchCategories == rhs.searchCategories
                && lhs.selectedCategoryId == rhs.selectedCategoryId
                && lhs.featuredBackgroundIconEmojiItems == rhs.featuredBackgroundIconEmojiItems
                && lhs.featuredChannelStatusEmojiItems == rhs.featuredChannelStatusEmojiItems
                && lhs.availableReactions == rhs.availableReactions
                && lhs.hasData == rhs.hasData
                && lhs.windowed == rhs.windowed
                && lhs.windowedGroup == rhs.windowedGroup
                && lhs.searchLocalItems == rhs.searchLocalItems
                && lhs.externalTopicTitle == rhs.externalTopicTitle
                && lhs.externalTopicIconColor == rhs.externalTopicIconColor
                && lhs.isGlass == rhs.isGlass
                && lhs.showsGlassSurface == rhs.showsGlassSurface
                && lhs.bottomInset == rhs.bottomInset
                && lhs.canDrag == rhs.canDrag
                && lhs.canSendLarge == rhs.canSendLarge
                && lhs.isSelfChat == rhs.isSelfChat
                && lhs.filterRevision == rhs.filterRevision
                && lhs.themeRevision == rhs.themeRevision
                && (lhs.unicodeSegments == nil) == (rhs.unicodeSegments == nil)
        }

        mutating func applyOrderedLists(_ lists: Lists, orderedTags: [RecentReactionItem]?, mode: PanelViewportPlanner.Mode) {
            featuredStatusItems = lists.media["featuredStatus"] ?? []
            recentStatusItems = lists.media["recentStatus"] ?? []
            uniqueStarGiftsItems = lists.gifts
            topReactionsItems = orderedTags ?? lists.reactions[mode.topReactions] ?? []
            recentReactionsItems = orderedTags ?? lists.reactions[mode.recentReactions] ?? []
            featuredBackgroundIconEmojiItems = lists.media["featuredBackgroundIcon"] ?? []
            featuredChannelStatusEmojiItems = lists.media["featuredChannelStatus"] ?? []
        }

        mutating func applySearch(_ data: EmojiPanelSearchData, localMatches: [StickerPackItem]?, installedIds: Set<ItemCollectionId>) {
            search = data.values
            searchLoading = data.isLoading
            searchContext = data.context
            searchFiles = data.files
            searchLocalItems = localMatches
            searchSections = panelEmojiMatchingPacks(data.packs, installedIds: installedIds).map {
                SectionModel(info: $0.info, items: $0.items.map(EmojiesItem.init), installed: $0.installed)
            }
        }

        func released() -> Snapshot {
            var next = Snapshot()
            next.revealed = revealed
            next.selectedCategoryId = selectedCategoryId
            next.externalTopicTitle = externalTopicTitle
            next.externalTopicIconColor = externalTopicIconColor
            next.isGlass = isGlass
            next.showsGlassSurface = showsGlassSurface
            next.bottomInset = bottomInset
            next.canDrag = canDrag
            next.canSendLarge = canSendLarge
            next.isSelfChat = isSelfChat
            next.filterRevision = filterRevision
            next.themeRevision = themeRevision
            next.unicodeSegments = unicodeSegments
            return next
        }
    }

    let context: any AccountContextProtocol
    let mode: EmojiesControllerMode
    let panel: EmojiesPanel
    let presentation: TelegramPresentationTheme?
    let ignorePremium: Bool
    let orderedTags: [RecentReactionItem]?
    let defersFullSetUntilShown: Bool
    let staticEmojiFilter: ((String) -> Bool)?

    private struct SearchKey: Equatable {
        let query: String
        let categoryId: String
    }

    weak var view: LoomView? {
        didSet {
            guard view !== oldValue else { return }
            view?.pacesHostedStartsWhileScrolling = true
            if loadsReactionPacksFirst { view?.lazyMargin = 0.5 }
        }
    }
    private var groupPackPeerId: PeerId??
    private var isAppearing = false
    private var isHostVisible = false
    private let groupPackPromise = Promise<(StickerPackCollectionInfo, [StickerPackItem])?>(nil)

    private var interactions: EntertainmentInteractions? { panel.interactions }
    private let tint: CGColor?
    private let customTint: String?

    private let playbackPlans: [EmojiesPlayback]
    private let sectionPlanner: PanelViewportPlanner
    private let viewportMode: PanelViewportPlanner.Mode
    private let windowed: Bool
    private let dataLifecycle: EmojiesDataLifecycle
    private var windowStore: EmojiPanelWindowStore?
    private var collections: Collections?
    private let onStage = ValuePromise<Bool>(true, ignoreRepeated: true)
    private let didShow = ValuePromise<Bool>(false, ignoreRepeated: true)
    private let reactionPackPreviewPublished = ValuePromise(false, ignoreRepeated: true)
    private let queryPromise = ValuePromise<SearchKey>(SearchKey(query: "", categoryId: ""), ignoreRepeated: true)
    private let statePromise = ValuePromise<Snapshot>(ignoreRepeated: true)
    private let selectionPromise: ValuePromise<[EmojiesSectionRowItem.SelectedItem]>
    private let stateValue: Atomic<Snapshot>
    private let stateWriter: PanelLockedUpdate?
    private let dataDisposable = MetaDisposable()
    private let publishDisposable = MetaDisposable()
    private let selectionDisposable = MetaDisposable()
    private let themeDisposable = MetaDisposable()
    private let scrollToOnNextTransaction = Atomic<StickerPackCollectionInfo?>(value: nil)
    private let scrollToOnNextAppear = Atomic<StickerPackCollectionInfo?>(value: nil)
    private var itemLookup: [MediaId: EmojiesItem] = [:]
    private let fileResolver = EmojiesFileResolver(capacity: 384)
    private var packLookup: [String: SectionModel] = [:]
    private var mediaLookup: [String: EmojiesMediaSpec] = [:]
    private struct PackBlockKey: Equatable {
        var section: SectionModel
        var materialized: Int
    }
    private struct PackBlockEntry {
        var key: PackBlockKey
        var value: Value
    }
    private struct UnicodeGridKey: Equatable {
        let recent: [String]
        let skinModifiers: [EmojiSkinModifier]
        let columns: Int
        let hasAnimatedRecents: Bool
        let filterRevision: Int
    }
    private var unicodeGridCache: (key: UnicodeGridKey, rows: [Value])?
    private var packBlockCache: [String: PackBlockEntry] = [:]
    private var categoryLookup: [String: EmojiSearchCategories.Group] = [:]
    private var cachedTheme: TelegramPresentationTheme { presentation ?? theme }
    private var loadsReactionPacksFirst: Bool { viewportMode.reactionsFirst }
    var analyticsScreen: AnalyticsScreen? { viewportMode.analytics.flatMap(AnalyticsScreen.init(rawValue:)) }

    init(context: any AccountContextProtocol, mode: EmojiesControllerMode, panel: EmojiesPanel, options: EmojiesLoomSession.Options) {
        self.context = context
        self.mode = mode
        self.panel = panel
        self.presentation = options.presentation
        self.tint = options.tint
        self.customTint = options.tintHex
        self.ignorePremium = options.ignorePremium
        self.orderedTags = options.orderedTags
        self.defersFullSetUntilShown = options.defersFullSetUntilShown
        self.staticEmojiFilter = options.staticEmojiFilter
        self.playbackPlans = EmojiesPlayback.load(mode: mode.rawValue)
        let planner = PanelViewportPlanner()
        self.sectionPlanner = planner
        let viewportMode = planner.mode(mode)
        self.viewportMode = viewportMode
        let windowed = EntertainmentWindowedPanels.isEnabled && viewportMode.supported
        self.windowed = windowed
        self.dataLifecycle = EmojiesDataLifecycle(timeout: EntertainmentWindowedPanels.releaseGrace)
        self.selectionPromise = ValuePromise(panel.selectedItems, ignoreRepeated: true)
        var initial = Snapshot()
        initial.isGlass = options.glass || options.glassSurface
        initial.showsGlassSurface = options.glassSurface
        initial.bottomInset = options.bottomInset
        self.stateValue = Atomic(value: initial)
        self.stateWriter = windowed ? PanelLockedUpdate() : nil
        self.statePromise.set(initial)
        panel.onUpdate = { [weak self] change in
            self?.panelChanged(change)
        }
        if panel.peerId != nil {
            panelChanged(.chat)
        }
    }

    deinit {
        dataDisposable.dispose()
        publishDisposable.dispose()
        selectionDisposable.dispose()
        themeDisposable.dispose()
        dataLifecycle.invalidate()
    }

    private func mutateState(_ f: (Snapshot) -> Snapshot) {
        if let stateWriter {
            stateWriter.perform {
                statePromise.set(stateValue.modify(f))
            }
        } else {
            statePromise.set(stateValue.modify(f))
        }
    }

    private func panelChanged(_ change: EmojiesPanel.Change) {
        switch change {
        case .chat:
            chatUpdated()
        case .selection:
            selectionPromise.set(panel.selectedItems)
            if let topic = panel.externalTopic {
                mutateState { current in
                    var current = current
                    current.externalTopicTitle = topic.title
                    current.externalTopicIconColor = topic.iconColor
                    return current
                }
            }
        }
    }

    private func chatUpdated() {
        guard let peerId = panel.peerId else { return }
        let interactions = panel.interactions
        let isSelfChat = context.peerId == peerId
        let canDrag = interactions?.dragItem != nil
        let canSendLarge = interactions?.sendLargeReaction != nil
        mutateState { current in
            var current = current
            current.isSelfChat = isSelfChat
            current.canDrag = canDrag
            current.canSendLarge = canSendLarge
            return current
        }
        let supergroupId = viewportMode.groupPack ? panel.supergroupId : nil
        guard groupPackPeerId != .some(supergroupId) else { return }
        groupPackPeerId = .some(supergroupId)
        groupPackPromise.set(supergroupId.flatMap { group?($0) } ?? .single(nil))
    }

    func visibility(_ event: String) {
        switch event {
        case "willAppear":
            isAppearing = true
            onStage.set(true)
            dataLifecycle.willAppear()
            dataLifecycle.whenRebuilt { [weak self] in
                guard let self, let info = self.scrollToOnNextAppear.swap(nil) else { return }
                self.scrollToPack(info, animated: false)
            }
            showIfVisible()
            updateWindowLayout()
        case "willDisappear":
            isAppearing = false
            onStage.set(false)
            dataLifecycle.willDisappear()
        case "hostWillAppear":
            isHostVisible = true
            dataLifecycle.hostWillAppear()
            showIfVisible()
        case "hostWillDisappear":
            isHostVisible = false
            dataLifecycle.hostWillDisappear()
        case "prepare":
            guard !windowed else { return }
            let onStage = self.onStage
            dataLifecycle.prepare(onStage: { value in
                onStage.set(value)
            })
        default:
            break
        }
    }

    private func showIfVisible() {
        guard isAppearing, isHostVisible || !defersFullSetUntilShown else { return }
        didShow.set(true)
    }

    func visibleSection(offset: CGFloat) -> Value {
        if let store = windowStore, let view {
            store.viewportChanged(CGRect(x: 0, y: offset, width: view.bounds.width, height: view.bounds.height))
        }
        let anchor = loadsReactionPacksFirst && !windowed ? view?.scrollPosition()?.key.asString : nil
        return sectionPlanner.visibleSection(offset: offset, anchor: anchor)
    }

    func updateSearch(query: String, categoryId: String) {
        mutateState { current in
            var current = current
            current.selectedCategoryId = categoryId
            return current
        }
        queryPromise.set(SearchKey(query: query, categoryId: categoryId))
    }

    func setSearchFocused(_ focused: Bool, origin: NSView?) {
        guard let window = (origin?.window ?? view?.window) as? Window else { return }
        if focused {
            window._canBecomeKey = true
            window.makeKey()
            if window.isMainWindow, context.window !== window, context.window.isVisible, context.window.canBecomeMain {
                context.window.makeMain()
            }
        } else {
            window._canBecomeKey = false
            context.window.makeKey()
            if window is MenuPanelWindow, window.isVisible, window.canBecomeMain {
                window.makeMain()
            }
        }
    }

    private func rectInWindow(elementId: String, call: LoomCall) -> NSRect {
        guard let view = call.origin as? LoomView, !elementId.isEmpty, let element = view.element(id: elementId) else {
            return .zero
        }
        let rect = view.rect(of: element)
        let inWindow = view.convert(rect, to: nil)
        guard let hostWindow = view.window else { return inWindow }
        if hostWindow === context.window {
            return inWindow
        }
        let screenRect = hostWindow.convertToScreen(inWindow)
        return context.window.convertFromScreen(screenRect)
    }

    func sendUnicode(_ emoji: String, elementId: String, call: LoomCall) {
        guard !emoji.isEmpty else { return }
        interactions?.sendEmoji(emoji, rectInWindow(elementId: elementId, call: call))
    }

    private func lookupItem(_ itemId: String) -> EmojiesItem? {
        EmojiesItem.parseKey(itemId).flatMap { itemLookup[$0] }
    }

    private func withItemFile(_ itemId: String, _ f: @escaping (EmojiesItem, TelegramMediaFile) -> Void) {
        guard let item = lookupItem(itemId) else { return }
        if let file = fileResolver.file(for: item) {
            f(item, file)
        } else {
            _ = fileResolver.resolve(item) { file in
                f(item, file)
            }
        }
    }

    func sendAnimated(itemId: String, packId: String, timeout: Int32?, elementId: String, call: LoomCall) {
        guard lookupItem(itemId) != nil else { return }
        let packInfo = packId.isEmpty ? nil : packLookup[packId]?.info
        let rect = rectInWindow(elementId: elementId, call: call)
        let payload = viewportMode.sendPayload
        if payload == "pack" {
            _ = scrollToOnNextAppear.swap(packInfo)
        }
        withItemFile(itemId) { [weak self] item, file in
            guard let self else { return }
            let packItem = item.stickerPackItem(file)
            switch payload {
            case "pack":
                self.interactions?.sendAnimatedEmoji(packItem, nil, packInfo, nil, rect)
            case "gift":
                let starGift = self.stateValue.with { state in
                    state.uniqueStarGiftsItems.first(where: { $0.starGift.file?.fileId == item.fileId })?.starGift
                }
                self.interactions?.sendAnimatedEmoji(packItem, starGift, nil, timeout, rect)
            default:
                self.interactions?.sendAnimatedEmoji(packItem, nil, nil, nil, rect)
            }
        }
    }

    func sendLarge(itemId: String, elementId: String, call: LoomCall) {
        guard lookupItem(itemId) != nil, interactions?.sendLargeReaction != nil else { return }
        Platform.current.haptics.perform(.levelChange, performanceTime: .default)
        let rect = rectInWindow(elementId: elementId, call: call)
        withItemFile(itemId) { [weak self] item, file in
            self?.interactions?.sendLargeReaction?(item.stickerPackItem(file), rect)
        }
    }

    func peek(call: LoomCall) {
        guard let view = call.origin as? LoomView, let window = view.window as? Window else { return }
        let preview = PickerPressPreview(view: view, picker: .emoji, file: { [weak self] key in
            self?.mediaFile(for: key)
        })
        startModalPreviewHandle(preview, window: window, context: context)
    }

    func dragItem(kind: String, itemId: String, ended: Bool, call: LoomCall) {
        guard let drag = interactions?.dragItem else { return }
        let point = Platform.current.input.mouseLocation
        let phase: EntertainmentStickerDrag = ended ? .ended(point) : .moved(point)
        if kind == "unicode" {
            drag(.emoji(itemId), nil, phase)
        } else if let item = lookupItem(itemId), context.isPremium || !item.isPremium {
            if let file = fileResolver.file(for: item) {
                drag(.file(file), nil, phase)
            } else {
                fileResolver.prefetch([item])
            }
        }
    }

    func copyItem(itemId: String, packId: String, text: String, animated: Bool) {
        let info = packId.isEmpty ? nil : packLookup[packId]?.info
        withItemFile(itemId) { _, file in
            let range = 0..<text.length
            copyToClipboard(.init(inputText: text, selectionRange: range, attributes: animated ? [.animated(range, text, file.fileId.id, file, info?.id)] : []))
        }
    }

    func viewSet(packId: String) {
        guard let section = packLookup[packId],
              let preview = LoomScreens.modal("stickers.set", context: context, native: ["references": [StickerPackPreviewSource.emoji(.name(section.info.shortName))]]) else { return }
        LoomScreens.present(preview, for: context.window)
    }

    private func prepareInstall(_ key: String) -> (StickerPackCollectionInfo, [StickerPackItem]?, Int)? {
        guard let section = packLookup[key] else { return nil }
        _ = scrollToOnNextTransaction.swap(section.info)
        let attached = section.items.compactMap(\.attached)
        return (section.info, windowed || attached.count != section.items.count ? nil : attached, section.items.count)
    }

    func revealSection(revealId: String) {
        guard !revealId.isEmpty else { return }
        mutateState { current in
            var current = current
            current.revealed[revealId] = true
            return current
        }
        updateWindowLayout()
    }

    func loadMoreSearch() {
        stateValue.with { $0.searchContext }?.loadMore()
    }

    func scrollTo(target: String, call: LoomCall?) {
        guard let view = (call?.origin as? LoomView) ?? self.view, let scroll = view.firstScroll() else { return }
        let pack = packLookup[String(target.dropFirst("pack_".count))]
        let planner = sectionPlanner
        guard let route = planner.scrollNavigation(target: target, mode: mode, windowed: windowed,
                                                   packId: pack.map { String($0.info.id.id) }, packTitle: pack?.info.title) else { return }
        switch route {
        case let .top(offset):
            view.scroll(scroll, toOffset: offset, animated: true)
        case let .pin(offset):
            view.setScrollPosition(.init(key: .string(target), offset: offset))
            view.setScrollPosition(nil)
        case let .revealHeader(header, edge):
            view.revealMinimalWhenReady(id: header, edge: edge, placementCompletion: { [weak view, weak scroll] in
                guard let view, let scroll, let element = view.element(id: header),
                      planner.shouldCorrectHeader(headerY: view.absoluteFrame(element).minY, scrollY: view.absoluteFrame(scroll).minY),
                      let offset = view.contentOffset(of: target, in: scroll) else { return }
                view.scroll(scroll, toOffset: offset, animated: true)
            })
        case .section:
            guard let anchor = planner.scrollAnchor(target: target, matchRow: true, measured: view.contentOffset(of: target, in: scroll),
                                                   viewport: windowStore == nil ? nil : view.bounds.size) else { return }
            let perform = { [weak view, weak scroll] in
                guard let view, let scroll,
                      let offset = planner.scrollDestination(measured: view.contentOffset(of: target, in: scroll),
                                                             fallback: anchor.initialOffset) else { return }
                view.scroll(scroll, toOffset: offset, animated: true)
            }
            if let store = windowStore, let viewport = anchor.preload {
                store.prioritize(viewport, completion: perform)
            } else {
                perform()
            }
        }
    }

    private func scrollToPack(_ info: StickerPackCollectionInfo, animated: Bool) {
        let target = "pack_\(info.id.id)"
        guard let view else { return }
        _ = view.handle("selectPackTab", [.string(String(info.id.id))])
        guard let scroll = view.firstScroll(),
              let anchor = sectionPlanner.scrollAnchor(target: target, matchRow: false, measured: view.contentOffset(of: target, in: scroll),
                                                       viewport: nil) else { return }
        view.scroll(scroll, toOffset: anchor.destination, animated: animated)
    }

    func devPackAction(action: String, packId: String) {
        guard let section = packLookup[packId], let collections else { return }
        let packInfo = section.info
        if action == "copyThumb" {
            let topItem = collections.thumbnail(packInfo) ?? section.firstItem?.file._parse() ?? section.items.first.flatMap { fileResolver.file(for: $0) }
            let fileSignal: Signal<TelegramMediaFile?, NoError>
            if let thumbnailId = packInfo.thumbnailFileId {
                fileSignal = context.inlinePacksContext.load(fileId: thumbnailId)
            } else {
                fileSignal = .single(topItem)
            }
            _ = fileSignal.startStandalone(next: { file in
                if let file { Self.copyThumbnail(collections.data(file)) }
            })
        } else if action == "saveAll" {
            let packId = section.info.id
            FeatureFilePanelsHooks.filePanel(with: [], canChooseDirectories: true, for: context.window, completion: { [context] paths in
                let dataSignal: Signal<[String?], NoError> = collections.contents(packId) |> mapToSignal { allItems in
                    combineLatest(allItems.map {
                        collections.data($0.file._parse()) |> mapToSignal { data in
                            if let data {
                                return getAnimatedStickerThumb(data: data)
                            }
                            return .single(nil)
                        }
                    })
                } |> deliverOnMainQueue
                _ = pendingToast(dataSignal, for: context.window).startStandalone(next: { items in
                    guard let directory = paths?.first else { return }
                    for (i, file) in items.enumerated() {
                        if let file, (try? Data(contentsOf: URL(fileURLWithPath: file))) != nil {
                            let path = directory + "/" + "\(i + 1).png"
                            try? FileManager.default.moveItem(atPath: file, toPath: path)
                        }
                    }
                })
            })
        }
    }

    func devItemAction(action: String, itemId: String) {
        guard action == "copyThumb", let collections else { return }
        withItemFile(itemId) { _, file in
            if file.isAnimatedSticker { Self.copyThumbnail(collections.data(file) |> take(1)) }
        }
    }

    private static func copyThumbnail(_ data: Signal<Data?, NoError>) {
        _ = (data |> deliverOnMainQueue).startStandalone(next: { data in
            guard let data else { return }
            _ = getAnimatedStickerThumb(data: data).start(next: { path in
                if let path { Platform.current.pasteboard.writeFileURLs([URL(fileURLWithPath: path)]) }
            })
        })
    }

    private func mediaSpec(for key: String) -> EmojiesMediaSpec? {
        if let spec = mediaLookup[key] {
            return spec
        }
        guard key.hasPrefix("emojiesFile:") else { return nil }
        let parts = key.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, let id = EmojiesItem.parseKey(String(parts[1])), let item = itemLookup[id] else { return nil }
        return EmojiesMediaSpec(kind: .item(item, parts[2] != "0"))
    }

    func mediaFile(for key: String) -> TelegramMediaFile? {
        guard let spec = mediaSpec(for: key) else { return nil }
        switch spec.kind {
        case let .file(file, _):
            return file
        case let .item(item, _):
            return fileResolver.file(for: item)
        default:
            return nil
        }
    }

    func carryReactions(_ frames: [(StickerFrame, CGRect)]) -> [String: ReactionCarry] {
        guard let view, let window = view.window, let root = view.layer,
              let scroll = view.firstScroll(), !frames.isEmpty else { return [:] }
        let viewport = view.rect(of: scroll)
        var sources: [MediaId: (StickerFrame, CGRect)] = [:]
        for (source, screenFrame) in frames where sources[source.fileId] == nil {
            sources[source.fileId] = (source, view.convert(window.convertFromScreen(screenFrame), from: nil))
        }
        var carried: [String: ReactionCarry] = [:]
        view.runtime.root.forEachDescendant { cell in
            guard !sources.isEmpty, cell.style.id.hasPrefix("a."),
                  let media = cell.layoutChildren.first(where: { $0.kind == .media }),
                  case let .item(item, _)? = mediaSpec(for: media.style.image)?.kind,
                  let (source, start) = sources[item.fileId],
                  viewport.contains(view.rect(of: media)),
                  let slot = media.renderObject as? CALayer,
                  let hosted = hostedPool[hostedKey(for: media)], hosted.layer.superlayer === slot,
                  let carry = hosted.carry(source, from: slot.convert(start, from: root), into: slot) else { return }
            sources[item.fileId] = nil
            carried[cell.style.id] = carry
        }
        return carried
    }

    private func hostedKey(for element: Element) -> String {
        let image = element.style.image
        guard panel.carryReactions != nil, let cell = element.layoutParent, cell.style.id.hasPrefix("a.") else { return image }
        return image + ":" + cell.style.id
    }

    func makeHostedLayer(for element: Element) -> LoomHostedLayer? {
        let key = hostedKey(for: element)
        let playback = playbackPlans[context.isLite(.emoji) ? 1 : 0]
        #if DEBUG
        logPlayerChurn()
        #endif
        if let pooled = hostedPool[key], pooled.playback.poolKey == playback.poolKey, !isLive(pooled.layer) {
            if pooled.layer.superlayer != nil {
                pooled.layer.removeFromSuperlayer()
                pooled.setPlayable(false)
            }
            #if DEBUG
            hostedReuses &+= 1
            #endif
            return pooled
        }
        guard let spec = mediaSpec(for: element.style.image) else { return nil }
        #if DEBUG
        hostedCreates &+= 1
        #endif
        let layer = EmojiesHostedLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, resolver: fileResolver, spec: spec, playback: playback)
        if let slot = element.renderObject as? CALayer, let view {
            layer.update(element, size: slot.bounds.size, theme: view.theme)
        }
        if hostedPool.updateValue(layer, forKey: key) == nil {
            hostedPoolOrder.append(key)
        }
        if hostedPoolOrder.count > Self.hostedPoolLimit {
            evictHostedLayer(keeping: key)
        }
        return layer
    }

    private static let hostedPoolLimit = 256
    #if DEBUG
    private var hostedCreates = 0
    private var hostedReuses = 0
    #endif

    private var hostedEvictionCursor = 0

    private func evictHostedLayer(keeping key: String) {
        let count = hostedPoolOrder.count
        var index = hostedEvictionCursor < count ? hostedEvictionCursor : 0
        for _ in 0 ..< count {
            let candidate = hostedPoolOrder[index]
            if candidate != key, let pooled = hostedPool[candidate], !isLive(pooled.layer) {
                hostedPool.removeValue(forKey: hostedPoolOrder.remove(at: index))
                hostedEvictionCursor = index
                return
            }
            index += 1
            if index == count { index = 0 }
        }
        hostedEvictionCursor = index
    }

    private var liveAncestors = Set<ObjectIdentifier>()
    private var liveAncestorsResetScheduled = false

    private func isLive(_ layer: CALayer) -> Bool {
        guard let host = layer.superlayer, var current = host.superlayer else { return false }
        let root = view?.layer
        var visited: [ObjectIdentifier] = []
        while true {
            let id = ObjectIdentifier(current)
            if current === root || liveAncestors.contains(id) {
                rememberLiveAncestors(visited)
                return true
            }
            visited.append(id)
            guard let next = current.superlayer else {
                guard current.delegate is NSView else { return false }
                rememberLiveAncestors(visited)
                return true
            }
            current = next
        }
    }

    private func rememberLiveAncestors(_ ids: [ObjectIdentifier]) {
        guard !ids.isEmpty else { return }
        liveAncestors.formUnion(ids)
        guard !liveAncestorsResetScheduled else { return }
        liveAncestorsResetScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.liveAncestors.removeAll(keepingCapacity: true)
            self?.liveAncestorsResetScheduled = false
        }
    }

    #if DEBUG
    private var churnLoggedAt: CFTimeInterval = 0
    private var churnLogged = (0, 0, 0, 0)

    private func logPlayerChurn() {
        let now = CACurrentMediaTime()
        guard now - churnLoggedAt >= 1 else { return }
        let current = (hostedCreates, hostedReuses, InlineStickerPlayerCounters.created, InlineStickerPlayerCounters.destroyed)
        if churnLoggedAt > 0, current != churnLogged {
            NSLog("emoji panel churn/s: layers created=%d reused=%d players created=%d destroyed=%d", current.0 - churnLogged.0, current.1 - churnLogged.1, current.2 - churnLogged.2, current.3 - churnLogged.3)
        }
        churnLoggedAt = now
        churnLogged = current
    }
    #endif
    private var hostedPool: [String: EmojiesHostedLayer] = [:]
    private var hostedPoolOrder: [String] = []

    private func observe(_ call: LoomCall, _ feed: Feed, _ update: @escaping (Value) -> Void) -> () -> Void {
        view = (call.origin as? LoomView) ?? view
        fileResolver.load = feed.files
        group = feed.group
        collections = feed.collections
        groupPackPeerId = nil
        chatUpdated()
        startPipeline(feed)
        themeDisposable.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.mutateState { current in
                var current = current
                current.themeRevision &+= 1
                return current
            }
        }))
        let disposable = (statePromise.get() |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self else { return }
            let value = self.buildValue(from: state)
            update(value)
            if self.loadsReactionPacksFirst, !self.windowed, state.hasData {
                self.reactionPackPreviewPublished.set(true)
            }
            if let info = self.scrollToOnNextTransaction.swap(nil) {
                DispatchQueue.main.async { [weak self] in
                    self?.scrollToPack(info, animated: false)
                }
            }
            self.updateWindowLayout()
            self.dataLifecycle.didApplyTransition()
        })
        publishDisposable.set(disposable)
        return { [weak self] in
            self?.publishDisposable.set(nil)
            self?.dataDisposable.set(nil)
            self?.themeDisposable.set(nil)
        }
    }

    private static let selectionItemShape = LoomShape.builder(["key", "kind", "order", "type"])

    func subscribeSelection(_ update: @escaping (Value) -> Void) -> () -> Void {
        let disposable = (selectionPromise.get() |> deliverOnMainQueue).start(next: { items in
            update(.list(items.map { item in
                let kind: String
                let key: String
                switch item.source {
                case let .builtin(emoji):
                    kind = "builtin"
                    key = emoji
                case let .custom(id):
                    kind = "custom"
                    key = String(id)
                }
                return Self.selectionItemShape.make(.string(key), .string(kind), item.index.map(Value.int) ?? .null, .string(item.type.rawValue))
            }))
        })
        selectionDisposable.set(disposable)
        return { [weak self] in
            self?.selectionDisposable.set(nil)
        }
    }

    private func startPipeline(_ feed: Feed) {
        func matches(_ query: String?, _ values: [String], _ language: String) -> Signal<EmojiPanelSearchData, NoError> {
            feed.search(query, values, language) |> map { EmojiPanelSearchData(values: values, isLoading: $0.0, files: $0.1, packs: $0.2, context: $0.3) }
        }
        let context = self.context
        let mode = self.mode
        let ignorePremium = self.ignorePremium
        let orderedTags = self.orderedTags
        let onStage = self.onStage
        let didShow = self.didShow
        let windowed = self.windowed
        let viewportMode = self.viewportMode
        let reactionPackPreviewPublished = self.reactionPackPreviewPublished

        let routing = PanelSearchRouting()
        let search = queryPromise.get() |> deliverOnMainQueue |> mapToSignal { [weak self] pair -> Signal<EmojiPanelSearchData, NoError> in
            let category = pair.categoryId.isEmpty ? nil : self?.categoryLookup[pair.categoryId]
            let request = routing.emoji(mode: mode.rawValue, query: pair.query, hasCategory: category != nil)
            switch request.lane {
            case .category:
                let values = category?.identifiers ?? []
                if request.customEmoji {
                    return matches(nil, values, "")
                }
                return .single(.init(values: values, isLoading: false))
            case .keyword:
                let results = feed.keywords(pair.query, false)
                    |> distinctUntilChanged
                    |> deliverOnMainQueue
                    |> mapToSignal { values -> Signal<EmojiPanelSearchData, NoError> in
                        if request.customEmoji {
                            return matches(pair.query, values, currentKeyboardLanguage())
                        }
                        return .single(.init(values: values, isLoading: false))
                    }
                    |> delay(request.delay, queue: .mainQueue())
                return request.loading ? .single(.init(values: [], isLoading: true)) |> then(results) : results
            case nil:
                return .single(.init(values: nil, isLoading: false))
            }
        }

        let searchCategories = routing.categories(picker: "emoji", mode: mode.rawValue)
            .map { feed.categories($0) } ?? .single(nil)

        if mode == .messageEffects {
            let messageEffects = feed.effects()
                |> deliverOn(prepareQueue)
                |> map { $0?.messageEffects.map(MessageEffectData.init) ?? [] }
            let makeData: () -> Disposable = { [weak self] in
                combineLatest(queue: prepareQueue, messageEffects, search, searchCategories).startStrict(next: { [weak self] messageEffects, search, searchCategories in
                    guard let self else { return }
                    self.mutateState { current in
                        var current = current
                        current.hasData = true
                        current.messageEffects = messageEffects
                        current.searchCategories = searchCategories
                        current.search = search.values
                        current.searchLoading = search.isLoading
                        return current
                    }
                })
            }
            dataLifecycle.attach(release: { [weak self] in
                self?.dataDisposable.set(nil)
                self?.dropLookups()
                self?.mutateState { $0.released() }
            }, rebuild: { [weak self] in
                self?.dataDisposable.set(makeData())
            })
            dataDisposable.set(makeData())
            return
        }

        let iconStatusEmoji: Signal<[TelegramMediaFile], NoError> = viewportMode.extraSource == "iconStatus" ? (feed.pack(.iconStatusEmoji) |> take(1) |> map { $0.map { $0.file._parse() } }) : .single([])
        let forumTopic: Signal<[StickerPackItem], NoError> = viewportMode.extraSource == "forumTopic" ? feed.pack(.iconTopicEmoji) : .single([])
        let reactions = context.reactions.stateValue
        let peer = feed.peer()
        let groupPackSignal = groupPackPromise.get()
        let orderedLists = viewportMode.orderedLists
        let loading = sectionPlanner.catalogLoading(mode: mode, windowed: windowed, defersFullSet: defersFullSetUntilShown, hasLists: !orderedLists.isEmpty)
        let makeFeatured: () -> Signal<[FeaturedStickerPackItem], NoError> = { [scrollToOnNextAppear] in
            EmojiesDataLifecycle.whileOnStage(onStage.get(), full: feed.featured(), loading: loading, queue: prepareQueue, needsFullAtOnce: {
                scrollToOnNextAppear.with { $0 } != nil
            })
        }

        let makeData: () -> Disposable
        if windowed {
            let hasAnimatedRecent = viewportMode.animatedRecent
            let store = EmojiPanelWindowStore(source: feed.collections, snapshot: { [weak self] in
                guard let self else { return EmojiPanelWindowStore.Snapshot(version: 0, slices: [:]) }
                return self.stateValue.with { state in
                    EmojiPanelWindowStore.Snapshot(version: state.windowed?.slicesVersion ?? 0, slices: state.windowed?.slices ?? [:])
                }
            }, apply: { [weak self] results, evicted in
                self?.mutateState { current in
                    var current = current
                    guard var content = current.windowed else { return current }
                    let version = content.slicesVersion
                    content.merge(results, evicted: evicted)
                    guard content.slicesVersion != version else { return current }
                    current.windowed = content
                    current.sections = Self.windowedSections(current)
                    return current
                }
            })
            store.isActive = { [weak self] in
                self?.view?.window != nil
            }
            self.windowStore = store
            makeData = { [weak self] in
                let firstEmission = Atomic<Bool>(value: true)
                let skeletonData = combineLatest(queue: prepareQueue, EmojiPanelWindowData.skeleton(feed.collections, orderedLists), feed.recent())
                    |> mapToSignal { skeleton, recent -> Signal<(EmojiPanelSkeleton, RecentUsedEmoji, [MediaId: StickerPackItem], (token: Int, slices: [EmojiPanelFetchedSlice])), NoError> in
                        let resolve = feed.collections.recent(hasAnimatedRecent ? recent.animated : [], skeleton.installed.map(\.id), 1.0)
                        var initial: Signal<(token: Int, slices: [EmojiPanelFetchedSlice]), NoError> = .single((token: 0, slices: []))
                        if firstEmission.swap(false), let timeout = loading.windowTimeout {
                            let refs = Self.initialWindowRefs(skeleton.installed, mode: mode, userPremium: context.isPremium, ignorePremium: ignorePremium)
                            if !refs.isEmpty {
                                let token = EmojiPanelWindowData.nextVersion()
                                initial = store.initialFetch(refs, timeout: timeout) |> map { (token: token, slices: $0) }
                            }
                        }
                        return combineLatest(resolve, initial) |> map { (skeleton, recent, $0, $1) }
                    }
                let featured = (loading.installedFirst ? feed.featured() : makeFeatured())
                    |> map { EmojiPanelWindowData.featuredSummaries($0) }
                let packs = loading.installedFirst
                    ? EmojiesDataLifecycle.installedBeforeFeatured(skeletonData, featured: featured, emptyFeatured: EmojiPanelWindowData.featuredSummaries([]), onStage: onStage.get())
                    : combineLatest(skeletonData, featured)
                let searchCache = Atomic<(values: [String], version: Int, items: [StickerPackItem])?>(value: nil)
                let searchWithLocal = search |> mapToSignal { [weak self] data -> Signal<(EmojiPanelSearchData, [StickerPackItem]?), NoError> in
                    guard let self, let values = data.values, !values.isEmpty else {
                        return .single((data, nil))
                    }
                    let lookup = self.stateValue.with { state -> (version: Int, featured: [ItemCollectionId], keys: EmojiPanelFeaturedSearchKeys?) in
                        (state.windowed?.packSetVersion ?? 0, state.windowed?.featured.map(\.id) ?? [], state.windowed?.featuredSearch)
                    }
                    if let cached = searchCache.with({ $0 }), cached.values == values, cached.version == lookup.version {
                        return .single((data, cached.items))
                    }
                    let scan = EmojiPanelWindowData.search(feed.collections, values: values, featured: lookup.featured, featuredKeys: lookup.keys) |> map { items -> (EmojiPanelSearchData, [StickerPackItem]?) in
                        _ = searchCache.swap((values: values, version: lookup.version, items: items))
                        return (data, items)
                    }
                    return (Signal<(EmojiPanelSearchData, [StickerPackItem]?), NoError>.complete() |> delay(0.1, queue: prepareQueue)) |> then(scan)
                }
                let signal = combineLatest(queue: prepareQueue, packs, peer, searchWithLocal, reactions, iconStatusEmoji, groupPackSignal, forumTopic, searchCategories, reactions, onStage.get()) |> filter { $0.9 }
                return signal.start(next: { [weak self] packs, peer, searchData, reactions, iconStatusEmoji, groupEmojiPack, forumTopic, searchCategories, availableReactions, _ in
                    guard let self else { return }
                    let (data, featured) = packs
                    let (skeleton, recentEmoji, resolvedRecent, initial) = data
                    let (search, localMatches) = searchData
                    let lists = skeleton.lists
                    let unicodeSegments = viewportMode.builtin ? emojiesInstance : nil
                    self.mutateState { current in
                        var current = current
                        current.hasData = true
                        current.unicodeSegments = unicodeSegments
                        var itemsDict = resolvedRecent.mapValues(EmojiesItem.init)
                        var group: SectionModel?
                        if let groupEmojiPack {
                            let files = Self.stripPremiumGroupPack(groupEmojiPack.1, into: &itemsDict)
                            group = .init(info: groupEmojiPack.0, items: files, installed: true, groupEmojiPack: true)
                        }
                        var content = current.windowed ?? EmojiPanelWindowedContent()
                        content.installed = skeleton.installed
                        content.featured = featured.packs
                        content.featuredSearch = featured.search
                        content.dropStaleSlices()
                        if PanelWindowContent.appliesInitial(token: initial.token, applied: content.appliedInitial) {
                            content.appliedInitial = initial.token
                            content.merge(initial.slices, evicted: [])
                        }
                        current.windowed = content
                        current.windowedGroup = group
                        if let peer { current.peer = .init(peer) }
                        current.applyOrderedLists(lists, orderedTags: orderedTags, mode: viewportMode)
                        current.forumTopicItems = forumTopic
                        current.itemsDict = itemsDict
                        current.applySearch(search, localMatches: localMatches, installedIds: content.installedIds)
                        current.reactions = reactions
                        current.recent = recentEmoji
                        current.iconStatusEmoji = iconStatusEmoji
                        current.searchCategories = searchCategories
                        current.availableReactions = availableReactions
                        current.sections = Self.windowedSections(current)
                        return current
                    }
                })
            }
        } else {
            let installedFilter: ((StickerPackItem) -> Bool)? = viewportMode.templateOnly ? { $0.file.isCustomTemplateEmoji } : nil
            let installed: (Int) -> Signal<EmojiesInstalledView, NoError> = { limit in
                feed.collections.observe(orderedLists, limit, viewportMode.templateOnly) |> map { entries, lists in
                    let packs = entries.map { info, first, _, items in
                        EmojiesInstalledPack(info: info, items: items.map { EmojiesItem(light: $0, collectionId: info.id) }, firstItem: first)
                    }
                    return EmojiesInstalledView(packs: packs, lists: lists)
                }
            }
            let full = installed(loading.fullLimit)
            let emojiesSignal: Signal<EmojiesInstalledView, NoError>
            if let initialLimit = loading.initialLimit {
                let pause: Signal<EmojiesInstalledView, NoError> = .complete() |> delay(loading.upgradeDelay, queue: prepareQueue)
                let wait = loading.waitForReveal ? didShow.get() |> take(1) |> mapToSignal { shown in
                    shown ? pause : didShow.get() |> filter { $0 } |> take(1) |> mapToSignal { _ in .complete() }
                } : pause
                emojiesSignal = installed(initialLimit) |> take(1) |> then(wait) |> then(full)
            } else {
                emojiesSignal = full
            }
            let searchWithLocal = search |> mapToSignal { data -> Signal<(EmojiPanelSearchData, [StickerPackItem]?), NoError> in
                guard let values = data.values, !values.isEmpty else {
                    return .single((data, nil))
                }
                let scan = EmojiPanelWindowData.search(feed.collections, values: values, featured: [], featuredKeys: nil) |> map { items -> (EmojiPanelSearchData, [StickerPackItem]?) in
                    (data, installedFilter.map { items.filter($0) } ?? items)
                }
                return (Signal<(EmojiPanelSearchData, [StickerPackItem]?), NoError>.complete() |> delay(0.1, queue: prepareQueue)) |> then(scan)
            }
            makeData = { [weak self] in
                let local = emojiesSignal
                let packs: Signal<(view: EmojiesInstalledView, featured: [FeaturedStickerPackItem], isPreview: Bool), NoError>
                if let previewLimit = loading.reactionPreviewLimit {
                    let preview = installed(previewLimit) |> take(1)
                        |> map { (view: $0, featured: [FeaturedStickerPackItem](), isPreview: true) }
                    let featured = feed.featured()
                    let full = reactionPackPreviewPublished.get() |> filter { $0 } |> take(1)
                        |> mapToSignal { _ in
                            EmojiesDataLifecycle.installedBeforeFeatured(local, featured: featured, emptyFeatured: [], onStage: onStage.get())
                                |> map { (view: $0.0, featured: $0.1, isPreview: false) }
                        }
                    packs = preview |> then(full)
                } else {
                    packs = combineLatest(local, makeFeatured())
                        |> map { (view: $0.0, featured: $0.1, isPreview: false) }
                }
                let signal = combineLatest(queue: prepareQueue, packs, peer, searchWithLocal, reactions, feed.recent(), iconStatusEmoji, groupPackSignal, forumTopic, searchCategories, reactions, onStage.get()) |> filter { $0.10 }
                return signal.start(next: { [weak self] packs, peer, searchData, reactions, recentEmoji, iconStatusEmoji, groupEmojiPack, forumTopic, searchCategories, availableReactions, _ in
                    guard let self else { return }
                    let (view, featured, isPreview) = packs
                    let (search, localMatches) = searchData
                    let lists = view.lists
                    let recentIds = Set(recentEmoji.animated)
                    let unicodeSegments = viewportMode.builtin ? emojiesInstance : nil
                    self.mutateState { current in
                        var current = current
                        current.hasData = true
                        current.unicodeSegments = unicodeSegments
                        var itemsDict: [MediaId: EmojiesItem] = [:]
                        let group = groupEmojiPack.map { pack in
                            SectionModel(info: pack.0, items: Self.stripPremiumGroupPack(pack.1, into: &itemsDict), installed: true, groupEmojiPack: true)
                        }
                        let sections = Self.browseSections(
                            installed: view.packs, featured: featured, group: group,
                            previewBudget: isPreview ? loading.reactionPreviewBudget : 0, mode: mode
                        )
                        if !recentIds.isEmpty {
                            for section in sections where section.installed && !section.groupEmojiPack {
                                for item in section.items where recentIds.contains(item.fileId) {
                                    itemsDict[item.fileId] = item
                                }
                            }
                        }
                        if let peer { current.peer = .init(peer) }
                        current.applyOrderedLists(lists, orderedTags: orderedTags, mode: viewportMode)
                        current.forumTopicItems = forumTopic
                        current.sections = sections
                        current.itemsDict = itemsDict
                        current.applySearch(search, localMatches: localMatches, installedIds: Set(view.packs.map { $0.info.id }))
                        current.reactions = reactions
                        current.recent = recentEmoji
                        current.iconStatusEmoji = iconStatusEmoji
                        current.searchCategories = searchCategories
                        current.availableReactions = availableReactions
                        return current
                    }
                })
            }
        }

        dataLifecycle.attach(release: { [weak self] in
            self?.didShow.set(false)
            self?.dataDisposable.set(nil)
            reactionPackPreviewPublished.set(false)
            self?.windowStore?.reset()
            self?.dropLookups()
            self?.mutateState { $0.released() }
        }, rebuild: { [weak self] in
            self?.dataDisposable.set(makeData())
        })
        dataDisposable.set(makeData())
    }

    private func updateWindowLayout() {
        guard let store = windowStore else { return }
        let size = sectionPlanner.viewportSize(measured: view?.bounds.size)
        let scrollY = view?.firstScroll()?.scrollOffset.y ?? 0
        let windows = sectionPlanner.packWindows
        store.update(refs: windows.refs, layout: windows.layout, viewport: CGRect(x: 0, y: scrollY, width: size.width, height: size.height))
    }

    private static func stripPremiumGroupPack(_ items: [StickerPackItem], into dict: inout [MediaId: EmojiesItem]) -> [EmojiesItem] {
        var files: [EmojiesItem] = []
        for item in items {
            let file = item.file._parse()
            var attrs = file.attributes
            for i in attrs.indices {
                if case let .CustomEmoji(_, isSingleColor, alt, packReference) = attrs[i] {
                    attrs[i] = .CustomEmoji(isPremium: false, isSingleColor: isSingleColor, alt: alt, packReference: packReference)
                    break
                }
            }
            let updated = EmojiesItem(StickerPackItem(index: item.index, file: file.withUpdatedAttributes(attrs), indexKeys: item.indexKeys))
            files.append(updated)
            dict[item.file.fileId] = updated
        }
        return files
    }

    private static func packIdentity(_ id: ItemCollectionId) -> Value {
        .string("\(id.namespace):\(id.id)")
    }

    private static func browseSections(
        installed: [EmojiesInstalledPack], featured: [FeaturedStickerPackItem], group: SectionModel?,
        previewBudget: Int, mode: EmojiesControllerMode
    ) -> [SectionModel] {
        guard let runtime = PanelEmojiCatalog.makeRuntime() else { return [] }
        let installedValues: [Value] = installed.enumerated().map { index, pack in
            ["index": .int(index), "pack": packIdentity(pack.info.id), "loaded": .int(pack.items.count),
             "count": .int(Int(pack.info.count)), "previewItem": .bool(pack.firstItem != nil)]
        }
        let featuredValues: [Value] = featured.enumerated().map { index, pack in
            let items: [Value] = pack.topItems.enumerated().map {
                ["index": .int($0.offset), "template": .bool($0.element.file.isCustomTemplateEmoji)]
            }
            return ["index": .int(index), "pack": packIdentity(pack.info.id), "items": .list(items)]
        }
        guard runtime.handle("browsePacks", [.list(installedValues), .list(featuredValues), group.map { packIdentity($0.info.id) } ?? .null,
                                             .int(previewBudget), .string(mode.rawValue)]),
              let rows = runtime.value(of: "browsePackRows")?.asList else { return [] }
        return rows.compactMap { value in
            guard case let .record(row) = value else { return nil }
            if row["kind"]?.asString == "group" { return group }
            guard let index = row["index"]?.asInt else { return nil }
            if row["kind"]?.asString == "installed", installed.indices.contains(index) {
                let pack = installed[index]
                let files = row["previewItem"] == .bool(true) ? pack.firstItem.map { [EmojiesItem($0)] } ?? [] : pack.items
                return SectionModel(info: pack.info, items: files, installed: true, count: row["count"]?.asInt, firstItem: pack.firstItem)
            }
            if row["kind"]?.asString == "featured", featured.indices.contains(index), let indices = row["items"]?.asList {
                let pack = featured[index]
                let items = indices.compactMap { value in
                    value.asInt.flatMap { pack.topItems.indices.contains($0) ? EmojiesItem(pack.topItems[$0]) : nil }
                }
                return SectionModel(info: pack.info._parse(), items: items, installed: false)
            }
            return nil
        }
    }

    private static func windowedSections(_ state: Snapshot) -> [SectionModel] {
        guard let content = state.windowed else { return state.sections }
        guard let runtime = PanelEmojiCatalog.makeRuntime() else { return [] }
        let packs = content.installed + content.featured
        func currentSlice(_ pack: EmojiPanelSkeletonPack) -> EmojiPanelPackSlice? {
            content.slices[pack.id].flatMap { $0.token == pack.token ? $0 : nil }
        }
        func descriptor(_ pack: EmojiPanelSkeletonPack, index: Int) -> Value {
            let slice = currentSlice(pack)
            return [
                "index": .int(index), "pack": packIdentity(pack.id), "skeletonCount": .int(pack.count),
                "sliceCount": slice.map { .int($0.count) } ?? .null, "loaded": .int(slice?.items.count ?? 0),
                "skeletonPremium": .bool(pack.hasPremium), "slicePremium": slice.map { .bool($0.hasPremium) } ?? .null,
                "installed": .bool(pack.source == .installed)
            ]
        }
        let installed = content.installed.enumerated().map { descriptor($0.element, index: $0.offset) }
        let featured = content.featured.enumerated().map { descriptor($0.element, index: installed.count + $0.offset) }
        let groupId = state.windowedGroup.map { packIdentity($0.info.id) } ?? .null
        guard runtime.handle("windowPacks", [.list(installed), .list(featured), groupId]),
              let rows = runtime.value(of: "windowPackRows")?.asList else { return [] }
        return rows.compactMap { value in
            guard case let .record(row) = value, let index = row["index"]?.asInt else { return nil }
            if index == -1 { return state.windowedGroup }
            guard packs.indices.contains(index), let count = row["count"]?.asInt, let loaded = row["loaded"]?.asInt else { return nil }

            let pack = packs[index]
            let files = (currentSlice(pack)?.items ?? []).prefix(loaded).map(EmojiesItem.init)
            return SectionModel(
                info: pack.info, items: files, installed: row["installed"] == .bool(true), count: count,
                hasPremium: row["hasPremium"] == .bool(true), firstItem: pack.firstItem, windowToken: pack.token, windowSource: pack.source
            )
        }
    }

    private struct PackLayout {
        let count: Int
        let materialized: Int
        let height: CGFloat
        let prefix: Int?
        let section: LoomRecord?
        let gap: LoomRecord?

        init?(_ value: Value) {
            guard case let .record(record) = value,
                  let count = record["count"]?.asInt,
                  let materialized = record["materialized"]?.asInt,
                  let height = record["height"]?.asFiniteDouble else { return nil }
            self.count = count
            self.materialized = materialized
            self.height = CGFloat(height)
            self.prefix = record["prefix"]?.asInt
            if case let .record(section)? = record["section"] { self.section = section } else { self.section = nil }
            if case let .record(gap)? = record["gap"] { self.gap = gap } else { self.gap = nil }
        }
    }

    private static let catalogPackShape = LoomShape.builder([
        "count", "groupEmojiPack", "knownPremium", "itemPremium", "hasTitle", "title", "isInstalled", "loaded", "packId", "revealed",
    ])

    private static func catalogLayout(
        _ packs: [Value], measuredWidth: CGFloat?, popup: Bool, mode: EmojiesControllerMode, userPremium: Bool,
        ignorePremium: Bool, withSections: Bool = false, runtime: LoomRuntime? = PanelEmojiCatalog.makeRuntime()
    ) -> (unicode: Int, animated: Int, packs: [PackLayout])? {
        guard let runtime else { return nil }
        let settings: [Value] = [measuredWidth.map { .double(Double($0)) } ?? .null, .bool(popup), .string(mode.rawValue), .bool(userPremium), .bool(ignorePremium)]
        var layouts: [PackLayout] = []
        layouts.reserveCapacity(packs.count)
        let batches = packs.isEmpty ? [[]] : packs.chunks(128)
        for batch in batches {
            let position: Value = withSections ? .int(layouts.count) : .null
            guard runtime.handle("layout", [.list(batch)] + settings + [position]),
                  let values = runtime.value(of: "layouts")?.asList,
                  values.count == batch.count else { return nil }
            for value in values {
                guard let layout = PackLayout(value) else { return nil }
                layouts.append(layout)
            }
        }
        guard case let .record(columns)? = runtime.value(of: "columns"),
              let unicode = columns["unicode"]?.asInt, unicode > 0,
              let animated = columns["animated"]?.asInt, animated > 0 else { return nil }
        return (unicode, animated, layouts)
    }

    private static func initialWindowRefs(_ packs: [EmojiPanelSkeletonPack], mode: EmojiesControllerMode, userPremium: Bool, ignorePremium: Bool) -> [EmojiPanelWindowRef] {
        guard !packs.isEmpty else { return [] }
        let inputs = packs.map { pack in
            catalogPackShape.make(.int(pack.count), false, .bool(pack.hasPremium), false, true, "", true, 0, .string(String(pack.id.id)), false)
        }
        guard let layout = catalogLayout(inputs, measuredWidth: nil, popup: false, mode: mode, userPremium: userPremium, ignorePremium: ignorePremium) else { return [] }
        let refs = zip(packs, layout.packs).map { pack, layout in
            EmojiPanelWindowRef(id: pack.id, source: .installed, token: pack.token, want: layout.prefix, count: layout.count)
        }
        return PanelViewportPlanner.initialWindows(heights: layout.packs.map(\.height), weights: refs.map(\.weight), counts: refs.map(\.count), mode: mode).map { refs[$0] }
    }

    private func makeAnimatedRecord(
        _ item: EmojiesItem,
        hasReactionStickerText: Bool = false,
        uniqueGifts: [StarGift.UniqueGift] = []
    ) -> Value {
        let giftColors = uniqueGifts.isEmpty ? nil : uniqueGifts.first(where: { $0.file?.fileId == item.fileId })?.backdrop?.map { Value.string($0.loomSRGBHex) }
        let id = item.key
        itemLookup[item.fileId] = item
        let mediaKey = "emojiesFile:\(id):\(giftColors == nil ? "0" : "1")"
        return Self.animatedItemShape.make(
            .bool(giftColors != nil), giftColors.map(Value.list) ?? .null, .bool(hasReactionStickerText), .string(id), .bool(item.isAnimatedSticker), .bool(item.isBundle),
            item.customText.map(Value.string) ?? .null, .bool(item.isCustomEmoji), .bool(item.isPremium),
            .string(mediaKey), .bool(false), item.stickerText.map(Value.string) ?? .null
        )
    }

    private static let animatedItemShape = LoomShape.builder([
        "collectible", "giftColors", "hasReactionStickerText", "id", "isAnimatedSticker", "isBundle", "customText", "isCustomEmoji", "isPremium",
        "media", "placeholder", "stickerText",
    ])

    private func dropLookups() {
        itemLookup = [:]
        fileResolver.reset()
        packLookup = [:]
        mediaLookup = [:]
        categoryLookup = [:]
        sectionPlanner.setSections([])
        packBlockCache = [:]
        unicodeGridCache = nil
        hostedPool = [:]
        hostedPoolOrder = []
        hostedEvictionCursor = 0
    }

    private enum SearchMedia {
        case file(TelegramMediaFile)
        case attached(EmojiesItem)
        case indexed(StickerPackItem)

        var id: MediaId {
            switch self {
            case let .file(file): return file.fileId
            case let .attached(item): return item.fileId
            case let .indexed(item): return item.file.fileId
            }
        }

        var item: EmojiesItem {
            switch self {
            case let .file(file): return EmojiesItem(file: file)
            case let .attached(item): return item
            case let .indexed(item): return EmojiesItem(item)
            }
        }
    }

    private func makeSearchRows(
        _ search: [String],
        state: Snapshot,
        unicodeColumns: Int,
        animatedColumns: Int
    ) -> [LoomRecord] {
        guard !search.isEmpty || !state.searchFiles.isEmpty, let planner = PanelEmojiSearch(search) else { return [] }
        let attached = state.sections.flatMap { section in section.items.map { (item: $0, group: section.groupEmojiPack) } }
        let statusSources: [String: [TelegramMediaFile]] = [
            "defaults": state.iconStatusEmoji,
            "recentStatus": state.recentStatusItems.map { $0.media._parse() },
            "featuredStatus": state.featuredStatusItems.map { $0.media._parse() },
            "featuredBackgroundIcon": state.featuredBackgroundIconEmojiItems.map { $0.media._parse() },
            "featuredChannelStatus": state.featuredChannelStatusEmojiItems.map { $0.media._parse() },
        ]
        let statusFiles = PanelEmojiSearch.statusSearchSources().flatMap { statusSources[$0] ?? [] }
        let attachedMatches = planner.matchingIndices(in: attached, windowed: state.windowed != nil) { candidate in
            (.index(candidate.item.attached?.getStringRepresentationsOfIndexKeys() ?? []), candidate.group)
        }
        let statusMatches = planner.matchingIndices(in: statusFiles) { (.label(custom: $0.customEmojiText, sticker: $0.stickerText), false) }

        var media: [SearchMedia] = []
        func entries(_ items: [SearchMedia]) -> Value {
            let offset = media.count
            media.append(contentsOf: items)
            return .list(items.enumerated().map { index, item in [
                "id": .string("\(item.id.namespace)_\(item.id.id)"), "index": .int(offset + index)
            ] })
        }
        let directEntries = entries(state.searchFiles.map(SearchMedia.file))
        let attachedEntries = entries(attachedMatches.map { .attached(attached[$0].item) })
        let indexedEntries = entries((state.searchLocalItems ?? []).map(SearchMedia.indexed))
        let statusEntries = entries(statusMatches.map { .file(statusFiles[$0]) })
        let unicode: [Value] = search.map(Value.string)
        let runtime = planner.runtime
        guard runtime.handle("resolve", [.string(mode.rawValue), .list(unicode), directEntries, attachedEntries, indexedEntries,
                                          statusEntries, .int(unicodeColumns), .int(animatedColumns)]) else { return [] }
        return (runtime.value(of: "rows")?.asList ?? []).compactMap { value in
            guard case var .record(row) = value else { return nil }
            if row["kind"]?.asString == "animatedBlock", let indices = row["items"]?.asList {
                row["items"] = .list(indices.compactMap { value in
                    guard let index = value.asInt, media.indices.contains(index) else { return nil }
                    return makeAnimatedRecord(media[index].item)
                })
            }
            return row
        }
    }

    private func makeAnimatedRecents(state: Snapshot, premium: Bool, runtime: LoomRuntime) -> (items: [EmojiesItem], clearable: Bool) {
        let recent = state.recent.animated.compactMap { state.itemsDict[$0] }
        let available = state.availableReactions?.reactions
        let topics = state.forumTopicItems
        let recentEntries: [Value] = recent.enumerated().map { [
            "index": .int($0.offset), "premium": .bool($0.element.isPremium)
        ] }
        let topicEntries: [Value] = topics.indices.map { ["index": .int(recent.count + $0)] }
        let reactionEntries: Value = available.map { entries in
            .list(entries.enumerated().map { index, entry in
                ["index": .int(recent.count + topics.count + index), "enabled": .bool(entry.isEnabled), "stars": .bool(entry.value == .stars)]
            })
        } ?? .null
        guard runtime.handle("animatedRecents", [.list(recentEntries), reactionEntries, .list(topicEntries), .string(mode.rawValue), .bool(premium)]),
              case let .record(plan)? = runtime.value(of: "recentAnimationPlan") else { return ([], false) }

        let localItems = recent + topics.map(EmojiesItem.init)
        var items: [EmojiesItem] = []
        if plan["topicIcon"] == .bool(true), let file = TelegramUtilsHooks.shared.topicFile?(state.externalTopicTitle, state.externalTopicIconColor, false) {
            items.append(EmojiesItem(file: file))
        }
        for value in plan["items"]?.asList ?? [] {
            guard let index = value.asInt else { continue }
            if localItems.indices.contains(index) {
                items.append(localItems[index])
            } else if let available, available.indices.contains(index - localItems.count) {
                items.append(EmojiesItem(file: available[index - localItems.count].activateAnimation._parse()))
            }
        }
        return (items, plan["clearable"] == .bool(true))
    }

    private static let unicodeGlyphShape = LoomShape.builder(["allowed", "source"])

    private func makeUnicodeGrid(state: Snapshot, columns: Int, hasAnimatedRecents: Bool, runtime: LoomRuntime) -> [Value] {
        guard let segments = state.unicodeSegments else { return [] }
        let key = UnicodeGridKey(recent: state.recent.emojies, skinModifiers: state.recent.skinModifiers, columns: columns,
                                 hasAnimatedRecents: hasAnimatedRecents, filterRevision: state.filterRevision)
        if staticEmojiFilter == nil, let cache = unicodeGridCache, cache.key == key { return cache.rows }
        let filter = staticEmojiFilter
        let configured: [Value] = key.skinModifiers.map { ["base": .string($0.emoji), "modifier": .string($0.modifier)] }
        func glyph(_ source: String) -> Value {
            Self.unicodeGlyphShape.make(.bool(filter?(source) ?? true), .string(source))
        }
        let values: [Value] = segments.map { segment, entries in
            ["id": .int(Int(segment.rawValue)), "glyphs": .list(entries.map(glyph))]
        }
        let recent = key.recent.map(glyph)
        guard runtime.handle("unicodeGrid", [.list(values), .list(recent), .list(configured), .int(columns), .string(mode.rawValue), .bool(hasAnimatedRecents)]),
              let rows = runtime.value(of: "unicodeRows")?.asList else { return [] }
        if filter == nil { unicodeGridCache = (key, rows) }
        return rows
    }

    private func makeCategoryChrome(state: Snapshot, theme: TelegramPresentationTheme, runtime: LoomRuntime) -> LoomRecord? {
        let groups = state.searchCategories?.groups ?? []
        let categoryFacts: [Value] = groups.map { group in
            ["id": .string(String(group.id)), "title": .string(group.title)]
        }
        let segmentIds = EmojiSegment.all.map { Value.int(Int($0.rawValue)) }
        let chromeFacts: Value = [
            "mode": .string(mode.rawValue), "glass": .bool(state.isGlass), "dark": .bool(theme.colors.isDark),
            "custom": customTint.map(Value.string) ?? .null,
        ]
        guard runtime.handle("describeCategoryChrome", [.list(categoryFacts), .list(segmentIds), chromeFacts]),
              case let .record(chrome)? = runtime.value(of: "categoryChrome"),
              let categories = chrome["categories"]?.asList else { return nil }

        for value in chrome["lookupIndexes"]?.asList ?? [] {
            guard let index = value.asInt, groups.indices.contains(index) else { continue }
            let group = groups[index]
            categoryLookup[String(group.id)] = group
        }
        for (group, value) in zip(groups, categories) {
            guard case let .record(category) = value, let key = category["media"]?.asString, !key.isEmpty else { continue }
            mediaLookup[key] = EmojiesMediaSpec(kind: .categoryId(group.id))
        }
        return chrome
    }

    private func buildValue(from state: Snapshot) -> Value {
        let theme = cachedTheme
        let isPremium = state.peer?.peer.isPremium == true || ignorePremium
        let userIsPremium = context.isPremium

        itemLookup.removeAll(keepingCapacity: true)
        packLookup.removeAll(keepingCapacity: true)
        mediaLookup.removeAll(keepingCapacity: true)
        categoryLookup.removeAll(keepingCapacity: true)

        guard let planner = PanelEmojiCatalog.makeRuntime(),
              let chrome = makeCategoryChrome(state: state, theme: theme, runtime: planner) else {
            sectionPlanner.setSections([])
            return .null
        }
        let packTabs = makePackTabs(sections: state.sections, searchActive: state.search != nil, runtime: planner)

        var rows: [Value] = []
        var sections: [PanelViewportPlanner.Section] = []
        var windowRefs: [String: EmojiPanelWindowRef] = [:]
        let displayedSections = packTabs.searchPacks ? state.searchSections : state.sections
        let catalog = displayedSections.map { section in
            let packId = String(section.info.id.id)
            let itemPremium = section.hasPremium == nil && section.items.contains(where: \.isPremium)
            return Self.catalogPackShape.make(
                section.count.map(Value.int) ?? .null, .bool(section.groupEmojiPack), section.hasPremium.map(Value.bool) ?? .null,
                .bool(itemPremium), .null, .string(section.info.title), .bool(section.installed), .int(section.items.count),
                .string(packId), .bool(state.revealed[packId] == true)
            )
        }
        guard let plan = Self.catalogLayout(catalog, measuredWidth: view?.bounds.width, popup: panel.carryReactions != nil, mode: mode, userPremium: userIsPremium,
                                          ignorePremium: ignorePremium, withSections: true, runtime: planner) else {
            sectionPlanner.setSections([])
            return .null
        }
        let unicodeCols = plan.unicode
        let normalCols = plan.animated

        func appendRow(_ value: Value, id: String, tabId: String, segmentId: Int, height: CGFloat) {
            rows.append(value)
            sections.append(.init(id: id, tabId: tabId, segmentId: segmentId, height: height))
        }

        guard planner.handle("prepareComposition", [
            .string(mode.rawValue), .bool(state.search != nil), .bool(state.hasData), .bool(!state.uniqueStarGiftsItems.isEmpty),
        ]), case let .record(sources)? = planner.value(of: "compositionSources") else {
            sectionPlanner.setSections([])
            return .null
        }

        var searchRows: [LoomRecord] = []
        var unicodeRows: [Value] = []
        var media: [String: [Value]] = [:]
        var compositionFacts: [String: Value] = [:]
        if sources["search"] == .bool(true), let search = state.search {
            searchRows = makeSearchRows(search, state: state, unicodeColumns: unicodeCols, animatedColumns: normalCols)
        }
        if sources["reactions"] == .bool(true) {
            let buckets = PanelEmojiCatalog.reactionBuckets(
                top: state.topReactionsItems, recent: state.recentReactionsItems, available: state.reactions,
                mode: mode.rawValue, premium: userIsPremium, ignorePremium: ignorePremium, runtime: planner
            )
            func register(_ files: [PanelReactionFile]) -> [Value] {
                files.map { entry in
                    let item = StickerPackItem(index: .init(index: entry.isCustom ? -1 : 0, id: 0), file: entry.file, indexKeys: [])
                    return makeAnimatedRecord(EmojiesItem(item), hasReactionStickerText: entry.file.stickerText != nil)
                }
            }
            media["popular"] = register(buckets.popular)
            media["recentReactions"] = register(buckets.recent)
            compositionFacts["reactionClearable"] = .bool(buckets.clearable)
        }
        if sources["status"] == .bool(true) {
            if sources["banner"] == .bool(true) {
                compositionFacts["expirationDate"] = state.peer?.peer.emojiStatus?.expirationDate.map { .int(Int($0)) } ?? .null
                compositionFacts["timestamp"] = .int(Int(context.timestamp))
            }
            compositionFacts["revealed"] = .record(state.revealed.mapValues(Value.bool))
            let status = PanelEmojiCatalog.statusItems(
                defaults: state.iconStatusEmoji, recent: state.recentStatusItems,
                featured: state.featuredStatusItems, mode: mode.rawValue, runtime: planner
            )
            media["status"] = status.entries.map { entry in
                switch entry {
                case let .clear(icon): return makeAnimatedRecord(EmojiesItem(file: PanelEmojiCatalog.clearStatusFile(icon: icon, tint: tint)))
                case let .file(file): return makeAnimatedRecord(EmojiesItem(file: file))
                }
            }
        }
        if sources["recents"] == .bool(true) {
            let recents = makeAnimatedRecents(state: state, premium: isPremium, runtime: planner)
            media["recents"] = recents.items.map { makeAnimatedRecord($0) }
            compositionFacts["animatedClearable"] = .bool(recents.clearable)
            unicodeRows = makeUnicodeGrid(state: state, columns: unicodeCols, hasAnimatedRecents: !recents.items.isEmpty, runtime: planner)
        }
        if sources["gifts"] == .bool(true) {
            let items: [StickerPackItem] = state.uniqueStarGiftsItems.compactMap { gift in
                guard let file = gift.starGift.file else { return nil }
                return StickerPackItem(index: .init(index: 0, id: 0), file: file, indexKeys: [])
            }
            let gifts = state.uniqueStarGiftsItems.map(\.starGift)
            media["gifts"] = items.map { makeAnimatedRecord(EmojiesItem($0), uniqueGifts: gifts) }
        }

        let counts = media.mapValues { Value.int($0.count) }
        guard planner.handle("composePickerRows", [.record(counts), .int(normalCols), .record(compositionFacts)]),
              let composition = planner.value(of: "compositionRows")?.asList else {
            sectionPlanner.setSections([])
            return .null
        }

        let effectItems: [Value] = state.messageEffects.map { effect in
            [
                "customText": effect.customText.map(Value.string) ?? .null,
                "stickerText": effect.stickerText.map(Value.string) ?? .null,
                "hasAnimation": .bool(effect.hasAnimation),
                "item": makeAnimatedRecord(effect.item),
            ]
        }

        func appendPackRows() {
            var freshPackBlocks: [String: PackBlockEntry] = [:]
            for (section, layout) in zip(displayedSections, plan.packs) {
                guard var block = layout.section, let packId = block["packId"]?.asString, let blockId = block["id"]?.asString else { continue }
                packLookup[packId] = section
                if let total = section.count, let token = section.windowToken {
                    windowRefs[blockId] = EmojiPanelWindowRef(id: section.info.id, source: section.windowSource, token: token,
                                                             want: layout.prefix, count: total)
                } else {
                    windowRefs[blockId] = nil
                }
                if let gap = layout.gap, let gapId = gap["id"]?.asString, let height = gap["height"]?.asFiniteDouble {
                    appendRow(.record(gap), id: gapId, tabId: blockId, segmentId: 0, height: CGFloat(height))
                }
                let blockKey = PackBlockKey(section: section, materialized: layout.materialized)
                if let entry = packBlockCache[packId], entry.key == blockKey {
                    for item in section.items {
                        itemLookup[item.fileId] = item
                    }
                    freshPackBlocks[packId] = entry
                    appendRow(entry.value, id: blockId, tabId: blockId, segmentId: 0, height: layout.height)
                    continue
                }
                block["items"] = .list(section.items.map { makeAnimatedRecord($0) })
                let blockValue = Value.record(block)
                freshPackBlocks[packId] = PackBlockEntry(key: blockKey, value: blockValue)
                appendRow(blockValue, id: blockId, tabId: blockId, segmentId: 0, height: layout.height)
            }
            packBlockCache = freshPackBlocks
        }

        func appendComposedRow(_ entry: LoomRecord) {
            guard case var .record(row)? = entry["row"], let id = row["id"]?.asString,
                  let tab = entry["tab"]?.asString, let segment = entry["segment"]?.asInt,
                  let height = entry["height"]?.asFiniteDouble else { return }
            if let source = entry["media"]?.asString {
                row["items"] = .list(media[source] ?? [])
            }
            appendRow(.record(row), id: id, tabId: tab, segmentId: segment, height: CGFloat(height))
        }

        for value in composition {
            guard case let .record(entry) = value else { continue }
            switch entry["group"]?.asString {
            case "search":
                for var row in searchRows {
                    guard let id = row["id"]?.asString, let height = row["height"]?.asFiniteDouble else { continue }
                    row["height"] = nil
                    appendRow(.record(row), id: id, tabId: "recent", segmentId: 0, height: CGFloat(height))
                }
            case "unicode":
                for value in unicodeRows {
                    if case let .record(row) = value { appendComposedRow(row) }
                }
            case "packs":
                appendPackRows()
            default:
                appendComposedRow(entry)
            }
        }
        sectionPlanner.setSections(sections, windowRefs: windowRefs)

        let debugFocusFilter: Bool
        #if DEBUG
        if #available(macOS 13, *) {
            debugFocusFilter = true
        } else {
            debugFocusFilter = false
        }
        #else
        debugFocusFilter = false
        #endif

        return .record([
            "ready": .bool(state.hasData),
            "mode": .string(mode.rawValue),
            "isPremium": .bool(isPremium),
            "userIsPremium": .bool(userIsPremium),
            "isSelfChat": .bool(state.isSelfChat),
            "ignorePremium": .bool(ignorePremium),
            "isGlass": .bool(state.isGlass),
            "showsGlassSurface": .bool(state.showsGlassSurface),
            "canDrag": .bool(state.canDrag),
            "canSendLarge": .bool(state.canSendLarge),
            "debugFocusFilter": .bool(debugFocusFilter),
            "bottomInset": .double(Double(state.bottomInset)),
            "searchActive": .bool(state.search != nil),
            "searchLoading": .bool(state.searchLoading),
            "hasMoreSearch": .bool(state.searchContext != nil),
            "categories": chrome["categories"] ?? .list([]),
            "recentStatusCount": .int(state.recentStatusItems.count),
            "featuredStatusCount": .int(state.featuredStatusItems.count),
            "recentReactionCount": .int(state.recentReactionsItems.count),
            "topReactionCount": .int(state.topReactionsItems.count),
            "recentTabIcon": chrome["recentTabIcon"] ?? .string(""),
            "tints": chrome["tints"] ?? .null,
            "customTint": customTint.map(Value.string) ?? .null,
            "segments": chrome["segments"] ?? .list([]),
            "packTabs": .list(packTabs.tabs),
            "messageEffects": .list(effectItems),
            "searchValues": state.search.map { .list($0.map(Value.string)) } ?? .null,
            "sections": .list(rows),
        ])
    }

    private func makePackTabs(sections: [SectionModel], searchActive: Bool, runtime: LoomRuntime) -> (tabs: [Value], searchPacks: Bool) {
        let inputs: [Value] = sections.map { pack in
            let info = pack.info
            return [
                "id": .string(String(info.id.id)), "title": .string(info.title), "installed": .bool(pack.installed),
                "knownPremium": pack.hasPremium.map(Value.bool) ?? .null,
                "itemPremium": .bool(pack.hasPremium == nil && pack.items.contains(where: \.isPremium)),
                "emojiPack": .bool(info.id.namespace == Namespaces.ItemCollection.CloudEmojiPacks),
                "thumbnail": .bool(info.thumbnail != nil), "thumbnailFile": .bool(info.thumbnailFileId != nil),
                "packTop": .bool(pack.firstItem != nil), "firstItem": .bool(!pack.items.isEmpty),
            ]
        }
        guard runtime.handle("describePackTabs", [.list(inputs), .string(mode.rawValue), customTint.map(Value.string) ?? .null, .bool(searchActive)]),
              case let .record(plan)? = runtime.value(of: "packTabPlan"), let tabs = plan["tabs"]?.asList else { return ([], searchActive) }


        let topic = plan["topic"] == .bool(true)
        let records: [Value] = tabs.compactMap { value in
            guard case let .record(entry) = value, case var .record(tab)? = entry["tab"],
                  let id = tab["id"]?.asString, let index = entry["index"]?.asInt, sections.indices.contains(index) else { return nil }
            let section = sections[index]
            packLookup[id] = section
            tab["media"] = .string(registerPackTabMedia(section: section, source: entry["source"]?.asString, isTopic: topic))
            return .record(tab)
        }
        return (records, plan["sections"]?.asString == "search")
    }

    private func registerPackTabMedia(section: SectionModel, source: String?, isTopic: Bool) -> String {
        let info = section.info
        if source == "thumbnail", let file = collections?.thumbnail(info) {
            let key = "emojiesTab:thumb:\(info.id.id):\(isTopic ? 1 : 0)"
            mediaLookup[key] = EmojiesMediaSpec(kind: .file(file, isTopic))
            return key
        }
        if source == "fileId", let fid = info.thumbnailFileId {
            let key = "emojiesTab:fid:\(fid):\(isTopic ? 1 : 0)"
            mediaLookup[key] = EmojiesMediaSpec(kind: .emojiId(fid, isTopic))
            return key
        }
        let top: TelegramMediaFile?
        switch source {
        case "packTop": top = section.firstItem?.file._parse()
        case "firstItem": top = section.items.first.flatMap { fileResolver.file(for: $0) }
        default: top = nil
        }
        guard let top else { return "" }
        let key = "emojiesTab:top:\(top.fileId.id):\(isTopic ? 1 : 0)"
        mediaLookup[key] = EmojiesMediaSpec(kind: .file(top, isTopic))
        return key
    }

}

private struct EmojiesPlayback {
    struct Visibility {
        let release: Bool
        let resume: Bool
        let layers: [Bool?]

        func layerPlayable(carriedInline: Bool = false, carriedPlayer: Bool = false) -> Bool? {
            layers[carriedPlayer ? 2 : (carriedInline ? 1 : 0)]
        }
    }

    private static let document = try? LoomScreenSource.bundled(id: "entertainment.picker.playback", bundle: .module).bundledDocument()
    private static let animations: [String: LottiePlayPolicy] = [
        "loop": .loop, "first": .framesCount(1), "once": .toEnd(from: 0), "last": .toEnd(from: .max)
    ]
    private static let playerStates: [String: LottiePlayerState] = [
        "playing": .playing, "initializing": .initializing, "failed": .failed, "stopped": .stoped, "finished": .finished
    ]
    private static let paused = Self(
        poolKey: "paused", standard: .framesCount(1), singleFrame: .framesCount(1), category: .toEnd(from: .max),
        viewport: Array(repeating: Visibility(release: true, resume: false, layers: [false, false, nil]), count: 2),
        settledStates: Array(playerStates.values)
    )

    let poolKey: String
    let standard: LottiePlayPolicy
    let singleFrame: LottiePlayPolicy
    let category: LottiePlayPolicy
    let viewport: [Visibility]
    let settledStates: [LottiePlayerState]

    static func load(mode: String) -> [Self] {
        let fallback = Array(repeating: paused, count: 2)
        guard let document else { return fallback }
        let runtime = LoomRuntime(document: document, trust: .app)
        guard runtime.handle("loadEmojiPlayback", [.string(mode)]),
              let variants = runtime.value(of: "emojiPlaybackVariants")?.asList, variants.count == 2 else { return fallback }
        return variants.map { decode($0) ?? paused }
    }

    private static func decode(_ value: Value) -> Self? {
        guard case let .record(record) = value,
              let key = record["poolKey"]?.asString,
              let standard = record["standard"]?.asString.flatMap({ animations[$0] }),
              let singleFrame = record["singleFrame"]?.asString.flatMap({ animations[$0] }),
              let category = record["category"]?.asString.flatMap({ animations[$0] }),
              let viewport = record["visibility"]?.asList, viewport.count == 2,
              let settled = record["settled"]?.asList else { return nil }
        let states = viewport.compactMap { value -> Visibility? in
            guard case let .record(fields) = value, let layers = fields["layers"]?.asList, layers.count == 3 else { return nil }
            return Visibility(release: fields["release"] == .bool(true), resume: fields["resume"] == .bool(true),
                              layers: layers.map { $0 == .null ? nil : $0 == .bool(true) })
        }
        let settledStates = settled.compactMap { $0.asString.flatMap { playerStates[$0] } }
        guard states.count == 2, settledStates.count == settled.count else { return nil }
        return Self(poolKey: key, standard: standard, singleFrame: singleFrame, category: category, viewport: states, settledStates: settledStates)
    }

    func visibility(_ visible: Bool) -> Visibility {
        viewport[visible ? 1 : 0]
    }
}

private final class EmojiesHostedLayer: LoomHostedLayer {
    private var rootLayer: CALayer?
    var layer: CALayer {
        if let rootLayer { return rootLayer }
        let container = CALayer()
        rootLayer = container
        return container
    }
    private let account: Account
    private let inlinePacksContext: InlineStickersContext
    private let resolver: EmojiesFileResolver
    private let spec: EmojiesMediaSpec
    let playback: EmojiesPlayback
    private weak var view: NSView?
    private var sticker: InlineStickerItemLayer?
    private var stars: StarsEffectLayer?
    private var lastSize: CGSize = .zero
    private var installedTint: CGColor?
    private var playable = false
    private let fetchDisposable = MetaDisposable()
    private let carriedPlayback = MetaDisposable()
    private var carriedPlayer: (any LottieFramePlayback)?
    private var carriedLayer: CALayer?
    private var carriedInlineSticker = false

    var playsMedia: Bool { true }

    func setPlayable(_ playable: Bool) {
        guard self.playable != playable else { return }
        self.playable = playable
        let visibility = playback.visibility(playable)
        if visibility.release { releaseCarriedPlayer() }
        if let next = visibility.layerPlayable(carriedInline: carriedInlineSticker, carriedPlayer: carriedPlayer != nil) {
            sticker?.isPlayable = next
        }
    }

    init(account: Account, inlinePacksContext: InlineStickersContext, resolver: EmojiesFileResolver, spec: EmojiesMediaSpec, playback: EmojiesPlayback) {
        self.account = account
        self.inlinePacksContext = inlinePacksContext
        self.resolver = resolver
        self.spec = spec
        self.playback = playback
    }

    deinit {
        fetchDisposable.dispose()
        carriedPlayback.dispose()
    }

    func hosted(in view: NSView?) {
        self.view = view
        sticker?.superview = view
    }

    func carry(_ source: StickerFrame, from start: CGRect, into slot: CALayer) -> ReactionCarry? {
        guard let sticker, stars == nil, source.playback != nil || source.layer is InlineStickerItemLayer,
              source.layer.superlayer != nil,
              !source.layer.bounds.isEmpty, !slot.bounds.isEmpty else { return nil }
        let carry = ReactionPickerReveal.place(source.layer, into: slot, from: start)
        let carried = carry.layer
        sticker.isPlayable = false
        if let inline = source.layer as? InlineStickerItemLayer {
            sticker.removeFromSuperlayer()
            rootLayer = carried
            self.sticker = inline
            carriedInlineSticker = true
            inline.superview = view
            DispatchQueue.main.async { [weak self, weak inline] in
                guard let self, let inline, self.sticker === inline else { return }
                inline.isPlayable = self.playback.visibility(self.playable).layerPlayable(carriedInline: true)
            }
        } else if let player = source.playback {
            sticker.opacity = 0
            carriedPlayer = player
            carriedLayer = carried
            DispatchQueue.main.asyncAfter(deadline: .now() + ReactionPickerReveal.duration) { [weak self, weak player] in
                guard let self, let player, self.carriedPlayer === player else { return }
                let settled = self.playback.settledStates
                self.carriedPlayback.set((player.state
                    |> filter { settled.contains($0) }
                    |> take(1)
                    |> deliverOnMainQueue).start(next: { [weak self] _ in
                    self?.resumePickerPlayback()
                }))
            }
        }
        return carry
    }

    private func resumePickerPlayback() {
        guard let sticker, playback.visibility(playable).resume else {
            releaseCarriedPlayer()
            return
        }
        sticker.contentDidUpdate = { [weak self] _ in self?.releaseCarriedPlayer() }
        sticker.isPlayable = true
    }

    private func releaseCarriedPlayer() {
        guard let carriedLayer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sticker?.contentDidUpdate = nil
        sticker?.opacity = 1
        carriedLayer.removeFromSuperlayer()
        self.carriedLayer = nil
        carriedPlayer = nil
        carriedPlayback.set(nil)
        CATransaction.commit()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        update(element, size: size, theme: theme)
    }

    func update(_ element: Element, size: CGSize, theme: LoomTheme) {
        let tint = theme.colorOrNil(element.style.foreground) ?? theme.colors["text"]
        guard size.width > 0, size.height > 0, lastSize != size || installedTint != tint else { return }
        lastSize = size
        installedTint = tint
        releaseCarriedPlayer()
        carriedInlineSticker = false
        let previousFile = sticker?.file
        if sticker !== rootLayer { sticker?.removeFromSuperlayer() }
        sticker = nil
        stars?.layer.removeFromSuperlayer()
        stars = nil
        fetchDisposable.set(nil)
        let color = tint ?? CGColor.black
        switch spec.kind {
        case let .file(file, singleFrame):
            install(file: file, tint: color, singleFrame: singleFrame, collectible: false, size: size)
        case let .item(item, collectible):
            if let file = previousFile ?? resolver.file(for: item) {
                install(file: file, tint: color, singleFrame: false, collectible: collectible, size: size)
            } else {
                fetchDisposable.set(resolver.resolve(item) { [weak self] file in
                    guard let self, self.lastSize == size, self.installedTint == tint, self.sticker == nil else { return }
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.install(file: file, tint: color, singleFrame: false, collectible: collectible, size: size)
                    CATransaction.commit()
                })
            }
        case let .emojiId(fileId, singleFrame):
            attach(InlineStickerItemLayer(
                account: account,
                inlinePacksContext: inlinePacksContext,
                emoji: .init(fileId: fileId, file: nil, emoji: ""),
                size: size,
                playPolicy: singleFrame ? playback.singleFrame : playback.standard,
                tint: color
            ), size: size)
        case let .categoryId(fileId):
            attach(InlineStickerItemLayer(
                account: account,
                inlinePacksContext: inlinePacksContext,
                emoji: .init(fileId: fileId, file: nil, emoji: ""),
                size: size,
                playPolicy: playback.category,
                getColors: { _ in [LottieColor(keyPath: "", cgColor: color)] },
                ignorePreview: true
            ), size: size)
        }
    }

    private func install(file: TelegramMediaFile, tint: CGColor, singleFrame: Bool, collectible: Bool, size: CGSize) {
        let collectibleColor = collectible ? tint : nil
        let current = InlineStickerItemLayer(
            account: account,
            file: file,
            size: size,
            playPolicy: singleFrame ? playback.singleFrame : playback.standard,
            tint: tint,
            uniqueStarTint: collectibleColor,
            fetchMode: .whileVisible
        )
        if let collectibleColor {
            let side = floor(size.width * 1.25)
            let starsLayer = StarsEffectLayer(color: collectibleColor, size: CGSize(width: side, height: side), frame: CGRect(origin: .zero, size: size))
            layer.insertSublayer(starsLayer.layer, at: 0)
            stars = starsLayer
        }
        attach(current, size: size)
    }

    private func attach(_ current: InlineStickerItemLayer, size: CGSize) {
        current.superview = view
        current.frame = CGRect(origin: .zero, size: size)
        current.masksToBounds = true
        current.isVisibleForFetching = true
        current.isPlayable = playback.visibility(playable).layerPlayable()
        if stars != nil {
            layer.addSublayer(current)
        } else {
            if let rootLayer { rootLayer.superlayer?.replaceSublayer(rootLayer, with: current) }
            rootLayer = current
        }
        sticker = current
    }
}
