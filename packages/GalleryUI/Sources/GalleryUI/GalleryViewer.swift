import ImageDecodeXPC; import PlatformServices
import Cocoa
import LockdownDialogs
import SwiftSignalKit
import LoomAppKit; import Colors
import TelegramCore
import TelegramMedia
import InAppSettings
import Postbox
import OnDeviceSpeech
import TelegramTheme
import TelegramContext
import TelegramUtils
import ChatModeTypes
import ChatHistoryModel
import LocalAnimations
import TelegramMedia
import InputDataUI

import FoundationUtils
import FeatureNavigation
import AppAnalytics
import Strings
import LoomTelegram
import LoomCore

public final class GalleryInteractions {
    public var dismiss: (PlatformInputEvent) -> KeyHandlerResult = { _ in .rejected }
    public var close: () -> Void = {}
    public var next: (PlatformInputEvent) -> KeyHandlerResult = { _ in .rejected }
    public var select: (MGalleryItem) -> Void = { _ in }
    public var previous: (PlatformInputEvent) -> KeyHandlerResult = { _ in .rejected }
    public var showActions: (LoomPresentationHost) -> KeyHandlerResult = { _ in .rejected }
    public var share: (LoomPresentationHost) -> Void = { _ in }
    public var showContextMenu: (PlatformInputEvent, PlatformHost) -> Void = { _, _ in }
    public var openInfo: (PeerId) -> Void = { _ in }
    public var openMessage: () -> Void = {}
    public var zoomIn: () -> Void = {}
    public var zoomOut: () -> Void = {}
    public var rotateLeft: () -> Void = {}
    public var fastSave: () -> Void = {}
    var cachedPeerData: () -> CachedPeerData? = { nil }
    public var canShare: () -> Bool = { true }
    public var invokeAd: (PeerId, AdMessageAttribute) -> Void = { _, _ in }
    public var openLink: (String) -> Void = { _ in }
}
public private(set) var viewer: GalleryViewer?

func getGalleryViewer() -> GalleryViewer? { viewer }

private func tagsForMessage(_ message: Message) -> MessageTags? {
    for media in message.media {
        switch media {
        case _ as TelegramMediaImage:
            return .photoOrVideo
        case let file as TelegramMediaFile:
            if (file.isVideo && file.isAnimated) || file.isStaticSticker { return nil }
            if file.isVideo { return .photoOrVideo }
            return file.isVoice ? .voiceOrInstantVideo : .file
        default:
            break
        }
    }
    return nil
}

public enum GalleryAppearType: Equatable {
    case alone, history, directory(MessageTags), profile(PeerId), secret, recentDownloaded, messages([Message])
}

private func mediaForMessage(message: Message, postbox: Postbox) -> Media? {
    for media in message.effectiveMedia {
        if let media = media as? TelegramMediaInvoice, let extended = media.extendedMedia {
            if case let .full(fullMedia) = extended { return fullMedia }
            return nil
        }
        if let media = media as? TelegramMediaAction {
            switch media.action {
            case let .suggestedProfilePhoto(image), let .photoUpdated(image): return image
            default: return nil
            }
        }
        if media is TelegramMediaImage { return media }
        if let file = media as? TelegramMediaFile {
            guard lockdownFileRule(file, scope: .extended) == .allow else { continue }
            if file.isGraphicFile || file.isVideo || file.isAnimated ||
                (file.isVideoFile && FileManager.default.fileExists(atPath: postbox.mediaBox.resourceStoragePath(file.resource))) {
                return file
            }
        } else if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
            guard !ExternalVideoLoader.isPlayable(content) else { return nil }
            if let file = content.file, lockdownFileRule(file, scope: .extended) != .allow { return content.image }
            return content.file ?? content.image
        }
    }
    return nil
}

private func galleryAcceptsMessage(_ message: Message, postbox: Postbox) -> Bool {
    message.id.peerId.namespace == Namespaces.Peer.SecretChat
        || (!message.containsSecretMedia && mediaForMessage(message: message, postbox: postbox) != nil)
}

private func galleryMessageEntries(_ messages: [Message], context: any AccountContextProtocol) -> [ChatHistoryEntry] {
    let history = messages.map {
        MessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: MutableMessageHistoryEntryAttributes(authorIsContact: false))
    }
    return messageEntries(history, contentConfig: context.contentConfig).filter { entry in
        guard case let .MessageEntry(message, _, _, _, _, _, _) = entry else { return true }
        return galleryAcceptsMessage(message, postbox: context.account.postbox)
    }
}

private func gallerySingleEntry(_ message: Message) -> ChatHistoryEntry {
    .MessageEntry(message, MessageIndex(message), false, .list, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings))
}

private func galleryMediaIsEligible(_ media: Media) -> Bool {
    if media is TelegramMediaImage { return true }
    guard let file = media as? TelegramMediaFile else { return false }
    return file.isGraphicFile || file.isVideo || file.isAnimated || file.isVideoFile
}

private func expandRichMediaEntries(_ entries: [ChatHistoryEntry]) -> [ChatHistoryEntry] {
    var result: [ChatHistoryEntry] = []
    for entry in entries {
        if case let .MessageEntry(message, _, read, renderType, itemType, fwd, data) = entry, message.media.isEmpty, message.richText != nil {
            let expanded = expandSharedMediaMessages([message], where: galleryMediaIsEligible)
            if expanded.count > 1 {
                result.append(contentsOf: expanded.map { .MessageEntry($0, MessageIndex($0), read, renderType, itemType, fwd, data) })
                continue
            }
        }
        result.append(entry)
    }
    return result
}

private enum GalleryMediaRoute {
    case message, playableWebpage, attachment, instantPage, instantPageContinuation

    func item(for media: Media, entry: GalleryEntry, context: any AccountContextProtocol, size: NSSize) -> MGalleryItem? {
        if media is TelegramMediaImage { return MGalleryPhotoItem(context, entry, size) }
        if let file = media as? TelegramMediaFile {
            if self == .message, file.isVideo, !file.isAnimated { return MGalleryVideoItem(context, entry, size) }
            if (self == .message || self == .playableWebpage), file.mimeType.hasPrefix("image/") { return MGalleryPhotoItem(context, entry, size) }
            if file.isVideo, file.isAnimated { return MGalleryGIFItem(context, entry, size) }
            let displaysVideo: Bool
            switch self {
            case .message, .playableWebpage: displaysVideo = file.isVideoFile
            case .attachment, .instantPageContinuation: displaysVideo = file.isVideo || file.isVideoFile
            case .instantPage: displaysVideo = file.isVideo
            }
            if displaysVideo { return MGalleryVideoItem(context, entry, size) }
            if self == .attachment, file.isGraphicFile { return MGalleryPhotoItem(context, entry, size) }
        } else if (self == .instantPage || self == .instantPageContinuation), media is TelegramMediaWebpage {
            return MGalleryExternalVideoItem(context, entry, size)
        }
        return nil
    }
}

private func itemFor(entry: ChatHistoryEntry, context: any AccountContextProtocol, pagerSize: NSSize) -> MGalleryItem {
    let galleryEntry = GalleryEntry.message(entry)
    if case let .MessageEntry(message, _, _, _, _, _, _) = entry {
        if let media = mediaForMessage(message: message, postbox: context.account.postbox),
           let item = GalleryMediaRoute.message.item(for: media, entry: galleryEntry, context: context, size: pagerSize) {
            return item
        }
        if let webpage = message.media.first as? TelegramMediaWebpage,
           case let .Loaded(content) = webpage.content, let file = content.file,
           let item = GalleryMediaRoute.playableWebpage.item(for: file, entry: galleryEntry, context: context, size: pagerSize) {
            return item
        }
    }
    return MGalleryItem(context, galleryEntry, pagerSize)
}

func galleryQualityDownloads(_ reference: FileMediaReference, available: [Int]) -> [(quality: Int, file: TelegramMediaFile)] {
    let files = HLSQualitySet(baseFile: reference)?.qualityFiles ?? [:]
    return available.compactMap { quality in files[quality].map { (quality, $0.media) } }
}

fileprivate struct GalleryHistoryUpdate {
    var entries: [ChatHistoryEntry]
    var bounds: (earlierId: MessageIndex?, laterId: MessageIndex?)? = nil
    var anchor: MessageIndex? = nil
    var window: (lower: MessageIndex, upper: MessageIndex)? = nil
    var transition: ([ChatHistoryEntry]) -> EntryChanges<MGalleryItem>
}

private final class GalleryHistoryState {
    let previous = Atomic<[ChatHistoryEntry]>(value: [])
    let current = Atomic<[ChatHistoryEntry]>(value: [])
    let currentIndex = Atomic<Int?>(value: nil)
    let selectedMessageIndex = Atomic<MessageIndex?>(value: nil)
    let selectedStableId = Atomic<UInt32?>(value: nil)
    let restoringSelection = Atomic<Bool>(value: false)
    let pendingLoad = Atomic<(anchor: MessageIndex, older: Bool)?>(value: nil)
    let loadedRange = Atomic<(lower: MessageIndex, upper: MessageIndex)?>(value: nil)
    let indexes = Atomic<(earlierId: MessageIndex?, laterId: MessageIndex?)>(value: (nil, nil))
}

fileprivate func galleryTransition(to: [ChatHistoryEntry], context: any AccountContextProtocol, pagerSize: NSSize) -> ([ChatHistoryEntry]) -> EntryChanges<MGalleryItem> {
    return { from in
        entryChanges(from, right: to, id: \.stableId) {
            itemFor(entry: $0, context: context, pagerSize: pagerSize)
        }
    }
}

public class GalleryViewer: NSResponder {
    public let window: Window
    private var controls: GalleryControls!
    private var controlsController: LoomScreenHost?
    public let pager: GalleryPageController
    private let chrome = GalleryChrome()
    private var direct: Bool { chrome.fields["direct"]?.isTruthy == true }
    private let backdrop = SimpleLayer()
    private let ready = Promise<Bool>()
    private var presentationGeneration = 0
    fileprivate var feedViewingSession: (index: Int, started: TimeInterval, onEnd: (Int32) -> Void)?
    private let disposable = MetaDisposable()
    private let readyDispose = MetaDisposable()
    private let operationDisposable = MetaDisposable()
    public private(set) weak var delegate: InteractionContentViewProtocol?
    private let context: any AccountContextProtocol
    private let analyticsOrigin: GalleryAnalyticsContext
    public var accountId: AccountRecordId { context.account.id }
    private let indexDisposable = MetaDisposable()
    private let messagesActionDisposable = MetaDisposable()
    public let interactions = GalleryInteractions()
    public let contentInteractions: (any GalleryContentInteractions)?
    public var cachedPeerData: CachedPeerData?
    private var captureExclusionRemover: (() -> Void)?
    fileprivate var firstStableId: AnyHashable? = nil
    public required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    public let type: GalleryAppearType
    public let chatMode: ChatMode?
    public let chatLocation: ChatLocation?
    private var liveTranslate: ChatLiveTranslateContext?
    private init(context: any AccountContextProtocol, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: (any GalleryContentInteractions)? = nil, type: GalleryAppearType, reversed: Bool = false, chatMode: ChatMode?, chatLocation: ChatLocation?, cachedPeerData: CachedPeerData? = nil, analyticsContext: AnalyticsContext? = nil, analyticsMessages: [Message] = []) {
        let analyticsOrigin = GalleryAnalyticsContext(accountContext: context, inherited: analyticsContext, peerId: chatLocation?.peerId)
        analyticsOrigin.restrict(messages: analyticsMessages)
        switch type {
        case let .profile(peerId): analyticsOrigin.restrict(peerId: peerId)
        case let .messages(messages): analyticsOrigin.restrict(messages: messages)
        case .secret: analyticsOrigin.exclude()
        default: break
        }
        self.analyticsOrigin = analyticsOrigin
        let analyticsPresentation = analyticsOrigin.context.beginPresentation()
        defer { analyticsPresentation.end() }

        self.context = context
        self.delegate = delegate
        if case .directory = type { self.type = .history } else { self.type = type }
        self.chatMode = chatMode
        self.chatLocation = chatLocation
        self.cachedPeerData = cachedPeerData
        self.contentInteractions = contentInteractions
        let screen = Platform.current.screens.main
        let bounds = NSRect(origin: .zero, size: screen?.frame.size ?? context.window.contentLayoutRect.size)
        self.window = Window(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen?.nativeScreen)
        self.window.colorSpace = nil
        self.window.contentView?.wantsLayer = true
        self.window.level = .popUpMenu
        self.window.title = L.voiceOver.galleryTitle
        self.window.isOpaque = false
        self.window.backgroundColor = .clear
        backdrop.backgroundColor = PlatformColor(white: chrome.white, alpha: chrome.alpha).cgColor
        backdrop.frame = bounds
        var topInset: CGFloat = 0
        if #available(macOS 12.0, *) { topInset = screen?.safeAreaInsets.top ?? 0 }
        self.pager = GalleryPageController(frame: bounds, contentInset: PlatformEdgeInsets(top: topInset, left: 0, bottom: chrome.bottom, right: 0), interactions: interactions, window: window, reversed: reversed)

        super.init()

        interactions.close = { [weak self] in
            guard let pager = self?.pager else { return }
            if pager.isFullScreen { pager.exitFullScreen(); return }
            self?.close(true)
        }
        interactions.dismiss = { [weak self] _ in self?.interactions.close(); return .invoked }
        interactions.next = { [weak self] _ in self?.pager.next(); return .invoked }
        interactions.previous = { [weak self] _ in self?.pager.prev(); return .invoked }
        interactions.select = { [weak self] in self?.pager.select(by: $0) }
        interactions.showActions = { [weak self] in self?.showControlsPopover($0); return .invoked }
        interactions.share = { [weak self] in self?.share($0) }
        interactions.openInfo = { [weak self] in self?.openInfo($0) }
        interactions.openMessage = { [weak self] in self?.showMessage() }
        interactions.showContextMenu = { [weak self] event, view in self?.showContextMenu(event: event, for: view) }
        interactions.zoomIn = { [weak self] in self?.pager.zoomIn() }
        interactions.zoomOut = { [weak self] in self?.pager.zoomOut() }
        interactions.rotateLeft = { [weak self] in self?.pager.rotateLeft() }
        interactions.fastSave = { [weak self] in self?.saveAs(true) }
        interactions.cachedPeerData = { [weak self] in self?.cachedPeerData }
        interactions.invokeAd = { [weak self] _, adAttribute in
            guard let self else { return }
            self.close()
            LoomModals.closeAll(in: self.window)
            AppActions.perform(.galleryOpenAdUrl, context, (adAttribute.url, { [weak self] peerId, toChat, messageId, action in
                self?.openInfo(peerId, toChat, messageId, action)
            }))
            context.engine.messages.markAdAction(opaqueId: adAttribute.opaqueId, media: true, fullscreen: true)
        }
        interactions.openLink = { [weak self] url in
            guard let self else { return }
            AppActions.perform(.galleryOpenRecognizedLink, context, (url, { peerId, toChat, messageId, action in
                self.openInfo(peerId, toChat, messageId, action)
            }, { [weak self] completed in
                if completed { self?.close() }
            }))
        }
        interactions.canShare = { [weak self] in
            guard self?.pager.selectedItem?.entry.message?.isCopyProtected(cachedData: self?.cachedPeerData) != true, let chatMode else { return false }
            return !chatMode.isSavedMode && chatMode.customChatContents == nil
        }

        window.setGalleryKeyHandler({ [weak self] event in
            guard let self else { return .rejected }
            if self.pager.selectedItem is MGalleryVideoItem || self.pager.selectedItem is MGalleryExternalVideoItem {
                self.pager.selectedItem?.togglePlayerOrPause()
                return .invoked
            }
            return self.interactions.dismiss(event)
        }, with: self, for: .Space)
        window.setGalleryKeyHandler(interactions.dismiss, with: self, for: .Escape)
        window.setGalleryKeyHandler(interactions.next, with: self, for: .RightArrow)
        window.setGalleryKeyHandler(interactions.previous, with: self, for: .LeftArrow)
        window.closeInterceptor = { [weak self] in
            if let event = Platform.current.input.nativeEvent { _ = self?.interactions.dismiss(event) }
            return true
        }
        let pagerKeys: [(KeyboardKey, PlatformModifierFlags?, (GalleryPageController) -> () -> Void)] = [
            (.F, nil, GalleryPageController.toggleFullScreen),
            (.Minus, nil, GalleryPageController.zoomOut),
            (.Equal, nil, GalleryPageController.zoomIn),
            (.Minus, [.command, .option], GalleryPageController.decreaseSpeed),
            (.Equal, [.command, .option], GalleryPageController.increaseSpeed),
            (.R, .command, GalleryPageController.rotateLeft),
        ]
        for (key, modifiers, action) in pagerKeys {
            window.setGalleryKeyHandler({ [weak self] _ in
                if let self { action(self.pager)() }
                return .invoked
            }, with: self, for: key, modifierFlags: modifiers)
        }
        window.setGalleryKeyHandler({ [weak self] _ in
            self?.saveAs()
            return .invoked
        }, with: self, for: .S, priority: .high, modifierFlags: [.command])
        window.copyhandler = { [weak self] in self?.copy(nil) }
        window.firstResponderFilter = { $0 }

        self.controls = GalleryControls(context: context, interactions: interactions, thumbs: pager.thumbsControl, chrome: chrome)
        let controller = (context as? LoomUIContextProviding).flatMap {
            LoomScreens.make(.bundled(id: "gallery.controls", bundle: .module), environment: $0.loomUI, account: context, images: controls.avatars) as? LoomScreenController
        }
        self.controlsController = controller
        controller?.loadViewIfNeeded(NSMakeRect(0, 0, window.frame.width, chrome.height))
        if let controller { controls.attach(controller) }
        pager.controlsDocument = controller?.loomView

        pager.view.layer?.insertSublayer(backdrop, at: 0)
        self.window.contentView?.addSubview(self.pager.view)
        if let controlsView = self.controlsController?.view {
            self.window.contentView?.addSubview(controlsView)
            self.pager.controlsView = controlsView
        }
    }

    @objc open func windowDidResignKey() {
        if Self.keyOwner(for: window) === window { window.makeKeyAndOrderFront(self) }
    }

    @objc open func applicationDidBecomeActive() {
        Self.keyOwner(for: window).makeKeyAndOrderFront(self)
    }

    static func keyOwner(for window: NSWindow) -> NSWindow {
        Platform.current.application.competingWindow(excluding: window) as? NSWindow ?? window
    }

    public var pagerSize: NSSize {
        pager.contentFrame.size
    }

    fileprivate convenience init(context: any AccountContextProtocol, peerId: PeerId, firstStableId: AnyHashable, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: (any GalleryContentInteractions)? = nil, reversed: Bool = false, chatMode: ChatMode?, chatLocation: ChatLocation?, cachedPeerData: CachedPeerData? = nil) {
        self.init(context: context, delegate, contentInteractions, type: .profile(peerId), reversed: reversed, chatMode: chatMode, chatLocation: chatLocation, cachedPeerData: cachedPeerData)
        let pagerSize = self.pagerSize
        let previous = Atomic<[GalleryEntry]>(value: [])
        let transaction: Signal<(EntryChanges<MGalleryItem>, Int), NoError> = peerPhotosGalleryEntries(context: context, peerId: peerId, firstStableId: firstStableId) |> map { entries, selected, _ in
            let changes = entryChanges(previous.swap(entries), right: entries, id: \.stableId) { entry -> MGalleryItem in
                guard case let .photo(_, _, photo, _, _, _, _, _, _) = entry else { preconditionFailure() }
                return photo.videoRepresentations.isEmpty ? MGalleryPeerPhotoItem(context, entry, pagerSize) : MGalleryGIFItem(context, entry, pagerSize)
            }
            return (changes, selected)
        } |> deliverOnMainQueue
        disposable.set(transaction.start(next: { [weak self] transaction, selected in
            _ = self?.pager.merge(with: transaction) { self?.controls.update(self?.pager.selectedItem) }
            self?.pager.selectedIndex.set(selected)
            self?.pager.set(index: selected, animated: false)
            self?.ready.set(.single(true))
        }))
        observeMediaSelection()
    }

    fileprivate convenience init(context: any AccountContextProtocol, instantMedias: [GalleryInstantMedia], firstIndex: Int, firstStableId: AnyHashable? = nil, parent: Message? = nil, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: (any GalleryContentInteractions)? = nil, reversed: Bool = false, chatMode: ChatMode?, chatLocation: ChatLocation?, cachedPeerData: CachedPeerData? = nil) {
        self.init(context: context, delegate, contentInteractions, type: .history, reversed: reversed, chatMode: chatMode, chatLocation: chatLocation, cachedPeerData: cachedPeerData)
        self.firstStableId = firstStableId
        let size = pagerSize
        loadInitialMedia(at: firstIndex) {
            instantMedias.compactMap { media in
                GalleryMediaRoute.instantPage.item(for: media.media, entry: .instantMedia(media, parent), context: context, size: size).map { (media.index, $0) }
            }
        }
        observeMediaSelection()
    }

    fileprivate convenience init(context: any AccountContextProtocol, media: [Media], firstIndex: Int, firstStableId: AnyHashable? = nil, parent: Message, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: (any GalleryContentInteractions)? = nil, cachedPeerData: CachedPeerData? = nil) {
        self.init(context: context, delegate, contentInteractions, type: .history, reversed: false, chatMode: nil, chatLocation: nil, cachedPeerData: cachedPeerData)
        self.firstStableId = firstStableId
        let size = pagerSize
        loadInitialMedia(at: firstIndex) {
            media.enumerated().compactMap { index, media in
                GalleryMediaRoute.attachment.item(for: media, entry: .media(media, index, parent), context: context, size: size).map { (index, $0) }
            }
        }
        observeMediaSelection(finishesFeedSession: true)
    }

    private func loadInitialMedia(at index: Int, items: @escaping () -> [(Int, MGalleryItem)]) {
        ready.set(.single(true) |> map { [weak self] _ in
            guard let self else { return false }
            _ = self.pager.merge(with: (deleted: [], inserted: items(), updated: []))
            self.pager.set(index: index, animated: false)
            self.controls.update(self.pager.selectedItem)
            return true
        })
    }

    private func observeMediaSelection(finishesFeedSession: Bool = false) {
        indexDisposable.set((pager.selectedIndex.get() |> deliverOnMainQueue).start(next: { [weak self] index in
            guard let self else { return }
            if finishesFeedSession, let session = self.feedViewingSession, index != session.index {
                self.finishFeedViewingSession()
            }
            self.controls.update(self.pager.selectedItem)
            self.updateCaptureExclusion()
        }))
    }

    fileprivate convenience init(context: any AccountContextProtocol, message: Message, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: (any GalleryContentInteractions)? = nil, type: GalleryAppearType = .history, reversed: Bool = false, chatMode: ChatMode?, chatLocation: ChatLocation?, contextHolder: Atomic<ChatLocationContextHolder?> = Atomic(value: nil), cachedPeerData: CachedPeerData? = nil, analyticsContext: AnalyticsContext? = nil) {
        self.init(context: context, delegate, contentInteractions, type: type, reversed: reversed, chatMode: chatMode, chatLocation: chatLocation, cachedPeerData: cachedPeerData, analyticsContext: analyticsContext, analyticsMessages: [message])

        let chatMode = self.chatMode
        let chatLocation = self.chatLocation
        let state = GalleryHistoryState()
        let request = Promise<MessageIndex>()
        let pagerSize = self.pagerSize
        let opensWithoutHistory = FeatureHiddenChatsHooks.context(for: context.account).current.opensWithoutHistory(message.id.peerId)
        self.liveTranslate = .init(peerId: message.id.peerId, context: context, visibleHistory: opensWithoutHistory ? .single([]) : nil)

        let translate: Signal<ChatLiveTranslateContext.State?, NoError> = liveTranslate.map { $0.state |> map(Optional.init) } ?? .single(nil)
        let loadMore: (Bool) -> Void = { atStart in
            let bounds = state.indexes.with { $0 }
            guard let edge = atStart ? (reversed ? bounds.laterId : bounds.earlierId) : (reversed ? bounds.earlierId : bounds.laterId) else { return }
            _ = state.pendingLoad.swap((edge, atStart != reversed))
            request.set(.single(edge))
        }

        let updatesSignal = combineLatest(request.get() |> distinctUntilChanged, translate |> distinctUntilChanged) |> mapToSignal { index, translate in
            Self.historyUpdateSignal(context: context, message: message, type: type, chatMode: chatMode, chatLocation: chatLocation, contextHolder: contextHolder, pagerSize: pagerSize, index: index, translate: translate)
        } |> deliverOnMainQueue
        self.disposable.set((updatesSignal |> map { [weak self] update in
            self?.applyHistoryUpdate(update, message: message, context: context, pagerSize: pagerSize, reversed: reversed, state: state, loadMore: loadMore)
        }).start())

        self.pager.boundaryReached = loadMore
        self.indexDisposable.set(pager.selectedIndex.get().start(next: { [weak self] selectedIndex in
            let entries = state.current.with { $0 }
            guard let self, !entries.isEmpty else { return }
            let selectedIndex = min(entries.count - 1, selectedIndex)
            let entry = entries[selectedIndex]
            self.analyticsOrigin.restrict(messages: entry.message.map { [$0] } ?? [])
            let isRestoring = state.restoringSelection.with { $0 }
            if !isRestoring {
                _ = state.selectedMessageIndex.swap(entry.message.flatMap { MessageIndex($0) })
                _ = state.selectedStableId.swap(entry.message?.stableId)
            }
            self.updateCaptureExclusion()
            self.controls.update(self.pager.selectedItem)
            if let message = entry.message, message.containsSecretMedia {
                _ = (context.engine.messages.markMessageContentAsConsumedInteractively(messageId: message.id) |> delay(0.5, queue: Queue.concurrentDefaultQueue())).start()
            }
            if !isRestoring, let pagerIndex = state.currentIndex.with({ $0 }) {
                if selectedIndex < pagerIndex && selectedIndex < 10 {
                    loadMore(true)
                } else if selectedIndex > pagerIndex && selectedIndex >= entries.count - 10 {
                    loadMore(false)
                }
            }
            _ = state.currentIndex.swap(selectedIndex)
        }))
        let start = { request.set(.single(MessageIndex(message))) }
        if case .directory = type, message.peers[message.id.peerId] is TelegramUser, galleryAcceptsMessage(message, postbox: context.account.postbox) {
            let entries = galleryMessageEntries([message], context: context)
            let seed = GalleryHistoryUpdate(entries: entries, transition: galleryTransition(to: entries, context: context, pagerSize: pagerSize))
            applyHistoryUpdate(seed, message: message, context: context, pagerSize: pagerSize, reversed: reversed, state: state, loadMore: loadMore)
            pager.afterOpening = start
        } else {
            start()
        }
    }

    private static func historyUpdateSignal(
        context: any AccountContextProtocol, message: Message, type: GalleryAppearType,
        chatMode: ChatMode?, chatLocation: ChatLocation?,
        contextHolder: Atomic<ChatLocationContextHolder?>, pagerSize: NSSize,
        index: MessageIndex, translate: ChatLiveTranslateContext.State?
    ) -> Signal<GalleryHistoryUpdate, NoError> {
        let tags: HistoryViewInputTag?
        if case let .directory(filter) = type { tags = .tag(filter) } else { tags = tagsForMessage(message).map(HistoryViewInputTag.tag) }
        let resolvedType: GalleryAppearType = tags == nil ? .alone : type
        let mode = chatMode ?? .history
        let resolvedLocation = chatLocation ?? .peer(message.id.peerId)
        let peerLocation = ChatLocationInput.peer(peerId: message.id.peerId, threadId: nil)
        func locationWithinPeer() -> ChatLocationInput {
            guard resolvedLocation.threadId != nil, resolvedLocation.peerId == message.id.peerId else { return peerLocation }
            return context.chatLocationInput(for: resolvedLocation, contextHolder: contextHolder)
        }
        func history(at location: ChatLocationInput, tag: HistoryViewInputTag?) -> Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError> {
            context.account.viewTracker.aroundIdMessageHistoryViewForLocation(location, count: 50, ignoreRelatedChats: false, messageId: index.id, tag: tag, orderStatistics: [.combinedLocation], additionalData: [])
        }
        let historyViewSignal: Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError>
        switch mode {
        case .history, .preview:
            historyViewSignal = history(at: locationWithinPeer(), tag: tags)
        case .thread:
            let location: ChatLocationInput
            if case let .thread(data) = resolvedLocation, data.effectiveTopId != message.id {
                location = context.chatLocationInput(for: resolvedLocation, contextHolder: contextHolder)
            } else {
                location = peerLocation
            }
            historyViewSignal = history(at: location, tag: tags)
        case .pinned:
            historyViewSignal = history(at: locationWithinPeer(), tag: .tag(.pinned))
        case .scheduled:
            historyViewSignal = context.account.viewTracker.scheduledMessagesViewForLocation(locationWithinPeer())
        case let .customChatContents(contents):
            historyViewSignal = contents.historyView |> map {
                (MessageHistoryView(tag: nil, namespaces: .all, entries: $0.0.entries, holeEarlier: false, holeLater: false, isLoading: false), .Generic, nil)
            }
        case .customLink:
            historyViewSignal = .complete()
        }
        switch resolvedType {
        case .alone:
            let messageSignal: Signal<Message?, NoError> = (mode.customChatContents?.kind.isAIAssistant == true || message.adAttribute != nil)
                ? .single(message)
                : context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: message.id)) |> map { $0?._asMessage() }
            return messageSignal |> map { message -> GalleryHistoryUpdate in
                guard let message else {
                    return GalleryHistoryUpdate(entries: [], transition: { _ in (deleted: [0], inserted: [], updated: []) })
                }
                let entries = expandRichMediaEntries([gallerySingleEntry(message)])
                var inserted = entries.enumerated().map { ($0, itemFor(entry: $1, context: context, pagerSize: pagerSize)) }
                if entries.count == 1, let webpage = message.anyMedia as? TelegramMediaWebpage {
                    for (index, media) in GalleryHooks.shared.instantPageMedias(webpage).enumerated().dropFirst() {
                        if let item = GalleryMediaRoute.instantPageContinuation.item(for: media.media, entry: .instantMedia(media, message), context: context, size: pagerSize) {
                            inserted.append((index, item))
                        }
                    }
                }
                return GalleryHistoryUpdate(entries: entries, transition: { _ in (deleted: [], inserted: inserted, updated: []) })
            } |> deliverOnMainQueue
        case .history, .directory:
            return historyViewSignal |> mapToSignal { view, _, _ in
                let filtered = messageEntries(view.entries, translate: translate, contentConfig: context.contentConfig).filter { entry in
                    guard case let .MessageEntry(message, _, _, _, _, _, _) = entry else { return true }
                    guard galleryAcceptsMessage(message, postbox: context.account.postbox) else { return false }
                    let peer = message.peers[message.id.peerId]
                    if let group = peer as? TelegramGroup, group.membership == .Removed, case .member = group.role { return false }
                    if let channel = peer as? TelegramChannel {
                        switch channel.participationStatus {
                        case .member, .left: return true
                        default: return channel.isAdmin
                        }
                    }
                    return true
                }
                let entries = expandRichMediaEntries(filtered)
                let window: (lower: MessageIndex, upper: MessageIndex)? = view.entries.first.flatMap { first in
                    view.entries.last.map { last in
                        (view.earlierId == nil ? MessageIndex.absoluteLowerBound() : first.index, view.laterId == nil ? MessageIndex.absoluteUpperBound() : last.index)
                    }
                }
                return .single(GalleryHistoryUpdate(entries: entries, bounds: (view.earlierId, view.laterId), anchor: index, window: window, transition: galleryTransition(to: entries, context: context, pagerSize: pagerSize)))
            }
        case .recentDownloaded:
            return recentDownloadItems(postbox: context.account.postbox) |> mapToSignal { downloaded in
                let entries = galleryMessageEntries(downloaded.map(\.message), context: context)
                return .single(GalleryHistoryUpdate(entries: entries, transition: galleryTransition(to: entries, context: context, pagerSize: pagerSize)))
            }
        case .secret:
            return context.account.postbox.messageView(index.id) |> mapToSignal { view in
                let entries = view.message.flatMap { !($0.anyMedia is TelegramMediaExpiredContent) ? [gallerySingleEntry($0)] : nil } ?? []
                return .single(GalleryHistoryUpdate(entries: entries, transition: galleryTransition(to: entries, context: context, pagerSize: pagerSize)))
            }
        case .profile:
            return .complete()
        case let .messages(messages):
            let entries = expandRichMediaEntries(galleryMessageEntries(messages, context: context))
            return .single(GalleryHistoryUpdate(entries: entries, transition: galleryTransition(to: entries, context: context, pagerSize: pagerSize)))
        }
    }
    private func applyHistoryUpdate(
        _ update: GalleryHistoryUpdate, message: Message, context: any AccountContextProtocol,
        pagerSize: NSSize, reversed: Bool, state: GalleryHistoryState, loadMore: @escaping (Bool) -> Void
    ) {
        var entries = update.entries
        let transition: EntryChanges<MGalleryItem>
        if let bounds = update.bounds {
            let known = state.loadedRange.with { $0 }
            if let window = update.window {
                if let known {
                    let preserved = state.previous.with { $0 }.filter { $0.index < window.lower || $0.index > window.upper }
                    entries = (preserved + update.entries).sorted(by: { $0.index < $1.index })
                    let currentBounds = state.indexes.with { $0 }
                    _ = state.indexes.swap((window.lower < known.lower ? bounds.earlierId : currentBounds.earlierId, window.upper > known.upper ? bounds.laterId : currentBounds.laterId))
                    _ = state.loadedRange.swap((min(known.lower, window.lower), max(known.upper, window.upper)))
                } else {
                    _ = state.indexes.swap(bounds)
                    _ = state.loadedRange.swap(window)
                }
            } else if known == nil {
                _ = state.indexes.swap(bounds)
            }
            transition = galleryTransition(to: entries, context: context, pagerSize: pagerSize)(state.previous.swap(entries))
        } else {
            transition = update.transition(state.previous.swap(entries))
        }
        let new = reversed ? entries.reversed() : entries
        _ = state.current.swap(new)
        let selectedMessage = state.selectedMessageIndex.with { $0 }
        if let pending = state.pendingLoad.with({ $0 }), let anchor = update.anchor, pending.anchor == anchor {
            _ = state.pendingLoad.swap(nil)
            if transition.inserted.isEmpty {
                DispatchQueue.main.async { loadMore(pending.older != reversed) }
            }
        }
        var nextIndex = state.currentIndex.with { $0 }
        let selectedStable = state.selectedStableId.with { $0 }
        var keep = true
        let targetStableId = selectedStable ?? message.stableId
        if let found = new.firstIndex(where: { $0.message?.stableId == targetStableId }) {
            nextIndex = found
        } else if !new.isEmpty {
            keep = selectedStable != nil
            let selected = selectedMessage ?? MessageIndex(message)
            nextIndex = new.firstIndex(where: { reversed ? $0.index <= selected : $0.index >= selected }) ?? new.count - 1
        }
        if keep, let resolvedIndex = nextIndex, resolvedIndex < new.count {
            _ = state.selectedMessageIndex.swap(new[resolvedIndex].message.flatMap { MessageIndex($0) })
            _ = state.selectedStableId.swap(new[resolvedIndex].message?.stableId)
        }
        _ = state.restoringSelection.swap(true)
        let isEmpty = pager.merge(with: transition)
        _ = state.restoringSelection.swap(false)
        if isEmpty {
            close()
        } else if let newIndex = nextIndex {
            _ = state.restoringSelection.swap(true)
            pager.selectedIndex.set(newIndex)
            pager.set(index: newIndex, animated: false)
            _ = state.restoringSelection.swap(false)
        }
        ready.set(.single(true))
    }
    private struct MoreMenuFacts: Encodable {
        struct Download: Encodable {
            let id: String
            let height: Int?
            let size: String
        }

        struct Deletion: Encodable {
            let count: Int
            let thisIsPhoto: Bool
            let allPhotos: Bool
            let allFiles: Bool
        }

        let protected: Bool
        var downloads: [Download]?
        var savedGif: Bool?
        var showMessage = false
        var showGallery = false
        var sendHere = false
        var delete: Deletion?
        var ownProfile = false
        var setMain = false
    }

    private func showControlsPopoverReady(_ control: LoomPresentationHost, event: PlatformInputEvent, savedGifs: [RecentMediaItem]) {
        let context = self.context
        let selected = pager.selectedItem
        let message = selected?.entry.message
        let isProtected = selected?.entry.isProtected == true || message?.isCopyProtected(cachedData: cachedPeerData) == true
        var facts = MoreMenuFacts(protected: isProtected)
        var actions: [String: () -> Void] = [
            "save": { [weak self] in self?.saveAs() },
            "copy": { [weak self] in self?.copy(nil) },
            "message": { [weak self] in self?.showMessage() },
            "gallery": { [weak self] in self?.showSharedMedia() },
            "mainPhoto": { [weak self] in self?.updateMainPhoto() },
            "deleteProfile": { [weak self] in self?.deletePhoto() },
        ]

        if !isProtected, let video = selected as? MGalleryVideoItem, let message, let quality = video.videoQualityState() {
            var downloads: [MoreMenuFacts.Download] = []
            func addDownload(_ file: TelegramMediaFile, height: Int?) {
                guard let size = file.size else { return }
                let id = "download:\(downloads.count)"
                downloads.append(.init(id: id, height: height, size: String.prettySized(with: size)))
                actions[id] = { [weak self] in self?.downloadVideo(file, message: message) }
            }
            if context.isPremium { addDownload(video.media, height: nil) }
            for (value, file) in galleryQualityDownloads(video.entry.reference(for: video.media), available: quality.available) {
                addDownload(file, height: roundToStandardQuality(size: value))
            }
            facts.downloads = downloads
        }

        let mode = message?.isScheduledMessage == true ? ChatMode.scheduled : (chatMode ?? .history)
        let location = chatLocation ?? .peer(message?.id.peerId ?? context.peerId)
        if let item = selected as? MGalleryGIFItem, mode == .history, item.media.isAnimated, item.media.isVideo {
            let file = item.media
            let reference = item.entry.reference(for: file)
            let saved = savedGifs.contains { $0.media.fileId == file.fileId }
            facts.savedGif = saved
            actions["changeGif"] = { [weak self, weak control] in
                if saved {
                    _ = removeSavedGif(postbox: context.account.postbox, mediaId: file.fileId).start()
                    if control?.window is Window {
                        self?.controls.notice("gifRemoved")
                    }
                    return
                }
                guard let window = control?.window as? Window else { return }
                let limit = context.isPremium ? context.premiumLimits.saved_gifs_limit_premium : context.premiumLimits.saved_gifs_limit_default
                if limit <= savedGifs.count, !context.isPremium {
                    LoomAppUI.toast(L.chat.contextFavoriteGifsLimitInfo("\(context.premiumLimits.saved_gifs_limit_premium)"), title: L.chat.contextFavoriteGifsLimitTitle, for: window, callback: { _ in
                        AppActions.perform(.featureShowPremiumLimit, context, (.savedGifs, nil))
                        self?.close()
                    })
                    return
                }
                _ = addSavedGif(postbox: context.account.postbox, fileReference: reference).start()
                if control?.window is Window {
                    self?.controls.notice("gifAdded")
                }
            }
        }

        if contentInteractions != nil, mode.customChatContents == nil, let message, let selected {
            facts.showMessage = type == .history
            if type == .history, mode == .history, message.id.peerId != repliesPeerId {
                facts.showGallery = location.threadId == nil
                facts.sendHere = AppActions.perform(.galleryCanSendHere, context, message) == true && message.anyMedia is TelegramMediaImage
                if facts.sendHere {
                    actions["sendHere"] = { [weak self] in
                        self?.close(false)
                        let copy = selected.path.get() |> take(1) |> deliverOn(resourcesQueue) |> map { path in
                            MediaBoxContent.temporaryCopy(path: path, fileName: (path as NSString).lastPathComponent)
                        }
                        _ = (copy |> deliverOnMainQueue).start(next: { file in
                            if let file { AppActions.perform(.gallerySendHere, context, file) }
                        })
                    }
                }
            }
            if canDeleteMessage(message, account: context.account, chatLocation: location, mode: mode),
               !selected.entry.paidMedia, !isRichSharedMediaItem(message) {
                let messages = pager.thumbsControl.items.compactMap { $0.entry.message }
                let allPhotos = messages.allSatisfy { $0.anyMedia is TelegramMediaImage }
                facts.delete = .init(count: messages.count, thisIsPhoto: message.anyMedia is TelegramMediaImage,
                                     allPhotos: allPhotos, allFiles: !allPhotos && messages.allSatisfy { $0.anyMedia is TelegramMediaFile })
                actions["deleteMessage"] = { [weak self] in self?.deleteMessages([message]) }
                actions["deleteAlbum"] = { [weak self] in self?.deleteMessages(messages) }
            }
        }

        if case let .profile(peerId) = type, peerId == context.peerId {
            facts.ownProfile = true
            facts.setMain = pager.currentIndex != 0
        }
        if let value = try? LoomValueEncoder.encode(facts) {
            controls.showMenu("prepareMoreMenu", facts: value, actions: actions, options: .init(event: event, anchor: control, betterInside: true))
        }
    }

    private func downloadVideo(_ file: TelegramMediaFile, message: Message) {
        let context = self.context
        let status = chatMessageFileStatus(context: context, message: message, file: file) |> take(1) |> deliverOnMainQueue
        _ = status.startStandalone(next: { [weak self] status in
            guard let window = self?.window else { return }
            let text: String
            if status == .Local {
                text = L.gallery.contextAlertDownloaded
            } else {
                _ = messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: .init(message), file: file, userInitiated: true).startStandalone()
                text = L.gallery.contextAlertDownloading
            }
            LoomAppUI.toast(text, for: window, callback: { _ in
                self?.close()
                if status == .Local {
                    showInFinder(file, account: context.account)
                } else {
                    AppActions.perform(.galleryOpenDownloadSearch, context)
                }
            })
        })
    }

    public func showControlsPopover(_ control: LoomPresentationHost) {
        guard let window = control.window else { return }
        let point = control.convert(CGPoint(x: control.bounds.midX, y: control.bounds.midY), to: nil)
        guard let event = Platform.current.input.pointerEvent(.mouseUp, at: point, in: window) else { return }
        let _savedGifsCount: Signal<[RecentMediaItem], NoError> = context.account.postbox.itemCollectionsView(orderedItemListCollectionIds: [Namespaces.OrderedItemList.CloudRecentGifs], namespaces: [Namespaces.ItemCollection.CloudStickerPacks], aroundIndex: nil, count: 100) |> take(1) |> map {
            $0.orderedItemListsViews[0].items.compactMap {
                $0.contents.get(RecentMediaItem.self)
            }
        } |> deliverOnMainQueue

        _ = _savedGifsCount.start(next: { [weak control, weak self] savedGifs in
            if let self, let control, control.window === self.window, self.window.isVisible {
                self.showControlsPopoverReady(control, event: event, savedGifs: savedGifs)
            }
        })
        
    }
    
    private func deleteMessages(_ messages: [Message]) {
        guard let first = messages.first, let peer = coreMessageMainPeer(first) else { return }
        let messageIds = messages.map(\.id)
        let chatMode = self.chatMode ?? .history
        let chatLocation = self.chatLocation ?? .peer(context.peerId)
        let adminsPromise = ValuePromise<[RenderedChannelParticipant]>([])
        let (adminsDisposable, _) = context.peerChannelMemberCategoriesContextsManager.admins(peerId: first.id.peerId, updated: { state in
            if case .loading = state.loadingState, state.list.isEmpty {
                adminsPromise.set([])
            } else {
                adminsPromise.set(state.list)
            }
        })
        let actionDisposables = DisposableSet()
        actionDisposables.add(adminsDisposable)
        messagesActionDisposable.set(actionDisposables)
        actionDisposables.add((adminsPromise.get() |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _ in
            guard let self else { return }
            var canDelete = true
            var canDeleteForEveryone = true
            var otherCounter: Int32 = 0
            var mustDeleteForEveryone = true
            for message in messages {
                if !canDeleteMessage(message, account: self.context.account, chatLocation: chatLocation, mode: chatMode) || isRichSharedMediaItem(message) {
                    canDelete = false
                }
                if !mustDeleteForEveryoneMessage(message) { mustDeleteForEveryone = false }
                if !canDeleteForEveryoneMessage(message, context: self.context) {
                    canDeleteForEveryone = false
                } else if message.effectiveAuthor?.id != self.context.peerId && !(self.context.limitConfiguration.canRemoveIncomingMessagesInPrivateChats && message.peers[message.id.peerId] is TelegramUser) {
                    if let group = message.peers[message.id.peerId] as? TelegramGroup {
                        if case .member = group.role { otherCounter += 1 }
                    } else {
                        otherCounter += 1
                    }
                }
            }
            if otherCounter == messages.count { canDeleteForEveryone = false }
            guard canDelete else { return }
            let delete: (InteractiveMessagesDeletionType) -> Void = { [weak self] type in
                guard let self else { return }
                let scope = type == .forEveryone ? L.chat.confirmDeleteScopeForEveryone : L.chat.confirmDeleteScopeForMe
                confirmLockdownDestructiveAction(for: self.window, scope: .extended, title: L.chat.confirmDeleteMessages1(messages.count), information: peer.compactDisplayTitle + "\n\n" + scope, action: L.confirm.delete) { [weak self] confirmed in
                    if confirmed, let self {
                        _ = self.context.engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: type).start()
                    }
                }
            }
            if canDeleteForEveryone {
                let option = peer.isUser ? L.chat.messageDeleteForMeAndPerson(peer.compactDisplayTitle) : L.chat.confirmDeleteMessagesForEveryone
                LoomAppUI.ask("", title: L.chat.confirmDeleteMessages1(messages.count), ok: L.confirm.delete, option: option, checked: true, for: self.window) { [weak self] answer in
                    guard self != nil, answer.ok else { return }
                    delete(answer.checked ? .forEveryone : .forLocalPeer)
                }
            } else {
                LoomAppUI.ask(mustDeleteForEveryone ? L.chat.confirmDeleteForEveryone(messages.count) : L.chat.confirmDeleteMessages1(messages.count), title: L.chat.confirmActionUndonable, ok: L.confirm.delete, for: self.window) { [weak self] answer in
                    guard self != nil, answer.ok else { return }
                    delete(.forLocalPeer)
                }
            }
        }))
    }

    private func updateMainPhoto() {
        guard let item = pager.selectedItem, let index = pager.index(for: item),
              case let .photo(_, _, _, reference?, _, _, _, _, _) = item.entry else { return }
        _ = context.engine.accountData.updatePeerPhotoExisting(reference: reference).start()
        _ = pager.merge(with: (deleted: [index], inserted: [(0, item)], updated: []))
        pager.selectedIndex.set(0)
    }

    private func deletePhoto() {
        guard let item = pager.selectedItem, let index = pager.index(for: item) else { return }
        if pager.merge(with: (deleted: [index], inserted: [], updated: [])) { close() }
        pager.selectedIndex.set(index)
        if case let .photo(_, _, _, reference, _, _, _, _, _) = item.entry {
            _ = context.engine.accountData.removeAccountPhoto(reference: index == 0 ? nil : reference).start()
        }
    }

    public func showContextMenu(event: PlatformInputEvent, for view: PlatformHost) {
        var actions: [String: () -> Void] = [:]
        if let item = pager.selectedItem, item.entry.message?.adAttribute == nil {
            let context = self.context
            let window = self.window
            let protected = isItemProtected(item)
            let selectedText = pager.selectedText
            if !(item is MGalleryExternalVideoItem), !protected {
                actions["save"] = { [weak self] in self?.saveAs() }
            }
            if let text = selectedText, !protected {
                actions["copyText"] = { Platform.current.pasteboard.copy(text) }
                let translation = galleryTranslationAvailability(for: text, context: context)
                if translation.isAllowed {
                    actions["translateText"] = {
                        AppActions.perform(.galleryShowTranslate, context, (translation.language, appAppearance.languageCode, text, window))
                    }
                }
            }
            if contentInteractions != nil { actions["message"] = { [weak self] in self?.showMessage() } }
            if !protected { actions["copy"] = { [weak self] in self?.copy(nil) } }
            if let recognition = pager.recognition, selectedText == nil {
                if #available(macOS 10.15, *), recognition.canTranslate() {
                    actions[recognition.hasTranslation() ? "hideTranslation" : "showTranslation"] = { [weak recognition] in recognition?.toggleTranslate() }
                }
                if recognition.canLiftSubject, !protected {
                    let point = Platform.current.input.currentEvent?.locationInWindow
                    recognition.prewarmSubjectLifting()
                    actions["copySubject"] = { [weak recognition] in recognition?.copySubject(at: point) }
                    if let message = item.entry.message, let send = AppActions.perform(.galleryStickerSender, context, message) ?? nil {
                        actions["sendSticker"] = { [weak self, weak recognition] in
                            recognition?.sendSubjectAsSticker(at: point) { path in
                                self?.close()
                                send(path)
                            }
                        }
                    }
                }
            }
        }
        controls.showMenu("prepareContextMenu", facts: .list(actions.keys.map { .string($0) }), actions: actions, options: .init(event: event, anchor: view, betterInside: true))
    }

    private func isItemProtected(_ item: MGalleryItem) -> Bool {
        item.entry.isProtected(cachedData: cachedPeerData)
    }

    private func authorizeFileExport(for item: MGalleryItem?, action: @escaping () -> Void) {
        if let item, let file = item.entry.file {
            confirmLockdownFileExport(file, for: window) { [weak self] confirmed in
                if confirmed, self?.pager.selectedItem?.stableId == item.stableId { action() }
            }
        } else {
            action()
        }
    }

    public func saveAs(_ fast: Bool = false) {
        if let item = pager.selectedItem, item.entry.file != nil {
            guard !isItemProtected(item), item.entry.message?.adAttribute == nil else { return }
        }
        authorizeFileExport(for: pager.selectedItem) { [weak self] in self?.saveAuthorizedMedia(fast) }
    }

    private func saveAuthorizedMedia(_ fast: Bool) {
        guard let item = pager.selectedItem, item.entry.message?.adAttribute == nil else { return }
        if let file = item.entry.file, lockdownFileRule(file, scope: .extended) == .never { return }
        guard !(item is MGalleryExternalVideoItem), !isItemProtected(item) else { return }
        let isPhoto = item is MGalleryPhotoItem || item is MGalleryPeerPhotoItem
        let path = item.realStatus |> take(1) |> deliverOnMainQueue |> mapToSignal { [weak self] status -> Signal<String, NoError> in
            guard let self else { return .complete() }
            if case .Local = status { return item.path.get() |> take(1) }
            self.controls.notice(isPhoto ? "waitDownloadPhoto" : "waitDownloadVideo")
            return .complete()
        }
        operationDisposable.set((path |> deliverOnMainQueue).start(next: { [weak self] path in
            guard let self else { return }
            if let file = item.entry.file, lockdownFileRule(file, scope: .extended) == .never { return }
            if fast {
                let kind = item is MGalleryVideoItem ? "video" : (item is MGalleryGIFItem ? "gif" : "image")
                let dateFormatter = makeNewDateFormatter()
                dateFormatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
                func syntheticPhotoFile(_ resource: TelegramMediaResource) -> TelegramMediaFile {
                    TelegramMediaFile(fileId: MediaId(namespace: 0, id: arc4random64()), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/jpeg", size: nil, attributes: [.FileName(fileName: "photo_\(dateFormatter.string(from: Date())).jpeg")], alternativeRepresentations: [])
                }
                let file: TelegramMediaFile?
                if let video = item as? MGalleryVideoItem { file = video.media }
                else if let gif = item as? MGalleryGIFItem { file = gif.media }
                else if let photo = item as? MGalleryPhotoItem { file = photo.entry.file ?? syntheticPhotoFile(photo.media.representations.last!.resource) }
                else if let photo = item as? MGalleryPeerPhotoItem { file = syntheticPhotoFile(photo.media.representations.last!.resource) }
                else { file = nil }
                if let file {
                    let context = self.context
                    let reveal: () -> Void = { [weak self] in
                        showInFinder(file, account: context.account)
                        self?.close(false)
                    }
                    let window = self.window
                    _ = saveNotice(after: copyToDownloads(file, postbox: context.account.postbox, saveAnyway: true), success: showSaveModal(for: window, context: context, animation: LocalAnimatedSticker.success_saved, shouldBlur: false, kind: kind, onReveal: reveal, delay: 3.0), failure: {
                        LoomAppUI.toast(L.unscoped.unknownError, for: window)
                    }).start()
                    return
                }
            }
            FeatureFilePanelsHooks.savePanel(file: path.nsstring.deletingPathExtension, ext: path.nsstring.pathExtension, for: self.window)
        }))
    }

    public func showMessage() {
        let message = pager.selectedItem?.entry.message
        close()
        if let message { contentInteractions?.showMessage(message) }
    }

    public func showSharedMedia() {
        close()
        if let message = pager.selectedItem?.entry.message {
            AppActions.perform(.galleryOpenSharedMedia, context, message.id.peerId)
        }
    }

    public func openInfo(_ peerId: PeerId, _ toChat: Bool = false, _ messageId: MessageId? = nil, _ initialAction: ChatInitialAction? = nil) {
        close()
        LoomModals.closeAll()
        AppActions.perform(.galleryOpenInfo, context, (peerId, toChat, messageId, initialAction))
    }

    public func share(_ control: LoomPresentationHost) {
        guard viewer === self, let message = pager.selectedItem?.entry.message else { return }
        let generation = presentationGeneration
        let messages = pager.thumbsControl.items.compactMap { $0.entry.message }
        analyticsOrigin.restrict(messages: [message])
        let origin = analyticsOrigin.context
        if message.groupInfo != nil, !messages.isEmpty {
            func mediaFacts(_ message: Message) -> Value {
                let media = message.anyMedia ?? message.effectiveMedia.first
                return .record(["photo": .bool(media is TelegramMediaImage), "video": .bool(media?.isVideoFile == true),
                                "graphic": .bool(media?.isGraphicFile == true)])
            }
            let actions: [String: () -> Void] = [
                "shareItem": { [weak self] in
                    guard let self, viewer === self, self.presentationGeneration == generation else { return }
                    GalleryAppActions.showShareObserved(self.context, message, nil, self.window, analyticsContext: origin)
                },
                "shareAlbum": { [weak self] in
                    guard let self, viewer === self, self.presentationGeneration == generation else { return }
                    self.analyticsOrigin.restrict(messages: messages)
                    GalleryAppActions.showShareObserved(self.context, message, messages, self.window, analyticsContext: origin)
                },
            ]
            let facts = Value.record(["current": mediaFacts(message), "members": .list(messages.map(mediaFacts))])
            if let event = Platform.current.input.nativeEvent {
                controls.showMenu("prepareShareMenu", facts: facts, actions: actions, options: .init(event: event, anchor: control, betterInside: true))
            }
        } else {
            GalleryAppActions.showShareObserved(context, message, nil, window, analyticsContext: origin)
        }
    }

    @objc public func copy(_: Any? = nil) {
        if pager.selectedItem.map(isItemProtected) != true, pager.copySelectedText() { return }
        authorizeFileExport(for: pager.selectedItem) { [weak self] in self?.copyAuthorizedMedia() }
    }

    private func copyAuthorizedMedia() {
        guard let item = pager.selectedItem else { return }
        if let file = item.entry.file, lockdownFileRule(file, scope: .extended) == .never { return }
        if let message = item.entry.message, isItemProtected(item) {
            showProtectedCopyAlert(message, for: window)
        } else if !(item is MGalleryExternalVideoItem), item.entry.message?.containsSecretMedia != true {
            let isPhoto = item is MGalleryPhotoItem || item is MGalleryPeerPhotoItem
            let prepared = item.path.get() |> take(1) |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> map { path -> (URL?, CGImage?) in
                let source = (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) ?? path
                var name = source.nsstring.lastPathComponent
                if name.nsstring.pathExtension.isEmpty, !path.nsstring.pathExtension.isEmpty { name += "." + path.nsstring.pathExtension }
                let copy = item.entry.file.map { lockdownFileTemporaryCopy($0, path: path, fileName: name) }
                    ?? MediaBoxContent.temporaryCopy(path: path, fileName: name)
                let image = isPhoto ? copy.flatMap { isolatedCGImage(contentsOf: URL(fileURLWithPath: $0)) } : nil
                return (copy.map { URL(fileURLWithPath: $0) }, image)
            } |> deliverOnMainQueue
            operationDisposable.set(prepared.start(next: { url, image in
                if let file = item.entry.file, lockdownFileRule(file, scope: .extended) == .never { return }
                Platform.current.pasteboard.write(fileURLs: url.map { [$0] } ?? [], images: image.map { [PlatformImage($0)] } ?? [])
            }))
        } else if let item = item as? MGalleryExternalVideoItem {
            let pb = Platform.current.pasteboard
            pb.clearContents()
            pb.setString(item.content.url, forType: .string)
        }
    }

    private func interactionSourceAnchor(for stableId: AnyHashable, ignore ignoreStableId: AnyHashable? = nil, animateIn: Bool) -> InteractionContentAnchor? {
        if let firstStableId, let innerIndex = stableId.base as? Int {
            if let ignore = ignoreStableId?.base as? Int, ignore == innerIndex { return nil }
            guard let view = delegate?.contentInteractionView(for: firstStableId, animateIn: false), view.subviews.indices.contains(innerIndex) else { return nil }
            return InteractionContentAnchor(view: view.subviews[innerIndex])
        }
        return ignoreStableId != stableId ? delegate?.contentInteractionAnchor(for: stableId, animateIn: animateIn) : nil
    }

    fileprivate func show(ignoreStableId: AnyHashable? = nil) {
        pager.prepareForShow(direct: direct)
        presentationGeneration += 1
        viewer = self
        analyticsOrigin.restrict(messages: pager.selectedItem?.entry.message.map { [$0] } ?? [])
        analyticsOrigin.begin()
        let loaded = ready.get() |> take(1) |> timeout(5, queue: .mainQueue(), alternate: .single(false)) |> deliverOnMainQueue
        readyDispose.set(loaded.start(next: { [weak self] ready in
            guard let self, viewer === self else { return }
            guard ready, self.pager.canPresent, self.controlsController?.view.window === self.window,
                  self.chrome.height > 0, self.chrome.alpha > 0, self.backdrop.superlayer != nil else { return self.close() }
            if let startTime = self.contentInteractions?.timeCodeInitializer { (self.pager.selectedItem as? MGalleryVideoItem)?.startTime = startTime }
            self.updateCaptureExclusion()
            NotificationCenter.default.addObserver(self, selector: #selector(windowDidResignKey), name: Platform.current.application.notification(.windowDidResignKey), object: self.window)
            NotificationCenter.default.addObserver(self, selector: #selector(applicationDidBecomeActive), name: Platform.current.application.notification(.didBecomeActive), object: nil)
            self.context.window.resignFirstResponder()
            self.backdrop.removeAnimation(forKey: "opacity")
            self.backdrop.opacity = 0
            self.controls.animateIn()
            ContainedViewLayoutTransition.animated(duration: self.chrome.fade, curve: .easeOut).updateAlpha(layer: self.backdrop, alpha: 1)
            self.window.ignoresMouseEvents = false
            self.window.makeKeyAndOrderFront(nil)
            self.pager.animateIn(direct: self.direct) { [weak self] in self?.interactionSourceAnchor(for: $0, ignore: ignoreStableId, animateIn: false) }
        }))
    }

    private func finishFeedViewingSession() {
        guard let session = feedViewingSession else { return }
        feedViewingSession = nil
        let elapsedMs = (ProcessInfo.processInfo.systemUptime - session.started) * 1000
        session.onEnd(Int32(clamping: Int64(elapsedMs)))
    }

    public func close(_ animated: Bool = false) {
        finishFeedViewingSession()
        Analytics.shared.screens.hideStandalone(owner: self)
        disposable.dispose()
        readyDispose.set(nil)
        NotificationCenter.default.removeObserver(self)
        window.ignoresMouseEvents = true
        pager.prepareForClose()
        if let item = pager.selectedItem as? MGalleryVideoItem {
            endFullScreenPlayback(isFullscreen: item.isFullscreen, exit: item.toggleFullScreen, pause: item.pause)
            item.deactivateMediaControls()
        }
        if animated && !direct && window.isVisible && !pager.lockedTransition {
            let presentationGeneration = self.presentationGeneration
            ContainedViewLayoutTransition.animated(duration: chrome.fade, curve: .easeOut).updateAlpha(layer: backdrop, alpha: 0)
            controls.animateOut()
            pager.animateOut(to: { [weak self] stableId in
                self?.interactionSourceAnchor(for: stableId, animateIn: true)
            }, completion: { [weak self] interactive, stableId in
                guard let self, self.presentationGeneration == presentationGeneration, viewer === self else { return }
                if let stableId { self.delegate?.interactionControllerDidFinishAnimation(interactive: interactive, for: stableId) }
                self.removeCaptureExclusion()
                self.window.orderOut(nil)
                self.analyticsOrigin.end()
                viewer = nil
                playPipIfNeeded()
            }, addAccesoryOnCopiedView: { [weak self] stableId, view in
                if let stableId { self?.delegate?.addAccesoryOnCopiedView(for: stableId, view: view) }
            })
        } else {
            window.orderOut(nil)
            analyticsOrigin.end()
            removeCaptureExclusion()
            if viewer === self {
                viewer = nil
                playPipIfNeeded()
            }
        }
    }

    deinit { clean() }

    public func clean() {
        Analytics.shared.screens.hideStandalone(owner: self)
        analyticsOrigin.end()
        removeCaptureExclusion()
        [indexDisposable, disposable, operationDisposable, readyDispose, messagesActionDisposable].forEach { $0.dispose() }
        window.removeAllHandlers(for: self)
        contentInteractions?.remove_timeCodeInitializer()
    }

    private func updateCaptureExclusion() {
        analyticsOrigin.restrict(messages: pager.selectedItem?.entry.message.map { [$0] } ?? [])
        if viewer === self {
            Analytics.shared.screens.showStandalone(.mediaViewer, owner: self, context: analyticsOrigin.context)
        }
        if pager.selectedItem.map(isItemProtected) == true {
            if captureExclusionRemover == nil {
                captureExclusionRemover = GalleryHooks.shared.addCaptureExclusion(context, window, pager.view)
            } else {
                GalleryHooks.shared.reapplyCaptureExclusion(context, window)
            }
        } else {
            removeCaptureExclusion()
        }
    }

    private func removeCaptureExclusion() {
        captureExclusionRemover?()
        captureExclusionRemover = nil
    }
}

func endFullScreenPlayback(isFullscreen: Bool, exit: () -> Void, pause: () -> Void) {
    guard isFullscreen else { return }
    exit()
    pause()
}

public func closeGalleryViewer(_ animated: Bool) {
    viewer?.close(animated)
}

private func presentGalleryIfAllowed(context: any AccountContextProtocol, media: Media? = nil, stableId: ChatHistoryEntryId? = nil, delegate: InteractionContentViewProtocol? = nil, make: () -> GalleryViewer) -> GalleryViewer? {
    if let file = media as? TelegramMediaFile, lockdownFileRule(file, scope: .extended) != .allow {
        QuickLookPreview.current.show(context: context, with: file, stableId: stableId, delegate)
        return nil
    }
    guard viewer == nil else { return nil }
    let gallery = make()
    gallery.show()
    return gallery
}

public func showChatGallery(context: any AccountContextProtocol, message: Message, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: (any GalleryContentInteractions)? = nil, type: GalleryAppearType = .history, reversed: Bool = false, chatMode: ChatMode?, chatLocation: ChatLocation?, contextHolder: Atomic<ChatLocationContextHolder?> = Atomic(value: nil), cachedPeerData: CachedPeerData? = nil, analyticsContext: AnalyticsContext? = nil) {
    _ = presentGalleryIfAllowed(context: context, media: message.anyMedia ?? message.effectiveMedia.first, stableId: message.chatStableId, delegate: delegate) {
        GalleryViewer(context: context, message: message, delegate, contentInteractions, type: type, reversed: reversed, chatMode: chatMode, chatLocation: chatLocation, contextHolder: contextHolder, cachedPeerData: cachedPeerData, analyticsContext: analyticsContext)
    }
}

func showGalleryFromPip(item: MGalleryItem, gallery: GalleryViewer) {
    if viewer == nil { gallery.show(ignoreStableId: item.stableId) }
}

public func showPhotosGallery(context: any AccountContextProtocol, peerId: PeerId, firstStableId: AnyHashable, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: (any GalleryContentInteractions)? = nil) {
    _ = presentGalleryIfAllowed(context: context) {
        GalleryViewer(context: context, peerId: peerId, firstStableId: firstStableId, delegate, contentInteractions, chatMode: nil, chatLocation: nil)
    }
}

public func showInstantViewGallery(context: any AccountContextProtocol, medias: [GalleryInstantMedia], firstIndex: Int, firstStableId: AnyHashable? = nil, parent: Message? = nil, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: (any GalleryContentInteractions)? = nil) {
    _ = presentGalleryIfAllowed(context: context, media: medias.indices.contains(firstIndex) ? medias[firstIndex].media : nil, stableId: parent?.chatStableId, delegate: delegate) {
        GalleryViewer(context: context, instantMedias: medias, firstIndex: firstIndex, firstStableId: firstStableId, parent: parent, delegate, contentInteractions, chatMode: nil, chatLocation: nil)
    }
}

public func showGalleryMedia(context: any AccountContextProtocol, medias: [Media], parent: Message, firstIndex: Int, firstStableId: AnyHashable? = nil, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: (any GalleryContentInteractions)? = nil, onViewingEnd: ((Int32) -> Void)? = nil) {
    let gallery = presentGalleryIfAllowed(context: context, media: medias.indices.contains(firstIndex) ? medias[firstIndex] : nil, stableId: parent.chatStableId, delegate: delegate) {
        GalleryViewer(context: context, media: medias, firstIndex: firstIndex, firstStableId: firstStableId, parent: parent, delegate, contentInteractions)
    }
    if let gallery, let onViewingEnd {
        gallery.feedViewingSession = (firstIndex, ProcessInfo.processInfo.systemUptime, onViewingEnd)
    }
}
