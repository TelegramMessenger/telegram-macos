import CaptureExclusion
import PlatformServices
import Foundation
import LockdownDialogs
import SwiftSignalKit
import Colors
import TelegramCore
import TelegramMediaResources
import TelegramMedia
import InAppSettings
import InstantPageRendering
import OnDeviceSpeech
import TelegramTheme
import TelegramContext
import TelegramUtils
import ChatModeTypes
import ChatPermissions
import ChatHistoryModel
import LocalAnimations
import TelegramMediaImages
import InputDataUI; import LoomUI; import LoomGeometry

import FoundationUtils
import FeatureNavigation
import HiddenChats
import AppAnalytics
import Strings
import LoomTelegram
import LoomCore

public final class GalleryInteractions {
    public var dismiss: (PlatformInputEvent) -> KeyHandlerResult = { _ in .rejected }
    public var close: () -> Void = {}
    public var showContextMenu: (PlatformInputEvent, PlatformHost) -> Void = { _, _ in }
    var cachedPeerData: () -> EngineCachedPeerData? = { nil }
    public var invokeAd: (EnginePeer.Id, AdMessageAttribute) -> Void = { _, _ in }
    public var openLink: (String) -> Void = { _ in }
}
public private(set) var viewer: GalleryViewer?

private extension TelegramMediaFile {
    var galleryFacts: GalleryFileFacts {
        GalleryFileFacts(isVideo: isVideo, isAnimated: isAnimated, isGraphicFile: isGraphicFile, isVideoFile: isVideoFile)
    }
}

private func tagsForMessage(_ message: EngineRawMessage) -> EngineMessage.Tags? {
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

private func gallerySource(_ media: EngineRawMedia) -> GallerySource<EngineRawMedia> {
    switch media {
    case let invoice as TelegramMediaInvoice:
        guard let extended = invoice.extendedMedia else { return .other }
        if case let .full(media) = extended { return .paid(media) }
        return .paid(nil)
    case let action as TelegramMediaAction:
        switch action.action {
        case let .suggestedProfilePhoto(image), let .photoUpdated(image): return .service(photo: image)
        default: return .service(photo: nil)
        }
    case is TelegramMediaImage:
        return .photo(media)
    case let file as TelegramMediaFile:
        return .file(file, file.galleryFacts, isAllowed: lockdownFileRule(file, scope: .extended) == .allow)
    case let webpage as TelegramMediaWebpage:
        guard case let .Loaded(content) = webpage.content else { return .other }
        return .webpage(isPlayable: ExternalVideo.isPlayable(content), file: content.file,
                        isFileAllowed: content.file.map { lockdownFileRule($0, scope: .extended) == .allow } ?? true, image: content.image)
    default:
        return .other
    }
}

private func mediaForMessage(message: EngineRawMessage, engine: TelegramEngine) -> EngineRawMedia? {
    galleryMedia(in: message.effectiveMedia, source: gallerySource) { media in
        guard let file = media as? TelegramMediaFile else { return false }
        return FileManager.default.fileExists(atPath: engine.resources.resourceStoragePath(resource: EngineMediaResource(file.resource)))
    }
}

private func galleryAcceptsMessage(_ message: EngineRawMessage, engine: TelegramEngine) -> Bool {
    message.id.peerId.namespace == Namespaces.Peer.SecretChat
        || (!message.containsSecretMedia && mediaForMessage(message: message, engine: engine) != nil)
}

private func galleryMessageEntries(_ messages: [EngineRawMessage], context: any AccountContextProtocol) -> [ChatHistoryEntry] {
    let history = messages.map {
        EngineRawMessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: EngineRawMutableMessageHistoryEntryAttributes(authorIsContact: false))
    }
    return messageEntries(history, contentConfig: context.contentConfig).filter { entry in
        guard case let .MessageEntry(message, _, _, _, _, _, _) = entry else { return true }
        return galleryAcceptsMessage(message, engine: context.engine)
    }
}

private func gallerySingleEntry(_ message: EngineRawMessage) -> ChatHistoryEntry {
    .MessageEntry(message, EngineMessage.Index(message), false, .list, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings))
}

private func galleryMediaIsEligible(_ media: EngineRawMedia) -> Bool {
    media is TelegramMediaImage || (media as? TelegramMediaFile)?.galleryFacts.isEligible == true
}

private func expandRichMediaEntries(_ entries: [ChatHistoryEntry]) -> [ChatHistoryEntry] {
    entries.flatMap { entry -> [ChatHistoryEntry] in
        guard case let .MessageEntry(message, _, read, renderType, itemType, fwd, data) = entry, message.media.isEmpty, message.richText != nil else { return [entry] }
        let expanded = expandSharedMediaMessages([message], where: galleryMediaIsEligible)
        return expanded.count > 1 ? expanded.map { .MessageEntry($0, EngineMessage.Index($0), read, renderType, itemType, fwd, data) } : [entry]
    }
}

private enum GalleryMediaRoute {
    case message, playableWebpage, attachment, instantPage, instantPageContinuation

    func item(for media: EngineRawMedia, entry: GalleryEntry, context: any AccountContextProtocol, size: NSSize, cachedData: EngineCachedPeerData? = nil) -> MGalleryItem? {
        let item = makeItem(for: media, entry: entry, context: context, size: size, cachedData: cachedData)
        item?.cachedPeerData = cachedData
        return item
    }

    private func makeItem(for media: EngineRawMedia, entry: GalleryEntry, context: any AccountContextProtocol, size: NSSize, cachedData: EngineCachedPeerData?) -> MGalleryItem? {
        if media is TelegramMediaImage { return MGalleryPhotoItem(context, entry, size) }
        if let file = media as? TelegramMediaFile {
            if self == .message, file.isVideo, !file.isAnimated { return MGalleryVideoItem(context, entry, size, cachedData: cachedData) }
            if (self == .message || self == .playableWebpage), file.mimeType.hasPrefix("image/") { return MGalleryPhotoItem(context, entry, size) }
            if file.isVideo, file.isAnimated { return MGalleryGIFItem(context, entry, size) }
            let displaysVideo: Bool
            switch self {
            case .message, .playableWebpage: displaysVideo = file.isVideoFile
            case .attachment, .instantPageContinuation: displaysVideo = file.isVideo || file.isVideoFile
            case .instantPage: displaysVideo = file.isVideo
            }
            if displaysVideo { return MGalleryVideoItem(context, entry, size, cachedData: cachedData) }
            if self == .attachment, file.isGraphicFile { return MGalleryPhotoItem(context, entry, size) }
        }
        return nil
    }
}

private func itemFor(entry: ChatHistoryEntry, context: any AccountContextProtocol, pagerSize: NSSize, cachedData: EngineCachedPeerData? = nil) -> MGalleryItem {
    let galleryEntry = GalleryEntry.message(entry)
    if case let .MessageEntry(message, _, _, _, _, _, _) = entry {
        if let media = mediaForMessage(message: message, engine: context.engine),
           let item = GalleryMediaRoute.message.item(for: media, entry: galleryEntry, context: context, size: pagerSize, cachedData: cachedData) {
            return item
        }
        if let webpage = message.media.first as? TelegramMediaWebpage,
           case let .Loaded(content) = webpage.content, let file = content.file,
           let item = GalleryMediaRoute.playableWebpage.item(for: file, entry: galleryEntry, context: context, size: pagerSize, cachedData: cachedData) {
            return item
        }
    }
    return MGalleryItem(context, galleryEntry, pagerSize)
}

func galleryStickerPacks(_ references: [StickerPackReference]) -> [StickerPackPreviewSource]? {
    references.isEmpty ? nil : references.map(StickerPackPreviewSource.stickers)
}

func galleryQualityDownloads(_ reference: FileMediaReference, available: [Int]) -> [(quality: Int, file: TelegramMediaFile)] {
    let files = HLSQualitySet(baseFile: reference)?.qualityFiles ?? [:]
    return available.compactMap { quality in files[quality].map { (quality, $0.media) } }
}

fileprivate struct GalleryHistoryUpdate {
    var entries: [ChatHistoryEntry]
    var bounds: (earlierId: EngineMessage.Index?, laterId: EngineMessage.Index?)? = nil
    var anchor: EngineMessage.Index? = nil
    var window: (lower: EngineMessage.Index, upper: EngineMessage.Index)? = nil
    var pages: [AnyHashable]? = nil
    var transition: ([ChatHistoryEntry]) -> EntryChanges<MGalleryItem>
}

private final class GalleryHistoryState {
    let history = Atomic(value: GalleryHistory<ChatHistoryEntry, EngineMessage.Index>(
        index: { $0.index }, isContinuation: { $0.message.map { isExpandedSharedMediaMessageId($0.id) } ?? false }))
    let current = Atomic<[ChatHistoryEntry]>(value: [])
    let singlePages = Atomic<[AnyHashable]>(value: [])
    let currentIndex = Atomic<Int?>(value: nil)
    let selectedMessageIndex = Atomic<EngineMessage.Index?>(value: nil)
    let selectedStableId = Atomic<UInt32?>(value: nil)
    let restoringSelection = Atomic<Bool>(value: false)
    let pendingLoad = Atomic<(anchor: EngineMessage.Index, older: Bool)?>(value: nil)
}

fileprivate func galleryTransition(to: [ChatHistoryEntry], context: any AccountContextProtocol, pagerSize: NSSize, cachedData: EngineCachedPeerData? = nil) -> ([ChatHistoryEntry]) -> EntryChanges<MGalleryItem> {
    return { from in
        entryChanges(from, right: to, id: \.stableId) {
            itemFor(entry: $0, context: context, pagerSize: pagerSize, cachedData: cachedData)
        }
    }
}

public class GalleryViewer {
    public let window: StageWindow
    private var controls: GalleryControls!
    private var controlsController: LoomScreenHost?
    public let pager: GalleryPageController
    private let chrome: GalleryChrome
    private var direct: Bool { chrome.fields["direct"]?.isTruthy == true }
    private let ready = Promise<Bool>()
    private var presentationGeneration = 0
    fileprivate var feedViewingSession: (index: Int, started: TimeInterval, onEnd: (Int32) -> Void)?
    private let disposable = MetaDisposable()
    private let readyDispose = MetaDisposable()
    let isReached = ValuePromise(true)
    private weak var startPhoto: MGalleryItem?
    private var photos: (listed: [MGalleryItem], shown: [GalleryEntry], fallbackId: EngineMedia.Id?) = ([], [], nil)
    private var mainPhotos: [Int: AnyHashable] = [:], deletedPhotos: Set<AnyHashable> = []
    private var stickerRequest: (item: MGalleryItem, task: MetaDisposable)?
    private let operationDisposable = MetaDisposable()
    private let saveDisposable = MetaDisposable()
    public private(set) weak var delegate: InteractionContentViewProtocol?
    private let context: any AccountContextProtocol
    private let analyticsOrigin: GalleryAnalyticsContext
    public var accountId: AccountRecordId { context.account.id }
    private let indexDisposable = MetaDisposable()
    public let interactions = GalleryInteractions()
    public let contentInteractions: (any GalleryContentInteractions)?
    public var cachedPeerData: EngineCachedPeerData?
    private var captureToken: CaptureExclusionManager.Token?
    fileprivate var firstStableId: AnyHashable? = nil
    public let type: GalleryAppearType
    public let chatMode: ChatMode?
    public let chatLocation: ChatLocation?
    private var liveTranslate: ChatLiveTranslateContext?
    private init(context: any AccountContextProtocol, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: (any GalleryContentInteractions)? = nil, type: GalleryAppearType, reversed: Bool = false, chatMode: ChatMode?, chatLocation: ChatLocation?, cachedPeerData: EngineCachedPeerData? = nil, analyticsContext: AnalyticsContext? = nil, analyticsMessages: [EngineRawMessage] = []) {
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
        let bounds = NSRect(origin: .zero, size: screen?.frame.size ?? context.hostWindow.contentHost?.bounds.size ?? .zero)
        self.window = Hosts.current.galleryWindow(bounds, title: L.voiceOver.galleryTitle, on: screen)
        LoomModals.darkStages.add(window)
        chrome = GalleryChrome(size: bounds.size, scale: screen?.backingScaleFactor ?? 1)
        var topInset: CGFloat = 0
        if #available(macOS 12.0, *) { topInset = screen?.safeAreaInsets.top ?? 0 }
        self.pager = GalleryPageController(frame: bounds, contentInset: PlatformEdgeInsets(top: topInset, left: 0, bottom: chrome.bottom, right: 0), interactions: interactions, window: window, reversed: reversed)

        interactions.close = { [weak self] in
            guard let pager = self?.pager else { return }
            if pager.isFullScreen { pager.toggleFullScreen(); return }
            self?.close(true)
        }
        interactions.dismiss = { [weak self] _ in self?.interactions.close(); return .invoked }
        interactions.showContextMenu = { [weak self] event, view in self?.showContextMenu(event: event, for: view) }
        interactions.cachedPeerData = { [weak self] in self?.cachedPeerData }
        interactions.invokeAd = { [weak self] _, adAttribute in
            guard let self else { return }
            self.close()
            LoomModals.closeAll(in: self.window)
            context.openLink(adAttribute.url) { [weak self] in self?.openInfo($0, $1, $2, $3) }
            context.engine.messages.markAdAction(opaqueId: adAttribute.opaqueId, media: true, fullscreen: true)
        }
        interactions.openLink = { [weak self] url in
            guard let self else { return }
            context.openLink(url, from: self.window, confirm: true, completed: { [weak self] in if $0 { self?.close() } }) { self.openInfo($0, $1, $2, $3) }
        }
        window.setGalleryKeyHandler(interactions.dismiss, with: self, for: .Escape)
        window.closeInterceptor = { [weak self] in self?.interactions.close(); return true }
        let pagerKeys: [(KeyboardKey, PlatformModifierFlags?, (GalleryPageController) -> () -> Void)] = [
            (.RightArrow, nil, GalleryPageController.next),
            (.LeftArrow, nil, GalleryPageController.prev),
            (.Space, nil, { pager in { pager.selectedItem?.togglePlayerOrPause() } }),
            (.F, nil, GalleryPageController.toggleFullScreen),
            (.Minus, nil, GalleryPageController.zoomOut),
            (.Equal, nil, GalleryPageController.zoomIn),
            (.R, .command, GalleryPageController.rotateLeft),
        ]
        for (key, modifiers, action) in pagerKeys {
            window.setGalleryKeyHandler({ [weak self] event in
                guard let self, !((key == .Minus || key == .Equal) && event.modifiers.contains([.command, .option])) else { return .rejected }
                if key == .Space, !(self.pager.selectedItem is MGalleryVideoItem) { return self.interactions.dismiss(event) }
                if event.isARepeat && (key == .Space || key == .F) { return .invoked }
                action(self.pager)(); return .invoked
            }, with: self, for: key, modifierFlags: modifiers)
        }
        window.setGalleryKeyHandler({ [weak self] _ in self?.saveAs(); return .invoked }, with: self, for: .S, priority: .high, modifierFlags: [.command])
        window.copyhandler = { [weak self] in self?.copy(nil) }

        self.controls = GalleryControls(viewer: self, context: context, chrome: chrome)
        let controller = (context as? LoomUIContextProviding).flatMap {
            LoomScreens.make(.bundled(id: "gallery.controls", bundle: .module), environment: $0.loomUI, account: context, images: controls.avatars) as? LoomScreenController
        }
        self.controlsController = controller
        controller?.onEvent = { [weak pager] name, args in
            if name == "captionBar" { [pager?.captionPanel?.view, pager?.navigation?.loomView].forEach { _ = $0?.handle("controlsChanged", args) } }
        }
        controller?.loadViewIfNeeded(NSMakeRect(0, 0, window.frame.width, chrome.height))
        if let controller { controls.attach(controller) }
        pager.controlsDocument = controller?.loomView
        (controller?.view as? LoomHostView)?.isEventLess = true

        chrome.install(in: pager.view)
        self.window.contentHost?.attachSlot(self.pager.view, below: nil)
        pager.controlsView = controlsController?.view
        pager.controlsView.map { window.contentHost?.attachSlot($0, below: nil) }
        layoutForWindow()
    }

    func layoutForWindow() {
        guard let content = window.contentHost else { return }
        pager.view.frame = content.bounds
        pager.navigation?.view.frame = content.bounds
        pager.controlsView?.frame = content.measuredFromBottom(CGRect(x: 0, y: 0, width: content.bounds.width, height: chrome.height))
        pager.layoutSelectedPage()
    }

    private var keyObservers: [NSObjectProtocol] = []

    public func windowDidResignKey() {
        if Platform.current.application.isActive, !window.isPutAway, Self.keyOwner(for: window) === window { window.makeKeyAndOrderFront(self) }
    }

    func observeKeyWindow() {
        keyObservers = [
            NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.windowDidResize), object: window, queue: nil) { [weak self] _ in self?.layoutForWindow() },
            NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.windowDidResignKey), object: window, queue: nil) { [weak self] _ in self?.windowDidResignKey() },
            NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.didBecomeActive), object: nil, queue: nil) { [weak self] _ in
                if let self, !self.window.isPutAway { Self.keyOwner(for: self.window).makeKeyAndOrderFront(self) }
            }]
    }

    static func keyOwner(for window: LoomHostWindow) -> LoomHostWindow {
        Platform.current.application.competingWindow(excluding: window) as? LoomHostWindow ?? window
    }

    fileprivate convenience init(context: any AccountContextProtocol, peerId: EnginePeer.Id, firstStableId: AnyHashable, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: (any GalleryContentInteractions)? = nil) {
        self.init(context: context, delegate, contentInteractions, type: .profile(peerId), chatMode: nil, chatLocation: nil)
        let pagerSize = pager.contentFrame.size
        let pages = peerPhotosGalleryEntries(context: context, peerId: peerId, firstStableId: firstStableId) |> map { entries, selected, fallback in
            (entries.map { entry -> MGalleryItem in
                entry.photo!.videoRepresentations.isEmpty ? MGalleryPeerPhotoItem(context, entry, pagerSize) : MGalleryGIFItem(context, entry, pagerSize)
            }, selected, fallback?.imageId)
        } |> deliverOnMainQueue
        disposable.set(pages.start(next: { [weak self] in self?.showPhotos($0, selected: $1, fallbackId: $2) }))
        observeMediaSelection()
    }

    func showPhotos(_ pages: [MGalleryItem], selected: Int, fallbackId: EngineMedia.Id? = nil) {
        let shown = pager.selectedItem.flatMap { $0 === startPhoto ? nil : ($0.stableId, pager.currentIndex) } ?? (pages[selected].stableId, selected)
        photos.listed = pages
        photos.fallbackId = fallbackId
        _ = arrangePhotos { [weak self] in self?.controls.update(self?.pager.selectedItem) }
        let index = galleryPageIndex(showing: shown, in: pager.items.map(\.stableId)) ?? selected
        pager.selectedIndex.set(index)
        pager.set(index: index, animated: false)
        startPhoto = startPhoto ?? pager.selectedItem
        ready.set(.single(true))
    }

    private func arrangePhotos(_ done: (() -> Void)? = nil) -> Bool {
        let front = Dictionary(mainPhotos.map { ($0.value, -$0.key) }, uniquingKeysWith: min)
        let places = photos.listed.enumerated().map { (place: front[$0.element.stableId] ?? $0.offset, page: $0.element) }
        let pages = places.filter { !deletedPhotos.contains($0.page.stableId) }.sorted { $0.place < $1.place }.map(\.page)
        let known = Dictionary(pages.map { ($0.stableId, $0) }, uniquingKeysWith: { first, _ in first })
        let entries = pages.map(\.entry)
        let changes = entryChanges(photos.shown, right: entries, id: \.stableId) { known[$0.stableId]! }
        photos.shown = entries
        for page in pager.items + pages {
            page.isPublicPhotoDeleted = page.entry.publicPhoto.map { deletedPhotos.contains($0.imageId) } ?? false
        }
        return pager.merge(with: changes, afterTransaction: done)
    }

    fileprivate convenience init(context: any AccountContextProtocol, instantMedias: [GalleryInstantMedia], firstIndex: Int, firstStableId: AnyHashable? = nil, parent: EngineRawMessage? = nil, cachedPeerData: EngineCachedPeerData?, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: (any GalleryContentInteractions)? = nil) {
        self.init(context: context, delegate, contentInteractions, type: .history, chatMode: nil, chatLocation: nil, cachedPeerData: cachedPeerData)
        self.firstStableId = firstStableId
        let size = pager.contentFrame.size
        loadInitialMedia(at: firstIndex, of: instantMedias) { media in
            GalleryMediaRoute.instantPage.item(for: media.media, entry: .instantMedia(media, parent), context: context, size: size, cachedData: cachedPeerData)
        }
        observeMediaSelection()
    }

    convenience init(context: any AccountContextProtocol, media: [EngineRawMedia], firstIndex: Int, parent: EngineRawMessage, cachedPeerData: EngineCachedPeerData?, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: (any GalleryContentInteractions)? = nil) {
        self.init(context: context, delegate, contentInteractions, type: .history, chatMode: nil, chatLocation: nil, cachedPeerData: cachedPeerData)
        let size = pager.contentFrame.size
        loadInitialMedia(at: firstIndex, of: Array(media.enumerated())) { index, media in
            GalleryMediaRoute.attachment.item(for: media, entry: .media(media, index, parent), context: context, size: size, cachedData: cachedPeerData)
        }
        observeMediaSelection(finishesFeedSession: true)
    }

    private func loadInitialMedia<Source>(at index: Int, of sources: [Source], item: @escaping (Source) -> MGalleryItem?) {
        ready.set(.single(true) |> map { [weak self] _ in
            guard let self else { return false }
            let opening = galleryOpening(at: index, of: sources, page: item)
            _ = self.pager.merge(with: (deleted: [], inserted: opening.pages, updated: []))
            self.pager.set(index: opening.selected, animated: false)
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

    fileprivate convenience init(context: any AccountContextProtocol, message: EngineRawMessage, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: (any GalleryContentInteractions)? = nil, type: GalleryAppearType = .history, reversed: Bool = false, chatMode: ChatMode?, chatLocation: ChatLocation?, contextHolder: Atomic<ChatLocationContextHolder?> = Atomic(value: nil), cachedPeerData: EngineCachedPeerData? = nil, analyticsContext: AnalyticsContext? = nil) {
        self.init(context: context, delegate, contentInteractions, type: type, reversed: reversed, chatMode: chatMode, chatLocation: chatLocation, cachedPeerData: cachedPeerData, analyticsContext: analyticsContext, analyticsMessages: [message])

        let chatMode = self.chatMode
        let chatLocation = self.chatLocation
        let state = GalleryHistoryState()
        let request = Promise<EngineMessage.Index>()
        let pagerSize = pager.contentFrame.size
        let opensWithoutHistory = HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(message.id.peerId)
        self.liveTranslate = .init(peerId: message.id.peerId, context: context, visibleHistory: opensWithoutHistory ? .single([]) : nil)

        let translate: Signal<ChatLiveTranslateContext.State?, NoError> = liveTranslate.map { $0.state |> map(Optional.init) } ?? .single(nil)
        let loadMore: (Bool) -> Void = { atStart in
            guard let edge = state.history.with({ $0.edge(atStart: atStart, reversed: reversed) }) else { return }
            _ = state.pendingLoad.swap((edge, atStart != reversed))
            request.set(.single(edge))
        }

        let updatesSignal = combineLatest(request.get() |> distinctUntilChanged, translate |> distinctUntilChanged) |> mapToSignal { index, translate in
            Self.historyUpdateSignal(context: context, message: message, type: type, chatMode: chatMode, chatLocation: chatLocation, contextHolder: contextHolder, pagerSize: pagerSize, index: index, translate: translate, singlePages: state.singlePages, cachedPeerData: cachedPeerData)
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
                _ = state.selectedMessageIndex.swap(entry.message.flatMap { EngineMessage.Index($0) })
                _ = state.selectedStableId.swap(entry.message?.stableId)
            }
            self.updateCaptureExclusion()
            self.controls.update(self.pager.selectedItem)
            if let message = entry.message, message.containsSecretMedia {
                _ = (context.engine.messages.markMessageContentAsConsumedInteractively(messageId: message.id) |> delay(0.5, queue: Queue.concurrentDefaultQueue())).start()
            }
            if !isRestoring, let pagerIndex = state.currentIndex.with({ $0 }) {
                if let atStart = galleryLoadsAtStart(from: pagerIndex, to: selectedIndex, count: entries.count) { loadMore(atStart) }
            }
            _ = state.currentIndex.swap(selectedIndex)
        }))
        let start = { request.set(.single(EngineMessage.Index(message))) }
        if case .directory = type, message.peers[message.id.peerId] is TelegramUser, galleryAcceptsMessage(message, engine: context.engine) {
            let entries = galleryMessageEntries([message], context: context)
            let seed = GalleryHistoryUpdate(entries: entries, transition: galleryTransition(to: entries, context: context, pagerSize: pagerSize, cachedData: cachedPeerData))
            applyHistoryUpdate(seed, message: message, context: context, pagerSize: pagerSize, reversed: reversed, state: state, loadMore: loadMore)
            pager.afterOpening = start
        } else {
            start()
        }
    }

    private static func historyUpdateSignal(
        context: any AccountContextProtocol, message: EngineRawMessage, type: GalleryAppearType,
        chatMode: ChatMode?, chatLocation: ChatLocation?,
        contextHolder: Atomic<ChatLocationContextHolder?>, pagerSize: NSSize,
        index: EngineMessage.Index, translate: ChatLiveTranslateContext.State?, singlePages: Atomic<[AnyHashable]>,
        cachedPeerData: EngineCachedPeerData?
    ) -> Signal<GalleryHistoryUpdate, NoError> {
        let tags: EngineHistoryViewInputTag?
        if case let .directory(filter) = type { tags = .tag(filter) } else { tags = tagsForMessage(message).map(EngineHistoryViewInputTag.tag) }
        let resolvedType: GalleryAppearType = tags == nil ? .alone : type
        let mode = chatMode ?? .history
        let resolvedLocation = chatLocation ?? .peer(message.id.peerId)
        let peerLocation = EngineChatLocationInput.peer(peerId: message.id.peerId, threadId: nil)
        func locationWithinPeer() -> EngineChatLocationInput {
            guard resolvedLocation.threadId != nil, resolvedLocation.peerId == message.id.peerId else { return peerLocation }
            return context.chatLocationInput(for: resolvedLocation, contextHolder: contextHolder)
        }
        func history(at location: EngineChatLocationInput, tag: EngineHistoryViewInputTag?) -> Signal<EngineRawMessageHistoryView, NoError> {
            context.engine.messages.history(location: location, anchor: .id(index.id), count: 50, tag: tag, ignoreRelatedChats: false, orderStatistics: [.tag(.photoOrVideo), .tag(.photo), .tag(.video)].contains(tag) ? [.combinedLocation] : [], additionalData: []) |> map(\.view)
        }
        let historyViewSignal: Signal<EngineRawMessageHistoryView, NoError>
        switch mode {
        case .history, .preview:
            historyViewSignal = history(at: locationWithinPeer(), tag: tags)
        case .thread:
            var location = peerLocation
            if case let .thread(data) = resolvedLocation, data.effectiveTopId != message.id {
                location = context.chatLocationInput(for: resolvedLocation, contextHolder: contextHolder)
            }
            historyViewSignal = history(at: location, tag: tags)
        case .pinned:
            historyViewSignal = history(at: locationWithinPeer(), tag: .tag(.pinned))
        case .scheduled:
            historyViewSignal = context.engine.messages.history(location: locationWithinPeer(), anchor: .scheduled, count: 50) |> map(\.view)
        case let .customChatContents(contents):
            historyViewSignal = contents.historyView |> map {
                EngineRawMessageHistoryView(tag: nil, namespaces: .all, entries: $0.0.entries, holeEarlier: false, holeLater: false, isLoading: false)
            }
        case .customLink:
            historyViewSignal = .complete()
        }
        switch resolvedType {
        case .alone:
            let messageSignal: Signal<EngineRawMessage?, NoError> = (mode.customChatContents?.kind.isAIAssistant == true || message.adAttribute != nil)
                ? .single(message)
                : context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: message.id)) |> map { $0?._asMessage() }
            return messageSignal |> map { message -> GalleryHistoryUpdate in
                let entries = message.map { expandRichMediaEntries([gallerySingleEntry($0)]) } ?? []
                var pages = entries.map { itemFor(entry: $0, context: context, pagerSize: pagerSize, cachedData: cachedPeerData) }
                if entries.count == 1, let message, let webpage = message.anyMedia as? TelegramMediaWebpage {
                    let medias = instantPageMedias(for: webpage).dropFirst().map { GalleryInstantMedia(index: $0.index, media: $0.media, webpage: $0.webpage) }
                    pages += zip(medias, galleryPictureIDs(medias.map(\.media.id))).compactMap { media, id in
                        var media = media
                        media.pageId = id
                        return GalleryMediaRoute.instantPageContinuation.item(for: media.media, entry: .instantMedia(media, message), context: context, size: pagerSize, cachedData: cachedPeerData)
                    }
                }
                let ids = pages.map(\.stableId)
                return GalleryHistoryUpdate(entries: entries, pages: entries.count == 1 ? ids : nil, transition: { _ in
                    let changes = galleryPageChanges(from: singlePages.swap(ids), to: pages, id: \.stableId)
                    return (changes.deleted, changes.inserted, [])
                })
            } |> deliverOnMainQueue
        case .history, .directory:
            return historyViewSignal |> mapToSignal { view in
                let filtered = messageEntries(view.entries, translate: translate, contentConfig: context.contentConfig).filter { entry in
                    guard case let .MessageEntry(message, _, _, _, _, _, _) = entry else { return true }
                    guard galleryAcceptsMessage(message, engine: context.engine) else { return false }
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
                let window: (lower: EngineMessage.Index, upper: EngineMessage.Index)? = view.entries.first.flatMap { first in
                    view.entries.last.map { last in
                        (view.earlierId == nil ? EngineMessage.Index.absoluteLowerBound() : first.index, view.laterId == nil ? EngineMessage.Index.absoluteUpperBound() : last.index)
                    }
                }
                return .single(GalleryHistoryUpdate(entries: entries, bounds: (view.earlierId, view.laterId), anchor: index, window: window, transition: galleryTransition(to: entries, context: context, pagerSize: pagerSize, cachedData: cachedPeerData)))
            }
        case .recentDownloaded:
            return context.engine.downloadedGalleryMessages() |> map { messages in
                let entries = galleryMessageEntries(messages, context: context)
                return GalleryHistoryUpdate(entries: entries, transition: galleryTransition(to: entries, context: context, pagerSize: pagerSize))
            }
        case .secret:
            return context.engine.messages.trackMessage(id: index.id) |> mapToSignal { message in
                let entries = message.map { $0._asMessage() }.flatMap { !($0.anyMedia is TelegramMediaExpiredContent) ? [gallerySingleEntry($0)] : nil } ?? []
                return .single(GalleryHistoryUpdate(entries: entries, transition: galleryTransition(to: entries, context: context, pagerSize: pagerSize, cachedData: cachedPeerData)))
            }
        case .profile:
            return .complete()
        case let .messages(messages):
            let entries = expandRichMediaEntries(galleryMessageEntries(messages, context: context))
            return .single(GalleryHistoryUpdate(entries: entries, transition: galleryTransition(to: entries, context: context, pagerSize: pagerSize, cachedData: cachedPeerData)))
        }
    }
    private func applyHistoryUpdate(
        _ update: GalleryHistoryUpdate, message: EngineRawMessage, context: any AccountContextProtocol,
        pagerSize: NSSize, reversed: Bool, state: GalleryHistoryState, loadMore: @escaping (Bool) -> Void
    ) {
        let previous = state.history.with(\.entries)
        let history = state.history.modify { history in
            var history = history
            if let bounds = update.bounds {
                history.merge(update.entries, edges: (bounds.earlierId, bounds.laterId), window: update.window)
            } else {
                history.replace(with: update.entries)
            }
            return history
        }
        let entries = history.entries
        let transition = update.bounds == nil ? update.transition(previous) : galleryTransition(to: entries, context: context, pagerSize: pagerSize, cachedData: cachedPeerData)(previous)
        let new = reversed ? entries.reversed() : entries
        _ = state.current.swap(new)
        pager.thumbsControl.ends = [true, false].map { atStart in
            let side = (atStart ? new : new.reversed()).enumerated().first { $0.element.location != nil }
            guard history.edge(atStart: atStart, reversed: reversed) != nil, let side, let place = side.element.location else { return .null }
            return .record(["skipped": .int(side.offset), "index": .int(place.index), "count": .int(place.count), "newer": .bool(atStart == reversed)])
        }
        let selectedMessage = state.selectedMessageIndex.with { $0 }
        if let pending = state.pendingLoad.with({ $0 }), let anchor = update.anchor, pending.anchor == anchor {
            _ = state.pendingLoad.swap(nil)
            if transition.inserted.isEmpty {
                DispatchQueue.main.async { loadMore(pending.older != reversed) }
            }
        }
        let selectedStable = state.selectedStableId.with { $0 }
        let (nextIndex, keep) = gallerySelection(
            in: new, shown: (selectedStable ?? message.stableId, selectedMessage ?? EngineMessage.Index(message)), wasSelected: selectedStable != nil,
            current: state.currentIndex.with { $0 }, reversed: reversed, id: { $0.message?.stableId }, index: { $0.index }
        )
        if keep, let resolvedIndex = nextIndex, resolvedIndex < new.count {
            _ = state.selectedMessageIndex.swap(new[resolvedIndex].message.flatMap { EngineMessage.Index($0) })
            _ = state.selectedStableId.swap(new[resolvedIndex].message?.stableId)
        }
        let shown = pager.selectedItem.map { (id: $0.stableId, index: pager.currentIndex) }
        _ = state.restoringSelection.swap(true)
        if pager.merge(with: transition) {
            close()
        } else if let newIndex = update.pages.flatMap({ galleryPageIndex(showing: shown, in: reversed ? $0.reversed() : $0) }) ?? nextIndex {
            pager.selectedIndex.set(newIndex)
            pager.set(index: newIndex, animated: false)
        }
        _ = state.restoringSelection.swap(false)
        ready.set(.single(true))
    }
    private func reportPhotoAction(_ item: MGalleryItem?) -> (() -> Void)? {
        guard case let .profile(peerId) = type, peerId != context.peerId, peerId != servicePeerId,
              case let .photo(_, _, photo, _, peer, _, _, _, _)? = item?.entry, !photo.representations.contains(where: \.isPersonal),
              let photoId = peer.largeProfileImage?.profilePhotoId, photoId == photo.representations.last?.profilePhotoId ?? photo.imageId.id,
              !peer.groupAccess.canEditGroupInfo else { return nil }
        return { [context, weak self] in AppActions.perform(.featureReportPhoto, context, (peerId, photoId, { self?.window })) }
    }

    private func attachedStickersAction(_ item: MGalleryItem?) -> (() -> Void)? {
        guard let item, item.entry.message?.adAttribute == nil else { return nil }
        let reference: AnyMediaReference
        if let image = (item as? MGalleryPhotoItem)?.media ?? item.entry.photo, image.flags.contains(.hasStickers) {
            reference = item.entry.reference(for: image).abstract
        } else if let file = item.entry.file, file.hasLinkedStickers {
            reference = item.entry.reference(for: file).abstract
        } else {
            return nil
        }
        return { [weak self, weak item] in
            guard let self, let item, self.pager.selectedItem === item, self.stickerRequest?.item !== item else { return }
            self.stickerRequest?.task.dispose()
            let request = MetaDisposable()
            self.stickerRequest = (item, request)
            let packs = self.context.engine.stickers.stickerPacksAttachedToMedia(media: reference)
            request.set((packs |> deliverOnMainQueue).start(next: { [weak self, weak request] references in
                guard let self, let request, self.stickerRequest?.task === request else { return }
                self.stickerRequest = nil
                guard self.pager.selectedItem === item, let sources = galleryStickerPacks(references) else { return }
                self.context.showStickerPacks(sources, in: self.window)
            }))
        }
    }

    private func albumFacts(current: EngineRawMessage, members: [EngineRawMessage]) -> Value {
        func mediaFacts(_ message: EngineRawMessage) -> Value {
            let media = message.anyMedia ?? message.effectiveMedia.first
            return .record(["photo": .bool(media is TelegramMediaImage), "video": .bool(media?.isVideoFile == true),
                            "graphic": .bool(media?.isGraphicFile == true)])
        }
        return .record(["current": mediaFacts(current), "members": .list(members.map(mediaFacts))])
    }

    private func showControlsPopoverReady(_ control: LoomPresentationHost, event: PlatformInputEvent, savedGifs: [RecentMediaItem]) {
        let context = self.context
        let selected = pager.selectedItem
        let message = selected?.entry.message
        let isProtected = selected.map(isItemProtected) == true
        var facts: [String: Value] = ["protected": .bool(isProtected)]
        var actions: [String: () -> Void] = [
            "save": { [weak self] in self?.saveAs() },
            "copy": { [weak self] in self?.copy(nil) },
            "message": { [weak self] in self?.showMessage() },
            "gallery": { [weak self] in self?.showSharedMedia() },
            "mainPhoto": { [weak self] in self?.updateMainPhoto(selected) },
            "deleteProfile": { [weak self] in self?.deletePhoto(selected) },
        ]

        actions["attachedStickers"] = attachedStickersAction(selected)
        facts["attachedStickers"] = .bool(actions["attachedStickers"] != nil)
        actions["report"] = reportPhotoAction(selected)
        facts["report"] = .bool(actions["report"] != nil)

        if !isProtected, let video = selected as? MGalleryVideoItem, let message, let quality = video.videoQualityState() {
            var downloads: [Value] = []
            func addDownload(_ file: TelegramMediaFile, height: Int?) {
                guard let size = file.size else { return }
                let id = "download:\(downloads.count)"
                downloads.append(.record(["id": .string(id), "height": height.map(Value.int) ?? .null, "size": .string(String.prettySized(with: size))]))
                actions[id] = { [weak self] in self?.downloadVideo(file, message: message) }
            }
            if context.isPremium { addDownload(video.media, height: nil) }
            for (value, file) in galleryQualityDownloads(video.entry.reference(for: video.media), available: quality.available) {
                addDownload(file, height: roundToStandardQuality(size: value))
            }
            facts["downloads"] = .list(downloads)
        }

        let mode = message?.isScheduledMessage == true ? ChatMode.scheduled : (chatMode ?? .history)
        let location = chatLocation ?? .peer(message?.id.peerId ?? context.peerId)
        if let item = selected as? MGalleryGIFItem, mode == .history, item.media.isAnimated, item.media.isVideo {
            let file = item.media
            let reference = item.entry.reference(for: file)
            let saved = savedGifs.contains { $0.media.fileId == file.fileId }
            facts["savedGif"] = .bool(saved)
            actions["changeGif"] = { [weak self, weak control] in
                if saved {
                    _ = context.engine.stickers.removeSavedGif(id: file.fileId).start()
                    if control?.hostWindow != nil {
                        self?.controls.notice("gifRemoved")
                    }
                    return
                }
                guard let window = control?.hostWindow else { return }
                let limits = context.premiumLimits
                if limits.saveGif(reference, engine: context.engine, count: savedGifs.count, isPremium: context.isPremium) {
                    LoomAppUI.toast(L.chat.contextFavoriteGifsLimitInfo("\(limits.value(.savedGifs, premium: true))"), title: L.chat.contextFavoriteGifsLimitTitle, for: window, callback: { _ in
                        AppActions.perform(.featureShowPremiumLimit, context, (.savedGifs, nil))
                        self?.close()
                    })
                } else {
                    self?.controls.notice("gifAdded")
                }
            }
        }

        if contentInteractions != nil, mode.customChatContents == nil, let message, let selected {
            facts["showMessage"] = .bool(type == .history)
            if type == .history, mode == .history, message.id.peerId != repliesPeerId {
                facts["showGallery"] = .bool(location.threadId == nil)
                if message.anyMedia is TelegramMediaImage && message.peers[message.id.peerId]?.canSendMessage(media: message.media.first) == true && context.openPage((any ChatPane).self) != nil {
                    facts["sendHere"] = .bool(true)
                    actions["sendHere"] = { [weak self] in
                        self?.close(false)
                        let copy = selected.path.get() |> take(1) |> deliverOn(resourcesQueue) |> map { path in
                            EngineMediaBoxContent.temporaryCopy(path: path, fileName: (path as NSString).lastPathComponent)
                        }
                        _ = (copy |> deliverOnMainQueue).start(next: { file in
                            guard let file, let chat = context.openPage((any ChatPane).self)?.openChat else { return }
                            LoomScreens.present("media.preview_sender", context: context, state: ["openEditor": true], native: ["urls": [URL(fileURLWithPath: file)], "interaction": chat])
                        })
                    }
                }
            }
            if canDeleteMessage(message, account: context.account, chatLocation: location, mode: mode),
               !selected.entry.paidMedia, !isRichSharedMediaItem(message) {
                let messages = pager.thumbsControl.items.compactMap { $0.entry.message }
                facts["delete"] = albumFacts(current: message, members: messages)
                actions["deleteMessage"] = { [weak self] in self?.deleteMessages([message]) }
                actions["deleteAlbum"] = { [weak self] in self?.deleteMessages(messages) }
            }
        }

        if case let .profile(peerId) = type, peerId == context.peerId {
            facts["ownProfile"] = .bool(true)
            facts["setMain"] = .bool(pager.currentIndex != 0)
        }
        controls.showMenu("prepareMoreMenu", facts: .record(facts), actions: actions, options: .init(event: event, anchor: control, betterInside: true))
    }

    func downloadVideo(_ file: TelegramMediaFile, message: EngineRawMessage) {
        downloadToShow(file, from: message, context: context, in: { [weak self] in self?.window }) { [weak self] window, isLocal, show in
            LoomAppUI.toast(isLocal ? L.gallery.contextAlertDownloaded : L.gallery.contextAlertDownloading, for: window, callback: { _ in
                self?.close()
                show()
            })
        }
    }

    public func showControlsPopover(_ control: LoomPresentationHost) {
        guard let window = control.hostWindow else { return }
        let point = control.convert(CGPoint(x: control.bounds.midX, y: control.bounds.midY), to: nil)
        guard let event = Platform.current.input.pointerEvent(.mouseUp, at: point, in: window) else { return }
        _ = (GalleryHooks.savedGifs(context.engine) |> take(1) |> deliverOnMainQueue).start(next: { [weak control, weak self] savedGifs in
            if let self, let control, control.window === self.window, self.window.isVisible {
                self.showControlsPopoverReady(control, event: event, savedGifs: savedGifs)
            }
        })
    }
    
    private func deleteMessages(_ messages: [EngineRawMessage]) {
        guard let first = messages.first, let peer = coreMessageMainPeer(first) else { return }
        let context = self.context, mode = chatMode ?? .history, location = chatLocation ?? .peer(context.peerId)
        guard messages.allSatisfy({ canDeleteMessage($0, account: context.account, chatLocation: location, mode: mode) && !isRichSharedMediaItem($0) }) else { return }
        let deletion = MessageDeletion(messages, context: context)
        if !deletion.members.isEmpty, AppActions.perform(.moderateGroupMessages, context, (messages, window, {})) == true { return }
        confirmMessageDeletion(deletion.question(count: messages.count, in: peer), scope: .extended, for: window, type: deletion.type) { [weak self] type in
            _ = self?.context.engine.messages.deleteMessagesInteractively(messageIds: messages.map(\.id), type: type).start()
        }
    }

    func updateMainPhoto(_ item: MGalleryItem?) {
        guard let item, pager.index(for: item) != nil, case let .photo(_, _, _, reference?, _, _, _, _, _) = item.entry else { return }
        let turn = (mainPhotos.keys.max() ?? 0) + 1
        mainPhotos[turn] = item.stableId
        _ = arrangePhotos()
        pager.selectedIndex.set(0)
        whenRefused(context.engine.accountData.updatePeerPhotoExisting(reference: reference) |> map { _ in }) { $0.mainPhotos[turn] = nil }
    }

    private func whenRefused(_ request: Signal<Void, NoError>, undo: @escaping (GalleryViewer) -> Void) {
        var isDone = false
        _ = (request |> deliverOnMainQueue).start(next: { isDone = true }, completed: { [weak self, weak context = self.context] in
            guard !isDone, let context else { return }
            let viewer = self.flatMap { $0.pager.isClosing ? nil : $0 }
            if let viewer {
                undo(viewer)
                _ = viewer.arrangePhotos()
                viewer.pager.selectedIndex.set(viewer.pager.currentIndex)
                viewer.pager.layoutSelectedPage()
            }
            LoomAppUI.info(L.unscoped.unknownError, for: viewer?.window ?? context.window)
        })
    }

    func deletePhoto(_ item: MGalleryItem?) {
        guard let item, let index = pager.index(for: item), case let .photo(_, _, photo, reference, _, _, _, _, _) = item.entry else { return }
        deletedPhotos.insert(item.stableId)
        if arrangePhotos() { close() }
        pager.selectedIndex.set(index)
        let isMain = (photo.representations.last?.profilePhotoId ?? photo.imageId.id) == context.myPeer?.largeProfileImage?.profilePhotoId
        let profile = context.engine.accountData
        let request = !isMain && photo.imageId == photos.fallbackId
            ? profile.removeFallbackPhoto(reference: reference)
            : profile.removeAccountPhoto(reference: isMain ? nil : reference)
        whenRefused(request) { $0.deletedPhotos.remove(item.stableId) }
    }

    public func showContextMenu(event: PlatformInputEvent, for view: PlatformHost) {
        var actions: [String: () -> Void] = [:]
        if let item = pager.selectedItem, item.entry.message?.adAttribute == nil {
            let context = self.context
            let window = self.window
            let protected = isItemProtected(item)
            actions["attachedStickers"] = attachedStickersAction(item)
            actions["report"] = reportPhotoAction(item)
            let selectedText = pager.selectedText
            if !protected {
                actions["save"] = { [weak self] in self?.saveAs() }
            }
            if let text = selectedText, !protected {
                actions["copyText"] = { Platform.current.pasteboard.copy(text) }
                let translation = galleryTranslationAvailability(for: text, context: context)
                if translation.isAllowed {
                    actions["translateText"] = {
                        LoomScreens.present("translate.modal", context: context, state: ["from": .string(translation.language ?? ""), "toLang": .string(appAppearance.languageCode), "text": .string(text), "standalone": true], window: window)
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
                    if let message = item.entry.message, let chat = context.openPage((any ChatPane).self)?.openChat, chat.peerId == message.id.peerId, let send = chat.photoStickerSender {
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

    private func isItemProtected(_ item: MGalleryItem) -> Bool { item.entry.isProtected(cachedData: cachedPeerData) }

    public func saveAs(_ fast: Bool = false) {
        guard let item = pager.selectedItem, !isItemProtected(item), item.entry.message?.adAttribute == nil else { return }
        guard fast else { return saveDisposable.set(item.export(for: window)?.save()) }
        guard let file = item.entry.file else { return saveToDownloads(item) }
        confirmLockdownFileExport(file, for: window) { [weak self] confirmed in
            if confirmed, self?.pager.selectedItem?.stableId == item.stableId { self?.saveToDownloads(item) }
        }
    }

    private func saveToDownloads(_ item: MGalleryItem) {
        let save: (TelegramMediaFile) -> Void = { [weak self] file in
            guard let self, !self.isItemProtected(item) else { return }
            if let original = item.entry.file, lockdownFileRule(original, scope: .extended) == .never { return }
            let kind = item is MGalleryVideoItem ? "video" : (item is MGalleryGIFItem ? "gif" : "image")
            let (context, window) = (self.context, self.window)
            let reveal: () -> Void = { [weak self] in
                showInFinder(file, account: context.account)
                self?.close(false)
            }
            _ = saveNotice(after: copyToDownloads(file, engine: context.engine, saveAnyway: true), success: showSaveModal(for: window, context: context, animation: LocalAnimatedSticker.success_saved, kind: kind, onReveal: reveal, delay: 3.0), failure: {
                LoomAppUI.toast(L.unscoped.unknownError, for: window)
            }).start()
        }
        guard let file = item.entry.file ?? (item as? MGalleryGIFItem)?.media else {
            operationDisposable.set(item.export(for: window)?.fetchPhoto { resource in
                save(TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: arc4random64()), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/jpeg", size: nil, attributes: [.FileName(fileName: "photo_\(savedFileDate()).jpeg")], alternativeRepresentations: []))
            })
            return
        }
        let ready = item.realStatus |> take(1) |> deliverOnMainQueue |> mapToSignal { [weak self] status -> Signal<Void, NoError> in
            if case .Local = status { return item.path.get() |> take(1) |> map { _ in } }
            self?.controls.notice(item is MGalleryPhotoItem ? "waitDownloadPhoto" : "waitDownloadVideo")
            return .complete()
        }
        operationDisposable.set((ready |> deliverOnMainQueue).start(next: { save(file) }))
    }

    public func showMessage() {
        let message = pager.selectedItem?.entry.message
        close()
        guard let message else { return }
        context.whereShown { [context, contentInteractions] shown in
            if shown === context { contentInteractions?.showMessage(message) } else { shown.openChat(.peer(message.id.peerId), focus: .init(messageId: message.id)) }
        }
    }

    public func showSharedMedia() {
        close()
        if let message = pager.selectedItem?.entry.message {
            context.whereShown { LoomScreens.open("peerinfo.media", context: $0, state: ["peerId": .int(Int(message.id.peerId.toInt64()))], presentation: .push) }
        }
    }

    public func openInfo(_ peerId: EnginePeer.Id, _ toChat: Bool = false, _ messageId: EngineMessage.Id? = nil, _ initialAction: ChatInitialAction? = nil) {
        close()
        context.whereShown {
            LoomModals.closeAll(in: $0.window)
            toChat ? $0.pushChat(peerId, focus: .init(messageId: messageId), action: initialAction, additional: true, reuse: .focus(.CenterEmpty)) : $0.openProfile(peerId)
        }
    }

    public func share(_ control: LoomPresentationHost) {
        guard viewer === self, let message = pager.selectedItem?.entry.message else { return }
        let generation = presentationGeneration
        let messages = pager.thumbsControl.items.compactMap { $0.entry.message }
        analyticsOrigin.restrict(messages: [message])
        let origin = analyticsOrigin.context
        if message.groupInfo != nil, !messages.isEmpty {
            let share: ([EngineRawMessage]?) -> () -> Void = { [weak self] album in {
                guard let self, viewer === self, self.presentationGeneration == generation else { return }
                if let album { self.analyticsOrigin.restrict(messages: album) }
                GalleryAppActions.showShareObserved(self.context, message, album, self.window, analyticsContext: origin)
            } }
            let actions = ["shareItem": share(nil), "shareAlbum": share(messages)]
            let facts = albumFacts(current: message, members: messages)
            if let event = GalleryMenuPresentation.event(at: control) {
                controls.showMenu("prepareShareMenu", facts: facts, actions: actions, options: .init(event: event, anchor: control, betterInside: true))
            }
        } else {
            GalleryAppActions.showShareObserved(context, message, nil, window, analyticsContext: origin)
        }
    }

    public func copy(_: Any? = nil) {
        guard let item = pager.selectedItem else { return }
        let isProtected = isItemProtected(item)
        if !isProtected, pager.copySelectedText() { return }
        if let message = item.entry.message, isProtected {
            showProtectedCopyAlert(message, for: window)
        } else if item.entry.message?.containsSecretMedia != true {
            operationDisposable.set(item.export(for: window)?.copy())
        }
    }

    private func interactionSourceAnchor(for stableId: AnyHashable, ignore ignoreStableId: AnyHashable? = nil, animateIn: Bool) -> InteractionContentAnchor? {
        if let firstStableId, let innerIndex = stableId.base as? Int {
            if let ignore = ignoreStableId?.base as? Int, ignore == innerIndex { return nil }
            return delegate?.contentInteractionAnchor(for: firstStableId, animateIn: false)?.child(innerIndex)
        }
        return ignoreStableId != stableId ? delegate?.contentInteractionAnchor(for: stableId, animateIn: animateIn) : nil
    }

    func show(ignoreStableId: AnyHashable? = nil) {
        pager.prepareForShow(direct: direct)
        presentationGeneration += 1
        viewer = self
        analyticsOrigin.restrict(messages: pager.selectedItem?.entry.message.map { [$0] } ?? [])
        analyticsOrigin.begin()
        let loaded = ready.get() |> take(1) |> timeout(5, queue: .mainQueue(), alternate: .single(false)) |> deliverOnMainQueue
        readyDispose.set(loaded.start(next: { [weak self] ready in
            guard let self, viewer === self else { return }
            guard ready, self.pager.canPresent, self.controlsController?.view.window === self.window,
                  self.chrome.height > 0, self.chrome.alpha > 0, self.chrome.backdrop?.layer.superlayer != nil else { return self.close() }
            if let startTime = self.contentInteractions?.timeCodeInitializer { (self.pager.selectedItem as? MGalleryVideoItem)?.startTime = startTime }
            self.updateCaptureExclusion()
            self.controls.animateIn()
            self.chrome.backdrop?.handle("show", [.bool(true)])
            self.window.ignoresMouseEvents = false
            _ = (self.isReached.get() |> filter { $0 } |> take(1)).startStandalone(next: { [weak self] _ in
                guard let self, viewer === self else { return }
                self.observeKeyWindow()
                self.window.makeKeyAndOrderFront(nil)
            })
            self.pager.area = { [weak self] in (self?.delegate as? InteractionContentClipping)?.contentInteractionClip(for: $0) }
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
        stickerRequest?.task.dispose()
        stickerRequest = nil
        disposable.dispose()
        readyDispose.set(nil)
        keyObservers.forEach(NotificationCenter.default.removeObserver)
        window.ignoresMouseEvents = true
        pager.prepareForClose()
        if let item = pager.selectedItem as? MGalleryVideoItem {
            endFullScreenPlayback(isFullscreen: item.isFullscreen, exit: item.toggleFullScreen, pause: item.pause)
            item.deactivateMediaControls()
        }
        if animated && !direct && window.isVisible && (pager.isOpening || !pager.lockedTransition) {
            let presentationGeneration = self.presentationGeneration
            chrome.backdrop?.handle("show", [.bool(false)])
            controls.animateOut()
            pager.animateOut(to: { [weak self] stableId in
                self?.interactionSourceAnchor(for: stableId, animateIn: true)
            }, completion: { [weak self] interactive, stableId in
                guard let self, self.presentationGeneration == presentationGeneration, viewer === self else { return }
                if let stableId { self.delegate?.interactionControllerDidFinishAnimation(interactive: interactive, for: stableId) }
                self.leave()
            })
        } else {
            leave()
            chrome.backdrop?.handle("reset")
            chrome.backdrop?.updateNow()
        }
    }

    private func leave() {
        removeCaptureExclusion()
        window.orderOut(nil)
        analyticsOrigin.end()
        guard viewer === self else { return }
        viewer = nil
        playPipIfNeeded()
    }

    deinit {
        Analytics.shared.screens.hideStandalone(owner: self)
        analyticsOrigin.end()
        removeCaptureExclusion()
        stickerRequest?.task.dispose()
        [indexDisposable, disposable, operationDisposable, saveDisposable, readyDispose].forEach { $0.dispose() }
        window.removeAllHandlers(for: self)
        contentInteractions?.remove_timeCodeInitializer()
    }

    private func updateCaptureExclusion() {
        analyticsOrigin.restrict(messages: pager.selectedItem?.entry.message.map { [$0] } ?? [])
        if viewer === self {
            Analytics.shared.screens.showStandalone(.mediaViewer, owner: self, context: analyticsOrigin.context)
        }
        if pager.selectedItem.map(isItemProtected) == true {
            let manager = accountCaptureExclusionManager(for: context)
            if captureToken == nil { captureToken = manager?.addExclusion(for: window, view: pager.view) } else { manager?.forceReapply(for: window) }
        } else {
            removeCaptureExclusion()
        }
    }

    private func removeCaptureExclusion() {
        if let captureToken { accountCaptureExclusionManager(for: context)?.removeExclusion(captureToken, for: window) }
        captureToken = nil
    }
}

public func closeGalleryViewer(_ animated: Bool) { viewer?.close(animated) }

/// Pauses the video in the viewer and in picture in picture; the result plays them again.
public func pauseGalleryVideo() -> () -> Void {
    let video = (viewer?.pager.selectedItem as? MGalleryVideoItem).flatMap { $0.isPlaying ? $0 : nil }
    video?.pause()
    let pip = pausepip()
    return { [weak video] in
        if let video, !video.isPlaying, viewer?.pager.selectedItem === video { video.togglePlayerOrPause() }
        if pip { playPipIfNeeded() }
    }
}

func openGallery(context: any AccountContextProtocol, _ opening: GalleryOpening, from source: InteractionContentViewProtocol?, _ interactions: (any GalleryContentInteractions)?) {
    let media: EngineRawMedia?, parent: EngineRawMessage?
    switch opening {
    case let .message(message, _, _, _, _, _, _, _): (media, parent) = (message.anyMedia ?? message.effectiveMedia.first, message)
    case let .media(items, index, message, _): (media, parent) = (items.indices.contains(index) ? items[index] : nil, message)
    case let .instant(items, index, _, message): (media, parent) = (items.indices.contains(index) ? items[index].media : nil, message)
    case .photos: (media, parent) = (nil, nil)
    case let .file(file, message):
        #if DEBUG
        if GalleryHooks.previewLoomFile(context, file) { return }
        #endif
        return QuickLookPreview.current.show(context: context, with: file, of: message, source)
    }
    if let file = media as? TelegramMediaFile, lockdownFileRule(file, scope: .extended) != .allow {
        return QuickLookPreview.current.show(context: context, with: file, of: parent, source)
    }
    if viewer?.window.isPutAway == true { closeGalleryViewer(false) }
    guard viewer == nil else { return }
    _ = (galleryCachedData(for: opening, of: parent?.id.peerId, engine: context.engine) |> deliverOnMainQueue).start(next: {
        if viewer == nil { showGallery(context: context, opening, cachedData: $0, from: source, interactions) }
    })
}

func galleryCachedData(for opening: GalleryOpening, of chat: EnginePeer.Id?, engine: TelegramEngine) -> Signal<EngineCachedPeerData?, NoError> {
    if case let .message(_, type, _, _, _, _, cachedData, _) = opening, cachedData != nil || type == .recentDownloaded { return .single(cachedData) }
    guard let chat, chat.namespace == Namespaces.Peer.CloudUser else { return .single(nil) }
    return engine.data.get(TelegramEngine.EngineData.Item.Peer.CachedData(id: chat))
}

extension TelegramEngine {
    func downloadedGalleryMessages() -> Signal<[EngineRawMessage], NoError> {
        resources.recentDownloadItems() |> mapToSignal { self.markingCopyProtected($0.map(\.message)) }
    }
}

private func showGallery(context: any AccountContextProtocol, _ opening: GalleryOpening, cachedData: EngineCachedPeerData?, from source: InteractionContentViewProtocol?, _ interactions: (any GalleryContentInteractions)?) {
    let gallery: GalleryViewer
    switch opening {
    case let .message(message, type, reversed, mode, location, holder, _, analyticsContext):
        gallery = GalleryViewer(context: context, message: message, source, interactions, type: type, reversed: reversed, chatMode: mode, chatLocation: location,
                                contextHolder: holder ?? Atomic(value: nil), cachedPeerData: cachedData, analyticsContext: analyticsContext)
    case let .media(items, index, message, closed):
        gallery = GalleryViewer(context: context, media: items, firstIndex: index, parent: message, cachedPeerData: cachedData, source, interactions)
        if let closed { gallery.feedViewingSession = (gallery.pager.currentIndex, ProcessInfo.processInfo.systemUptime, closed) }
    case let .instant(items, index, stableId, message):
        gallery = GalleryViewer(context: context, instantMedias: items, firstIndex: index, firstStableId: stableId, parent: message, cachedPeerData: cachedData, source, interactions)
    case let .photos(peerId, stableId):
        gallery = GalleryViewer(context: context, peerId: peerId, firstStableId: stableId, source, interactions)
    case .file: return
    }
    gallery.show()
}
