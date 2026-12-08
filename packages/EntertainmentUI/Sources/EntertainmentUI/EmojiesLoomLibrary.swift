import AppAnalytics
import FoundationUtils
import ChatModeTypes
import Cocoa
import ColorPalette
import FilePanels
import Foundation
import InAppSettings
import InlineStickerLayer
import InlineStickers
import InputDataUI
import InputView
import LocalAnimations
import LoomCore
import LoomTelegram
import LoomUI
import ObjcUtils
import Postbox
import PremiumStatusUI
import Strings
import SwiftSignalKit
import TGUIKit
import TelegramContext
import Reactions
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils

private extension RecentReactionItem.Content {
    var reaction: MessageReaction.Reaction {
        switch self {
        case let .custom(file):
            return .custom(file.fileId.id)
        case let .builtin(emoji):
            return .builtin(emoji)
        case .stars:
            return .stars
        }
    }
}

public final class EmojiesPanel {
    enum Change {
        case chat
        case selection
    }

    public private(set) var interactions: EntertainmentInteractions?
    public private(set) weak var chatInteraction: (any ChatInteractionProtocol)?
    public private(set) var peerId: PeerId?
    private(set) var supergroupId: PeerId?
    public private(set) var selectedItems: [EmojiesSectionRowItem.SelectedItem]
    public private(set) var externalTopic: (title: String, iconColor: Int32)?
    public var closeCurrent: (() -> Void)?
    var onUpdate: ((Change) -> Void)?
    var carryReactions: (([(StickerFrame, CGRect)]) -> [String: Value])?

    public init(selectedItems: [EmojiesSectionRowItem.SelectedItem] = []) {
        self.selectedItems = selectedItems
    }

    public func update(with interactions: EntertainmentInteractions?, chatInteraction: any ChatInteractionProtocol) {
        self.interactions = interactions
        self.chatInteraction = chatInteraction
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

enum EmojiesLoomLibrary {
    struct Built {
        let state: [String: Value]
        let libraries: LoomLibraries
        let layers: LoomHostedLayerFactory
        let images: LoomImageSource
        let analyticsScreen: AnalyticsScreen?
    }

    struct Options {
        var presentation: TelegramPresentationTheme?
        var color: NSColor?
        var ignorePremium: Bool
        var orderedTags: [RecentReactionItem]?
        var allowedReactions: [ContextReaction]?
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
        let libraries = LoomLibraries([LoomTelegramLibraries.emojies])
        libraries.implementSource("emojies.state") { _, call, update in
            session.view = (call.origin as? LoomView) ?? session.view
            return session.subscribe(update)
        }
        libraries.implementSource("emojies.visibleSection") { args, call, update in
            session.view = (call.origin as? LoomView) ?? session.view
            update(session.visibleSection(offset: CGFloat(args.first?.asDouble ?? 0)))
            return {}
        }
        libraries.implement("emojies.mediaTime") { _ in
            .double(CACurrentMediaTime())
        }
        libraries.implement("emojies.duration") { args in
            .string(timeIntervalString(args.first?.asInt ?? 0))
        }
        libraries.implement("emojies.skinVariants") { args in
            let emoji = (args.first?.asString ?? "").emojiUnmodified
            guard emoji.canHaveSkinToneModifier else { return .list([]) }
            var variants: [Value] = [
                .record(["emoji": .string(emoji.normalizedEmoji), "modifier": .string("")])
            ]
            for modifier in emoji.emojiSkinToneModifiers {
                variants.append(.record([
                    "emoji": .string(emoji.emojiWithSkinModifier(modifier).normalizedEmoji),
                    "modifier": .string(modifier),
                ]))
            }
            return .list(variants)
        }
        libraries.implement("emojies.isControlClick") { _ in
            .bool(NSApp.currentEvent?.modifierFlags.contains(.control) == true)
        }
        libraries.implementAction("emojies.search") { args, _ in
            let query = args.first?.asString ?? ""
            let category = args.count > 1 ? (args[1].asString ?? "") : ""
            session.updateSearch(query: query, categoryId: category)
        }
        libraries.implementAction("emojies.setSearchFocused") { args, call in
            session.setSearchFocused(args.first?.isTruthy ?? false, origin: call.origin as? NSView)
        }
        libraries.implementAction("emojies.sendUnicode") { args, call in
            let emoji = args.first?.asString ?? ""
            let elementId = args.count > 1 ? (args[1].asString ?? "") : ""
            session.sendUnicode(emoji, elementId: elementId, call: call)
        }
        libraries.implementAction("emojies.sendAnimated") { args, call in
            let itemId = args.first?.asString ?? ""
            let packId = args.count > 1 ? (args[1].asString ?? "") : ""
            let timeout = args.count > 2 ? args[2].asInt.map(Int32.init) : nil
            let elementId = args.count > 3 ? (args[3].asString ?? "") : ""
            session.sendAnimated(itemId: itemId, packId: packId, timeout: timeout, elementId: elementId, call: call)
        }
        libraries.implementAction("emojies.sendLarge") { args, call in
            let itemId = args.first?.asString ?? ""
            let elementId = args.count > 1 ? (args[1].asString ?? "") : ""
            session.sendLarge(itemId: itemId, elementId: elementId, call: call)
        }
        libraries.implementAction("emojies.peek") { args, call in
            let itemId = args.first?.asString ?? ""
            session.peek(itemId: itemId, call: call)
        }
        libraries.implementAction("emojies.dragItem") { args, call in
            let kind = args.first?.asString ?? ""
            let itemId = args.count > 1 ? (args[1].asString ?? "") : ""
            let ended = args.count > 4 ? args[4].isTruthy : false
            session.dragItem(kind: kind, itemId: itemId, ended: ended, call: call)
        }
        libraries.implementAction("emojies.setSkinTone") { args, _ in
            let emoji = args.first?.asString ?? ""
            let modifierText = args.count > 1 ? (args[1].asString ?? "") : ""
            let recentSource = args.count > 2 ? (args[2].asString ?? "") : ""
            let modifier: String? = modifierText.isEmpty ? nil : modifierText
            let recent: String? = recentSource.isEmpty ? nil : recentSource
            _ = modifySkinEmoji(emoji, modifier: modifier, recentEmoji: recent, postbox: context.account.postbox).start()
        }
        libraries.implementAction("emojies.removeRecentUnicode") { args, _ in
            let source = args.first?.asString ?? ""
            guard !source.isEmpty else { return }
            _ = removeUsedEmoji(source, postbox: context.account.postbox).startStandalone()
        }
        libraries.implementAction("emojies.removeRecentAnimated") { args, _ in
            let itemId = args.first?.asString ?? ""
            session.removeRecentAnimated(itemId: itemId)
        }
        libraries.implementAction("emojies.clearRecentReactions") { _, _ in
            _ = context.engine.stickers.clearRecentlyUsedReactions().start()
        }
        libraries.implementAction("emojies.setStatus") { args, call in
            let itemId = args.first?.asString ?? ""
            session.setStatus(itemId: itemId, call: call)
        }
        libraries.implementAction("emojies.setQuickReaction") { args, _ in
            let itemId = args.first?.asString ?? ""
            session.setQuickReaction(itemId: itemId)
        }
        libraries.implementAction("emojies.applyFocusFilter") { args, _ in
            let itemId = args.first?.asString ?? ""
            session.applyFocusFilter(itemId: itemId)
        }
        libraries.implementAction("emojies.copy") { args, _ in
            let itemId = args.first?.asString ?? ""
            let packId = args.count > 1 ? (args[1].asString ?? "") : ""
            session.copyItem(itemId: itemId, packId: packId)
        }
        libraries.implementAction("emojies.viewSet") { args, _ in
            let packId = args.first?.asString ?? ""
            session.viewSet(packId: packId)
        }
        libraries.implementAction("emojies.installPack") { args, _ in
            let packId = args.first?.asString ?? ""
            session.installPack(packId: packId)
        }
        libraries.implementAction("emojies.removePack") { args, _ in
            let packId = args.first?.asString ?? ""
            session.removePack(packId: packId)
        }
        libraries.implementAction("emojies.reorderPack") { args, _ in
            guard let from = args.first?.asInt, args.count > 1, let to = args[1].asInt else { return }
            session.reorderPack(from: from, to: to)
        }
        libraries.implementAction("emojies.revealSection") { args, _ in
            let revealId = args.first?.asString ?? ""
            session.revealSection(revealId: revealId)
        }
        libraries.implementAction("emojies.openPremium") { args, _ in
            let source = args.first?.asString ?? "emoji"
            session.openPremium(source: source)
        }
        libraries.implementAction("emojies.loadMoreSearch") { _, _ in
            session.loadMoreSearch()
        }
        libraries.implementAction("emojies.scrollTo") { args, call in
            let target = args.first?.asString ?? "top"
            session.scrollTo(target: target, call: call)
        }
        libraries.implementAction("emojies.devPackAction") { args, _ in
            let action = args.first?.asString ?? ""
            let packId = args.count > 1 ? (args[1].asString ?? "") : ""
            session.devPackAction(action: action, packId: packId)
        }
        libraries.implementAction("emojies.devItemAction") { args, _ in
            let action = args.first?.asString ?? ""
            let itemId = args.count > 1 ? (args[1].asString ?? "") : ""
            session.devItemAction(action: action, itemId: itemId)
        }
        libraries.implementAction("emojies.visibility") { args, call in
            session.view = (call.origin as? LoomView) ?? session.view
            session.visibility(args.first?.asString ?? "")
        }

        let layers: LoomHostedLayerFactory = { [weak session] element in
            session?.makeHostedLayer(for: element)
        }
        let images = EmojiesImageSource(session: session, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let analyticsScreen: AnalyticsScreen?
        switch mode {
        case .stories:
            analyticsScreen = .chatInputEmoji
        case .channelStatus:
            analyticsScreen = .premiumEmojiStatus
        case .backgroundIcon:
            analyticsScreen = .appEmojiPicker
        default:
            analyticsScreen = nil
        }
        return Built(state: ["width": .int(options.popupMaterial.isEmpty ? 350 : 320), "popoverBackground": .string(options.glassSurface ? "clear" : ""), "popupMaterial": .string(options.popupMaterial)], libraries: libraries, layers: layers, images: images, analyticsScreen: analyticsScreen)
    }
}

private struct EmojiesMediaSpec {
    enum Kind {
        case file(TelegramMediaFile, NSColor?, Bool, Bool)
        case item(EmojiesItem, NSColor?, Bool)
        case emojiId(Int64, NSColor?, Bool)
        case categoryId(Int64, NSColor?)
    }
    let kind: Kind
}

final class EmojiesLoomSession {
    struct SectionModel: Equatable {
        var info: StickerPackCollectionInfo
        var items: [EmojiesItem]
        var installed: Bool
        var groupEmojiPack: Bool = false
        var isBig: Bool = false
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
                && lhs.isBig == rhs.isBig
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
        var reactionSettings: ReactionSettings = .default
        var messageEffects: [AvailableMessageEffects.MessageEffect] = []
        var iconStatusEmoji: [TelegramMediaFile] = []
        var selectedItems: [EmojiesSectionRowItem.SelectedItem] = []
        var searchCategories: EmojiSearchCategories?
        var selectedCategoryId: String = ""
        var availableReactions: AvailableReactions?
        var color: NSColor? = nil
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
                && lhs.reactionSettings == rhs.reactionSettings
                && lhs.iconStatusEmoji.count == rhs.iconStatusEmoji.count
                && lhs.selectedItems == rhs.selectedItems
                && lhs.searchCategories == rhs.searchCategories
                && lhs.selectedCategoryId == rhs.selectedCategoryId
                && lhs.featuredBackgroundIconEmojiItems == rhs.featuredBackgroundIconEmojiItems
                && lhs.featuredChannelStatusEmojiItems == rhs.featuredChannelStatusEmojiItems
                && lhs.color == rhs.color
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

        func released() -> Snapshot {
            var next = Snapshot()
            next.selectedItems = selectedItems
            next.color = color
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
    let allowedReactions: [ContextReaction]?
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
    private var color: NSColor? { stateValue.with { $0.color } }

    private let windowed: Bool
    private let dataLifecycle: EmojiesDataLifecycle
    private var windowStore: EmojiPanelWindowStore?
    private let recentResolver = EmojiPanelRecentResolver()
    private let onStage = ValuePromise<Bool>(true, ignoreRepeated: true)
    private let didShow = ValuePromise<Bool>(false, ignoreRepeated: true)
    private let reactionPackPreviewPublished = ValuePromise(false, ignoreRepeated: true)
    private let queryPromise = ValuePromise<SearchKey>(SearchKey(query: "", categoryId: ""), ignoreRepeated: true)
    private let statePromise = ValuePromise<Snapshot>(ignoreRepeated: true)
    private let stateValue: Atomic<Snapshot>
    private let stateWriter: PanelLockedUpdate?
    private let dataDisposable = MetaDisposable()
    private let publishDisposable = MetaDisposable()
    private let themeDisposable = MetaDisposable()
    private let allowedFilesDisposable = MetaDisposable()
    private var resolvedAllowedFiles: [Int64: TelegramMediaFile] = [:]
    private let emojiStatusAction = EmojiStatusMenuAction()
    private let scrollToOnNextTransaction = Atomic<StickerPackCollectionInfo?>(value: nil)
    private let scrollToOnNextAppear = Atomic<StickerPackCollectionInfo?>(value: nil)
    private var itemLookup: [MediaId: EmojiesItem] = [:]
    private var itemColors: [String: NSColor] = [:]
    private let fileResolver: EmojiesFileResolver
    private var lastBuilt: (state: Snapshot, value: Value)?
    private var packLookup: [String: SectionModel] = [:]
    private var installedPackOrder: [SectionModel] = []
    private var mediaLookup: [String: EmojiesMediaSpec] = [:]
    private struct PackBlockKey: Equatable {
        var section: SectionModel
        var selectedItems: [EmojiesSectionRowItem.SelectedItem]
        var color: UInt32
        var actionKind: String
        var collapsible: Bool
        var revealed: Bool
        var cols: Int
        var isPackPremium: Bool
        var userIsPremium: Bool
        var mode: String
    }
    private struct PackBlockEntry {
        var key: PackBlockKey
        var value: Value
        var height: CGFloat
    }
    private var packBlockCache: [String: PackBlockEntry] = [:]
    private var categoryLookup: [String: EmojiSearchCategories.Group] = [:]
    private var sectionOffsets: [(id: String, tabId: String, segmentId: Int, minY: CGFloat, maxY: CGFloat)] = []
    private var cachedTheme: TelegramPresentationTheme { presentation ?? theme }
    private var loadsReactionPacksFirst: Bool { mode == .reactions || mode == .defaultTags }

    init(context: any AccountContextProtocol, mode: EmojiesControllerMode, panel: EmojiesPanel, options: EmojiesLoomLibrary.Options) {
        self.context = context
        self.mode = mode
        self.panel = panel
        self.presentation = options.presentation
        self.ignorePremium = options.ignorePremium
        self.orderedTags = options.orderedTags
        self.allowedReactions = options.allowedReactions
        self.defersFullSetUntilShown = options.defersFullSetUntilShown
        self.staticEmojiFilter = options.staticEmojiFilter
        let windowed = EntertainmentWindowedPanels.isEnabled && EmojiPanelWindowData.supports(mode)
        self.windowed = windowed
        self.dataLifecycle = EmojiesDataLifecycle(timeout: EntertainmentWindowedPanels.releaseGrace)
        self.fileResolver = EmojiesFileResolver(postbox: context.account.postbox)
        var initial = Snapshot()
        initial.selectedItems = panel.selectedItems
        initial.color = options.color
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
        if let allowedReactions, !allowedReactions.isEmpty {
            let missingIds = allowedReactions.compactMap { reaction -> Int64? in
                if case let .custom(_, fileId, file, _) = reaction, file == nil {
                    return fileId
                }
                return nil
            }
            if !missingIds.isEmpty {
                allowedFilesDisposable.set((context.engine.stickers.resolveInlineStickers(fileIds: missingIds) |> deliverOnMainQueue).start(next: { [weak self] files in
                    guard let self, !files.isEmpty else { return }
                    self.resolvedAllowedFiles.merge(files, uniquingKeysWith: { _, new in new })
                    self.mutateState { next in
                        var updated = next
                        updated.filterRevision += 1
                        return updated
                    }
                }))
            }
        }
    }

    deinit {
        dataDisposable.dispose()
        publishDisposable.dispose()
        themeDisposable.dispose()
        allowedFilesDisposable.dispose()
        dataLifecycle.invalidate()
        emojiStatusAction.reset()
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
            let selectedItems = panel.selectedItems
            let topic = panel.externalTopic
            mutateState { current in
                var current = current
                current.selectedItems = selectedItems
                if let topic {
                    current.externalTopicTitle = topic.title
                    current.externalTopicIconColor = topic.iconColor
                }
                return current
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
        let supergroupId = (mode == .emoji || mode == .stories) ? panel.supergroupId : nil
        guard groupPackPeerId != .some(supergroupId) else { return }
        groupPackPeerId = .some(supergroupId)
        guard let supergroupId else {
            groupPackPromise.set(.single(nil))
            return
        }
        let context = self.context
        let emojiPack = getCachedDataView(peerId: supergroupId, postbox: context.account.postbox)
            |> map { $0 as? CachedChannelData }
            |> map { $0?.emojiPack }
            |> mapToSignal { info -> Signal<(StickerPackCollectionInfo, [StickerPackItem])?, NoError> in
                guard let info else { return .single(nil) }
                return context.engine.stickers.loadedStickerPack(reference: .id(id: info.id.id, accessHash: info.accessHash), forceActualized: false)
                    |> map { result in
                        switch result {
                        case let .result(info, items, _):
                            return (info._parse(), items)
                        default:
                            return nil
                        }
                    }
                    |> take(1)
            }
        groupPackPromise.set(emojiPack)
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
        dataLifecycle.didShowFullData()
    }

    func visibleSection(offset: CGFloat) -> Value {
        if let store = windowStore, let view {
            store.viewportChanged(CGRect(x: 0, y: offset, width: view.bounds.width, height: view.bounds.height))
        }
        if loadsReactionPacksFirst, !windowed, let key = view?.scrollPosition()?.key.asString,
           let section = sectionOffsets.first(where: { $0.id == key }) {
            return .record(["tabId": .string(section.tabId), "segmentId": .int(section.segmentId)])
        }
        let y = offset + 48
        guard let hit = sectionOffsets.first(where: { y >= $0.minY && y < $0.maxY }) ?? sectionOffsets.last(where: { $0.minY <= y }) else {
            return .record(["tabId": .string(""), "segmentId": .int(0)])
        }
        return .record(["tabId": .string(hit.tabId), "segmentId": .int(hit.segmentId)])
    }

    func updateSearch(query: String, categoryId: String) {
        let normalizedNew = query.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
        mutateState { current in
            var current = current
            current.selectedCategoryId = categoryId
            return current
        }
        queryPromise.set(SearchKey(query: normalizedNew, categoryId: categoryId))
    }

    func setSearchFocused(_ focused: Bool, origin: NSView?) {
        if mode.isFocusSearch, let window = (origin?.window ?? view?.window) as? Window {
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
        let mode = self.mode
        if mode == .emoji || mode == .stories {
            _ = scrollToOnNextAppear.swap(packInfo)
        }
        withItemFile(itemId) { [weak self] item, file in
            guard let self else { return }
            let packItem = item.stickerPackItem(file)
            switch mode {
            case .emoji, .stories:
                self.interactions?.sendAnimatedEmoji(packItem, nil, packInfo, nil, rect)
            case .status:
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
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
        let rect = rectInWindow(elementId: elementId, call: call)
        withItemFile(itemId) { [weak self] item, file in
            self?.interactions?.sendLargeReaction?(item.stickerPackItem(file), rect)
        }
    }

    func peek(itemId: String, call: LoomCall) {
        guard let view = call.origin as? LoomView, let window = view.window as? Window else { return }
        let preview = EmojiesPressPreview(view: view, lookup: { [weak self] key in
            self?.mediaFile(for: key)
        })
        startModalPreviewHandle(preview, window: window, context: context)
    }

    func dragItem(kind: String, itemId: String, ended: Bool, call: LoomCall) {
        guard let drag = interactions?.dragItem else { return }
        let point = NSEvent.mouseLocation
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

    func removeRecentAnimated(itemId: String) {
        guard let item = lookupItem(itemId) else { return }
        _ = removeAnimatedUsedEmoji(item.fileId, postbox: context.account.postbox).startStandalone()
    }

    func setStatus(itemId: String, call: LoomCall) {
        let window = (call.origin as? NSView)?.window as? Window ?? context.window
        withItemFile(itemId) { [weak self, weak window] _, file in
            guard let self, let window else { return }
            self.emojiStatusAction.perform(context: self.context, file: file, window: window, canPresent: { [weak self, weak window] in
                guard let self, let window else { return false }
                return self.context.window === window || self.view?.window === window
            })
        }
    }

    func setQuickReaction(itemId: String) {
        guard let item = lookupItem(itemId) else { return }
        let reaction: MessageReaction.Reaction = item.stickerText.map { .builtin($0) } ?? .custom(item.fileId.id)
        context.reactions.updateQuick(reaction)
    }

    func applyFocusFilter(itemId: String) {
        #if DEBUG
        guard #available(macOS 13, *), let item = lookupItem(itemId) else { return }
        let fileId = item.fileId.id
        _ = updateSomeSettingsInteractively(postbox: context.account.postbox, { current in
            var current = current
            current.focusIntentStatusActive = fileId
            return current
        }).startStandalone()
        #endif
    }

    func copyItem(itemId: String, packId: String) {
        let info = packId.isEmpty ? nil : packLookup[packId]?.info
        withItemFile(itemId) { _, file in
            let input: ChatTextInputState
            if let bundle = file.stickerText {
                input = .init(inputText: bundle, selectionRange: 0..<bundle.length, attributes: [])
            } else {
                let text = file.customEmojiText ?? file.stickerText ?? ""
                input = .init(inputText: text, selectionRange: 0..<text.length, attributes: [.animated(0..<text.length, text, file.fileId.id, file, info?.id)])
            }
            copyToClipboard(input)
        }
    }

    func viewSet(packId: String) {
        guard let section = packLookup[packId] else { return }
        if let preview = AppActions.perform(.entertainmentMakeStickerPackPreview, context, (nil, [.emoji(.name(section.info.shortName))])) ?? nil {
            showModal(with: preview, for: context.window)
        }
    }

    func installPack(packId: String) {
        guard let section = packLookup[packId] else { return }
        let info = section.info
        let items = section.items
        _ = scrollToOnNextTransaction.swap(info)
        let attached = items.compactMap(\.attached)
        if windowed || attached.count != items.count {
            let minimum = items.count
            let full = EmojiPanelWindowData.fullItems(postbox: context.account.postbox, id: info.id, minimum: minimum) |> mapToSignal { [context] full -> Signal<[StickerPackItem]?, NoError> in
                if let full { return .single(full) }
                return context.engine.stickers.loadedStickerPack(reference: .id(id: info.id.id, accessHash: info.accessHash), forceActualized: false)
                    |> filter { result in
                        if case .fetching = result { return false }
                        return true
                    }
                    |> take(1)
                    |> map { result -> [StickerPackItem]? in
                        if case let .result(_, items, _) = result, !items.isEmpty, items.count >= minimum {
                            return items
                        }
                        return nil
                    }
            }
            let signal = full |> mapToSignal { [context] full -> Signal<AddStickerPackResult?, NoError> in
                guard let full else { return .single(nil) }
                return context.engine.stickers.addStickerPackInteractively(info: info, items: full) |> map(Optional.init)
            } |> deliverOnMainQueue
            _ = signal.start()
            return
        }
        let signal = context.engine.stickers.addStickerPackInteractively(info: info, items: attached) |> deliverOnMainQueue
        _ = signal.start()
    }

    func removePack(packId: String) {
        guard let section = packLookup[packId] else { return }
        let infoId = section.info.id
        let id = ItemCollectionId(namespace: infoId.namespace, id: infoId.id)
        let option: RemoveStickerPackOption = infoId.namespace == Namespaces.ItemCollection.CloudEmojiPacks ? .delete : .archive
        _ = context.engine.stickers.removeStickerPackInteractively(id: id, option: option).start()
    }

    func reorderPack(from: Int, to: Int) {
        guard from != to, installedPackOrder.indices.contains(from), installedPackOrder.indices.contains(to) else { return }
        let fromSection = installedPackOrder[from]
        let toSection = installedPackOrder[to]
        let referenceId = toSection.info.id
        _ = (context.account.postbox.transaction { transaction -> Void in
            var infos = transaction.getItemCollectionsInfos(namespace: Namespaces.ItemCollection.CloudEmojiPacks)
            var reorderInfo: ItemCollectionInfo?
            for i in 0 ..< infos.count {
                if infos[i].0 == fromSection.info.id {
                    reorderInfo = infos[i].1
                    infos.remove(at: i)
                    break
                }
            }
            if let reorderInfo {
                var inserted = false
                for i in 0 ..< infos.count {
                    if infos[i].0 == referenceId {
                        if from < to {
                            infos.insert((fromSection.info.id, reorderInfo), at: i + 1)
                        } else {
                            infos.insert((fromSection.info.id, reorderInfo), at: i)
                        }
                        inserted = true
                        break
                    }
                }
                if !inserted {
                    infos.append((fromSection.info.id, reorderInfo))
                }
                addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: Namespaces.ItemCollection.CloudEmojiPacks, content: .sync, noDelay: false)
                transaction.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.CloudEmojiPacks, itemCollectionInfos: infos)
            }
        } |> deliverOnMainQueue).start()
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

    func openPremium(source: String) {
        if source == "stickers" {
            AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .premiumStickers, false, nil, nil))
        } else {
            AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .premiumEmoji, false, nil, nil))
            panel.closeCurrent?()
        }
    }

    func loadMoreSearch() {
        stateValue.with { $0.searchContext }?.loadMore()
    }

    func scrollTo(target: String, call: LoomCall?) {
        guard let view = (call?.origin as? LoomView) ?? self.view, let scroll = view.firstScroll() else { return }
        if target == "top" {
            view.scroll(scroll, toOffset: 0, animated: true)
            return
        }
        if loadsReactionPacksFirst, !windowed, target.hasPrefix("pack_"),
           let pack = packLookup[String(target.dropFirst("pack_".count))] {
            if pack.info.title.isEmpty {
                view.setScrollPosition(.init(key: .string(target), offset: 0))
                view.setScrollPosition(nil)
            } else {
                let header = "packHeader." + String(pack.info.id.id)
                view.revealMinimalWhenReady(id: header, edge: "top", placementCompletion: { [weak view, weak scroll] in
                    guard let view, let scroll, let element = view.element(id: header),
                          view.absoluteFrame(element).minY > view.absoluteFrame(scroll).minY + 6,
                          let y = view.contentOffset(of: target, in: scroll) else { return }
                    view.scroll(scroll, toOffset: y, animated: true)
                })
            }
            return
        }
        guard let minY = view.contentOffset(of: target, in: scroll) ?? sectionOffsets.first(where: { $0.id == target || $0.tabId == target })?.minY else { return }
        let perform = { [weak view, weak scroll] in
            guard let view, let scroll else { return }
            let y = view.contentOffset(of: target, in: scroll) ?? minY
            view.scroll(scroll, toOffset: max(0, y), animated: true)
        }
        if let store = windowStore {
            let rect = CGRect(x: 0, y: minY, width: max(300, view.bounds.width), height: max(200, view.bounds.height))
            store.prioritize(rect, completion: perform)
        } else {
            perform()
        }
    }

    private func scrollToPack(_ info: StickerPackCollectionInfo, animated: Bool) {
        let target = "pack_\(info.id.id)"
        guard let view else { return }
        _ = view.handle("selectPackTab", [.string(String(info.id.id))])
        guard let scroll = view.firstScroll(), let y = view.contentOffset(of: target, in: scroll) ?? sectionOffsets.first(where: { $0.tabId == target })?.minY else { return }
        view.scroll(scroll, toOffset: max(0, y), animated: animated)
    }

    func devPackAction(action: String, packId: String) {
        guard let section = packLookup[packId] else { return }
        let packInfo = section.info
        if action == "copyThumb" {
            let topItem: TelegramMediaFile?
            if let thumbnail = packInfo.thumbnail {
                topItem = TelegramMediaFile(fileId: MediaId(namespace: 0, id: packInfo.id.id), partialReference: nil, resource: thumbnail.resource, previewRepresentations: [thumbnail], videoThumbnails: [], immediateThumbnailData: packInfo.immediateThumbnailData, mimeType: thumbnail.typeHint == .video ? "video/webm" : "application/x-tgsticker", size: nil, attributes: [.FileName(fileName: thumbnail.typeHint == .video ? "webm-preview" : "sticker.tgs"), .Sticker(displayText: "", packReference: .id(id: packInfo.id.id, accessHash: packInfo.accessHash), maskData: nil)], alternativeRepresentations: [])
            } else {
                topItem = section.firstItem?.file._parse() ?? section.items.first.flatMap { fileResolver.file(for: $0) }
            }
            let fileSignal: Signal<TelegramMediaFile?, NoError>
            if let thumbnailId = packInfo.thumbnailFileId {
                fileSignal = context.inlinePacksContext.load(fileId: thumbnailId)
            } else {
                fileSignal = .single(topItem)
            }
            let dataSignal: Signal<Data?, NoError> = fileSignal |> mapToSignal { [context] file in
                guard let file else { return .single(nil) }
                return context.account.postbox.mediaBox.resourceData(file.resource) |> map { $0.read() }
            } |> deliverOnMainQueue
            _ = dataSignal.startStandalone(next: { data in
                guard let data else { return }
                _ = getAnimatedStickerThumb(data: data).start(next: { path in
                    guard let path else { return }
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.writeObjects([NSURL(fileURLWithPath: path)])
                })
            })
        } else if action == "saveAll" {
            let packId = section.info.id
            filePanel(with: [], canChooseDirectories: true, for: context.window, completion: { [context] paths in
                let dataSignal: Signal<[String?], NoError> = EmojiPanelWindowData.fullItems(postbox: context.account.postbox, id: packId, minimum: 0) |> mapToSignal { allItems in
                    combineLatest((allItems ?? []).map {
                        context.account.postbox.mediaBox.resourceData($0.file._parse().resource) |> mapToSignal { resource in
                            if let data = resource.read() {
                                return getAnimatedStickerThumb(data: data)
                            }
                            return .single(nil)
                        }
                    })
                } |> deliverOnMainQueue
                _ = showModalProgress(signal: dataSignal, for: context.window).startStandalone(next: { items in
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
        guard action == "copyThumb" else { return }
        let mediaBox = context.account.postbox.mediaBox
        withItemFile(itemId) { _, file in
            if file.isAnimatedSticker, let data = MediaBoxContent.read(path: mediaBox.resourceStoragePath(file.resource)) {
                _ = getAnimatedStickerThumb(data: data).start(next: { path in
                    guard let path else { return }
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.writeObjects([NSURL(fileURLWithPath: path)])
                })
            }
        }
    }

    private func mediaSpec(for key: String) -> EmojiesMediaSpec? {
        if let spec = mediaLookup[key] {
            return spec
        }
        guard key.hasPrefix("emojiesFile:") else { return nil }
        let parts = key.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 4, let id = EmojiesItem.parseKey(String(parts[1])), let item = itemLookup[id] else { return nil }
        let collectible = parts[3] != "0"
        let color = collectible ? itemColors[String(parts[3])] : itemColors[String(parts[2])]
        return EmojiesMediaSpec(kind: .item(item, color, collectible))
    }

    func mediaFile(for key: String) -> TelegramMediaFile? {
        guard let spec = mediaSpec(for: key) else { return nil }
        switch spec.kind {
        case let .file(file, _, _, _):
            return file
        case let .item(item, _, _):
            return fileResolver.file(for: item)
        default:
            return nil
        }
    }

    func carryReactions(_ frames: [(StickerFrame, CGRect)]) -> [String: Value] {
        guard let view, let window = view.window, let root = view.layer,
              let scroll = view.firstScroll(), !frames.isEmpty else { return [:] }
        let viewport = view.rect(of: scroll)
        var sources: [MediaId: (StickerFrame, CGRect)] = [:]
        for (source, screenFrame) in frames where sources[source.fileId] == nil {
            sources[source.fileId] = (source, view.convert(window.convertFromScreen(screenFrame), from: nil))
        }
        var carried: [String: Value] = [:]
        view.runtime.root.forEachDescendant { cell in
            guard !sources.isEmpty, cell.style.id.hasPrefix("a."),
                  let media = cell.layoutChildren.first(where: { $0.kind == .media }),
                  case let .item(item, _, _)? = mediaSpec(for: media.style.image)?.kind,
                  let (source, start) = sources[item.fileId],
                  viewport.contains(view.rect(of: media)),
                  let slot = media.renderObject as? CALayer,
                  let hosted = hostedPool[hostedKey(for: media)], hosted.layer.superlayer === slot,
                  hosted.carry(source, from: slot.convert(start, from: root), into: slot) else { return }
            sources[item.fileId] = nil
            carried[cell.style.id] = .bool(true)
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
        let lite = mode == .forumTopic || mode == .backgroundIcon || context.isLite(.emoji)
        #if DEBUG
        logPlayerChurn()
        #endif
        if let pooled = hostedPool[key], pooled.lite == lite, !isLive(pooled.layer) {
            if pooled.layer.superlayer != nil {
                pooled.layer.removeFromSuperlayer()
                pooled.setPlayable(false)
            }
            #if DEBUG || LOOM_BENCH
            hostedReuses &+= 1
            #endif
            return pooled
        }
        guard let spec = mediaSpec(for: element.style.image) else { return nil }
        #if DEBUG || LOOM_BENCH
        hostedCreates &+= 1
        #endif
        let layer = EmojiesHostedLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, resolver: fileResolver, spec: spec, lite: lite)
        if let slot = element.renderObject as? CALayer, let view {
            layer.update(size: slot.bounds.size, theme: view.theme)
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
    #if DEBUG || LOOM_BENCH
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

    func renderImage(_ name: String) -> CGImage? {
        let theme = cachedTheme
        if name.hasPrefix("emojies:order:") {
            let order = Int(name.dropFirst("emojies:order:".count)) ?? 0
            return emojiSelectionOrderBadge(order, color: theme.colors.accent)
        }
        if name == "emojies:clear" {
            return theme.icons.wallpaper_color_close
        }
        if name == "emojies:badge:lock" {
            return theme.icons.premium_lock
        }
        if name == "emojies:badge:plus" {
            return theme.icons.premium_plus
        }
        if name == "emojies:badge:headerLock" {
            return theme.icons.premium_emoji_lock
        }
        if name.hasPrefix("emojies:tab:recent:") {
            let isActive = name.contains(":active:")
            let black = name.contains(":black:")
            let recentImage = TelegramThemeHooks.shared.image(.iconEmojiTabRecent)
            let stateColor = color
            let chrome = pickerChromeColor(black, theme: theme)
            if isActive {
                return recentImage.precomposed(stateColor ?? chrome ?? theme.colors.grayIcon.darker())
            }
            let base = stateColor ?? chrome ?? theme.colors.grayIcon
            return recentImage.precomposed(base.withAlphaComponent(0.8))
        }
        if name.hasPrefix("emojies:seg:") {
            let parts = name.split(separator: ":")
            guard parts.count >= 4, let segId = Int(parts[2]) else { return nil }
            let isActive = parts[3] == "active"
            let black = parts.count > 4 && parts[4] == "black"
            let icons: [CGImage] = [
                theme.icons.emojiRecentTab,
                theme.icons.emojiSmileTab,
                theme.icons.emojiNatureTab,
                theme.icons.emojiFoodTab,
                theme.icons.emojiSportTab,
                theme.icons.emojiCarTab,
                theme.icons.emojiObjectsTab,
                theme.icons.emojiSymbolsTab,
                theme.icons.emojiFlagsTab,
            ]
            let activeIcons: [CGImage] = [
                theme.icons.emojiRecentTabActive,
                theme.icons.emojiSmileTabActive,
                theme.icons.emojiNatureTabActive,
                theme.icons.emojiFoodTabActive,
                theme.icons.emojiSportTabActive,
                theme.icons.emojiCarTabActive,
                theme.icons.emojiObjectsTabActive,
                theme.icons.emojiSymbolsTabActive,
                theme.icons.emojiFlagsTabActive,
            ]
            guard segId >= 0, segId < icons.count else { return nil }
            if isActive {
                return activeIcons[segId]._NSImage.precomposed(theme.colors.text)
            }
            if let tint = pickerChromeColor(black, theme: theme) {
                return icons[segId]._NSImage.precomposed(tint)
            }
            return icons[segId]
        }
        if name.hasPrefix("emojies:cat:") {
            let parts = name.split(separator: ":")
            guard parts.count >= 3 else { return nil }
            let catId = String(parts[2])
            let black = parts.count > 3 && parts[3] == "black"
            guard let group = categoryLookup[catId], let image = group.categoryIcon(theme: theme) else { return nil }
            if let tint = pickerChromeColor(black, theme: theme) {
                return image._NSImage.precomposed(tint)
            }
            return image
        }
        return nil
    }

    func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        startPipeline()
        themeDisposable.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.mutateState { current in
                var current = current
                current.themeRevision &+= 1
                return current
            }
        }))
        let disposable = (statePromise.get() |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self else { return }
            let value = self.buildOrPatchValue(from: state)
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

    private func startPipeline() {
        let context = self.context
        let mode = self.mode
        let ignorePremium = self.ignorePremium
        let orderedTags = self.orderedTags
        let onStage = self.onStage
        let didShow = self.didShow
        let windowed = self.windowed
        let defersFullSet = self.defersFullSetUntilShown && !windowed
        let loadsReactionPacksFirst = self.loadsReactionPacksFirst
        let reactionPackPreviewPublished = self.reactionPackPreviewPublished

        let search = queryPromise.get() |> deliverOnMainQueue |> mapToSignal { [weak self] pair -> Signal<EmojiPanelSearchData, NoError> in
            let includeCustomEmoji = mode == .emoji || mode == .stories
            if !pair.categoryId.isEmpty, let category = self?.categoryLookup[pair.categoryId] {
                if includeCustomEmoji {
                    return panelCustomEmojiSearch(engine: context.engine, query: nil, values: category.identifiers, languageCode: "")
                }
                return .single(.init(values: category.identifiers, isLoading: false))
            }
            if pair.query.isEmpty {
                return .single(.init(values: nil, isLoading: false))
            }
            let results = (AppActions.perform(.entertainmentInputSource, context)?.searchEmoji(postbox: context.account.postbox, engine: context.engine, sharedContext: context.sharedContext, query: pair.query, completeMatch: false, checkPrediction: false) ?? .single([]))
                |> distinctUntilChanged
                |> deliverOnMainQueue
                |> mapToSignal { values -> Signal<EmojiPanelSearchData, NoError> in
                    if includeCustomEmoji {
                        return panelCustomEmojiSearch(engine: context.engine, query: pair.query, values: values, languageCode: currentKeyboardLanguage())
                    }
                    return .single(.init(values: values, isLoading: false))
                }
                |> delay(0.15, queue: .mainQueue())
            return .single(.init(values: [], isLoading: true)) |> then(results)
        }

        let searchCategories: Signal<EmojiSearchCategories?, NoError>
        if mode == .emoji || mode == .reactions || mode == .quickReaction || mode == .stories || mode == .messageEffects {
            searchCategories = context.engine.stickers.emojiSearchCategories(kind: .emoji)
        } else if mode == .status {
            searchCategories = context.engine.stickers.emojiSearchCategories(kind: .status)
        } else if mode == .selectAvatar {
            searchCategories = context.engine.stickers.emojiSearchCategories(kind: .avatar)
        } else {
            searchCategories = .single(nil)
        }

        if mode == .messageEffects {
            let messageEffects = context.engine.stickers.availableMessageEffects()
            let makeData: () -> Disposable = { [weak self] in
                combineLatest(queue: prepareQueue, messageEffects, search, searchCategories).startStrict(next: { [weak self] messageEffects, search, searchCategories in
                    guard let self else { return }
                    self.mutateState { current in
                        var current = current
                        current.hasData = true
                        current.messageEffects = messageEffects?.messageEffects ?? []
                        current.searchCategories = searchCategories
                        var sections: [SectionModel] = []
                        let emojiItems: [EmojiesItem] = current.messageEffects.filter { value in
                            guard value.effectAnimation != nil else { return false }
                            if let values = search.values {
                                let emoji = value.effectSticker._parse().customEmojiText ?? value.effectSticker._parse().stickerText ?? ""
                                return values.contains(emoji)
                            }
                            return true
                        }.map { EmojiesItem(file: $0.effectSticker._parse()) }
                        let stickerItems: [EmojiesItem] = current.messageEffects.filter { value in
                            guard value.effectAnimation == nil else { return false }
                            if let values = search.values {
                                let emoji = value.effectSticker._parse().customEmojiText ?? value.effectSticker._parse().stickerText ?? ""
                                return values.contains(emoji)
                            }
                            return true
                        }.map { EmojiesItem(file: $0.effectSticker._parse()) }
                        if !emojiItems.isEmpty {
                            sections.append(.init(info: .init(id: .init(namespace: 0, id: 0), flags: .init(), accessHash: 0, title: "", shortName: "", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 0, count: 0), items: emojiItems, installed: true))
                        }
                        if !stickerItems.isEmpty {
                            sections.append(.init(info: .init(id: .init(namespace: 0, id: 1), flags: .init(), accessHash: 0, title: "", shortName: "", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 0, count: 0), items: stickerItems, installed: true, isBig: true))
                        }
                        current.search = search.values
                        current.searchLoading = search.isLoading
                        current.sections = sections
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

        let iconStatusEmoji: Signal<[TelegramMediaFile], NoError>
        if mode == .status {
            iconStatusEmoji = context.engine.stickers.loadedStickerPack(reference: .iconStatusEmoji, forceActualized: false) |> map { result in
                if case let .result(_, items, _) = result { return items.map(\.file).map { $0._parse() } }
                return []
            } |> take(1)
        } else if mode == .channelStatus {
            iconStatusEmoji = context.engine.stickers.loadedStickerPack(reference: .iconChannelStatusEmoji, forceActualized: false) |> map { result in
                if case let .result(_, items, _) = result { return items.map(\.file).map { $0._parse() } }
                return []
            } |> take(1)
        } else {
            iconStatusEmoji = .single([])
        }

        let forumTopic: Signal<[StickerPackItem], NoError>
        if mode == .forumTopic {
            forumTopic = context.engine.stickers.loadedStickerPack(reference: .iconTopicEmoji, forceActualized: false) |> map { result in
                if case let .result(_, items, _) = result { return items }
                return []
            }
        } else {
            forumTopic = .single([])
        }

        let reactions = context.reactions.stateValue
        let reactionSettings = context.account.postbox.preferencesView(keys: [PreferencesKeys.reactionSettings]) |> map { view -> ReactionSettings in
            if let entry = view.values[PreferencesKeys.reactionSettings], let value = entry.get(ReactionSettings.self) {
                return value
            }
            return .default
        }
        let peer = getPeerView(peerId: context.peerId, postbox: context.account.postbox)
        let groupPackSignal = groupPackPromise.get()
        let makeFeatured: () -> Signal<[FeaturedStickerPackItem], NoError> = { [scrollToOnNextAppear] in
            EmojiesDataLifecycle.whileOnStage(onStage.get(), full: context.account.viewTracker.featuredEmojiPacks(), fullDelay: 1.0, queue: prepareQueue, needsFullAtOnce: {
                scrollToOnNextAppear.with { $0 } != nil
            })
        }

        let makeData: () -> Disposable
        if windowed {
            let postbox = context.account.postbox
            let namespace = EmojiPanelWindowData.namespace(for: mode)
            let hasAnimatedRecent = mode == .emoji || mode == .stories || mode == .forumTopic || mode == .selectAvatar || mode == .channelReactions
            let recentResolver = self.recentResolver
            let store = EmojiPanelWindowStore(postbox: postbox, snapshot: { [weak self] in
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
                let skeletonData = combineLatest(queue: prepareQueue, EmojiPanelWindowData.skeleton(postbox: postbox, mode: mode), recentUsedEmoji(postbox: postbox))
                    |> mapToSignal { skeleton, recent -> Signal<(EmojiPanelSkeleton, RecentUsedEmoji, [MediaId: StickerPackItem], (token: Int, slices: [EmojiPanelFetchedSlice])), NoError> in
                        let resolve = recentResolver.resolve(postbox: postbox, namespace: namespace, ids: hasAnimatedRecent ? recent.animated : [], installed: skeleton.installed.map(\.id), lazyDelay: 1.0)
                        var initial: Signal<(token: Int, slices: [EmojiPanelFetchedSlice]), NoError> = .single((token: 0, slices: []))
                        if firstEmission.swap(false) {
                            let refs = Self.initialWindowRefs(skeleton.installed, mode: mode, userPremium: context.isPremium, ignorePremium: ignorePremium)
                            if !refs.isEmpty {
                                let token = EmojiPanelWindowData.nextVersion()
                                initial = store.initialFetch(refs, timeout: 0.3) |> map { (token: token, slices: $0) }
                            }
                        }
                        return combineLatest(resolve, initial) |> map { (skeleton, recent, $0, $1) }
                    }
                let local = skeletonData
                let featured = (loadsReactionPacksFirst ? context.account.viewTracker.featuredEmojiPacks() : makeFeatured())
                    |> map { EmojiPanelWindowData.featuredSummaries($0) }
                let featuredData = featured
                let packs = loadsReactionPacksFirst
                    ? EmojiesDataLifecycle.installedBeforeFeatured(local, featured: featuredData, emptyFeatured: EmojiPanelWindowData.featuredSummaries([]), onStage: onStage.get())
                    : combineLatest(local, featuredData)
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
                    let scan = EmojiPanelWindowData.searchInstalled(postbox: postbox, namespace: namespace, values: values, featured: lookup.featured, featuredKeys: lookup.keys) |> map { items -> (EmojiPanelSearchData, [StickerPackItem]?) in
                        _ = searchCache.swap((values: values, version: lookup.version, items: items))
                        return (data, items)
                    }
                    return (Signal<(EmojiPanelSearchData, [StickerPackItem]?), NoError>.complete() |> delay(0.1, queue: prepareQueue)) |> then(scan)
                }
                let signal = combineLatest(queue: prepareQueue, packs, peer, searchWithLocal, reactions, reactionSettings, iconStatusEmoji, groupPackSignal, forumTopic, searchCategories, context.reactions.stateValue, onStage.get()) |> filter { $0.10 }
                return signal.start(next: { [weak self] packs, peer, searchData, reactions, reactionSettings, iconStatusEmoji, groupEmojiPack, forumTopic, searchCategories, availableReactions, _ in
                    guard let self else { return }
                    let (data, featured) = packs
                    let (skeleton, recentEmoji, resolvedRecent, initial) = data
                    let (search, localMatches) = searchData
                    let lists = EmojiPanelOrderedLists(skeleton.lists)
                    let unicodeSegments = mode == .emoji || mode == .stories ? emojiesInstance : nil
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
                        content.hasSkeleton = true
                        content.dropStaleSlices()
                        if PanelWindowContent.appliesInitial(token: initial.token, applied: content.appliedInitial) {
                            content.appliedInitial = initial.token
                            content.merge(initial.slices, evicted: [])
                        }
                        current.windowed = content
                        current.windowedGroup = group
                        if let peer { current.peer = .init(peer) }
                        current.featuredStatusItems = lists.featuredStatus
                        current.recentStatusItems = lists.recentStatus
                        current.forumTopicItems = forumTopic
                        current.itemsDict = itemsDict
                        current.search = search.values
                        current.searchLoading = search.isLoading
                        current.searchContext = search.context
                        current.searchFiles = search.files
                        current.searchLocalItems = localMatches
                        current.searchSections = panelEmojiMatchingPacks(search.packs, installedIds: content.installedIds).map {
                            SectionModel(info: $0.info, items: $0.items.map(EmojiesItem.init), installed: $0.installed)
                        }
                        current.reactions = reactions
                        current.recent = recentEmoji
                        current.uniqueStarGiftsItems = lists.uniqueStarGifts
                        current.topReactionsItems = orderedTags ?? (mode == .defaultTags ? lists.defaultTagReactions : lists.topReactions)
                        current.recentReactionsItems = orderedTags ?? (mode == .defaultTags ? lists.defaultTagReactions : lists.recentReactions)
                        current.featuredBackgroundIconEmojiItems = lists.featuredBackgroundIcon
                        current.featuredChannelStatusEmojiItems = lists.featuredChannelStatus
                        current.reactionSettings = reactionSettings
                        current.iconStatusEmoji = iconStatusEmoji
                        current.searchCategories = searchCategories
                        current.availableReactions = availableReactions
                        current.sections = Self.windowedSections(current)
                        return current
                    }
                })
            }
        } else {
            let installedPackItemLimit = 8000
            let postbox = context.account.postbox
            let installedCache = Atomic(value: EmojiesInstalledCache())
            let installedFilter: ((StickerPackItem) -> Bool)? = mode == .backgroundIcon ? { $0.file.isCustomTemplateEmoji } : nil
            let installed: (ItemCollectionId.Namespace, [Int32], Int) -> Signal<EmojiesInstalledView, NoError> = { namespace, lists, limit in
                EmojiesInstalledData.view(postbox: postbox, namespace: namespace, orderedLists: lists, limit: limit, cache: installedCache, filter: installedFilter)
            }
            let emojiPacks = Namespaces.ItemCollection.CloudEmojiPacks
            let reactionLists = [Namespaces.OrderedItemList.CloudRecentReactions, Namespaces.OrderedItemList.CloudTopReactions, Namespaces.OrderedItemList.CloudDefaultTagReactions]
            let emojiesSignal: Signal<EmojiesInstalledView, NoError>
            switch mode {
            case .reactions, .defaultTags:
                emojiesSignal = installed(emojiPacks, reactionLists, installedPackItemLimit)
            case .quickReaction:
                emojiesSignal = installed(emojiPacks, reactionLists, 500) |> take(1)
                    |> then(.complete() |> delay(1.0, queue: prepareQueue))
                    |> then(installed(emojiPacks, reactionLists, installedPackItemLimit))
            case .status:
                let lists = [Namespaces.OrderedItemList.CloudFeaturedStatusEmoji, Namespaces.OrderedItemList.CloudRecentStatusEmoji, Namespaces.OrderedItemList.CloudUniqueStarGifts]
                emojiesSignal = installed(emojiPacks, lists, 2000) |> take(1)
                    |> then(.complete() |> delay(1.0, queue: prepareQueue))
                    |> then(installed(emojiPacks, lists, installedPackItemLimit))
            case .backgroundIcon:
                let lists = [Namespaces.OrderedItemList.CloudFeaturedBackgroundIconEmoji]
                emojiesSignal = installed(emojiPacks, lists, 2000) |> take(1)
                    |> then(.complete() |> delay(1.0, queue: prepareQueue))
                    |> then(installed(emojiPacks, lists, installedPackItemLimit))
            case .channelStatus:
                let lists = [Namespaces.OrderedItemList.CloudFeaturedChannelStatusEmoji]
                let namespace = Namespaces.ItemCollection.CloudIconChannelStatusEmoji
                emojiesSignal = installed(namespace, lists, 2000) |> take(1)
                    |> then(.complete() |> delay(1.0, queue: prepareQueue))
                    |> then(installed(namespace, lists, installedPackItemLimit))
            default:
                let waitForFullSet: Signal<EmojiesInstalledView, NoError>
                if defersFullSet {
                    waitForFullSet = didShow.get() |> take(1) |> mapToSignal { shown in
                        if shown {
                            return .complete() |> delay(1.0, queue: prepareQueue)
                        }
                        return didShow.get() |> filter { $0 } |> take(1) |> mapToSignal { _ in .complete() }
                    }
                } else {
                    waitForFullSet = .complete() |> delay(1.0, queue: prepareQueue)
                }
                emojiesSignal = installed(emojiPacks, [], 2000) |> take(1)
                    |> then(waitForFullSet)
                    |> then(installed(emojiPacks, [], installedPackItemLimit))
            }
            let searchNamespace = EmojiPanelWindowData.namespace(for: mode)
            let searchWithLocal = search |> mapToSignal { data -> Signal<(EmojiPanelSearchData, [StickerPackItem]?), NoError> in
                guard let values = data.values, !values.isEmpty, mode != .messageEffects else {
                    return .single((data, nil))
                }
                let scan = EmojiPanelWindowData.searchInstalled(postbox: postbox, namespace: searchNamespace, values: values, featured: [], featuredKeys: nil) |> map { items -> (EmojiPanelSearchData, [StickerPackItem]?) in
                    (data, installedFilter.map { items.filter($0) } ?? items)
                }
                return (Signal<(EmojiPanelSearchData, [StickerPackItem]?), NoError>.complete() |> delay(0.1, queue: prepareQueue)) |> then(scan)
            }
            makeData = { [weak self] in
                let local = emojiesSignal
                let packs: Signal<(view: EmojiesInstalledView, featured: [FeaturedStickerPackItem], isPreview: Bool), NoError>
                if loadsReactionPacksFirst {
                    let preview = installed(emojiPacks, reactionLists, 500) |> take(1)
                        |> map { (view: $0, featured: [FeaturedStickerPackItem](), isPreview: true) }
                    let featured = context.account.viewTracker.featuredEmojiPacks()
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
                let signal = combineLatest(queue: prepareQueue, packs, peer, searchWithLocal, reactions, recentUsedEmoji(postbox: context.account.postbox), reactionSettings, iconStatusEmoji, groupPackSignal, forumTopic, searchCategories, context.reactions.stateValue, onStage.get()) |> filter { $0.11 }
                return signal.start(next: { [weak self] packs, peer, searchData, reactions, recentEmoji, reactionSettings, iconStatusEmoji, groupEmojiPack, forumTopic, searchCategories, availableReactions, _ in
                    guard let self else { return }
                    let (view, featured, isPreview) = packs
                    let (search, localMatches) = searchData
                    let lists = EmojiPanelOrderedLists(view.lists)
                    let recentIds = Set(recentEmoji.animated)
                    let unicodeSegments = mode == .emoji || mode == .stories ? emojiesInstance : nil
                    self.mutateState { current in
                        var current = current
                        current.hasData = true
                        current.unicodeSegments = unicodeSegments
                        var sections: [SectionModel] = []
                        var itemsDict: [MediaId: EmojiesItem] = [:]
                        if let groupEmojiPack {
                            let files = Self.stripPremiumGroupPack(groupEmojiPack.1, into: &itemsDict)
                            sections.append(.init(info: groupEmojiPack.0, items: files, installed: true, groupEmojiPack: true))
                        }
                        var remainingPreviewItems = installedPackItemLimit
                        for pack in view.packs {
                            let info = pack.info
                            if !sections.contains(where: { $0.info.id == info.id }) {
                                var files = pack.items
                                let first = loadsReactionPacksFirst ? pack.firstItem : nil
                                var count: Int?
                                if isPreview, remainingPreviewItems > 0, let first {
                                    if files.isEmpty {
                                        files = [EmojiesItem(first)]
                                    }
                                    let previewCount = max(files.count, min(remainingPreviewItems, Int(info.count)))
                                    count = previewCount
                                    remainingPreviewItems -= previewCount
                                }
                                if !recentIds.isEmpty {
                                    for item in files where recentIds.contains(item.fileId) {
                                        itemsDict[item.fileId] = item
                                    }
                                }
                                if !files.isEmpty {
                                    sections.append(.init(info: info, items: files, installed: true, count: count, firstItem: first ?? pack.firstItem))
                                }
                            }
                        }
                        for item in featured where !sections.contains(where: { $0.info.id == item.info.id }) {
                            let items = item.topItems.filter { mode != .backgroundIcon || $0.file.isCustomTemplateEmoji }
                            if !items.isEmpty {
                                sections.append(.init(info: item.info._parse(), items: items.map(EmojiesItem.init), installed: false))
                            }
                        }
                        if let peer { current.peer = .init(peer) }
                        current.featuredStatusItems = lists.featuredStatus
                        current.recentStatusItems = lists.recentStatus
                        current.forumTopicItems = forumTopic
                        current.sections = sections
                        current.itemsDict = itemsDict
                        current.search = search.values
                        current.searchLoading = search.isLoading
                        current.searchContext = search.context
                        current.searchFiles = search.files
                        current.searchLocalItems = localMatches
                        current.searchSections = panelEmojiMatchingPacks(search.packs, installedIds: Set(view.packs.map { $0.info.id })).map {
                            SectionModel(info: $0.info, items: $0.items.map(EmojiesItem.init), installed: $0.installed)
                        }
                        current.reactions = reactions
                        current.recent = recentEmoji
                        current.uniqueStarGiftsItems = lists.uniqueStarGifts
                        current.topReactionsItems = orderedTags ?? (mode == .defaultTags ? lists.defaultTagReactions : lists.topReactions)
                        current.recentReactionsItems = orderedTags ?? (mode == .defaultTags ? lists.defaultTagReactions : lists.recentReactions)
                        current.featuredBackgroundIconEmojiItems = lists.featuredBackgroundIcon
                        current.featuredChannelStatusEmojiItems = lists.featuredChannelStatus
                        current.reactionSettings = reactionSettings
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

    private var gridInset: CGFloat {
        return panel.carryReactions != nil ? 0 : 20
    }

    private func updateWindowLayout() {
        guard let store = windowStore else { return }
        let state = stateValue.with { $0 }
        let width = max(300, view?.bounds.width ?? 350)
        let height = max(200, view?.bounds.height ?? 300)
        let perLine = EmojiPanelRowGeometry.perLine(width: width + 20 - gridInset, cellWidth: 40)
        var refs: [EmojiPanelWindowRef] = []
        var groups: [(minY: CGFloat, maxY: CGFloat)] = []
        for entry in sectionOffsets where entry.tabId.hasPrefix("pack_") {
            let packId = String(entry.tabId.dropFirst("pack_".count))
            guard let section = packLookup[packId], let total = section.count, let token = section.windowToken else { continue }
            let revealed = state.revealed[packId] == true
            let isPremium = (section.hasPremium ?? section.items.contains(where: { $0.isPremium })) && mode != .channelReactions && !section.groupEmojiPack && !ignorePremium
            let collapsible = (isPremium && !context.isPremium) || !section.installed
            let want = total > 1000 ? nil : EmojiPanelRowGeometry.wantedPrefix(count: total, perLine: perLine, collapsible: collapsible, revealed: revealed)
            let ref = EmojiPanelWindowRef(id: section.info.id, source: section.windowSource, token: token, want: want, count: total)
            if let last = refs.last, last.id == ref.id, !groups.isEmpty {
                groups[groups.count - 1].maxY = entry.maxY
            } else {
                refs.append(ref)
                groups.append((minY: entry.minY, maxY: entry.maxY))
            }
        }
        let scrollY = view?.firstScroll()?.scrollOffset.y ?? 0
        store.update(refs: refs, layout: PanelSkeletonLayout(groups: groups), viewport: CGRect(x: 0, y: scrollY, width: width, height: height))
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

    private static func windowedSections(_ state: Snapshot) -> [SectionModel] {
        guard let content = state.windowed else { return state.sections }
        var sections: [SectionModel] = []
        var used = Set<ItemCollectionId>()
        if let group = state.windowedGroup {
            sections.append(group)
            used.insert(group.info.id)
        }
        for pack in content.installed + content.featured where !used.contains(pack.id) {
            used.insert(pack.id)
            let slice = content.slices[pack.id].flatMap { $0.token == pack.token ? $0 : nil }
            let resolved = PanelWindowContent.sectionContent(packCount: pack.count, packToken: pack.token, slice: slice.map { (token: $0.token, count: $0.count, loaded: $0.items.count) })
            guard resolved.count > 0 else { continue }
            let hasPremium = slice?.hasPremium ?? pack.hasPremium
            sections.append(SectionModel(info: pack.info, items: (slice?.items ?? []).prefix(resolved.loaded).map(EmojiesItem.init), installed: pack.source == .installed, count: resolved.count, hasPremium: hasPremium, firstItem: pack.firstItem, windowToken: pack.token, windowSource: pack.source))
        }
        return sections
    }

    private static func initialWindowRefs(_ packs: [EmojiPanelSkeletonPack], mode: EmojiesControllerMode, userPremium: Bool, ignorePremium: Bool) -> [EmojiPanelWindowRef] {
        guard !EmojiPanelWindowData.hasBuiltinSegments(mode), !packs.isEmpty else { return [] }
        let perLine = EmojiPanelRowGeometry.perLine(width: 350, cellWidth: 40)
        var refs: [EmojiPanelWindowRef] = []
        var heights: [CGFloat] = []
        var weights: [Int] = []
        for pack in packs {
            let collapsible = pack.hasPremium && mode != .channelReactions && !ignorePremium && !userPremium
            let entries = EmojiPanelRowGeometry.entries(count: pack.count, perLine: perLine, collapsible: collapsible, revealed: false, statusCap: false)
            heights.append(EmojiPanelRowGeometry.height(titleHeight: 15, hasUnlock: collapsible, cellHeight: 34, entries: entries, perLine: perLine) + 10)
            let want = pack.count > 1000 ? nil : EmojiPanelRowGeometry.wantedPrefix(count: pack.count, perLine: perLine, collapsible: collapsible, revealed: false)
            let ref = EmojiPanelWindowRef(id: pack.id, source: .installed, token: pack.token, want: want, count: pack.count)
            refs.append(ref)
            weights.append(ref.weight)
        }
        let indexes = PanelWindowPlanner.initialGroups(heights: heights, weights: weights, start: 0, startOffset: 0, screen: 300)
        return indexes.map { refs[$0] }.filter { $0.count > 0 }
    }

    private func modeName() -> String {
        switch mode {
        case .emoji: return "emoji"
        case .status: return "status"
        case .reactions: return "reactions"
        case .quickReaction: return "quickReaction"
        case .selectAvatar: return "selectAvatar"
        case .forumTopic: return "forumTopic"
        case .backgroundIcon: return "backgroundIcon"
        case .stories: return "stories"
        case .channelReactions: return "channelReactions"
        case .channelStatus: return "channelStatus"
        case .defaultTags: return "defaultTags"
        case .messageEffects: return "messageEffects"
        }
    }

    private func registerAnimatedItem(_ item: EmojiesItem, color: NSColor?, uniqueGiftColor: NSColor? = nil) -> (id: String, media: String) {
        let id = item.key
        itemLookup[item.fileId] = item
        let colorKey = color.map { String($0.argb) } ?? "d"
        let giftKey = uniqueGiftColor.map { String($0.argb) } ?? "0"
        if let color, itemColors[colorKey] == nil {
            itemColors[colorKey] = color
        }
        if let uniqueGiftColor, itemColors[giftKey] == nil {
            itemColors[giftKey] = uniqueGiftColor
        }
        return (id, "emojiesFile:\(id):\(colorKey):\(giftKey)")
    }

    private func makeAnimatedRecord(
        _ item: StickerPackItem,
        selectedItems: [EmojiesSectionRowItem.SelectedItem],
        color: NSColor?,
        locked: Bool,
        uniqueGifts: [StarGift.UniqueGift] = []
    ) -> Value {
        makeAnimatedRecord(EmojiesItem(item), selectedItems: selectedItems, color: color, locked: locked, uniqueGifts: uniqueGifts)
    }

    private func makeAnimatedRecord(
        _ item: EmojiesItem,
        selectedItems: [EmojiesSectionRowItem.SelectedItem],
        color: NSColor?,
        locked: Bool,
        uniqueGifts: [StarGift.UniqueGift] = []
    ) -> Value {
        let giftColor = uniqueGifts.isEmpty ? nil : uniqueGifts.first(where: { $0.file?.fileId == item.fileId })?.backdrop?.first
        let (id, mediaKey) = registerAnimatedItem(item, color: giftColor ?? color, uniqueGiftColor: giftColor)
        let match = selectedItems.isEmpty ? nil : selectedItems.first(where: { item.matches($0) })
        let selectedKind: String
        switch match?.type {
        case .normal: selectedKind = "normal"
        case .transparent: selectedKind = "transparent"
        case nil: selectedKind = ""
        }
        return .record([
            "id": .string(id),
            "media": .string(mediaKey),
            "label": .string(item.label),
            "isPremium": .bool(item.isPremium),
            "isCustomEmoji": .bool(item.isCustomEmoji),
            "isAnimatedSticker": .bool(item.isAnimatedSticker),
            "isBundle": .bool(item.isBundle),
            "locked": .bool(locked),
            "selected": .string(selectedKind),
            "order": match?.index.map(Value.int) ?? .null,
            "placeholder": .bool(false),
            "collectible": .bool(giftColor != nil),
        ])
    }

    private func placeholderRecord(index: Int) -> Value {
        .record([
            "id": .string("ph_\(index)"),
            "media": .string(""),
            "label": .string(""),
            "isPremium": .bool(false),
            "isCustomEmoji": .bool(false),
            "isAnimatedSticker": .bool(false),
            "isBundle": .bool(false),
            "locked": .bool(false),
            "selected": .string(""),
            "order": .null,
            "placeholder": .bool(true),
            "collectible": .bool(false),
        ])
    }

    private func buildOrPatchValue(from state: Snapshot) -> Value {
        if let last = self.lastBuilt, last.state.selectedItems != state.selectedItems {
            var probe = state
            probe.selectedItems = last.state.selectedItems
            if probe == last.state {
                let value = self.patchSelection(last.value, selectedItems: state.selectedItems)
                self.lastBuilt = (state, value)
                return value
            }
        }
        let value = self.buildValue(from: state)
        self.lastBuilt = (state, value)
        return value
    }

    private func patchSelection(_ value: Value, selectedItems: [EmojiesSectionRowItem.SelectedItem]) -> Value {
        var builtinOrders: [String: Int] = [:]
        for selected in selectedItems {
            if case let .builtin(emoji) = selected.source, let order = selected.index {
                builtinOrders[emojiSelectionKey(emoji)] = order
            }
        }
        func patch(_ value: Value) -> Value? {
            switch value {
            case let .list(items):
                var result: [Value]?
                for i in items.indices {
                    if let next = patch(items[i]) {
                        if result == nil {
                            result = items
                        }
                        result![i] = next
                    }
                }
                return result.map(Value.list)
            case var .record(record):
                if record["isCollectibles"]?.isTruthy == true {
                    return nil
                }
                if record["order"] != nil {
                    if record["media"] != nil, case let .string(id)? = record["id"] {
                        guard let mediaId = EmojiesItem.parseKey(id), let item = self.itemLookup[mediaId] else { return nil }
                        let match = selectedItems.first(where: { item.matches($0) })
                        let selectedKind: String
                        switch match?.type {
                        case .normal: selectedKind = "normal"
                        case .transparent: selectedKind = "transparent"
                        case nil: selectedKind = ""
                        }
                        let order = match?.index.map(Value.int) ?? .null
                        if record["selected"] == .string(selectedKind) && record["order"] == order {
                            return nil
                        }
                        record["selected"] = .string(selectedKind)
                        record["order"] = order
                        return .record(record)
                    }
                    if case let .string(emoji)? = record["emoji"] {
                        let order = builtinOrders[emojiSelectionKey(emoji)].map(Value.int) ?? .null
                        if record["order"] == order {
                            return nil
                        }
                        record["order"] = order
                        return .record(record)
                    }
                    return nil
                }
                var changed = false
                for (key, field) in record {
                    switch field {
                    case .list, .record:
                        if let next = patch(field) {
                            record[key] = next
                            changed = true
                        }
                    default:
                        break
                    }
                }
                return changed ? .record(record) : nil
            default:
                return nil
            }
        }
        return patch(value) ?? value
    }

    private func dropLookups() {
        itemLookup = [:]
        itemColors = [:]
        fileResolver.reset()
        packLookup = [:]
        installedPackOrder = []
        mediaLookup = [:]
        categoryLookup = [:]
        sectionOffsets = []
        packBlockCache = [:]
        hostedPool = [:]
        hostedPoolOrder = []
        hostedEvictionCursor = 0
    }

    private func buildValue(from state: Snapshot) -> Value {
        let theme = cachedTheme
        let blackChrome = mode.isTransparent || state.isGlass
        let blackTag = blackChrome ? "black" : "plain"
        let themeTag = "\(state.themeRevision):\(theme.colors.isDark ? "d" : "l")"
        let isPremium = state.peer?.peer.isPremium == true || ignorePremium
        let userIsPremium = context.isPremium

        itemLookup.removeAll(keepingCapacity: true)
        itemColors.removeAll(keepingCapacity: true)
        packLookup.removeAll(keepingCapacity: true)
        installedPackOrder.removeAll(keepingCapacity: true)
        mediaLookup.removeAll(keepingCapacity: true)
        categoryLookup.removeAll(keepingCapacity: true)
        sectionOffsets.removeAll(keepingCapacity: true)

        let hasRecentTab: Bool
        switch mode {
        case .status:
            hasRecentTab = !state.recentStatusItems.isEmpty || !state.featuredStatusItems.isEmpty
        case .reactions, .quickReaction, .defaultTags:
            hasRecentTab = !state.recentReactionsItems.isEmpty || !state.topReactionsItems.isEmpty
        case .messageEffects:
            hasRecentTab = false
        default:
            hasRecentTab = true
        }
        let hasSegmentsTab = mode == .emoji || mode == .stories

        let segmentsValue: [Value] = EmojiSegment.all.map { seg in
            .record([
                "id": .int(Int(seg.rawValue)),
                "icon": .string("emojies:seg:\(seg.rawValue):normal:\(blackTag):\(themeTag)"),
                "activeIcon": .string("emojies:seg:\(seg.rawValue):active:\(blackTag):\(themeTag)"),
            ])
        }

        let categoriesValue: [Value] = (state.searchCategories?.groups ?? []).map { group in
            let id = String(group.id)
            categoryLookup[id] = group
            let iconKey: String
            let mediaKey: String
            if group.categoryIcon(theme: theme) != nil {
                iconKey = "emojies:cat:\(id):\(blackTag):\(themeTag)"
                mediaKey = ""
            } else {
                iconKey = ""
                let tint = pickerChromeColor(blackChrome, theme: theme) ?? theme.colors.grayIcon.withAlphaComponent(0.8)
                mediaKey = "emojiesCat:\(id):\(tint.argb)"
                mediaLookup[mediaKey] = EmojiesMediaSpec(kind: .categoryId(group.id, tint))
            }
            return .record([
                "id": .string(id),
                "title": .string(group.title),
                "icon": .string(iconKey),
                "media": .string(mediaKey),
            ])
        }

        let isRestrictedReactions = !(allowedReactions?.isEmpty ?? true)
        let tabTintColor: NSColor? = state.color ?? (mode == .emoji ? theme.colors.text : nil)
        let isTopicTab = mode == .forumTopic || mode == .backgroundIcon
        var installedTabs: [Value] = []
        var featuredTabs: [Value] = []
        for section in isRestrictedReactions ? [] : state.sections {
            let packId = String(section.info.id.id)
            packLookup[packId] = section
            let isPackPremium = (section.hasPremium ?? section.items.contains(where: { $0.isPremium })) && mode != .channelReactions && !ignorePremium
            let mediaKey = registerPackTabMedia(section: section, color: tabTintColor ?? theme.colors.accent, isTopic: isTopicTab)
            let badge: String
            if !userIsPremium && isPackPremium {
                badge = "lock"
            } else if !section.installed {
                badge = "plus"
            } else {
                badge = ""
            }
            let tabRecord = Value.record([
                "id": .string(packId),
                "title": .string(section.info.title),
                "media": .string(mediaKey),
                "badge": .string(badge),
                "archive": .bool(section.info.id.namespace != Namespaces.ItemCollection.CloudEmojiPacks),
            ])
            if section.installed {
                installedPackOrder.append(section)
                installedTabs.append(tabRecord)
            } else {
                featuredTabs.append(tabRecord)
            }
        }

        var rows: [Value] = []
        var cursorY: CGFloat = 0
        let width = max(300, view?.bounds.width ?? 350)
        let unicodeCols = max(1, Int(floor(max(300, width - 20) / 41)))
        let normalCols = max(1, Int(floor(max(300, width - gridInset) / 40)))
        let bigCols = max(1, Int(floor(max(300, width - gridInset) / (panel.carryReactions != nil ? 64 : 66))))
        let cellColor = state.color ?? theme.colors.text

        func appendRow(_ value: Value, id: String, tabId: String, segmentId: Int, height: CGFloat) {
            rows.append(value)
            sectionOffsets.append((id: id, tabId: tabId, segmentId: segmentId, minY: cursorY, maxY: cursorY + height))
            cursorY += height
        }

        var unicodeMap: [EmojiSegment: [String]] = [:]
        if state.hasData && (mode == .emoji || mode == .stories), let segments = state.unicodeSegments {
            unicodeMap = segments
            unicodeMap[.Recent] = state.recent.emojies
            if let filter = staticEmojiFilter {
                for (key, list) in unicodeMap {
                    let filtered = list.filter(filter)
                    if filtered.isEmpty {
                        unicodeMap.removeValue(forKey: key)
                    } else {
                        unicodeMap[key] = filtered
                    }
                }
            }
        }
        var segList = unicodeMap.keys.sorted(by: <)
        if !segList.contains(.Recent) {
            segList.insert(.Recent, at: 0)
        }

        var recentAnimated: [EmojiesItem] = state.recent.animated.compactMap { mediaId in
            guard let item = state.itemsDict[mediaId], !item.isPremium || isPremium else { return nil }
            return item
        }
        if mode == .channelReactions, let available = state.availableReactions {
            recentAnimated = available.reactions.map { EmojiesItem(file: $0.activateAnimation._parse()) }
        }
        if mode == .forumTopic {
            let file = EntertainmentUIHooks.shared.makeTopicIconFile(state.externalTopicTitle, state.externalTopicIconColor, false)
            recentAnimated.insert(EmojiesItem(file: file), at: 0)
            recentAnimated.append(contentsOf: state.forumTopicItems.map(EmojiesItem.init))
        }

        let selectedOrders: [String: Int] = {
            var result: [String: Int] = [:]
            for selected in state.selectedItems {
                if case let .builtin(emoji) = selected.source, let order = selected.index {
                    result[emojiSelectionKey(emoji)] = order
                }
            }
            return result
        }()

        if let search = state.search {
            if !search.isEmpty || !state.searchFiles.isEmpty {
                if !search.isEmpty && (mode == .emoji || mode == .stories) {
                    appendRow(.record(["id": .string("search_e_stick"), "kind": .string("stickyHeader"), "clearable": .bool(false)]), id: "search_e_stick", tabId: "recent", segmentId: 0, height: 30)
                    let items: [Value] = search.enumerated().map { idx, raw in
                        .record([
                            "id": .string("se_\(idx)_\(raw)"),
                            "emoji": .string(raw),
                            "unmodified": .string(raw.emojiUnmodified),
                            "source": .string(raw),
                            "order": selectedOrders[emojiSelectionKey(raw)].map(Value.int) ?? .null,
                        ])
                    }
                    let h = CGFloat((items.count + unicodeCols - 1) / unicodeCols) * 34
                    appendRow(.record(["id": .string("search_e"), "kind": .string("unicodeBlock"), "isRecent": .bool(false), "items": .list(items)]), id: "search_e", tabId: "recent", segmentId: 0, height: h)
                }

                let searchIndex = PanelEmojiSearchIndex(search)
                var animatedEmoji: [EmojiesItem] = []
                var animatedIds = Set<MediaId>()
                for file in state.searchFiles where animatedIds.insert(file.fileId).inserted {
                    animatedEmoji.append(EmojiesItem(file: file))
                }
                let windowed = state.windowed != nil
                for section in state.sections where !windowed || section.groupEmojiPack {
                    for item in section.items {
                        guard let attached = item.attached, attached.getStringRepresentationsOfIndexKeys().contains(where: searchIndex.contains) else { continue }
                        if animatedIds.insert(item.fileId).inserted { animatedEmoji.append(item) }
                    }
                }
                for item in state.searchLocalItems ?? [] where animatedIds.insert(item.file.fileId).inserted {
                    animatedEmoji.append(EmojiesItem(item))
                }
                let statuses = state.iconStatusEmoji
                    + state.recentStatusItems.map { $0.media._parse() }
                    + state.featuredStatusItems.map { $0.media._parse() }
                    + state.featuredBackgroundIconEmojiItems.map { $0.media._parse() }
                    + state.featuredChannelStatusEmojiItems.map { $0.media._parse() }
                for file in statuses {
                    let text = file.customEmojiText ?? file.stickerText ?? ""
                    if searchIndex.contains(text), animatedIds.insert(file.fileId).inserted {
                        animatedEmoji.append(EmojiesItem(file: file))
                    }
                }
                if !animatedEmoji.isEmpty {
                    if mode == .emoji || mode == .stories {
                        appendRow(.record(["id": .string("search_ae_stick"), "kind": .string("stickyHeader"), "clearable": .bool(false)]), id: "search_ae_stick", tabId: "recent", segmentId: 0, height: 30)
                    }
                    for (chunkIdx, chunk) in animatedEmoji.chunks(24).enumerated() {
                        let id = "search_ae_\(chunkIdx)"
                        let records = chunk.map { makeAnimatedRecord($0, selectedItems: state.selectedItems, color: cellColor, locked: false) }
                        let h = CGFloat((records.count + normalCols - 1) / normalCols) * 34
                        appendRow(makeAnimatedBlockRecord(id: id, packId: "", revealId: "", lockedHeader: false, actionKind: "", isBig: false, isRecent: false, isCollectibles: false, collapsible: false, isStatusCap: false, collapseRows: 0, totalCount: records.count, items: records), id: id, tabId: "recent", segmentId: 0, height: h)
                    }
                }
            }
        } else if state.hasData {
            for key in segList {
                if key == .Recent && (mode == .reactions || mode == .quickReaction || mode == .defaultTags) {
                    if isRestrictedReactions {
                        let allowedItems = buildAllowedReactionItems(state: state)
                        if !allowedItems.isEmpty {
                            let records = allowedItems.map { item in
                                makeAnimatedRecord(item, selectedItems: state.selectedItems, color: cellColor, locked: false)
                            }
                            let h = CGFloat((records.count + normalCols - 1) / normalCols) * 34
                            appendRow(makeAnimatedBlockRecord(id: "reactions_allowed", packId: "", revealId: "", lockedHeader: false, actionKind: "", isBig: false, isRecent: false, isCollectibles: false, collapsible: false, isStatusCap: false, collapseRows: 0, totalCount: records.count, items: records), id: "reactions_allowed", tabId: "recent", segmentId: 0, height: h)
                        }
                    } else {
                        let (popular, recent, containsCustom) = buildReactionBuckets(state: state)
                        if !popular.isEmpty {
                            let records = popular.map { item in
                                let isLocked = mode == .reactions && !userIsPremium && item.file._parse().stickerText == nil && item.getStringRepresentationsOfIndexKeys().isEmpty
                                return makeAnimatedRecord(item, selectedItems: state.selectedItems, color: cellColor, locked: isLocked)
                            }
                            let h = CGFloat((records.count + normalCols - 1) / normalCols) * 34
                            appendRow(makeAnimatedBlockRecord(id: "reactions_popular", packId: "", revealId: "", lockedHeader: false, actionKind: "", isBig: false, isRecent: false, isCollectibles: false, collapsible: false, isStatusCap: false, collapseRows: 0, totalCount: records.count, items: records), id: "reactions_popular", tabId: "recent", segmentId: 0, height: h)
                        }
                        if !recent.isEmpty {
                            appendRow(.record(["id": .string("reactions_recent_header"), "kind": .string("stickyHeader"), "clearable": .bool(containsCustom)]), id: "reactions_recent_header", tabId: "recent", segmentId: 0, height: 30)
                            let records = recent.map { item in
                                let isLocked = mode == .reactions && !userIsPremium && item.file._parse().stickerText == nil && item.getStringRepresentationsOfIndexKeys().isEmpty
                                return makeAnimatedRecord(item, selectedItems: state.selectedItems, color: cellColor, locked: isLocked)
                            }
                            let h = CGFloat((records.count + normalCols - 1) / normalCols) * 34
                            appendRow(makeAnimatedBlockRecord(id: "reactions_recent", packId: "", revealId: "", lockedHeader: false, actionKind: "", isBig: false, isRecent: false, isCollectibles: false, collapsible: false, isStatusCap: false, collapseRows: 0, totalCount: records.count, items: records), id: "reactions_recent", tabId: "recent", segmentId: 0, height: h)
                        }
                    }
                }

                if key == .Recent && (mode == .status || mode == .backgroundIcon || mode == .channelStatus) {
                    if mode == .status {
                        let remainingSeconds: Value
                        if let expiryDate = state.peer?.peer.emojiStatus?.expirationDate, expiryDate > context.timestamp {
                            remainingSeconds = .int(Int(expiryDate - context.timestamp))
                        } else {
                            remainingSeconds = .null
                        }
                        appendRow(.record(["id": .string("status_banner"), "kind": .string("statusBanner"), "remainingSeconds": remainingSeconds]), id: "status_banner", tabId: "recent", segmentId: 0, height: 36)
                    }
                    let statuses = state.recentStatusItems.filter { !isDefaultStatusesPackId($0.media._parse().emojiReference) } + state.featuredStatusItems
                    var seen = Set<MediaId>()
                    var normalized: [EmojiesItem] = statuses.compactMap { value in
                        guard seen.insert(value.media.fileId).inserted else { return nil }
                        return EmojiesItem(file: value.media._parse())
                    }
                    let iconName = mode == .status ? "Icon_Premium_StickerPack" : "Icon_NoPeerIcon"
                    let def = TelegramMediaFile(fileId: .init(namespace: 0, id: 0), partialReference: nil, resource: LocalBundleResource(name: iconName, ext: "", color: state.color ?? theme.colors.accent), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "bundle/jpeg", size: nil, attributes: [], alternativeRepresentations: [])
                    normalized.insert(EmojiesItem(file: def), at: 0)
                    normalized.insert(contentsOf: state.iconStatusEmoji.prefix(7).map { EmojiesItem(file: $0) }, at: 1)
                    let shown = Array(normalized.prefix(13 * 8))
                    let records = shown.map { makeAnimatedRecord($0, selectedItems: state.selectedItems, color: cellColor, locked: false) }
                    let isStatusCap = mode == .status
                    let collapsedCount = isStatusCap && state.revealed["status_recent"] != true ? min(records.count, normalCols * 5) : records.count
                    let h = CGFloat((collapsedCount + normalCols - 1) / normalCols) * 34
                    appendRow(makeAnimatedBlockRecord(id: "status_recent_block", packId: "", revealId: isStatusCap ? "status_recent" : "", lockedHeader: false, actionKind: "", isBig: false, isRecent: false, isCollectibles: false, collapsible: isStatusCap, isStatusCap: isStatusCap, collapseRows: isStatusCap ? 5 : 0, totalCount: records.count, items: records), id: "status_recent_block", tabId: "recent", segmentId: 0, height: h)
                }

                let hasAnimatedRecent = mode == .emoji || mode == .stories || mode == .forumTopic || mode == .selectAvatar || mode == .channelReactions
                if key == .Recent && !recentAnimated.isEmpty && hasAnimatedRecent {
                    let records = recentAnimated.map { makeAnimatedRecord($0, selectedItems: state.selectedItems, color: cellColor, locked: false) }
                    let h = CGFloat((records.count + normalCols - 1) / normalCols) * 34
                    appendRow(makeAnimatedBlockRecord(id: "recent_animated", packId: "", revealId: "", lockedHeader: false, actionKind: "", isBig: false, isRecent: mode == .emoji || mode == .stories, isCollectibles: false, collapsible: false, isStatusCap: false, collapseRows: 0, totalCount: records.count, items: records), id: "recent_animated", tabId: "recent", segmentId: 0, height: h)
                }

                guard let rawList = unicodeMap[key], !rawList.isEmpty, mode == .emoji || mode == .stories else { continue }
                let tabId = key == .Recent ? "recent" : "segments"
                let segId = Int(key.rawValue)
                if key != .Recent || !recentAnimated.isEmpty {
                    appendRow(.record(["id": .string("seg_\(segId)"), "kind": .string("stickyHeader"), "segmentId": .int(segId), "clearable": .bool(false)]), id: "seg_\(segId)", tabId: tabId, segmentId: segId, height: 30)
                }
                let mapped: [Value] = rawList.enumerated().map { idx, emoji in
                    let display: String
                    if key == .Recent {
                        display = emoji
                    } else {
                        let unmodified = emoji.emojiUnmodified
                        let modified = state.recent.skinModifiers.first(where: { $0.emoji == unmodified && unmodified.canHaveSkinToneModifier }).map { unmodified.emojiWithSkinModifier($0.modifier) } ?? emoji
                        display = modified.normalizedEmoji
                    }
                    let unmodified = display.emojiUnmodified
                    return .record([
                        "id": .string("s\(segId)_\(idx)_\(display)"),
                        "emoji": .string(display),
                        "unmodified": .string(unmodified),
                        "source": .string(emoji),
                        "order": selectedOrders[emojiSelectionKey(display)].map(Value.int) ?? .null,
                    ])
                }
                for (chunkIdx, chunk) in mapped.chunks(64).enumerated() {
                    let id = "seg_block_\(segId)_\(chunkIdx)"
                    let h = CGFloat((chunk.count + unicodeCols - 1) / unicodeCols) * 34
                    appendRow(.record(["id": .string(id), "kind": .string("unicodeBlock"), "isRecent": .bool(key == .Recent), "items": .list(chunk)]), id: id, tabId: tabId, segmentId: segId, height: h)
                }
            }
        }

        if !isRestrictedReactions && state.search == nil && !state.uniqueStarGiftsItems.isEmpty {
            let items: [StickerPackItem] = state.uniqueStarGiftsItems.compactMap { gift in
                guard let file = gift.starGift.file else { return nil }
                return StickerPackItem(index: .init(index: 0, id: 0), file: file, indexKeys: [])
            }
            if !items.isEmpty {
                let gifts = state.uniqueStarGiftsItems.map(\.starGift)
                appendRow(.record(["id": .string("collectibles_gap_top"), "kind": .string("spacer"), "height": .int(10)]), id: "collectibles_gap_top", tabId: "recent", segmentId: 0, height: 10)
                let records = items.map { makeAnimatedRecord($0, selectedItems: [], color: theme.colors.text, locked: false, uniqueGifts: gifts) }
                let h = 28 + CGFloat((records.count + normalCols - 1) / normalCols) * 34
                appendRow(makeAnimatedBlockRecord(id: "collectibles", packId: "", revealId: "", lockedHeader: false, actionKind: "", isBig: false, isRecent: false, isCollectibles: true, collapsible: false, isStatusCap: false, collapseRows: 0, totalCount: records.count, items: records), id: "collectibles", tabId: "recent", segmentId: 0, height: h)
                appendRow(.record(["id": .string("collectibles_gap_bottom"), "kind": .string("spacer"), "height": .int(10)]), id: "collectibles_gap_bottom", tabId: "recent", segmentId: 0, height: 10)
            }
        }

        let displayedSections = isRestrictedReactions ? [] : panelEmojiDisplayedSections(isSearching: state.search != nil, isMessageEffects: mode == .messageEffects, browsing: state.sections, matching: state.searchSections)
        var placeholders: [Value] = []
        var freshPackBlocks: [String: PackBlockEntry] = [:]
        for (i, section) in displayedSections.enumerated() {
            let packId = String(section.info.id.id)
            packLookup[packId] = section
            let tabId = "pack_\(packId)"
            let hasTitle = !section.info.title.isEmpty || (mode == .messageEffects && section.isBig)
            if hasTitle && i > 0 {
                let gapId = "gap_\(packId)"
                appendRow(.record(["id": .string(gapId), "kind": .string("spacer"), "height": .int(10)]), id: gapId, tabId: tabId, segmentId: 0, height: 10)
            }
            let isPackPremium = (section.hasPremium ?? section.items.contains(where: { $0.isPremium })) && mode != .channelReactions && !section.groupEmojiPack && !ignorePremium
            let actionKind: String
            switch mode {
            case .channelReactions, .channelStatus, .messageEffects:
                actionKind = ""
            default:
                if isPackPremium && !userIsPremium {
                    actionKind = section.installed ? "restore" : "unlock"
                } else if !section.installed {
                    actionKind = "add"
                } else {
                    actionKind = ""
                }
            }
            let collapsible = (isPackPremium && !userIsPremium) || !section.installed
            let blockId = "pack_\(packId)"
            let blockKey = PackBlockKey(section: section, selectedItems: state.selectedItems, color: cellColor.argb, actionKind: actionKind, collapsible: collapsible, revealed: state.revealed[packId] == true, cols: section.isBig ? bigCols : normalCols, isPackPremium: isPackPremium, userIsPremium: userIsPremium, mode: modeName())
            if let entry = packBlockCache[packId], entry.key == blockKey {
                for item in section.items {
                    itemLookup[item.fileId] = item
                }
                itemColors[String(cellColor.argb)] = cellColor
                freshPackBlocks[packId] = entry
                appendRow(entry.value, id: blockId, tabId: tabId, segmentId: 0, height: entry.height)
                continue
            }
            let totalCount = max(section.count ?? section.items.count, section.items.count)
            var itemRecords = section.items.map { makeAnimatedRecord($0, selectedItems: state.selectedItems, color: cellColor, locked: false) }
            if itemRecords.count < totalCount {
                let needed = min(totalCount, collapsible && state.revealed[packId] != true ? normalCols * 3 : totalCount)
                if itemRecords.count < needed {
                    while placeholders.count < needed {
                        placeholders.append(placeholderRecord(index: placeholders.count))
                    }
                    itemRecords.append(contentsOf: placeholders[itemRecords.count ..< needed])
                }
            }
            let cols = section.isBig ? bigCols : normalCols
            let cellH: CGFloat = section.isBig ? 60 : 34
            let headerH: CGFloat = hasTitle ? (actionKind.isEmpty ? 27 : 37) : 0
            let isCollapsedNow = collapsible && state.revealed[packId] != true && totalCount > cols * 3
            let visibleCount = isCollapsedNow ? cols * 3 : itemRecords.count
            let rowsH = CGFloat((visibleCount + cols - 1) / cols) * cellH
            let blockValue = makeAnimatedBlockRecord(
                    id: blockId,
                    packId: mode == .messageEffects ? "" : packId,
                    revealId: collapsible ? packId : "",
                    title: section.info.title,
                    groupEmojiPack: section.groupEmojiPack,
                    lockedHeader: isPackPremium && !userIsPremium && actionKind != "",
                    actionKind: actionKind,
                    isBig: section.isBig,
                    isRecent: false,
                    isCollectibles: false,
                    collapsible: collapsible,
                    isStatusCap: false,
                    collapseRows: collapsible ? 3 : 0,
                    totalCount: totalCount,
                    items: itemRecords
                )
            freshPackBlocks[packId] = PackBlockEntry(key: blockKey, value: blockValue, height: headerH + rowsH)
            appendRow(blockValue, id: blockId, tabId: tabId, segmentId: 0, height: headerH + rowsH)
        }
        packBlockCache = freshPackBlocks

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
            "mode": .string(modeName()),
            "isPremium": .bool(isPremium),
            "userIsPremium": .bool(userIsPremium),
            "isSelfChat": .bool(state.isSelfChat),
            "ignorePremium": .bool(ignorePremium),
            "isTransparent": .bool(mode.isTransparent),
            "isGlass": .bool(state.isGlass),
            "showsGlassSurface": .bool(state.showsGlassSurface),
            "blackChrome": .bool(blackChrome),
            "isFocusSearch": .bool(mode.isFocusSearch),
            "isRestrictedReactions": .bool(isRestrictedReactions),
            "canDrag": .bool(state.canDrag),
            "canSendLarge": .bool(state.canSendLarge),
            "debugFocusFilter": .bool(debugFocusFilter),
            "bottomInset": .double(Double(state.bottomInset)),
            "searchActive": .bool(state.search != nil),
            "searchLoading": .bool(state.searchLoading),
            "hasMoreSearch": .bool(state.searchContext != nil),
            "categories": .list(categoriesValue),
            "hasRecentTab": .bool(hasRecentTab),
            "hasSegmentsTab": .bool(hasSegmentsTab),
            "recentTabIcon": .string("emojies:tab:recent:normal:\(blackTag):\(themeTag)"),
            "recentTabActiveIcon": .string("emojies:tab:recent:active:\(blackTag):\(themeTag)"),
            "segments": .list(segmentsValue),
            "installedTabs": .list(installedTabs),
            "featuredTabs": .list(featuredTabs),
            "sections": .list(rows),
        ])
    }

    private func makeAnimatedBlockRecord(
        id: String,
        packId: String,
        revealId: String,
        title: String = "",
        groupEmojiPack: Bool = false,
        lockedHeader: Bool,
        actionKind: String,
        isBig: Bool,
        isRecent: Bool,
        isCollectibles: Bool,
        collapsible: Bool,
        isStatusCap: Bool,
        collapseRows: Int,
        totalCount: Int,
        items: [Value]
    ) -> Value {
        .record([
            "id": .string(id),
            "kind": .string("animatedBlock"),
            "packId": .string(packId),
            "revealId": .string(revealId),
            "title": .string(title),
            "groupEmojiPack": .bool(groupEmojiPack),
            "lockedHeader": .bool(lockedHeader),
            "actionKind": .string(actionKind),
            "isBig": .bool(isBig),
            "isRecent": .bool(isRecent),
            "isCollectibles": .bool(isCollectibles),
            "collapsible": .bool(collapsible),
            "isStatusCap": .bool(isStatusCap),
            "collapseRows": .int(collapseRows),
            "totalCount": .int(totalCount),
            "items": .list(items),
        ])
    }

    private func registerPackTabMedia(section: SectionModel, color: NSColor, isTopic: Bool) -> String {
        let info = section.info
        let colorKey = String(color.argb)
        if let thumbnail = info.thumbnail {
            let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: info.id.id), partialReference: nil, resource: thumbnail.resource, previewRepresentations: [thumbnail], videoThumbnails: [], immediateThumbnailData: info.immediateThumbnailData, mimeType: thumbnail.typeHint == .video ? "video/webm" : "application/x-tgsticker", size: nil, attributes: [.FileName(fileName: thumbnail.typeHint == .video ? "webm-preview" : "sticker.tgs"), .Sticker(displayText: "", packReference: .id(id: info.id.id, accessHash: info.accessHash), maskData: nil)], alternativeRepresentations: [])
            let key = "emojiesTab:thumb:\(info.id.id):\(colorKey):\(isTopic ? 1 : 0)"
            mediaLookup[key] = EmojiesMediaSpec(kind: .file(file, color, isTopic, false))
            return key
        }
        if let fid = info.thumbnailFileId {
            let key = "emojiesTab:fid:\(fid):\(colorKey):\(isTopic ? 1 : 0)"
            mediaLookup[key] = EmojiesMediaSpec(kind: .emojiId(fid, color, isTopic))
            return key
        }
        if let top = section.firstItem?.file._parse() ?? section.items.first.flatMap({ fileResolver.file(for: $0) }) {
            let key = "emojiesTab:top:\(top.fileId.id):\(colorKey):\(isTopic ? 1 : 0)"
            mediaLookup[key] = EmojiesMediaSpec(kind: .file(top, color, isTopic, false))
            return key
        }
        return ""
    }

    private func buildAllowedReactionItems(state: Snapshot) -> [StickerPackItem] {
        guard let allowedReactions else { return [] }
        return allowedReactions.compactMap { reaction in
            switch reaction {
            case .stars:
                return nil
            case let .builtin(value, _, selectFile, _, _):
                if let builtin = state.reactions?.enabled.first(where: { $0.value == value }) {
                    return .init(index: .init(index: 0, id: 0), file: builtin.selectAnimation._parse(), indexKeys: [])
                }
                return .init(index: .init(index: 0, id: 0), file: selectFile, indexKeys: [])
            case let .custom(_, fileId, file, _):
                let resolved = file ?? resolvedAllowedFiles[fileId] ?? state.topReactionsItems.lazy.compactMap { item -> TelegramMediaFile? in
                    if case let .custom(topFile) = item.content, topFile.fileId.id == fileId {
                        return topFile._parse()
                    }
                    return nil
                }.first
                guard let resolved else { return nil }
                return .init(index: .init(index: -1, id: 0), file: resolved, indexKeys: [])
            }
        }
    }

    private func buildReactionBuckets(state: Snapshot) -> (popular: [StickerPackItem], recent: [StickerPackItem], containsCustom: Bool) {
        let perline = 8
        let top = state.topReactionsItems.filter { value in
            if context.isPremium || ignorePremium || mode == .defaultTags {
                return true
            }
            return !value.content.reaction.emojiString.isEmpty
        }
        let popular = Array(top.prefix(perline * 2))
        var recent = state.recentReactionsItems
        for item in state.topReactionsItems {
            let inRecent = recent.contains(where: { $0.id.id == item.id.id })
            let inPopular = popular.contains(where: { $0.id.id == item.id.id })
            if !inRecent && !inPopular {
                if state.recentReactionsItems.isEmpty {
                    if case .builtin = item.content { recent.append(item) }
                } else {
                    recent.append(item)
                }
            }
        }
        if let enabled = state.reactions?.enabled {
            for reaction in enabled {
                let inRecent = recent.contains(where: { $0.content.reaction == reaction.value })
                let inPopular = popular.contains(where: { $0.content.reaction == reaction.value })
                if !inRecent && !inPopular, case let .builtin(emoji) = reaction.value {
                    recent.append(.init(.builtin(emoji)))
                }
            }
        }
        recent = Array(recent.prefix(perline * 10))
        let transform: (RecentReactionItem) -> StickerPackItem? = { item in
            switch item.content {
            case let .builtin(emoji):
                if let builtin = state.reactions?.enabled.first(where: { $0.value.emojiString == emoji }) {
                    return .init(index: .init(index: 0, id: 0), file: builtin.selectAnimation._parse(), indexKeys: [])
                }
                return nil
            case let .custom(file):
                return .init(index: .init(index: -1, id: 0), file: file._parse(), indexKeys: [])
            case .stars:
                return nil
            }
        }
        let reactionsPopular = popular.compactMap(transform)
        let reactionsRecent = recent.compactMap(transform).filter { item in
            !reactionsPopular.contains(where: { $0.file.fileId == item.file.fileId })
        }
        let containsCustom = reactionsRecent.contains(where: { $0.index.index == -1 })
        return (reactionsPopular, reactionsRecent, containsCustom)
    }
}

private final class EmojiesImageSource: LoomImageSource {
    private weak var session: EmojiesLoomSession?
    private let fallback: LoomImageSource?

    init(session: EmojiesLoomSession, fallback: LoomImageSource?) {
        self.session = session
        self.fallback = fallback
    }

    func handles(_ name: String) -> Bool {
        if name.hasPrefix("emojies:") { return true }
        return fallback?.handles(name) ?? false
    }

    func appliesTransforms(_ name: String) -> Bool {
        if name.hasPrefix("emojies:") { return false }
        return fallback?.appliesTransforms(name) ?? false
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix("emojies:") {
            update(session?.renderImage(name), false)
            return nil
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix("emojies:") {
            update(session?.renderImage(name), false)
            return nil
        }
        return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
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
    let lite: Bool
    private weak var view: NSView?
    private var sticker: InlineStickerItemLayer?
    private var stars: StarsEffectLayer?
    private var lastSize: CGSize = .zero
    private var playable = false
    private let fetchDisposable = MetaDisposable()
    private let carriedPlayback = MetaDisposable()
    private var carriedPlayer: LottiePlayerView?
    private var carriedLayer: CALayer?
    private var carriedInlineSticker = false

    var playsMedia: Bool { true }

    func setPlayable(_ playable: Bool) {
        guard self.playable != playable else { return }
        self.playable = playable
        if !playable { releaseCarriedPlayer() }
        if carriedPlayer == nil { sticker?.isPlayable = playable && !(carriedInlineSticker && lite) }
    }

    init(account: Account, inlinePacksContext: InlineStickersContext, resolver: EmojiesFileResolver, spec: EmojiesMediaSpec, lite: Bool) {
        self.account = account
        self.inlinePacksContext = inlinePacksContext
        self.resolver = resolver
        self.spec = spec
        self.lite = lite
    }

    deinit {
        fetchDisposable.dispose()
        carriedPlayback.dispose()
    }

    func hosted(in view: NSView?) {
        self.view = view
        sticker?.superview = view
    }

    func carry(_ source: StickerFrame, from start: CGRect, into slot: CALayer) -> Bool {
        guard let sticker, stars == nil, source.player != nil || source.layer is InlineStickerItemLayer,
              source.layer.superlayer != nil,
              !source.layer.bounds.isEmpty, !slot.bounds.isEmpty else { return false }
        let carried = ReactionPickerReveal.moveSticker(source.layer, from: start, into: slot)
        sticker.isPlayable = false
        if let inline = source.layer as? InlineStickerItemLayer {
            sticker.removeFromSuperlayer()
            rootLayer = carried
            self.sticker = inline
            carriedInlineSticker = true
            inline.superview = view
            DispatchQueue.main.async { [weak self, weak inline] in
                guard let self, let inline, self.sticker === inline else { return }
                inline.isPlayable = self.playable && !self.lite
            }
        } else if let player = source.player {
            sticker.opacity = 0
            carriedPlayer = player
            carriedLayer = carried
            DispatchQueue.main.asyncAfter(deadline: .now() + ReactionPickerReveal.duration) { [weak self, weak player] in
                guard let self, let player, self.carriedPlayer === player else { return }
                self.carriedPlayback.set((player.state
                    |> filter { $0 != .playing && $0 != .initializing }
                    |> take(1)
                    |> deliverOnMainQueue).start(next: { [weak self] _ in
                    self?.resumePickerPlayback()
                }))
            }
        }
        return true
    }

    private func resumePickerPlayback() {
        guard let sticker, playable, !lite else {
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
        update(size: size, theme: theme)
    }

    func update(size: CGSize, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, lastSize != size else { return }
        lastSize = size
        releaseCarriedPlayer()
        carriedInlineSticker = false
        let previousFile = sticker?.file
        if sticker !== rootLayer { sticker?.removeFromSuperlayer() }
        sticker = nil
        stars?.removeFromSuperlayer()
        stars = nil
        fetchDisposable.set(nil)
        let defaultColor = theme.colors["text"].flatMap { NSColor(cgColor: $0) } ?? .labelColor
        switch spec.kind {
        case let .file(file, customColor, singleFrame, isCollectible):
            install(file: file, tint: customColor ?? defaultColor, singleFrame: singleFrame, collectibleColor: isCollectible ? customColor : nil, size: size)
        case let .item(item, customColor, isCollectible):
            let tint = customColor ?? defaultColor
            let collectibleColor = isCollectible ? customColor : nil
            if let file = previousFile ?? resolver.file(for: item) {
                install(file: file, tint: tint, singleFrame: false, collectibleColor: collectibleColor, size: size)
            } else {
                fetchDisposable.set(resolver.resolve(item) { [weak self] file in
                    guard let self, self.lastSize == size, self.sticker == nil else { return }
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.install(file: file, tint: tint, singleFrame: false, collectibleColor: collectibleColor, size: size)
                    CATransaction.commit()
                })
            }
        case let .emojiId(fileId, customColor, singleFrame):
            let tint = customColor ?? defaultColor
            attach(InlineStickerItemLayer(
                account: account,
                inlinePacksContext: inlinePacksContext,
                emoji: .init(fileId: fileId, file: nil, emoji: ""),
                size: size,
                playPolicy: (lite || singleFrame) ? .framesCount(1) : .loop,
                textColor: tint
            ), size: size)
        case let .categoryId(fileId, customColor):
            let tint = customColor ?? defaultColor
            attach(InlineStickerItemLayer(
                account: account,
                inlinePacksContext: inlinePacksContext,
                emoji: .init(fileId: fileId, file: nil, emoji: ""),
                size: size,
                playPolicy: .toEnd(from: lite ? .max : 0),
                getColors: { _ in [.init(keyPath: "", color: tint)] },
                ignorePreview: true
            ), size: size)
        }
    }

    private func install(file: TelegramMediaFile, tint: NSColor, singleFrame: Bool, collectibleColor: NSColor?, size: CGSize) {
        let playPolicy: LottiePlayPolicy = (lite || singleFrame) ? .framesCount(1) : .loop
        let current = InlineStickerItemLayer(
            account: account,
            file: file,
            size: size,
            playPolicy: playPolicy,
            textColor: tint,
            uniqueStarAnimation: collectibleColor,
            fetchMode: .whileVisible
        )
        if let collectibleColor {
            let starsLayer = StarsEffectLayer()
            let side = floor(size.width * 1.25)
            starsLayer.frame = CGRect(origin: .zero, size: size)
            starsLayer.update(color: collectibleColor, size: CGSize(width: side, height: side))
            layer.insertSublayer(starsLayer, at: 0)
            stars = starsLayer
        }
        if file.resource is CloudStickerPackThumbnailMediaResource, let ref = file.stickerReference ?? file.emojiReference {
            let reference = FileMediaReference.stickerPack(stickerPack: ref, media: file)
            let mediaResource = MediaResourceReference.stickerPackThumbnail(stickerPack: ref, resource: file.resource)
            fetchDisposable.set(fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: reference.userLocation, userContentType: reference.userContentType, reference: mediaResource).start())
        }
        attach(current, size: size)
    }

    private func attach(_ current: InlineStickerItemLayer, size: CGSize) {
        current.superview = view
        current.frame = CGRect(origin: .zero, size: size)
        current.masksToBounds = true
        current.isVisibleForFetching = true
        current.isPlayable = playable
        if stars != nil {
            layer.addSublayer(current)
        } else {
            if let rootLayer { rootLayer.superlayer?.replaceSublayer(rootLayer, with: current) }
            rootLayer = current
        }
        sticker = current
    }
}

private final class EmojiesPressPreview: ModalPreviewProtocol {
    private weak var view: LoomView?
    private let lookup: (String) -> TelegramMediaFile?

    init(view: LoomView, lookup: @escaping (String) -> TelegramMediaFile?) {
        self.view = view
        self.lookup = lookup
    }

    func fileAtLocationInWindow(_ point: NSPoint) -> (QuickPreviewMedia, NSView?)? {
        guard let view else { return nil }
        let location = view.convert(point, from: nil)
        guard view.visibleRect.contains(location) else { return nil }
        func media(in element: Element) -> TelegramMediaFile? {
            if element.kind == .media && view.rect(of: element).contains(location) {
                return lookup(element.style.image)
            }
            return element.children.lazy.compactMap(media).first
        }
        guard let file = media(in: view.runtime.root),
              let reference = file.emojiReference ?? file.stickerReference else {
            return nil
        }
        let mediaRef = FileMediaReference.stickerPack(stickerPack: reference, media: file)
        let kind: EntertainmentPreviewKind
        if file.isVideoSticker && !file.isWebm {
            kind = .gif
        } else if file.isAnimatedSticker || file.isWebm || file.isCustomEmoji {
            kind = .animatedSticker
        } else if file.isStaticSticker {
            kind = .sticker
        } else {
            return nil
        }
        return (.file(mediaRef, EntertainmentUIHooks.shared.previewViewType(kind)), nil)
    }
}
