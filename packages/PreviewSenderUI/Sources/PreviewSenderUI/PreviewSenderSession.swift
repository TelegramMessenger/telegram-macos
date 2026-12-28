import ChatPermissions; import PlatformServices
import FoundationUtils
import AppAnalytics
import ChatCore
import ChatHistoryModel
import ChatInputPanel
import ChatMessageContent
import ColorPalette
import Foundation
import ImageDecodeXPC
import InAppSettings
import InlineStickerLayer
import FeatureNavigation
import InputDataUI
import InputTextView
import InputView
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import Postbox
import PreviewSenderRules
import Strings
import SwiftSignalKit
import Colors
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramMediaResources
import TelegramMediaImages
import TelegramMedia
import ChatModeTypes
import TelegramTheme
import TelegramUtils

private extension PreviewSenderSendingState {
    func canHaveSpoiler(_ media: Media) -> Bool { takesSpoilers && Sender.canHaveSpoiler(media) }

    var analyticsMode: AnalyticsMediaJourney.Spec.MediaMode { mode == .media ? .media : mode == .archive ? .archive : .file }
}

private struct PreviewSenderMediaState: Equatable {
    var request: PreviewSenderAttachments.Request
    var medias: [Media]
    var editedData: [URL: OpaqueEditedImageData]
    var renderingPreviews: [URL: LoomPixelImage]
    var originals = PreviewSenderOriginals<MediaId, Media>()

    var shown: [Media] { medias.map { originals.shown($0, id: $0.id) } }
    var isPreparing: Bool { medias.contains(where: isWaiting) }
    var urls: [URL] { request.urls }
    var currentState: PreviewSenderSendingState { request.state }

    func isWaiting(_ media: Media) -> Bool { originals.isWaiting(media, id: media.id) }

    mutating func apply(transition: EntryChanges<Media>, originals: [Media], request: PreviewSenderAttachments.Request) {
        let earlier = Dictionary(zip(urls, medias.map(\.id)), uniquingKeysWith: { $1 })
        for media in originals { if let id = media.id { self.originals.add(media, id: id) } }
        self.request = request
        for index in transition.deleted.reversed() { medias.remove(at: index) }
        for (index, media) in transition.inserted { medias.insert(media, at: index) }
        for (index, media) in transition.updated { medias[index] = media }
        for (index, media) in transition.inserted + transition.updated where media is TelegramMediaImage {
            self.originals.keep(earlier[urls[index]].flatMap { $0 }, for: media.id)
        }
    }

    static func == (lhs: PreviewSenderMediaState, rhs: PreviewSenderMediaState) -> Bool {
        lhs.medias.count == rhs.medias.count && zip(lhs.medias, rhs.medias).allSatisfy { $0.isEqual(to: $1) }
            && lhs.request == rhs.request && lhs.editedData == rhs.editedData && lhs.renderingPreviews == rhs.renderingPreviews
    }
}

private struct PreviewSenderPreparedMedia: Comparable {
    let container: MediaSenderContainer
    let index: Int
    let isCollage: Bool
    let customPreview: String?
    let photoLimit: CGFloat

    var stableId: String { (container.isFile ? "file:" : "media:") + container.path }

    private var photoSide: CGFloat? {
        guard !container.isFile, PreviewSenderPlaceholder.isPhoto(mime: MIMEType(container.path)), FileManager.default.fileExists(atPath: container.path) else { return nil }
        return min(photoLimit, senderPictureSize(URL(fileURLWithPath: container.path)).map { max($0.width, $0.height) } ?? photoLimit)
    }

    static func < (lhs: PreviewSenderPreparedMedia, rhs: PreviewSenderPreparedMedia) -> Bool { lhs.index < rhs.index }

    static func == (lhs: PreviewSenderPreparedMedia, rhs: PreviewSenderPreparedMedia) -> Bool {
        lhs.container == rhs.container && lhs.isCollage == rhs.isCollage && lhs.customPreview == rhs.customPreview
            && (lhs.photoLimit == rhs.photoLimit || lhs.photoSide == rhs.photoSide)
    }

    func generateMedia(account: Account, isSecretRelated: Bool, runQueue: Queue? = resourcesQueue, randomId: Int64? = nil) -> Media {
        let semaphore = DispatchSemaphore(value: 0)
        var generated: Media!

        _ = Sender.generateMedia(for: container, account: account, isSecretRelated: isSecretRelated, isCollage: isCollage, customPreview: customPreview, photoLimit: photoLimit, runQueue: runQueue, preferredRandomId: randomId).start(next: { media, _ in
            generated = media
            semaphore.signal()
        })
        semaphore.wait()

        return generated
    }

    func makeOriginal() -> Media? {
        let url = URL(fileURLWithPath: container.path)
        guard !container.isFile, let size = senderPictureSize(url), PreviewSenderPlaceholder.isPhoto(size), PreviewSenderPlaceholder.isPhoto(mime: MIMEType(container.path)) else { return nil }
        return originalPicture(url, size: size)
    }
}

func originalPicture(_ url: URL, size: CGSize) -> TelegramMediaImage {
    let path = url.followingLinks.path, id = Int64.random(in: .min ... .max)
    let resource = LocalFileReferenceMediaResource(localFilePath: path, randomId: Int64.random(in: .min ... .max), isUniquelyReferencedTemporaryFile: false, size: fileSize(path))
    return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(size), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

func previewArchive(id: UInt32, files: [URL]) -> ArchiverSenderContainer {
    let dir = NSTemporaryDirectory() + "tg_temp_archive_\(id)_\(UInt(bitPattern: files.hashValue))"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    return ArchiverSenderContainer(path: dir, files: files)
}

private typealias PreviewSenderMediaPreparation = (item: PreviewSenderPreparedMedia, original: Media)

private let previewSenderMediaQueues = (0 ..< min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 2))).map {
    DispatchQueue(label: "PreviewSender.loom.media.\($0)", qos: .userInitiated)
}

private func generatePreviewMedias(_ items: [PreviewSenderPreparedMedia], account: Account, isSecretRelated: Bool) -> [String: Media] {
    let concurrency = previewSenderMediaQueues.count
    if items.count < 2 || concurrency < 2 || items.contains(where: { $0.container is ArchiverSenderContainer }) {
        return Dictionary(items.map { ($0.stableId, $0.generateMedia(account: account, isSecretRelated: isSecretRelated)) }, uniquingKeysWith: { $1 })
    }
    let lock = NSLock()
    var result: [String: Media] = [:]
    let limiter = DispatchSemaphore(value: concurrency)
    let group = DispatchGroup()
    for (index, item) in items.enumerated() {
        limiter.wait()
        group.enter()
        previewSenderMediaQueues[index % concurrency].async {
            let media = item.generateMedia(account: account, isSecretRelated: isSecretRelated, runQueue: nil)
            lock.lock()
            result[item.stableId] = media
            lock.unlock()
            limiter.signal()
            group.leave()
        }
    }
    group.wait()
    return result
}

private func preparePreviewMedias(left: [PreviewSenderPreparedMedia], right: [PreviewSenderPreparedMedia], isSecretRelated: Bool, account: Account) -> (EntryChanges<Media>, [PreviewSenderMediaPreparation]) {
    let (removed, insertedItems, updatedItems) = entryChanges(left, right: right, id: \.stableId) { $0 }
    let plan = PreviewSenderPlaceholder.plan((insertedItems + updatedItems).map(\.1), shown: Set(left.map(\.stableId)), id: \.stableId) { $0.makeOriginal() }
    let preparations = plan.waiting.map { (item: $0, original: $1) }
    var generated = generatePreviewMedias(plan.now, account: account, isSecretRelated: isSecretRelated)
    for preparation in preparations { generated[preparation.item.stableId] = preparation.original }
    func made(_ items: [(Int, PreviewSenderPreparedMedia)]) -> [(Int, Media)] { items.map { ($0.0, generated[$0.1.stableId]!) } }
    return ((deleted: removed, inserted: made(insertedItems), updated: made(updatedItems)), preparations)
}

private struct PreviewSenderRowEntry {
    let key: String
    let item: any PreviewSenderItem
}

private final class PreviewSenderRowControl: LoomSlotControl {
    let key: String
    weak var session: PreviewSenderSession?
    let nativeHost: LoomHost
    private let album: LoomEmbeddedScreen?
    var hitPolicy: LoomNativeHitPolicy { album == nil ? .none : .view }
    private let content: (any PreviewSenderMediaContentViewHost)?
    private var appliedItem: (any PreviewSenderItem)?
    private var size = CGSize.zero

    private let thumbnail: Bool
    init?(key: String, session: PreviewSenderSession, thumbnail: Bool = false) {
        self.thumbnail = thumbnail
        guard let item = session.rowItem(forKey: key) else { return nil }
        if let single = item as? MediaPreviewRowItem, let host = single.makeContent() {
            content = host
            album = nil
            nativeHost = host.view
        } else if item is MediaGroupPreviewRowItem, let provider = session.context as? LoomUIContextProviding {
            let media: LoomNativeControlFactory = { [weak session] element, _ in
                guard let session, element.style.image.hasPrefix("previewSender.row:") else { return nil }
                return PreviewSenderRowControl(key: String(element.style.image.dropFirst("previewSender.row:".count)), session: session)
            }
            guard let screen = LoomEmbeddedScreen(.bundled(id: "media.preview_album", bundle: .module), environment: provider.loomUI,
                account: session.context, frame: .zero, images: session.images, media: media) else { return nil }
            screen.view.nativesFollowPaintOrder = true
            screen.onEvent = { [weak session] event, args in
                guard ["edit", "paint", "delete", "albumMove", "attachmentMenu", "showEditMenu"].contains(event) else { return }
                _ = session?.loomView?.handle(event, args, directInput: true)
            }
            content = nil
            album = screen
            nativeHost = screen.view
        } else {
            return nil
        }
        self.key = key
        self.session = session
        session.registerRowControl(self, forKey: key)
    }

    deinit {
        session?.unregisterRowControl(self, forKey: key)
    }

    func apply(item: any PreviewSenderItem) {
        appliedItem = item
        if let content, let item = item as? MediaPreviewRowItem {
            item.update(content, size: size, thumbnail: thumbnail)
        } else if let item = item as? MediaGroupPreviewRowItem {
            _ = album?.view.handle("configure", [item.geometry(size: size)])
        }
    }

    func shake() { view.shake(beep: false) }

    func updateSlot(_ slot: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        if let item = session?.rowItem(forKey: key), item !== appliedItem || size != slot.frame.size {
            size = slot.frame.size
            apply(item: item)
        }
    }
}

final class PreviewSenderCaptionControl: LoomSlotControl {
    private static let document = try? LoomScreenSource.bundled(id: "media.preview_sender.caption", bundle: .module).bundledDocument()

    private let textView: InputEditingSession
    let nativeHost: LoomHost
    fileprivate weak var session: PreviewSenderSession?

    init(textView: InputEditingSession) {
        self.textView = textView
        guard let document = Self.document, let surface = textView.makeLoomSurface(document: document) else {
            preconditionFailure("Preview sender caption document is missing")
        }
        nativeHost = surface
        surface.onFrameSizeChange = { [weak surface] _, _ in surface?.needsLayout = true }
        surface.onHostLayout = { [weak self] in self?.layoutCaption() }
        surface.onWindowChange = { [weak self] change in
            guard let self, case let .attachment(window as HandlerWindow) = change else { return }
            var parent = self.view.superview
            while let current = parent {
                if let loom = current as? LoomView {
                    self.session?.attachLoomView(loom)
                    break
                }
                parent = current.superview
            }
            self.session?.installWindowHandlers(on: window)
        }
    }

    func requestCaretReveal() {
        guard let surface = view as? LoomView else { return }
        surface.dispatch("requestCaretReveal", [])
        surface.needsLayout = true
    }

    private func layoutCaption() {
        guard let surface = view as? LoomView else { return }
        let width = surface.bounds.width
        session?.captionWidthDidChange(width)
        let textHeight = textView.height(for: width)
        surface.handle("placeEditor", [.double(Double(width)), .double(Double(surface.bounds.height)), .double(Double(textHeight))])
        textView.view.updateLayout(size: textView.scrollView.frame.size, textHeight: textHeight)
        let selection = textView.selectedRange
        surface.dispatch("finishLayout", [
            .bool(selection.location != NSNotFound),
            .int(selection.length),
            .bool(textView.hasMarkedText),
        ])
        if surface.value(of: "revealCaret")?.isTruthy == true {
            textView.reveal(selection)
        }
        session?.updateHelperLayout()
    }

    func updateSlot(_ slot: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        (view as? LoomView)?.needsLayout = true
    }
}

final class PreviewSenderArchiveReadiness {
    private let archive: (LocalFileArchiveMediaResource) -> Signal<PreviewSenderArchiveState, NoError>
    private let remove: (LocalFileArchiveMediaResource) -> Void
    private let disposable = MetaDisposable()
    private var states: [MediaResourceId: PreviewSenderArchiveState] = [:]
    private var observed: (resources: [LocalFileArchiveMediaResource], files: [URL], names: [String: String]) = ([], [], [:])
    private var isFailureShown = false
    private(set) var isRetrying = false
    var retryFinished: () -> Void = {}

    init(archive: @escaping (LocalFileArchiveMediaResource) -> Signal<PreviewSenderArchiveState, NoError> = PreviewSenderArchiveReadiness.pack,
         remove: @escaping (LocalFileArchiveMediaResource) -> Void = { archiver.remove(.resource($0)) }) {
        (self.archive, self.remove) = (archive, remove)
    }

    private static func pack(_ resource: LocalFileArchiveMediaResource) -> Signal<PreviewSenderArchiveState, NoError> {
        archiver.archive(.resource(resource), startIfNeeded: true) |> map { status in
            switch status {
            case .waiting, .none: return .waiting
            case let .fail(error): return error == .sizeLimit ? .tooLarge : .failed
            case .progress: return .packing
            case .done: return .ready
            }
        }
    }

    func observe(_ resources: [LocalFileArchiveMediaResource], files: [URL] = [], names: [String: String] = [:]) {
        let ids = resources.map { $0.id }
        if ids != observed.resources.map({ $0.id }) || files != observed.files { (isFailureShown, isRetrying) = (false, false) }
        observed = (resources, files, names)
        let rendered = combineLatest(files.compactMap { PendingVideoRenders.shared.result(for: $0.path) }) |> deliverOnPrepareQueue
        disposable.set((rendered |> mapToSignal { [archive] _ in
            combineLatest(resources.map { resource -> Signal<PreviewSenderArchiveState, NoError> in
                let manager = FileManager.default
                let copied = (try? manager.contentsOfDirectory(atPath: resource.path).count) ?? 0
                for url in files.dropFirst(copied) {
                    let name = names[url.path] ?? url.lastPathComponent
                    let target = PlatformDownloadName(name, fallbackExtension: nil) ?? PlatformDownloadName(name.replacingOccurrences(of: ".", with: "_"), fallbackExtension: nil)
                    guard target?.copy(in: resource.path, using: { path in
                        do { try Platform.current.regularFiles.isLink(url.path) ? manager.createSymbolicLink(atPath: path, withDestinationPath: url.followingLinks.path) : manager.copyItem(atPath: url.path, toPath: path) } catch let error as CocoaError where error.code != .fileWriteFileExists {
                            try? manager.removeItem(atPath: path)
                            throw error
                        }
                    }) != nil else { return .single(.failed) }
                }
                return archive(resource)
            })
        } |> deliverOnMainQueue).start(next: { [weak self] statuses in
            guard let self else { return }
            self.states.removeAll()
            for i in 0 ..< ids.count {
                self.states[ids[i]] = statuses[i]
            }
            if self.isRetrying, statuses.contains(where: { $0 == .failed || $0 == .tooLarge }) || statuses.allSatisfy({ $0 == .ready }) {
                self.isRetrying = false
                self.retryFinished()
            }
        }))
    }

    func failureShown() { isFailureShown = true }

    func retry() -> Bool {
        guard isFailureShown else { return isRetrying }
        (isFailureShown, isRetrying) = (false, true)
        for resource in observed.resources where [.failed, .tooLarge].contains(state(resource.id)) { remove(resource) }
        states.removeAll()
        observe(observed.resources, files: observed.files, names: observed.names)
        return true
    }

    func state(_ id: MediaResourceId) -> PreviewSenderArchiveState {
        states[id] ?? .waiting
    }

    func dispose() {
        disposable.dispose()
    }
}

private final class PreviewSenderSession {
    private var pipelineStarted = false
    let context: any AccountContextProtocol
    let chat: ChatInteraction
    let draft: ChatInteraction
    private let suggestions: InputContextHelper
    private let suggestionQuery = ChatContextQuerySubscription()
    private var suggestionResult: ChatPresentationInputQueryResult?
    let resolvedTheme: TelegramPresentationTheme
    let analyticsContext: AnalyticsContext
    private(set) var appFile: TelegramMediaFile?
    let asMedia: Bool
    let caption: ChatTextInputState?
    let emojies: PreviewSenderEmojies?
    var emoji: LoomScreenHost? { emojies?.controller }
    let textView: InputEditingSession

    private var mediaJourney: AnalyticsMediaJourney?
    private var sendSourceValidation: (() -> Bool)?
    private let pendingActions = PreviewSenderPendingActions()
    private let pasteActions = PreviewSenderPendingActions()
    private let attachmentEdits = PreviewSenderAttachmentEdits()
    private static let presentationDocument: Document = {
        let source = LoomScreenSource.bundled(id: "media.preview_presentation", bundle: .module)
        guard let document = try? source.bundledDocument() else {
            preconditionFailure("Missing media preview presentation policy")
        }
        return document
    }()
    private lazy var policy = PreviewSenderPolicy(Self.presentationDocument)

    private let disposable = MetaDisposable()
    private let presentationDisposables = DisposableSet()
    private let pasteDisposable = MetaDisposable()
    private let richTextImportDisposable = ChatDocumentPasteCoordinator()
    private let inputSwapDisposable = MetaDisposable()
    let storyAttachment: Bool
    private let chatComposer: Bool
    private let editorDisposable = MetaDisposable()
    private let renderCancelDisposable = MetaDisposable()
    private let sendCheckDisposable = MetaDisposable()
    private let senderOptionsDisposable = MetaDisposable(), filesQueue = Queue(name: "PreviewSender.files", qos: .userInitiated)
    private let appFilePromoteDisposable = MetaDisposable()
    private var promotedAppFileUrls: [URL] = []

    private var temporaryInputState: ChatTextInputState?
    private var initialCaptionState = ChatTextInputState()
    private var textInputSuggestionsView: InputSwapSuggestionsPanel?

    private var attachments: PreviewSenderAttachments
    private var _urls: [URL] { attachments.urls }
    private var sendingState: PreviewSenderSendingState { get { attachments.state } set { attachments.state = newValue } }
    private var senderOptionsCache: (urls: [URL], value: [PreviewOptions], canCollage: Bool)?
    private var senderOptionsPending = false
    private var editedVideos: [URL: Any] = [:]
    private let archiveReadiness = PreviewSenderArchiveReadiness()
    private var cachedArchiveResources: [LocalFileArchiveMediaResource] = []
    private var renderWait = PreviewSenderRenderWait()
    private var agentCaptionBypass = false
    private var agentCaption: (token: Int, disposable: MetaDisposable, glow: (any PreviewSenderAgentGlowHost)?)?
    private var agentCaptionToken = 0
    private var childGuard: (() -> Bool)?
    private var paymentConfirmation: (context: AnalyticsContext, result: (ConfirmResult) -> Void, cancelled: () -> Void, dismissed: () -> Void)?
    fileprivate var sent = false
    private var heldDrop: ChatDeferredSendAction?
    private var closedDueToEmpty = false
    private var cleanedUp = false
    private var appearedOnce = false
    private var focusedOnce = false
    private var isReady = false
    private var scrollAfterTransition = false
    private weak var captionControl: PreviewSenderCaptionControl?
    private var captionWidth: CGFloat = 202
    private(set) var composerHeight: CGFloat = 40
    private var rowEntries: [PreviewSenderRowEntry] = []
    private var rowPlan: PreviewSenderPolicy.Rows?
    private var rowItemsByKey: [String: any PreviewSenderItem] = [:]
    private var rowControls: [String: Weak<PreviewSenderRowControl>] = [:]
    private var effectOverlay: LoomEmbeddedScreen?
    private(set) weak var loomView: LoomView?
    private weak var registeredWindow: HandlerWindow?
    private weak var hostModal: LoomScreenModal?
    private var helperAnchor: LoomPresentationHost?

    private let urlsAndStateValue = ValuePromise<PreviewSenderAttachments.Request>(ignoreRepeated: true)
    private let statePromise = ValuePromise<PreviewSenderMediaState>(ignoreRepeated: true)
    private let stateValue = Atomic<PreviewSenderMediaState>(value: PreviewSenderMediaState(
        request: .init(state: .init(mode: .media, isCollage: true)),
        medias: [], editedData: [:], renderingPreviews: [:]
    ))
    private lazy var updateMedia: ((inout PreviewSenderMediaState) -> Void) -> Void = { [stateValue, statePromise] change in
        statePromise.set(stateValue.modify {
            var state = $0
            change(&state)
            return state
        })
    }
    private let mediaPreparationQueues: [OperationQueue] = previewSenderMediaQueues.map { worker in
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        queue.underlyingQueue = worker
        queue.isSuspended = true
        return queue
    }

    private var stateUpdate: ((Value) -> Void)?

    var analyticsMediaJourney: AnalyticsMediaJourney? {
        get {
            mediaJourney?.restrict(to: analyticsContext)
            return mediaJourney
        }
        set {
            if mediaJourney !== newValue { mediaJourney?.discard() }
            newValue?.restrict(to: analyticsContext)
            mediaJourney = newValue
        }
    }

    init(
        urls: [URL],
        appFile: TelegramMediaFile?,
        chat: ChatInteraction,
        asMedia: Bool,
        caption: ChatTextInputState?,
        presentation: TelegramPresentationTheme?,
        analyticsContext: AnalyticsContext?,
        storyAttachment: Bool = false,
        chatComposer: Bool = false
    ) {
        let resolvedAnalytics = chat.captureAnalyticsContext(inherited: analyticsContext ?? chat.captureAnalyticsContext())
        let analyticsPresentation = resolvedAnalytics.beginPresentation()
        defer { analyticsPresentation.end() }

        let context = chat.context
        self.context = context
        self.chat = chat
        draft = ChatInteraction(chatLocation: chat.chatLocation, context: context)
        suggestions = InputContextHelper(chatInteraction: draft)
        self.resolvedTheme = presentation ?? theme
        self.analyticsContext = resolvedAnalytics
        self.storyAttachment = storyAttachment
        self.chatComposer = chatComposer
        self.appFile = appFile
        self.asMedia = appFile != nil ? true : asMedia
        self.caption = appFile != nil ? nil : caption
        self.attachments = PreviewSenderAttachments(appFile != nil ? [] : urls, state: .init(mode: .file))
        self.emojies = AppActions.perform(.previewSenderMakeEmojies, context, presentation ?? theme) ?? nil
        let captionSize = CGSize(width: 202, height: 34)
        self.textView = InputEditingSession(size: captionSize)

        draft.inheritedAnalyticsContext = resolvedAnalytics
        self.emoji?.analyticsContext = resolvedAnalytics
        configureTextView()
        configureContextInteraction()
        observePresentation()
        self.attachmentEdits.update(self._urls)
    }

    deinit {
        cleanup()
        disposable.dispose()
        archiveReadiness.dispose()
        inputSwapDisposable.dispose()
        mediaPreparationQueues.forEach { $0.cancelAllOperations(); $0.isSuspended = false }
        if !sent {
            for url in editedVideos.keys {
                PendingVideoRenders.shared.cancel(path: url.path)
            }
        }
    }

    func attach(modal: LoomScreenModal) {
        self.hostModal = modal
    }

    func handleAppear(modal: LoomScreenModal) {
        if !appearedOnce {
            appearedOnce = true
            mediaPreparationQueues.forEach { $0.isSuspended = false }
            LoomPopovers.closeAll(in: InputDataUIHooks.mainWindow())
            analyticsMediaJourney?.previewShown()
        }
        if let view = modal.screen.loomView {
            attachLoomView(view)
        }
        if !focusedOnce, AttachmentComposer.isFrontmost(modal), let window = modal.window {
            focusedOnce = true
            _ = window.makeFirstResponder(textView.responder)
        }
    }

    func attachLoomView(_ view: LoomView) {
        loomView = view
        if let window = view.handlerWindow {
            installWindowHandlers(on: window)
        }
    }

    func bindSendSourceValidation(_ isCurrent: @escaping () -> Bool) -> Bool {
        guard sendSourceValidation == nil, !pendingActions.isClosed, !sent else { return false }
        sendSourceValidation = isCurrent
        return true
    }

    private func validateSendSource() -> Bool {
        guard sendSourceValidation?() != false else {
            sendSourceValidation = { false }
            analyticsMediaJourney?.discard()
            return false
        }
        return true
    }

    private var lostSource: [Value] {
        ["sourceInvalid", .bool(chat.presentation.isTopicMode && chat.presentation.threadInfo == nil)]
    }

    func registerRowControl(_ control: PreviewSenderRowControl, forKey key: String) {
        rowControls[key] = Weak(control)
    }

    func unregisterRowControl(_ control: PreviewSenderRowControl, forKey key: String) {
        if rowControls[key]?.value === control {
            rowControls.removeValue(forKey: key)
        }
    }

    lazy var images = LoomChainedImageSource(.prefix("previewRendering:"), fallback: (context as? LoomUIContextProviding)?.loomImages) { [weak self] name, _, _, _, update in
        update(self?.image(name), false)
        return nil
    }

    func image(_ name: String) -> LoomPixelImage? {
        for case let item as MediaPreviewRowItem in rowItemsByKey.values where item.previewName == name {
            return item.renderingPreview
        }
        return nil
    }

    func rowItem(forKey key: String) -> (any PreviewSenderItem)? {
        rowItemsByKey[key]
    }

    func captionWidthDidChange(_ width: CGFloat) {
        guard width > 0, abs(width - captionWidth) > 0.5 else { return }
        captionWidth = width
        recomputeComposerHeight()
    }

    private func recomputeComposerHeight() {
        let height = storyAttachment
            ? inputTextViewSize(textView, width: captionWidth).0.height
            : textView.height(for: captionWidth)
        guard let next = policy.composerHeight(caption: height, current: composerHeight) else { return }
        composerHeight = next
        publishState()
    }

    func makeCaptionControl() -> PreviewSenderCaptionControl {
        let control = PreviewSenderCaptionControl(textView: textView)
        control.session = self
        captionControl = control
        return control
    }

    func updateHelperLayout() {
        if let view = loomView, let box = view.element(id: "composerBox") {
            let anchor = ensureHelperAnchor(in: view)
            anchor.frame = view.rect(of: box)
        }
        textInputSuggestionsView?.updateRect()
    }

    private func ensureHelperAnchor(in view: LoomView) -> LoomPresentationHost {
        if let helperAnchor, helperAnchor.superview === view {
            return helperAnchor
        }
        helperAnchor?.removeFromSuperview()
        let anchor = LoomPresentationHost(frame: .zero)
        view.addSubview(anchor)
        helperAnchor = anchor
        return anchor
    }

    private func configureTextView() {
        let myPeerColor = context.myPeer?.namePeerColor
        let colors: PeerNameColors.Colors
        if let myPeerColor {
            colors = context.peerNameColors.get(myPeerColor)
        } else {
            colors = .init(main: resolvedTheme.colors.accent)
        }
        textView.inputTheme = resolvedTheme.inputTheme.withUpdatedQuote(colors).withUpdatedPlaceholderColor(resolvedTheme.colors.darkGrayText)
        textView.interactions.max_height = 180
        textView.interactions.min_height = 40
        textView.context = context
        textView.isSecretChat = chat.peerId.namespace == Namespaces.Peer.SecretChat || isSecretChat
        textView.analyticsContextProvider = { [weak self] in
            guard let self else { return Analytics.shared.unresolvedContext() }
            return self.chat.captureAnalyticsContext(inherited: self.analyticsContext)
        }
        textView.interactions.inputDidUpdate = { [weak self] state in
            self?.handleCaptionUpdated(state)
        }
        textView.interactions.processEnter = { [weak self] event in
            self?.processEnter(event) ?? false
        }
        textView.interactions.processPaste = { [weak self] pasteboard in
            self?.processPaste(pasteboard) ?? false
        }
        textView.interactions.processAttriburedCopy = { attributedString in
            LinkHooks.executor?.copyAttributedString(attributedString) ?? false
        }

        if let caption {
            textView.set(caption, startsHistory: true)
        } else {
            let input = chat.presentation.interfaceState.inputState
            temporaryInputState = input
            setMessageEffect(chat.presentation.interfaceState.messageEffect)
            textView.set(input, startsHistory: true)
            chat.setSendWindowText { [weak draft] in draft?.presentation.effectiveInput }
            chat.update {
                $0.updatedInterfaceState { $0.withUpdatedInputState(ChatTextInputState()).withUpdatedMessageEffect(nil) }
            }
        }
        initialCaptionState = textView.inputTextState.textInputState().withUpdatedRange(0..<0)
        textView.placeholder = L.previewSender.commentPlaceholder
        recomputeComposerHeight()
    }

    private var isSecretChat: Bool { chat.peer?.isSecretChat == true }
    fileprivate var messageEffect: ChatInterfaceMessageEffect? { draft.presentation.interfaceState.messageEffect }

    private func setMessageEffect(_ effect: ChatInterfaceMessageEffect?) {
        draft.update { $0.updatedInterfaceState { $0.withUpdatedMessageEffect(effect) } }
    }

    private func configureContextInteraction() {
        draft.movePeerToInput = { [weak self] peer in
            guard let self else { return }
            let input = self.textView.inputTextState.textInputState(), state = self.draft.presentation.state
            let mention = state == .normal || state == .editing ? input.replacingMention(with: peer) : nil
            self.draft.update { $0.withUpdatedEffectiveInputState(mention ?? input) }
        }

        guard let emojies else { return }
        emojies.update(chat.peerId, { [weak self] emoji, _ in
            _ = self?.draft.appendText(Updated_ChatTextInputState(string: emoji))
            if let window = self?.textView.scrollView.window as? HandlerWindow ?? self?.hostModal?.window {
                _ = window.makeFirstResponder(self?.textView.responder)
            }
        }, { [weak self] sticker, _, _, _, _ in
            let text = (sticker.file._parse().customEmojiText ?? sticker.file._parse().stickerText ?? clown).fixed
            _ = self?.draft.appendText(.animated(sticker.file._parse(), text: text))
            if let window = self?.textView.scrollView.window as? HandlerWindow ?? self?.hostModal?.window {
                _ = window.makeFirstResponder(self?.textView.responder)
            }
        }, draft)
    }

    func installWindowHandlers(on window: HandlerWindow) {
        guard registeredWindow !== window else { return }
        registeredWindow?.removeAllHandlers(for: self)
        registeredWindow = window

        window.set(.E, [.command], with: self, priority: .high) { [weak self] _ -> KeyHandlerResult in
            guard let self, AttachmentComposer.isFrontmost(self.hostModal) else { return .rejected }
            let state = self.stateValue.with { $0.currentState }
            let medias = self.stateValue.with { $0.medias }
            if state.mode == .media, medias.count == 1, let media = medias.first, media is TelegramMediaImage || canEditPreviewVideo(media), let url = self._urls.first {
                self.runEditor(url, paint: false)
            }
            return .invoked
        }

        for key in [KeyboardKey.LeftArrow, .RightArrow] {
            window.set(key, nil, with: self, priority: .modal) { _ in .invokeNext }
        }
        for key in [KeyboardKey.UpArrow, .DownArrow] {
            window.set(key, nil, with: self, priority: .modal) { [weak self] _ in
                self?.suggestionResult != nil ? .rejected : .invokeNext
            }
        }

        window.set(.Tab, nil, with: self, priority: .modal) { [weak self] _ -> KeyHandlerResult in
            guard let self, AttachmentComposer.isFrontmost(self.hostModal) else { return .rejected }
            if window.focusTarget !== self.textView.responder {
                _ = window.makeFirstResponder(self.textView.responder)
            }
            return .invoked
        }

        window.set(.All, nil, with: self, priority: .modal) { [weak self] event -> KeyHandlerResult in
            guard let self, AttachmentComposer.isFrontmost(self.hostModal) else { return .rejected }
            return self.textView.inputViewProcessFormat(event) ? .invoked : .rejected
        }

        window.set(.pressure, with: self, priority: .high) { [weak self] event -> KeyHandlerResult in
            guard let self else { return .rejected }
            let location = event.locationInWindow
            for entry in self.rowEntries {
                if let rowView = self.rowControls[entry.key]?.value?.view {
                    let point = rowView.convert(location, from: nil)
                    if rowView.visibleRect.contains(point) {
                        rowView.deliver(event)
                        return .invoked
                    }
                }
            }
            if let firstKey = self.rowEntries.first?.key, let rowView = self.rowControls[firstKey]?.value?.view {
                rowView.deliver(event)
            }
            return .invoked
        }

    }

    private var previewWindowHeight: CGFloat? { (hostModal?.window ?? context.window).contentHost?.frame.height }

    fileprivate func startMediaPipelineIfNeeded() {
        guard !pipelineStarted else { return }
        pipelineStarted = true
        setupMediaPipeline()
    }

    fileprivate func setupMediaPipeline() {
        let actionsDisposable = DisposableSet()
        disposable.set(actionsDisposable)

        if let appFile {
            let height = policy.singleHeight(windowHeight: previewWindowHeight, composerHeight: composerHeight)
            let item = MediaPreviewRowItem(CGSize(width: 320, height: 300), media: appFile, context: context, isSpoiler: false, payAmount: nil, maxSingleHeight: height)
            let entry = PreviewSenderRowEntry(key: "appFile", item: item)
            rowEntries = [entry]
            rowItemsByKey = [entry.key: item]
            sendingState = .init(mode: .file)
            isReady = true
            return
        }

        let archiveRandomId = UInt32.random(in: .min ... .max)
        let isSecretRelated = chat.peerId.namespace == Namespaces.Peer.SecretChat
        let previousMedias = Atomic<[PreviewSenderPreparedMedia]>(value: [])

        let account = context.account

        let startPreparations: ([PreviewSenderMediaPreparation]) -> Void = { [stateValue, updateMedia, mediaPreparationQueues] preparations in
            for (index, preparation) in preparations.enumerated() {
                mediaPreparationQueues[index % mediaPreparationQueues.count].addOperation {
                    guard stateValue.with({ $0.medias.contains { $0 === preparation.original } }), let id = preparation.original.id?.id else { return }
                    let media = preparation.item.generateMedia(account: account, isSecretRelated: isSecretRelated, runQueue: nil, randomId: id)
                    updateMedia { state in
                        if let index = state.medias.firstIndex(where: { $0 === preparation.original }) { state.medias[index] = media }
                    }
                }
            }
        }

        let urlSignal = urlsAndStateValue.get() |> deliverOnPrepareQueue
        let urlsTransition: Signal<(EntryChanges<Media>, PreviewSenderAttachments.Request, [PreviewSenderMediaPreparation]), NoError> = urlSignal |> map { urlsAndState -> ([PreviewSenderPreparedMedia], PreviewSenderAttachments.Request) in
            let urls = urlsAndState.urls
            let state = urlsAndState.state
            let containers: [MediaSenderContainer] = state.mode == .archive ? [previewArchive(id: archiveRandomId, files: urls)]
                : urls.map { MediaSenderContainer(path: $0.path, isFile: state.mode == .file, fileName: urlsAndState.names[$0.path]) }
            let effectiveCollage = state.isCollage && urls.count > 1
            let previews = containers.enumerated().map { index, container in
                PreviewSenderPreparedMedia(container: container, index: index, isCollage: effectiveCollage, customPreview: urlsAndState.previews[container.path], photoLimit: state.photoLimit)
            }
            return (previews, urlsAndState)
        } |> map { previews, request in
            let (transition, preparations) = preparePreviewMedias(left: previousMedias.swap(previews), right: previews, isSecretRelated: isSecretRelated, account: account)
            return (transition, request, preparations)
        }

        actionsDisposable.add(urlsTransition.start(next: { [updateMedia] transition, request, preparations in
            updateMedia { $0.apply(transition: transition, originals: preparations.map(\.original), request: request) }
            startPreparations(preparations)
        }))

        archiveReadiness.retryFinished = { [weak self] in self?.flushPendingRenderSend() }
        actionsDisposable.add((combineLatest(statePromise.get(), appearanceSignal) |> deliverOnMainQueue).start(next: { [weak self] mediaState, _ in
            self?.applyMediaState(mediaState)
        }))

        prepareSenderOptions(_urls) { [weak self] options in
            guard let self else { return }
            guard let state = self.policy.initial(asMedia: self.asMedia, onlyMedia: options == [.media], canCollage: self.canCollage,
                wantsCollage: FastSettings.isNeedCollage, slowMode: self.chat.presentation.slowMode != nil, count: self._urls.count) else { return }
            self.sendingState = state
            self.submitMediaRequest()
        }
    }

    private func submitMediaRequest() {
        sendingState.photoLimit = FastSettings.photoDimension
        guard let request = attachments.request() else { return flushPendingRenderSend() }
        urlsAndStateValue.set(request)
    }

    private func isCurrentMedia(_ preview: PreviewSenderMediaState) -> Bool { attachments.isCurrent(preview.request) }

    private func applyMediaState(_ mediaState: PreviewSenderMediaState) {
        let state = mediaState.currentState
        let medias = mediaState.medias

        let archiveResources = medias.compactMap { ($0 as? TelegramMediaFile)?.resource as? LocalFileArchiveMediaResource }
        for resource in archiveResources where !cachedArchiveResources.contains(where: { $0.id == resource.id }) {
            cachedArchiveResources.append(resource)
        }
        guard isCurrentMedia(mediaState) else { return }
        archiveReadiness.observe(archiveResources, files: state.mode == .archive ? mediaState.urls : [], names: mediaState.request.names)

        let isPreparing = senderOptionsPending || mediaState.isPreparing
        if !isPreparing {
            flushPendingRenderSend()
        }

        rebuildRows(from: mediaState)

        if medias.isEmpty {
            closedDueToEmpty = true
        }

        isReady = true
        publishState()

        if scrollAfterTransition {
            scrollAfterTransition = false
            DispatchQueue.main.async { [weak self] in
                guard let self, let view = self.loomView, let scroll = view.firstScroll() else { return }
                let maxOffset = max(0, scroll.contentSize.height - scroll.frame.height)
                if maxOffset > 0 {
                    view.scroll(scroll, toOffset: maxOffset, animated: true)
                }
            }
        }
    }

    private func rebuildRows(from mediaState: PreviewSenderMediaState) {
        let state = mediaState.currentState, shown = mediaState.shown
        guard let plan = policy.rows(state, starts: shown.albums.flatMap { album in album.map { $0 == album.lowerBound || !shown[$0].isInteractiveMedia } }, urls: mediaState.urls.count, windowHeight: previewWindowHeight,
            composerHeight: composerHeight, singlePreview: LoomSkinHost.token("mediaSendDialog", screen: "media.preview_sender") == 1) else { return }
        let initialSize = CGSize(width: plan.previewWidth, height: 300)
        var nextEntries: [PreviewSenderRowEntry] = []

        switch plan.kind {
        case .archive:
            if !plan.parts.isEmpty, let media = shown.first {
                let item = MediaPreviewRowItem(initialSize, media: media, context: context, isSpoiler: false, payAmount: nil, maxSingleHeight: plan.maxHeight, delete: {})
                nextEntries.append(PreviewSenderRowEntry(key: "archive", item: item))
            }
        case .album, .single:
            for (row, indices) in plan.parts.enumerated() {
                let urls = indices.map { mediaState.urls[$0] }, url = urls[0], media = shown[indices.lowerBound]
                guard plan.kind == .album, media.isInteractiveMedia else {
                    let item = MediaPreviewRowItem(
                        initialSize, media: media, context: context, isSpoiler: isAttachmentSpoiler(state, url, media), payAmount: state.payAmount,
                        renderingPreview: plan.showsRenderingPreview ? mediaState.renderingPreviews[url] : nil, maxSingleHeight: plan.maxHeight,
                        edit: { [weak self] in self?.runEditor(url, paint: false) },
                        paint: { [weak self] in self?.runEditor(url, paint: true) },
                        delete: { [weak self] in self?.deleteUrl(url) }
                    )
                    nextEntries.append(PreviewSenderRowEntry(key: attachmentEdits.key(url), item: item))
                    continue
                }
                let messages = indices.map { index in
                    Message(shown[index], stableId: UInt32(index), messageId: MessageId(peerId: PeerId(0), namespace: 0, id: MessageId.Id(index)))
                }
                let item = MediaGroupPreviewRowItem(
                    initialSize,
                    messages: messages,
                    urls: urls, keyForURL: attachmentEdits.key,
                    renderingPreviews: mediaState.renderingPreviews,
                    spoilers: indices.map { isAttachmentSpoiler(state, mediaState.urls[$0], shown[$0]) },
                    payAmount: state.payAmount,
                    edit: { [weak self] url in self?.runEditor(url, paint: false) },
                    paint: { [weak self] url in self?.runEditor(url, paint: true) },
                    delete: { [weak self] url in self?.deleteUrl(url) },
                    context: context
                )
                nextEntries.append(PreviewSenderRowEntry(key: "group_\(row)", item: item))
            }
        }

        (rowEntries, rowPlan) = (nextEntries, plan)
        var nextItems: [String: any PreviewSenderItem] = [:]
        for entry in nextEntries {
            nextItems[entry.key] = entry.item
            if let album = entry.item as? MediaGroupPreviewRowItem {
                for (key, item) in album.items { nextItems[key] = item }
            }
        }
        rowItemsByKey = nextItems

        for (key, item) in nextItems {
            rowControls[key]?.value?.apply(item: item)
        }
    }

    private func cachedSenderOptions(_ urls: [URL]) -> [PreviewOptions] {
        senderOptionsCache.flatMap { $0.urls == urls ? $0.value : nil } ?? [.file]
    }

    private var canCollage: Bool { senderOptionsCache?.canCollage ?? true }

    private func prepareSenderOptions(_ urls: [URL], completion: @escaping ([PreviewOptions]) -> Void) {
        senderOptionsPending = true
        publishStateIfReady()
        let options = Signal<([PreviewOptions], Bool), NoError> { subscriber in
            subscriber.putNext((takeSenderOptions(for: urls), canCollagesFromUrl(urls)))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(filesQueue) |> deliverOnMainQueue
        senderOptionsDisposable.set(options.start(next: { [weak self] value, canCollage in
            guard let self, !self.pendingActions.isClosed, !self.sent, self._urls == urls else { return }
            self.senderOptionsCache = (urls, value, canCollage)
            self.senderOptionsPending = false
            self.publishStateIfReady()
            completion(value)
        }))
    }

    private var canHideAttachments: Bool {
        appFile == nil && !isSecretChat
    }

    private func isAttachmentSpoiler(_ state: PreviewSenderSendingState, _ url: URL, _ media: Media) -> Bool {
        canHideAttachments && state.canHaveSpoiler(media) && state.isSpoiler(url)
    }

    private func reconciledCollage(_ state: PreviewSenderSendingState, options: [PreviewOptions]) -> PreviewSenderSendingState {
        policy.reconciled(state, canCollage: canCollage, onlyMedia: options == [.media])
    }

    @discardableResult
    private func updateAttachments(_ update: (inout PreviewSenderAttachments) -> Bool) -> Bool {
        let isChanged = update(&attachments)
        if isChanged { pendingActions.invalidate() }
        attachmentEdits.update(_urls)
        prepareSenderOptions(_urls) { [weak self] options in
            guard let self else { return }
            self.sendingState = self.reconciledCollage(self.sendingState, options: options)
            self.submitMediaRequest()
        }
        return isChanged
    }

    private func updateInteractiveState(_ update: (inout PreviewSenderSendingState) -> Void) {
        var requested = sendingState
        update(&requested)
        sendingState = reconciledCollage(requested, options: cachedSenderOptions(_urls))
        if let view = loomView, let scroll = view.firstScroll() {
            view.scroll(scroll, toOffset: 0, animated: true)
        }
        pendingActions.invalidate()
        submitMediaRequest()
    }

    private func updateCustomPreview(_ path: String, _ preview: String?) -> Bool {
        guard attachments.setPreview(preview, for: path) else { return false }
        pendingActions.invalidate()
        submitMediaRequest()
        return true
    }

    private func deleteUrl(_ url: URL) {
        if updateAttachments({ $0.remove(url) }) {
            analyticsMediaJourney?.step(.removeMedia)
            analyticsMediaJourney?.selected(count: _urls.count, mode: sendingState.analyticsMode)
        }
        if editedVideos.removeValue(forKey: url) != nil { PendingVideoRenders.shared.cancel(path: url.path) }
    }

    func moveAttachment(from: String, to: String) {
        guard let fromIndex = _urls.firstIndex(where: { attachmentEdits.key($0) == from }),
              let toIndex = _urls.firstIndex(where: { attachmentEdits.key($0) == to }) else { return }
        reorderIndex(from: fromIndex, to: toIndex)
    }

    func reorderIndex(from: Int, to: Int) {
        guard let urls = attachments.moved(from: from, to: to) else { return }
        if updateAttachments({ $0.set(urls) }) { analyticsMediaJourney?.step(.reorderMedia) }
    }

    private func canAcceptAdditionalMedia() -> Bool {
        guard let file = appFile else { return true }
        return file.isAnimated || file.isVideo
    }

    private func promoteAppFileAndInsert(_ list: [URL], route: AnalyticsMediaJourney.Spec.Step) {
        guard !pendingActions.isClosed, !sent, let file = appFile, canAcceptAdditionalMedia(), !list.isEmpty else { return }
        let filePath = context.account.postbox.mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1) |> map { $0.path }
        appFilePromoteDisposable.set((filePath |> deliverOnMainQueue).start(next: { [weak self] path in
            guard let self, !self.pendingActions.isClosed, !self.sent, self.appFile != nil else { return }
            let named = file.fileName?.pathWithSingleSlashes.pathExtension ?? ""
            let ext = !named.isEmpty ? named : file.mimeType.hasSuffix("gif") ? "gif" : "mp4"
            let tempUrl = URL(fileURLWithPath: NSTemporaryDirectory() + "tg_preview_\(file.fileId.id)_\(UInt32.random(in: .min ... .max)).\(ext)")
            do {
                try MediaBoxContent.copyItem(atPath: path, toPath: tempUrl.path)
            } catch {
                Platform.current.sounds.beep()
                return
            }
            self.promotedAppFileUrls.append(tempUrl)
            self.appFile = nil
            _ = self.attachments.set([tempUrl] + list)
            self.attachmentEdits.update(self._urls)
            self.scrollAfterTransition = true
            self.setupMediaPipeline()
            self.analyticsMediaJourney?.step(route)
            self.analyticsMediaJourney?.selected(count: self._urls.count, mode: self.sendingState.analyticsMode)
            self.publishStateIfReady()
        }))
    }

    func insertAdditionUrls(_ list: [URL], route: AnalyticsMediaJourney.Spec.Step) {
        guard !pendingActions.isClosed, !sent else { return }
        if appFile != nil { return promoteAppFileAndInsert(list, route: route) }
        scrollAfterTransition = true
        if !updateAttachments({ $0.add(list) }) {
            scrollAfterTransition = false
            if !list.isEmpty {
                switch route {
                case .addPaste: analyticsMediaJourney?.step(.addPasteUnchanged)
                case .addDrop: analyticsMediaJourney?.step(.addDropUnchanged)
                default: break
                }
            }
            Platform.current.sounds.beep()
        } else {
            analyticsMediaJourney?.step(route)
            analyticsMediaJourney?.selected(count: _urls.count, mode: sendingState.analyticsMode)
        }
    }

    func holdDrop() { heldDrop = chat.captureDeferredSendAction() }

    func chooseAttachments(replacing key: String? = nil) {
        guard !pendingActions.isClosed, !sent, canAcceptAdditionalMedia() else { return }
        let current = capturePendingAction()
        FeatureFilePanelsHooks.filePanel(allowMultiple: key == nil, for: context.window, analyticsContext: analyticsContext) { [weak self] paths in
            guard let self, let paths, !paths.isEmpty, current(), self.canAcceptAdditionalMedia() else { return }
            self.pick(paths.map { URL(fileURLWithPath: $0, isDirectory: false) }) { [weak self] urls in
                guard let self, let url = urls.first else { return }
                guard let key else { return self.insertAdditionUrls(urls, route: .addPicker) }
                guard !self.renderWait.isRendering, let old = self._urls.first(where: { self.attachmentEdits.key($0) == key }), !self._urls.contains(url) else { return }
                if self.editedVideos.removeValue(forKey: old) != nil { PendingVideoRenders.shared.cancel(path: old.path) }
                self.updateAttachments { $0.replace(old, with: url, keepsPreview: false) }
            }
        }
    }

    func addDroppedFiles(_ paths: [String]) {
        let dropAction = heldDrop
        heldDrop = nil
        guard !pendingActions.isClosed, !sent, canAcceptAdditionalMedia(), !paths.isEmpty, dropAction?.takeIfCurrent() == true else { return }
        pick(paths.map { URL(fileURLWithPath: $0, isDirectory: false) }) { [weak self] urls in
            if !urls.isEmpty { self?.insertAdditionUrls(urls, route: .addDrop) }
        }
    }

    private func pick(_ urls: [URL], then: @escaping ([URL]) -> Void) {
        let chatAction = chat.captureDeferredSendAction()
        draft.pickFiles(urls) { [weak self] urls in
            guard let self, !self.pendingActions.isClosed, !self.sent, chatAction.takeIfCurrent() else { return }
            then(urls)
        }
    }

    private func capturePendingAction() -> () -> Bool {
        let previewAction = pendingActions.capture()
        let chatAction = chat.captureDeferredSendAction()
        return { previewAction() && chatAction.takeIfCurrent() }
    }

    private func capturePendingSendAction() -> () -> Bool {
        let pendingAction = capturePendingAction()
        return { [weak self] in self?.validateSendSource() == true && pendingAction() }
    }

    private func startRenderingEdit(cancel: @escaping () -> Void) {
        renderWait.start()
        publishStateIfReady()
        offerRenderCancel(cancel)
    }

    private func offerRenderCancel(_ cancel: @escaping () -> Void) {
        renderCancelDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(2.0, queue: .mainQueue())).start(next: { [weak self] in
            guard let self, self.renderWait.offerCancel(cancel) else { return }
            self.publishStateIfReady()
        }))
    }

    private func finishRenderingEdit(applied: Bool) {
        guard renderWait.finish() else { return }
        renderCancelDisposable.set(nil)
        if applied { flushPendingRenderSend() }
        let isRefused = !applied && renderWait.dropSend()
        publishStateIfReady()
        if isRefused { loomView?.shake(id: "sendButton") }
    }

    private func flushPendingRenderSend() {
        let preview = stateValue.with { $0 }
        guard let send = renderWait.takeSend(when: { !archiveReadiness.isRetrying && !senderOptionsPending && isCurrentMedia(preview) && !preview.isPreparing }) else { return }
        publishStateIfReady()
        send()
    }

    func cancelRender() {
        renderWait.cancel?()
    }

    func setMode(_ name: String) {
        guard let mode = PreviewSenderSendingState.Mode(rawValue: name) else { return }
        if mode != sendingState.mode {
            analyticsMediaJourney?.step(mode == .media ? .selectMedia : mode == .archive ? .selectArchive : .selectFile)
        }
        updateInteractiveState { $0.mode = mode }
    }

    func setCollage(_ grouped: Bool) {
        if grouped != sendingState.isCollage { analyticsMediaJourney?.step(grouped ? .selectGrouped : .selectUngrouped) }
        updateInteractiveState { $0.wantsCollage = grouped }
    }

    func setSpoiler(_ key: String?, hidden: Bool) {
        guard !pendingActions.isClosed, !sent, canHideAttachments else { return }
        if let key {
            let preview = stateValue.with { $0 }
            guard preview.urls == _urls, preview.urls.count == preview.medias.count,
                  let index = _urls.firstIndex(where: { attachmentEdits.key($0) == key }),
                  sendingState.canHaveSpoiler(preview.medias[index]), !preview.isWaiting(preview.medias[index]) else { return }
            sendingState.setSpoiler(hidden, for: _urls[index])
            pendingActions.invalidate()
            submitMediaRequest()
        } else {
            updateInteractiveState { $0.setSpoilers(hidden) }
        }
        analyticsMediaJourney?.step(.toggleSpoiler)
    }

    func togglePaid() {
        guard !pendingActions.isClosed, !sent else { return }
        if sendingState.payAmount == nil {
            let childAction = PreviewSenderChildAction(context: analyticsContext, isCurrent: capturePendingAction())
            analyticsMediaJourney?.step(.openPrice)
            guard let controller = LoomScreens.controller(
                "media.paidprice", context: context,
                onResult: { [weak self] result in
                    childAction.resolve {
                        guard let self, !self.pendingActions.isClosed, !self.sent else { return }
                        if result == .null {
                            self.analyticsMediaJourney?.step(.cancelPrice)
                            return
                        }
                        guard case let .int(rawAmount) = result, rawAmount > 0 else { return }
                        let amount = Int64(rawAmount)
                        let previous = self.sendingState.payAmount
                        self.updateInteractiveState { $0.setPrice(amount) }
                        if previous != amount, self.sendingState.payAmount == amount {
                            self.analyticsMediaJourney?.step(.applyPrice)
                        }
                    }
                },
                onClose: { childAction.dismissed() }
            ) as? LoomScreenModal else {
                childAction.dismissed()
                return
            }
            controller.analyticsContext = analyticsContext
            controller.screen.analyticsContext = analyticsContext
            let onDeinit = controller.onDeinit
            controller.onDeinit = {
                onDeinit?()
                childAction.dismissed()
            }
            LoomScreens.present(controller, for: context.window)
        } else {
            updateInteractiveState { $0.setPrice(nil) }
            analyticsMediaJourney?.step(.removePrice)
        }
    }

    func editVideoCover() {
        guard !pendingActions.isClosed, !sent else { return }
        guard !renderWait.isRendering else { return Platform.current.sounds.beep() }
        let medias = stateValue.with { $0.medias }
        guard let url = _urls.first, let media = medias.first as? TelegramMediaFile, media.isVideo else { return }
        guard let edit = attachmentEdits.begin(for: url, urls: _urls) else { return }
        editorDisposable.set(nil)
        let selectionAction = capturePendingAction()
        analyticsMediaJourney?.step(.openCoverPicker)
        FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts, allowMultiple: false, for: context.window, analyticsContext: analyticsContext, cancelled: { [weak self] in
            guard selectionAction(), edit.cancel() else { return }
            self?.analyticsMediaJourney?.step(.cancelCoverPicker)
        }, completion: { [weak self] files in
            guard let self, !self.pendingActions.isClosed, !self.sent, selectionAction(), edit.isActive else { return }
            guard let files else {
                edit.discard()
                return
            }
            guard let first = files.first else {
                edit.discard()
                self.analyticsMediaJourney?.blocked(.emptySelection)
                return
            }
            let presentation = self.analyticsContext.beginPresentation()
            defer { presentation.end() }
            let dimensions = media.dimensions?.size
            let resultAction = self.chat.captureDeferredSendAction()
            let active = Atomic(value: true)
            let input = URL(fileURLWithPath: first)
            isolatedEditorImage(contentsOf: input) { [weak self] image in
                guard let self, !self.pendingActions.isClosed, !self.sent, edit.isActive, resultAction.isAvailable, self._urls.contains(url) else {
                    edit.discard()
                    return
                }
                let size: Value = dimensions.map { [.double($0.width), .double($0.height)] } ?? .null
                let editor = image.flatMap { image in
                    LoomScreens.open("avatar.editimage", context: self.context, state: ["fixedSize": size],
                        native: ["url": input, "image": image, "analyticsContext": self.analyticsContext], style: .alert,
                        onClose: { _ = active.swap(false); edit.discard() }) { [weak self] result in
                        if result == "cancelled", edit.cancel(), resultAction.takeIfCurrent() { self?.analyticsMediaJourney?.step(.cancelEditor) }
                        guard let self, let new = result.fileURL, active.swap(false) else { return }
                        let presentation = self.analyticsContext.beginPresentation()
                        defer { presentation.end() }
                        guard !self.pendingActions.isClosed, !self.sent, edit.apply(), resultAction.takeIfCurrent(), self._urls.contains(url) else { return }
                        if self.updateCustomPreview(url.path, new.path) { self.analyticsMediaJourney?.step(.applyCover) }
                    }
                }
                guard editor != nil else {
                    edit.discard()
                    self.analyticsMediaJourney?.blocked(.preparation)
                    return
                }
                self.editorDisposable.set(ActionDisposable { _ = active.swap(false) })
                self.analyticsMediaJourney?.step(.openEditor)
            }
        })
    }

    func removeVideoCover() {
        guard !pendingActions.isClosed, !sent else { return }
        guard !renderWait.isRendering else { return Platform.current.sounds.beep() }
        guard let url = _urls.first else { return }
        guard let edit = attachmentEdits.begin(for: url, urls: _urls), edit.apply() else { return }
        editorDisposable.set(nil)
        if updateCustomPreview(url.path, nil) { analyticsMediaJourney?.step(.removeCover) }
    }

    func openPrimaryEditor() {
        guard let url = _urls.first else { return }
        runEditor(url, paint: false)
    }

    private func runEditor(_ url: URL, paint: Bool) {
        guard !pendingActions.isClosed, !sent else { return }
        guard !renderWait.isRendering else { return Platform.current.sounds.beep() }
        let editedData = stateValue.with { $0.editedData }
        if MIMEType(url.path).hasPrefix("video/"), editedData[url] == nil {
            return runVideoEditor(url)
        }
        guard let edit = attachmentEdits.begin(for: url, urls: _urls) else { return }
        pendingActions.invalidate()
        editorDisposable.set(nil)
        let chatAction = chat.captureDeferredSendAction()
        let existingData = editedData[url]
        let originalUrl = existingData.flatMap { PreviewSenderImageEditorHooks.shared.originalUrl($0) } ?? url
        let decoded: Signal<LoomPixelImage?, NoError> = Signal { subscriber in
            subscriber.putNext(isolatedEditorImage(contentsOf: originalUrl))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(resourcesQueue) |> deliverOnMainQueue
        editorDisposable.set(decoded.start(next: { [weak self] image in
            guard let self, !self.pendingActions.isClosed, !self.sent, edit.isActive else { return }
            guard let image else {
                edit.discard()
                return
            }
            self.pendingActions.invalidate()
            let presentation = self.analyticsContext.beginPresentation()
            defer { presentation.end() }

            if paint {
                let request = PreviewSenderPaintRequest(
                    context: self.context,
                    url: originalUrl,
                    existingData: existingData,
                    image: image,
                    analyticsContext: self.analyticsContext,
                    onCancelled: { [weak self] in
                        guard edit.isActive else { return }
                        edit.discard()
                        guard chatAction.takeIfCurrent() else { return }
                        self?.analyticsMediaJourney?.step(.cancelEditor)
                    },
                    beginExport: { [weak self] in
                        guard let self, !self.pendingActions.isClosed, !self.sent else { return false }
                        return edit.commit() && edit.startRendering()
                    },
                    setDisposable: { [weak self] disposable in
                        self?.editorDisposable.set(disposable)
                    },
                    startRendering: { [weak self] cancel in
                        self?.startRenderingEdit(cancel: { [weak self] in
                            _ = self?.renderWait.dropSend()
                            self?.editorDisposable.set(nil)
                            cancel()
                        })
                    },
                    updatePreview: { [weak self] preview in
                        self?.updateMedia { $0.renderingPreviews[url] = preview }
                    },
                    finishRendering: { [weak self] applied in
                        self?.finishRenderingEdit(applied: applied)
                    },
                    applyResult: { [weak self] new, editedData in
                        guard let self, !self.pendingActions.isClosed, !self.sent, edit.apply(), chatAction.takeIfCurrent() else {
                            return false
                        }
                        self.applyEditedImage(new, editedData, for: url)
                        return true
                    },
                    retryEditing: {
                        edit.retryEditing()
                    }
                )
                guard let editor = PreviewSenderImageEditorHooks.shared.paint(request) else { return }
                self.analyticsMediaJourney?.step(.openEditor)
                LoomScreens.present(editor, for: self.context.window, style: .alert)
            } else {
                let active = Atomic(value: true)
                let edits = Atomic<(any Equatable)?>(value: nil)
                let editor = LoomScreens.open("avatar.editimage", context: self.context,
                    state: ["canCutOut": .bool(self.chat.photoStickerSender != nil), "allowsAnimation": true],
                    native: ["url": originalUrl, "data": existingData?.unwrap(as: Any.self) as Any, "image": image, "analyticsContext": self.analyticsContext, "edits": edits],
                    style: .alert, onClose: { _ = active.swap(false) }) { [weak self] result in
                    if result == "cancelled", edit.cancel(), chatAction.takeIfCurrent() { self?.analyticsMediaJourney?.step(.cancelEditor) }
                    guard let self, let new = result.fileURL, active.swap(false) else { return }
                    let editedData = edits.swap(nil)
                    let presentation = self.analyticsContext.beginPresentation()
                    defer { presentation.end() }
                    guard !self.pendingActions.isClosed, !self.sent, edit.apply(), chatAction.takeIfCurrent() else { return }
                    self.applyEditedImage(new, editedData.map { OpaqueEditedImageData($0) }, for: url)
                }
                guard editor != nil else { return }
                self.editorDisposable.set(ActionDisposable { _ = active.swap(false) })
                self.analyticsMediaJourney?.step(.openEditor)
            }
        }))
    }

    private func applyEditedImage(_ new: URL, _ data: OpaqueEditedImageData?, for url: URL) {
        guard _urls.contains(url) else { return }
        updateMedia { $0.editedData[new] = data }
        updateAttachments { $0.edit(url, into: new, keepsPreview: false) }
        analyticsMediaJourney?.step(.applyEditor)
        context.engine.accountData.addAppLogEvent(time: Date().timeIntervalSince1970, type: "image_editor_used", peerId: context.account.peerId, data: [:])
    }

    private func runVideoEditor(_ url: URL) {
        guard !pendingActions.isClosed, !sent, let edit = attachmentEdits.begin(for: url, urls: _urls) else { return }
        pendingActions.invalidate()
        editorDisposable.set(nil)
        let chatAction = chat.captureDeferredSendAction()
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        let onCancelled: () -> Void = { [weak self] in
            guard edit.cancel(), chatAction.takeIfCurrent() else { return }
            self?.analyticsMediaJourney?.step(.cancelEditor)
        }
        let completion: (URL, Any?) -> Void = { [weak self] new, data in
            guard let self, !self.pendingActions.isClosed, !self.sent, edit.apply(), chatAction.takeIfCurrent(), self._urls.contains(url) else {
                return
            }
            if new != url, self.editedVideos[url] != nil {
                PendingVideoRenders.shared.cancel(path: url.path)
            }
            self.editedVideos.removeValue(forKey: url)
            if let data {
                self.editedVideos[new] = data
            }
            self.updateAttachments { $0.edit(url, into: new, keepsPreview: true) }
            if let rendered = PendingVideoRenders.shared.result(for: new.path) {
                self.presentationDisposables.add((rendered |> deliverOnMainQueue).start(next: { [weak self] _ in
                    guard let self, self.isReady else { return }
                    self.rebuildRows(from: self.stateValue.with { $0 })
                }))
            }
            self.analyticsMediaJourney?.step(.applyEditor)
        }
        guard let editor = PreviewSenderImageEditorHooks.shared.editVideo(context, url, editedVideos[url], analyticsContext, onCancelled, completion) else {
            edit.discard()
            return
        }
        analyticsMediaJourney?.step(.openEditor)
        LoomScreens.present(editor, for: context.window, style: .alert)
    }

    func showEmoji(anchorId: String, call: LoomCall) {
        guard let emoji, let view = (call.origin as? LoomView) ?? loomView, view.element(id: anchorId) != nil else { return }
        LoomPopovers.show(emoji, in: view, element: anchorId)
    }

    private func makeEffectPremiumAction() -> () -> Void {
        let journey = analyticsMediaJourney
        let isCurrent = capturePendingAction()
        return { [weak self] in
            guard let self, !self.pendingActions.isClosed, !self.sent, isCurrent() else { return }
            journey?.step(.openEffectPremium)
            self.context.showPremium(.message_effects, analyticsContext: self.analyticsContext)
        }
    }

    func openSendMenu(event: String, anchorId: String, entries: [Value], showEffects: Bool, effectsTitle: String, call: LoomCall) {
        guard let view = (call.origin as? LoomView) ?? loomView, let anchorControl = view.popoverAnchor(id: anchorId) else { return }
        guard chat.peer != nil, chat.presentation.slowMode?.hasLocked != true, chat.presentation.state == .normal else { return }

        let triggerEvent: PlatformInputEvent?
        if let menuEvent = view.menuInput {
            triggerEvent = menuEvent
        } else if let current = Platform.current.input.currentEvent, current.hostWindow === view.hostWindow, current.kind == .mouseDown || current.kind == .rightMouseDown {
            triggerEvent = current
        } else if let window = view.hostWindow {
            let point = view.convert(CGPoint(x: anchorControl.frame.midX, y: anchorControl.frame.midY), to: nil)
            triggerEvent = Platform.current.input.pointerEvent(.mouseDown, at: point, in: window)
        } else { return }
        guard let triggerEvent else { return }

        let items = LoomMenuHost.items(.list(entries)) { id in call.send(event, [id]) }

        let reactions: Signal<[AvailableMessageEffects.MessageEffect], NoError> = context.engine.stickers.availableMessageEffects() |> map { $0?.messageEffects ?? [] } |> deliverOnMainQueue |> take(1)

        let peerId = chat.peerId
        let context = self.context
        let resolvedTheme = self.resolvedTheme
        _ = reactions.startStandalone(next: { [weak self, weak anchorControl] reactions in
            guard let self, let anchorControl, anchorControl.window != nil else { return }
            let openPremium = self.makeEffectPremiumAction()
            let current = self.messageEffect
            let updateEffect: (Int64, CGRect?) -> Void = { [weak self] fileId, fromRect in
                let effect = reactions.first(where: { $0.effectSticker.fileId.id == fileId })
                let current = self?.messageEffect
                self?.setMessageEffect(effect.flatMap { $0 == current?.effect ? nil : ChatInterfaceMessageEffect(effect: $0, fromRect: fromRect) })
            }

            let panel = PreviewSenderChatHooks.shared.makeMessageEffectsPanel(context, peerId, reactions, current, resolvedTheme, effectsTitle, openPremium, updateEffect)

            LoomMenuHost.present(items, event: triggerEvent, for: anchorControl, topWindow: showEffects ? panel : nil, bottomAnchor: anchorId != "actionsButton")
        })
    }

    private func mediaSendFlightRect() -> (LoomView, CGRect)? {
        guard let view = loomView else { return nil }
        var rect: CGRect?
        for (key, item) in rowItemsByKey where item is MediaPreviewRowItem {
            guard let surface = rowControls[key]?.value?.view, !surface.isHidden else { continue }
            let frame = view.convert(surface.bounds, from: surface)
            rect = rect.map { $0.union(frame) } ?? frame
        }
        guard let rect, let viewport = view.element(id: "mediaScroll") else { return nil }
        return (view, rect.intersection(view.rect(of: viewport)))
    }

    private func shakeRow(at index: Int) {
        if let row = rowPlan?.row(of: index), rowEntries.indices.contains(row) { rowControls[rowEntries[row].key]?.value?.shake() }
    }

    private func submitVia(from name: String) -> AnalyticsMediaJourney.Spec.SubmitVia {
        switch name {
        case "sendControl": return .sendControl
        case "sendMenu": return .sendMenu
        case "enter": return .enter
        case "cmdEnter": return .cmdEnter
        default: return .unknown
        }
    }

    func prepareSend(event: String, call: LoomCall) {
        guard !pendingActions.isClosed, !sent, !draft.holdsSending() else { return }
        let bypassAgent = agentCaptionBypass
        agentCaptionBypass = false
        guard validateSendSource() else { return call.send(event, lostSource) }
        if appFile == nil, !senderOptionsPending { submitMediaRequest() }
        if appFile == nil, renderWait.isRendering || senderOptionsPending || stateValue.with({ !isCurrentMedia($0) || $0.isPreparing }) || archiveReadiness.retry() {
            let current = renderWait.isRendering ? nil : pendingActions.capture()
            renderWait.hold {
                guard current?() != false else { return }
                call.send(event, [.string("resend"), .string("")])
            }
            publishStateIfReady()
            return
        }
        if !bypassAgent, beginAgentCaption(resend: { call.send(event, [.string("resend"), .string("")]) }) { return }
        pendingActions.invalidate()
        analyticsMediaJourney?.retrySubmissionIfBlocked()
        call.send(event, [.string("ready"), .string("")])
    }

    func send(event: String, silent: Bool, schedule: String, asSpoiler: Bool?, viaName: String, call: LoomCall) {
        guard !pendingActions.isClosed, !sent else { return }
        guard validateSendSource() else { return call.send(event, lostSource) }
        let via = submitVia(from: viaName)

        if schedule == "pick" {
            guard let peer = chat.peer else { return }
            let scheduleAction = capturePendingAction()
            analyticsMediaJourney?.step(.openSchedule)
            FeatureNavigationAppActions.selectDateObserved(context, context.window, nil, nil, .schedule(peer.id), analyticsContext: analyticsContext, selectedAt: { [weak self] date, repeatPeriod in
                guard scheduleAction() else { return }
                self?.executeSend(event: event, silent: silent, atDate: ChatInteraction.Schedule(date: date, repeatPeriod: repeatPeriod), asSpoiler: asSpoiler, via: via, call: call)
            }, cancelled: { [weak self] in
                guard scheduleAction() else { return }
                self?.analyticsMediaJourney?.step(.cancelSchedule)
            }, dismissed: { [journey = analyticsMediaJourney] in
                guard scheduleAction() else { return }
                journey?.discard()
            })
            return
        }

        let atDate: ChatInteraction.Schedule? = schedule == "online" ? ChatInteraction.Schedule(date: Date(timeIntervalSince1970: TimeInterval(scheduleWhenOnlineTimestamp)), repeatPeriod: nil) : nil
        executeSend(event: event, silent: silent, atDate: atDate, asSpoiler: asSpoiler, via: via, call: call)
    }

    private func preparedInput(_ state: Updated_ChatTextInputState) -> ChatTextInputState {
        let input = state.textInputState().subInputState(from: NSMakeRange(0, state.length))
        return input.attributes.isEmpty ? ChatTextInputState(inputText: input.inputText.trimmed) : input
    }

    private func executeSend(event: String, silent: Bool, atDate: ChatInteraction.Schedule?, asSpoiler: Bool?, via: AnalyticsMediaJourney.Spec.SubmitVia, call: LoomCall, checked: Set<URL> = []) {
        guard !pendingActions.isClosed, !sent, !draft.holdsSending(), !senderOptionsPending else { return }
        guard validateSendSource() else { return call.send(event, lostSource) }

        let inputState = textView.interactions.presentation
        var input = preparedInput(inputState)
        if let appFile {
            if let text = chat.presentation.sendRefusal(for: appFile) { return refuse(.banned(text, items: [0], boosts: nil), event: event, call: call) }
            let caption: ChatTextInputState? = input.inputText.isEmpty ? nil : input
            sent = true
            pendingActions.invalidate()
            if atDate == nil, let source = mediaSendFlightRect() {
                chat.sendFlight?.launch(from: source.0, rect: source.1)
            }
            chat.setSendWindowText { nil }
            chat.sendAppFileObserved(appFile, silent, nil, false, nil, caption, atDate, effect: draft.presentation.messageEffect, analyticsContext: analyticsContext)
            emoji?.closePopover()
            cleanup()
            call.send(event, [.string("sent"), .string("")])
            return
        }

        let preview = stateValue.with { $0 }, state = preview.currentState, medias = preview.medias, peer = chat.peer, cachedData = chat.presentation.cachedData
        let check = PreviewSenderSendCheck(count: medias.count, firstTakesCaption: medias.first?.canHaveCaption == true, isCollage: state.isCollage,
            slowMode: chat.presentation.slowMode.map { $0.hasLocked ? .locked : .active }, typedLength: inputState.length, hasText: !input.inputText.isEmpty)
        let refusal = check.refusal(isReady: isCurrentMedia(preview) && !preview.isPreparing, boosts: cachedData is CachedChannelData ? chat.presentation.totalBoostNeed : nil,
            archive: { ((medias[$0] as? TelegramMediaFile)?.resource as? LocalFileArchiveMediaResource).map { archiveReadiness.state($0.id) } ?? .ready }, ban: { item, boosts in
                chat.presentation.sendRefusal(for: item.map { medias[$0] }, cachedData: boosts.flatMap { (cachedData as? CachedChannelData)?.withUpdatedAppliedBoosts($0) })
            })
        if let refusal { return refuse(refusal, event: event, call: call) }
        let sources = medias.compactMap { media -> (URL, Int64?)? in
            let resource = (media as? TelegramMediaFile)?.resource
            let path = (resource as? LocalFileReferenceMediaResource)?.localFilePath ?? (resource as? LocalPathMediaResource)?.path
            // An edited video that is still rendering has no file yet.
            return path.flatMap { PendingVideoRenders.shared.info(for: $0) == nil ? (URL(fileURLWithPath: $0, isDirectory: false), (resource as? LocalFileReferenceMediaResource)?.size) : nil }
        }
        if !checked.isSuperset(of: sources.map(\.0)) {
            return checkBeforeSend(sources) { [weak self] sent in
                guard let self else { return }
                if let sent { return self.executeSend(event: event, silent: silent, atDate: atDate, asSpoiler: asSpoiler, via: via, call: call, checked: sent) }
                self.refuse(.preparing, event: event, call: call)
            }
        }
        let additionalMessage = check.sendsTextApart ? input : nil
        if additionalMessage != nil { input = ChatTextInputState() }

        let spoilers = canHideAttachments ? state.spoilers(preview.urls, count: medias.count, hide: asSpoiler) { Sender.canHaveSpoiler(medias[$0]) } : []
        guard let delivery = policy.delivery(state, count: medias.count) else {
            return call.send(event, PreviewSenderSendCheck.Refusal.preparing.answer)
        }
        let effect = draft.presentation.messageEffect, submissionAction = capturePendingSendAction(), submissionContext = analyticsContext
        let invoke: (Bool?) -> Void = { [weak self] alwaysPaidMessage in
            guard let self, !self.pendingActions.isClosed, !self.sent, (self.hostModal?.window ?? self.loomView?.window) != nil, submissionAction() else { return }
            self.sent = true
            self.pendingActions.invalidate()
            if let alwaysPaidMessage { self.chat.update { $0.withUpdatedAlwaysPaidMessage(alwaysPaidMessage) } }
            self.analyticsMediaJourney?.selected(count: self._urls.count, mode: state.analyticsMode)
            let submission = self.analyticsMediaJourney?.beginSubmission(parts: delivery.parts.count + 1, via: via, scheduled: atDate != nil, silent: silent)
            self.chat.setSendWindowText { nil }
            self.chat.sendMessageObserved(silent, atDate, effect, submission: submission, part: 0)
            if atDate == nil, let source = self.mediaSendFlightRect() { self.chat.sendFlight?.launch(from: source.0, rect: source.1) }
            for (index, part) in delivery.parts.enumerated() {
                guard self.validateSendSource() else {
                    submission?.discard()
                    break
                }
                let batch: [Media] = state.payAmount.map { amount in
                    part.paid.map { TelegramMediaPaidContent(amount: amount, extendedMedia: medias[$0].map { .full(media: $0) }) }
                } ?? Array(medias[part.items])
                self.chat.sendMediasObserved(batch, index == 0 ? input : .init(), part.isAlbum,
                    index == 0 ? additionalMessage : nil, silent, atDate, false, effect, delivery.leading,
                    submission: submission, part: index + 1, spoilerIndices: Set(spoilers.indices.filter { spoilers[$0] }))
            }
            self.emoji?.closePopover()
            self.cleanup()
            call.send(event, [.string("sent"), .string("")])
        }

        guard peer != nil, let payStars = chat.presentation.sendPaidMessageStars,
              let payment = check.payment(price: payStars.value, balance: chat.presentation.starsState?.balance.value, commentParts: additionalMessage.map(chatPaidMessageTextCount) ?? 0) else { return invoke(nil) }
        let pay: (Bool?) -> Void = { [context] alwaysPaidMessage in
            if payment.isCovered { return invoke(alwaysPaidMessage) }
            guard submissionAction() else { return }
            context.showStars(.buy(amount: Int64(payment.stars)), analyticsContext: submissionContext)
        }
        if chat.presentation.alwaysPaidMessage { return pay(nil) }
        paymentConfirmation = (submissionContext, { [weak self] result in
            guard let self, !self.pendingActions.isClosed, !self.sent, chatPaidMessagePriceIsCurrent(self.chat, payStars) else { return }
            pay(result == .thrid)
        }, { [weak self] in
            guard submissionAction() else { return }
            self?.analyticsMediaJourney?.step(.cancelConfirmation)
        }, { [journey = analyticsMediaJourney] in
            if submissionAction() { journey?.discard() }
        })
        call.send(event, [.string("confirmPayment"), .record(["messages": .int(payment.messages), "stars": .int(payment.stars)])])
    }

    private func checkBeforeSend(_ sources: [(url: URL, size: Int64?)], then: @escaping (Set<URL>?) -> Void) {
        let work = MetaDisposable(), current = pendingActions.capture()
        renderWait.start()
        renderWait.hold { if current() { then(Set(sources.map(\.url))) } }
        offerRenderCancel { [weak self] in
            work.dispose()
            self?.finishRenderingEdit(applied: false)
        }
        sendCheckDisposable.set(work)
        work.set((pickedFiles(sources.map(\.url)) |> deliverOnMainQueue).start(next: { [weak self] files in
            guard let self else { return }
            let changed = zip(sources, files).filter { source, file in file?.isEmpty != false || source.size.map { $0 != file?.size } == true }.map { (url: $0.url, file: $1) }
            self.finishRenderingEdit(applied: changed.isEmpty)
            guard !changed.isEmpty else { return }
            for text in refusedFilesTexts(changed) { LoomAppUI.infoAbove(text, for: self.context.window) }
            then(nil)
        }))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.publishStateIfReady() }
    }

    private func refuse(_ refusal: PreviewSenderSendCheck.Refusal, event: String, call: LoomCall) {
        switch refusal {
        case .preparing: analyticsMediaJourney?.submissionBlocked(.preparation)
        case .slowMode, .captionInSlowMode:
            analyticsMediaJourney?.submissionBlocked(.slowMode)
            shakeCaption(selectAll: refusal == .captionInSlowMode)
        case let .archive(item, state):
            if state != .waiting { archiveReadiness.failureShown() }
            analyticsMediaJourney?.submissionBlocked(.preparation)
            shakeRow(at: item)
        case let .banned(_, items, boosts):
            for item in items { if let item { shakeRow(at: item) } else { textView.scrollView.shake(beep: true) } }
            analyticsMediaJourney?.submissionBlocked(.permission)
            if boosts != nil { childGuard = capturePendingAction() }
        }
        call.send(event, refusal.answer)
    }

    private func beginAgentCaption(resend: @escaping () -> Void) -> Bool {
        if let pending = agentCaption {
            agentCaption = nil
            pending.disposable.dispose()
            pending.glow?.finish()
            return false
        }
        let state = textView.interactions.presentation.textInputState()
        guard chat.mode.customChatContents == nil,
              !state.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let marked = ChatAgentMarkup.encode(state), let transform = ChatAgentHooks.transformInAccount,
              let signal = transform(context.peerId.toInt64(), chat.peerId, .caption, marked) else {
            return false
        }
        let original = state.inputText
        agentCaptionToken += 1
        let token = agentCaptionToken
        let disposable = MetaDisposable()
        var glow: (any PreviewSenderAgentGlowHost)?
        if let view = loomView, let box = view.element(id: "composerBox") {
            let rect = view.rect(of: box)
            if rect.width > 0, rect.height > 0 {
                glow = PreviewSenderChatHooks.shared.makeAgentGlow(view, rect, min(18, rect.height / 2))
            }
        }
        agentCaption = (token, disposable, glow)
        disposable.set((signal |> take(1) |> deliverOnMainQueue).start(next: { [weak self] text in
            guard let self, let pending = self.agentCaption, pending.token == token else { return }
            self.agentCaption = nil
            pending.glow?.finish()
            guard self.textView.interactions.presentation.textInputState().inputText == original else { return }
            if text != marked, let updated = ChatAgentMarkup.decode(text, original: state) {
                self.textView.set(updated)
            }
            self.agentCaptionBypass = true
            resend()
        }))
        return true
    }

    func confirmPayment(title: String, text: String, ok: String, checkbox: String) {
        guard let pending = paymentConfirmation else { return }
        paymentConfirmation = nil
        guard !pendingActions.isClosed, !sent else {
            pending.dismissed()
            return
        }
        analyticsMediaJourney?.step(.openConfirmation)
        verifyChatSendPayment(for: context.window, header: title, information: text, ok: ok, option: checkbox, analyticsContext: pending.context, successHandler: pending.result, cancelHandler: pending.cancelled, dismissed: pending.dismissed)
    }

    func shakeCaption(selectAll: Bool) {
        if selectAll {
            textView.selectAll()
        }
        textView.scrollView.shake()
    }

    private func takeChildGuard() -> Bool {
        defer { childGuard = nil }
        return childGuard?() == true
    }

    func openCaptionLimitPremium(length: Int) {
        guard takeChildGuard() else { return }
        FeatureNavigationAppActions.showPremiumLimitObserved(context, .caption(length), analyticsContext: analyticsContext)
    }

    func boostToUnrestrict() {
        guard takeChildGuard(), let totalBoostNeed = chat.presentation.totalBoostNeed, totalBoostNeed > 0 else { return }
        chat.boostToUnrestrict(.unblockText(totalBoostNeed))
    }

    func trackStep(_ step: String) {
        let blockers: [String: AnalyticsMediaJourney.Spec.LastBlocker] = ["blocked:preparation": .preparation, "blocked:captionLimit": .captionLimit, "blocked:slowMode": .slowMode]
        guard let blocker = blockers[step] else { return }
        analyticsMediaJourney?.retrySubmissionIfBlocked()
        analyticsMediaJourney?.submissionBlocked(blocker)
        if blocker == .captionLimit { childGuard = capturePendingAction() }
    }

    func returnKey(event: String, call: LoomCall) {
        guard AttachmentComposer.isFrontmost(hostModal),
              let currentEvent = Platform.current.input.currentEvent, FastSettings.checkSendingAbility(for: currentEvent),
              isReady, !textView.hasMarkedText else { return }
        call.send(event, [.string(currentEvent.modifiers.contains(.command) ? "cmdEnter" : "enter")])
    }

    func closeSent() {
        hostModal?.closeDirectly(animationType: .noMorph)
    }

    func confirmDiscard(event: String, title: String, text: String, ok: String, call: LoomCall) {
        guard !pendingActions.isClosed, !sent else { return }
        analyticsMediaJourney?.step(.openConfirmation)
        let childAction = PreviewSenderChildAction(context: analyticsContext, isCurrent: capturePendingAction())
        LoomAppUI.ask(text, title: title, ok: ok, for: context.window) { [weak self] answer in
            if answer.ok {
                childAction.resolve { call.send(event, []) }
            } else {
                childAction.resolve { self?.analyticsMediaJourney?.step(.cancelConfirmation) }
            }
            childAction.dismissed()
        }
    }

    func prepareClose() {
        if !sent {
            analyticsMediaJourney?.cancel()
        }
        cleanup()
    }

    private func removeEffectOverlay() {
        effectOverlay?.view.removeFromSuperview()
        effectOverlay = nil
    }

    func flyEffect(event: String, id: String, call: LoomCall) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.cleanedUp, let effect = self.messageEffect,
                  String(effect.effect.effectSticker.fileId.id) == id, let origin = effect.fromRect,
                  let view = self.loomView, let provider = self.context as? LoomUIContextProviding,
                  let content = self.context.window.contentHost else {
                call.send(event, [.string(id)])
                return
            }
            view.updateNow()
            let file = effect.effect.effectSticker._parse()
            let animation = effect.effect.effectAnimation?._parse()
            weak var player: LoomEmbeddedScreen?
            let layers: LoomHostedLayerFactory = { [weak self] element in
                guard let self else { return nil }
                switch element.style.image {
                case "flight":
                    return self.sticker(file, size: element.frame.size)
                case "artwork":
                    return LoomStickerEffectLayer(engine: self.context.engine, file: file, animation: animation) { [weak player] in
                        DispatchQueue.main.async { [weak player] in _ = player?.handle("artworkEnded") }
                    }
                default:
                    return nil
                }
            }
            guard let anchor = view.element(id: "effectBadge"),
                  let overlay = LoomEmbeddedScreen(.bundled(id: "media.preview_effect", bundle: .module), environment: provider.loomUI, account: self.context, frame: content.bounds, layers: layers) else {
                call.send(event, [.string(id)])
                return
            }
            player = overlay
            overlay.view.hostHitTest = { _, _ in nil }
            overlay.onEvent = { [weak self, weak overlay] name, _ in
                guard let self, let overlay, self.effectOverlay === overlay else { return }
                if name == "landed" {
                    Platform.current.haptics.perform(.levelChange, performanceTime: .default)
                    call.send(event, [.string(id)])
                } else if name == "finished" {
                    self.removeEffectOverlay()
                }
            }
            self.removeEffectOverlay()
            self.effectOverlay = overlay
            content.attachSlot(overlay.view, below: nil)
            let start = overlay.view.convert(CGPoint(x: origin.midX, y: origin.midY), from: nil)
            let target = view.convert(view.rect(of: anchor), to: overlay.view)
            if !overlay.handle("play", [.double(start.x), .double(start.y), .double(target.minX), .double(target.minY), .double(target.width), .double(target.height), .bool(animation != nil || file.premiumEffect != nil)]) {
                self.removeEffectOverlay()
                call.send(event, [.string(id)])
            }
            self.draft.update { $0.updatedInterfaceState { $0.withRemovedEffectRect() } }
        }
    }

    func sticker(_ file: TelegramMediaFile, size: CGSize) -> LoomAnimatedEmoji {
        LoomAnimatedEmoji(InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: .onceEnd), respectsLiteMode: false)
    }

    func cleanup() {
        guard !cleanedUp else { return }
        cleanedUp = true
        removeEffectOverlay()
        paymentConfirmation = nil
        presentationDisposables.dispose()
        suggestionQuery.cancel()
        pendingActions.close()
        pasteActions.close()
        pasteDisposable.dispose()
        richTextImportDisposable.dispose()
        attachmentEdits.close()
        editorDisposable.dispose()
        renderCancelDisposable.dispose()
        sendCheckDisposable.dispose()
        draft.filePicks.cancel()
        senderOptionsDisposable.dispose()
        appFilePromoteDisposable.dispose()
        if let pending = agentCaption {
            agentCaption = nil
            pending.disposable.dispose()
            pending.glow?.finish()
        }
        if !sent {
            for url in promotedAppFileUrls {
                try? FileManager.default.removeItem(at: url)
            }
            promotedAppFileUrls.removeAll()
            analyticsMediaJourney?.discard()
            let typed = chat.presentation.interfaceState.inputState
            chat.update { [temporaryInputState, messageEffect] in
                $0.updatedInterfaceState { (temporaryInputState.map($0.withUpdatedInputState) ?? $0).withUpdatedMessageEffect(messageEffect) }
            }
            if closedDueToEmpty && chat.presentation.effectiveInput.inputText.isEmpty {
                let input = textView.interactions.presentation.textInputState()
                chat.update { $0.withUpdatedEffectiveInputState(input) }
            }
            if temporaryInputState != nil, !typed.inputText.isEmpty { chat.appendText(typed.textInputState()) }
            chat.cancelSendWindow()
            for resource in cachedArchiveResources {
                archiver.remove(.resource(resource))
            }
        }
        textInputSuggestionsView?.close(animated: false)
        textInputSuggestionsView = nil
        helperAnchor?.removeFromSuperview()
        helperAnchor = nil
        registeredWindow?.removeAllHandlers(for: self)
        registeredWindow = nil
    }

    private func handleCaptionUpdated(_ state: Updated_ChatTextInputState) {
        draft.update { $0.withUpdatedEffectiveInputState(state.textInputState()) }
        captionControl?.requestCaretReveal()
        recomputeComposerHeight()
        publishStateIfReady()
    }

    private func processEnter(_ event: PlatformInputEvent) -> Bool {
        guard FastSettings.checkSendingAbility(for: event) else { return false }
        if !textView.hasMarkedText, isReady {
            let via = event.modifiers.contains(.command) ? "cmdEnter" : "enter"
            _ = loomView?.handle("enterPressed", [.string(via)])
        }
        return true
    }

    private func receivePasteURLs(_ signal: Signal<[URL], NoError>, completion: @escaping ([URL]) -> Void) {
        guard !pendingActions.isClosed, !sent else { return }
        let pasteAction = pasteActions.captureToken()
        let chatAction = chat.captureDeferredSendAction()
        let subscription = MetaDisposable()
        pasteDisposable.set(subscription)
        guard !pendingActions.isClosed, !sent, pasteAction.isCurrent, chatAction.isAvailable else { return }
        subscription.set(analyticsContext.preservingPresentation(draft.readingAttachment(signal)).start(next: { [weak self] urls in
            guard let self, !self.pendingActions.isClosed, !self.sent, pasteAction.take(), chatAction.takeIfCurrent() else { return }
            completion(urls)
        }))
    }

    private func processPaste(_ pasteboard: PlatformPasteboard) -> Bool {
        guard !pendingActions.isClosed, !sent else { return false }
        let result = InputPasteboardParser.canProccessPasteboard(pasteboard, context: context)
        let pasteRtf: () -> Bool = { [weak self] in
            guard let self, !self.pendingActions.isClosed, !self.sent else { return false }
            if let data = pasteboard.data(forType: PlatformPasteboardType("TelegramTextPboardType")), let decoded = try? AdaptedPostboxDecoder().decode(ChatTextInputState.self, from: data) {
                _ = self.draft.appendText(decoded.unique(isPremium: self.context.isPremium).textInputState())
                return true
            }
            guard let imported = InputPasteboardParser.richText(pasteboard) else { return false }
            self.richTextImportDisposable.paste(imported, interaction: self.draft) { [weak self] paste, insert in
                guard let self, !self.pendingActions.isClosed, !self.sent else { return }
                insert(paste.state)
                guard !paste.attachments.isEmpty else { return }
                self.receivePasteURLs(prepareTextAttachments(paste.attachments.map { ($0.data, $0.filename) })) { [weak self] urls in
                    guard !urls.isEmpty else { self?.analyticsMediaJourney?.blocked(.preparation); return }
                    self?.insertAdditionUrls(urls, route: .addPaste)
                }
            }
            return true
        }
        if result { return pasteRtf() }
        let insert: ([URL]) -> Void = { [weak self] urls in
            guard !urls.isEmpty else { _ = pasteRtf(); return }
            self?.insertAdditionUrls(urls, route: .addPaste)
        }
        let files = pasteboard.pasteboardItems.compactMap(\.fileURL)
        if files.isEmpty {
            receivePasteURLs(InputPasteboardParser.pastedImage(pasteboard, context: context), completion: insert)
        } else {
            pick(files, then: insert)
        }
        return true
    }

    private func observePresentation() {
        var oldDraft = draft.presentation, oldChat = chat.presentation
        let draftUpdates: Signal<ChatPresentationUpdate, NoError> = draft.presentationUpdates
        presentationDisposables.add((draftUpdates |> distinctUntilChanged(isEqual: {
            $0.value.effectiveInput == $1.value.effectiveInput && $0.value.interfaceState.messageEffect == $1.value.interfaceState.messageEffect
        }) |> deliverOnMainQueue).start(next: { [weak self] update in
            let old = oldDraft, new = update.value
            oldDraft = new
            self?.applyCaption(new.effectiveInput, previous: old.effectiveInput, changedEffect: new.interfaceState.messageEffect != old.interfaceState.messageEffect, animated: update.animated)
        }))
        let chatUpdates: Signal<ChatPresentationUpdate, NoError> = chat.presentationUpdates
        presentationDisposables.add((chatUpdates |> distinctUntilChanged(isEqual: {
            $0.value.slowMode == $1.value.slowMode && $0.value.sendPaidMessageStars == $1.value.sendPaidMessageStars
                && $0.value.effectiveInput == $1.value.effectiveInput
        }) |> deliverOnMainQueue).start(next: { [weak self] update in
            let old = oldChat, new = update.value
            oldChat = new
            self?.applySendRestrictions(slowModeChanged: new.slowMode != old.slowMode, paidStarsChanged: new.sendPaidMessageStars != old.sendPaidMessageStars, effectiveInputChanged: new.effectiveInput != old.effectiveInput)
        }))
    }

    private func applyCaption(_ input: ChatTextInputState, previous oldInput: ChatTextInputState, changedEffect: Bool, animated: Bool) {
        if input.inputText != oldInput.inputText || input.attributes != oldInput.attributes || changedEffect {
            pendingActions.invalidate()
        }
        if input != oldInput {
            updateInput(input, animated: animated)
        }
        if changedEffect {
            if messageEffect == nil { removeEffectOverlay() }
            publishStateIfReady()
        }
        if input != oldInput {
            captionControl?.requestCaretReveal()
        }
    }

    private func applySendRestrictions(slowModeChanged: Bool, paidStarsChanged: Bool, effectiveInputChanged: Bool) {
        if slowModeChanged {
            if appFile == nil { updateAttachments { _ in false } }
            publishStateIfReady()
        }
        if paidStarsChanged {
            publishStateIfReady()
        }
        if effectiveInputChanged {
            captionControl?.requestCaretReveal()
        }
    }

    private func updateTextInputSuggestions(_ files: [TelegramMediaFile], range: NSRange, animated: Bool) {
        if !files.isEmpty, let view = loomView {
            let isNew = textInputSuggestionsView == nil
            let current = textInputSuggestionsView ?? InputSwapSuggestionsPanel(inputView: textView, anchorView: textView.scrollView, relativeView: view, context: context, presentation: resolvedTheme, highlightRect: { [weak self] range in
                self?.textView.highlight(for: range) ?? .zero
            })
            textInputSuggestionsView = current
            current.apply(files, range: range, animated: animated, isNew: isNew)
        } else if let existing = textInputSuggestionsView {
            existing.close(animated: animated)
            textInputSuggestionsView = nil
        }
    }

    private func updateInput(_ input: ChatTextInputState, animated: Bool) {
        var cleanupSuggestions = true
        if let (stringRange, types, _) = textInputStateContextQueryRangeAndType(input, includeContext: false), types.contains(.swapEmoji) {
            let range = NSRange(string: input.inputText, range: stringRange)
            if !input.isAnimatedEmoji(at: range) {
                let query = String(input.inputText[stringRange])
                let signal = InputSwapSuggestionsPanelItems(query, peerId: chat.peerId, context: context) |> deliverOnMainQueue
                inputSwapDisposable.set(signal.start(next: { [weak self] files in
                    self?.updateTextInputSuggestions(files, range: range, animated: animated)
                }))
                cleanupSuggestions = false
            }
        }
        if cleanupSuggestions {
            updateTextInputSuggestions([], range: NSMakeRange(0, 0), animated: animated)
            inputSwapDisposable.set(nil)
        }
        textView.set(input)
        recomputeComposerHeight()
        publishStateIfReady()
        updateContextQuery()
    }

    private func updateContextQuery() {
        let state = textView.interactions.presentation.textInputState()
        guard let peer = chat.peer, let (range, types, _) = textInputStateContextQueryRangeAndType(state, includeContext: false),
              types.contains(.emoji) || types.contains(.emojiFast) || (types.contains(.mention) && (peer.isGroup || peer.isSupergroup)) else {
            suggestionQuery.cancel()
            applySuggestions(nil)
            return
        }
        let text = String(state.inputText[range])
        let input: ChatPresentationInputQuery = types.contains(.emoji) || types.contains(.emojiFast)
            ? .emoji(text, firstWord: !types.contains(.emoji)) : .mention(query: text, includeRecent: false)
        let query = chatContextQueryForSearchMention(chatLocations: [chat.chatLocation], input, currentQuery: suggestionQuery.current, context: context, excludeSelf: true)
        suggestionQuery.subscribe(query) { [weak self] transform in
            guard let self else { return }
            self.applySuggestions(transform(self.suggestionResult))
        }
    }

    private func applySuggestions(_ result: ChatPresentationInputQueryResult?) {
        guard result != suggestionResult else { return }
        suggestionResult = result
        guard let view = loomView else { return }
        updateHelperLayout()
        suggestions.context(with: result, for: view, relativeView: ensureHelperAnchor(in: view), animated: true)
    }

    func setCaptionPlaceholder(_ placeholder: String) {
        if textView.placeholder != placeholder {
            textView.placeholder = placeholder
        }
    }

    func apply(_ command: LoomAttachmentCommand, _ call: LoomCall) {
        switch command {
        case let .setCaptionPlaceholder(text): setCaptionPlaceholder(text)
        case let .flyMessageEffect(event, id): flyEffect(event: event, id: id, call: call)
        case let .setAttachmentMode(mode): setMode(mode)
        case let .groupAttachments(group): setCollage(group)
        case let .setAttachmentSpoiler(key, hidden): setSpoiler(key, hidden: hidden)
        case .holdAttachmentDrop: holdDrop()
        case .chooseAttachments: chooseAttachments()
        case let .replaceAttachment(key): chooseAttachments(replacing: key)
        case let .addDroppedFiles(paths): addDroppedFiles(paths)
        case let .moveAttachment(from, to): moveAttachment(from: from, to: to)
        case let .editAttachment(key): (rowItem(forKey: key) as? MediaPreviewRowItem)?.edit()
        case let .paintAttachment(key): (rowItem(forKey: key) as? MediaPreviewRowItem)?.paint()
        case let .deleteAttachment(key): (rowItem(forKey: key) as? MediaPreviewRowItem)?.delete?()
        case let .positionCaption(above): updateInteractiveState { $0.captionAbove = above }
        case .priceAttachments: togglePaid()
        case .editVideoCover: editVideoCover()
        case .removeVideoCover: removeVideoCover()
        case .editFirstAttachment: openPrimaryEditor()
        case let .reorderAttachments(from, to):
            if rowEntries.count == _urls.count { reorderIndex(from: from, to: to) }
        case let .openEmojiPicker(anchor): showEmoji(anchorId: anchor, call: call)
        case .cancelMediaRender: cancelRender()
        case let .openSendMenu(event, anchor, items, effects, title):
            openSendMenu(event: event, anchorId: anchor, entries: items, showEffects: effects, effectsTitle: title, call: call)
        case .clearMessageEffect: setMessageEffect(nil)
        case let .captionReturn(event): returnKey(event: event, call: call)
        case .closeSentDraft: closeSent()
        case let .confirmDraftDiscard(event, title, text, ok): confirmDiscard(event: event, title: title, text: text, ok: ok, call: call)
        case let .confirmSendPayment(title, text, ok, checkbox): confirmPayment(title: title, text: text, ok: ok, checkbox: checkbox)
        case let .shakeCaption(all): shakeCaption(selectAll: all)
        case let .openCaptionLimitPremium(length): openCaptionLimitPremium(length: length)
        case .boostToUnrestrict: boostToUnrestrict()
        case let .trackMediaStep(step): trackStep(step)
        case .closeAttachmentDraft: prepareClose()
        }
    }

    func observeDraft(_ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        if let view = call.origin as? LoomView { attachLoomView(view) }
        stateUpdate = emit
        publishStateIfReady()
        return { [weak self] in self?.stateUpdate = nil }
    }

    private func publishStateIfReady() {
        guard isReady else { return }
        publishState()
    }

    private func publishState() {
        stateUpdate?(stateValueRecord())
    }

    private func stateValueRecord() -> Value {
        let isAppFile = appFile != nil
        let mediaState = stateValue.with { $0 }
        let medias = mediaState.medias
        let options = isAppFile ? [] : cachedSenderOptions(_urls)
        let peer = chat.peer
        let firstVideo = medias.first as? TelegramMediaFile
        let cachedData = chat.presentation.cachedData as? CachedChannelData
        var snapshot = PreviewSenderSnapshot(sendingState)
        (snapshot.ready, snapshot.isAppFile, snapshot.acceptsMoreMedia) = (isReady, isAppFile, !sent && canAcceptAdditionalMedia())
        (snapshot.canMedia, snapshot.mediaOnlyOptions) = (options.contains(.media), options == [.media])
        snapshot.urlsCanCollage = !isAppFile && canCollage
        snapshot.spoilerAttachments = canHideAttachments && mediaState.urls.count == medias.count ? zip(mediaState.urls, medias).compactMap { url, media -> PreviewSenderSnapshot.Spoiler? in
            sendingState.canHaveSpoiler(media) ? PreviewSenderSnapshot.Spoiler(id: attachmentEdits.key(url), isHidden: sendingState.isSpoiler(url)) : nil
        } : []
        (snapshot.totalCount, snapshot.mediaCount) = isAppFile ? (1, 1) : (_urls.count, medias.count)
        (snapshot.firstCanHaveCaption, snapshot.firstIsImage) = (medias.first?.canHaveCaption == true, medias.first is TelegramMediaImage)
        (snapshot.firstIsVideo, snapshot.firstHasVideoCover) = (firstVideo?.isVideo == true, firstVideo?.videoCover != nil)
        (snapshot.chatComposer, snapshot.hasPeer, snapshot.isSecretChat) = (chatComposer, peer != nil, isSecretChat)
        (snapshot.isChannel, snapshot.isUserPeer) = (peer?.isChannel == true, peer?.isUser == true)
        snapshot.paidMediaAllowed = cachedData?.flags.contains(.paidMediaAllowed) == true
        snapshot.isPreparing = !isAppFile && (senderOptionsPending || !isCurrentMedia(mediaState) || mediaState.isPreparing)
        (snapshot.canCancelRender, snapshot.pendingRenderSend) = (renderWait.cancel != nil, renderWait.holdsSend)
        snapshot.captionLength = textView.string().trimmed.length
        snapshot.hasChanges = initialCaptionState != textView.inputTextState.textInputState().withUpdatedRange(0..<0) || _urls.contains { editedVideos[$0] != nil || mediaState.editedData[$0] != nil }
            || attachments.gathered && _urls.count > 1
        (snapshot.composerHeight, snapshot.hasEmojiPicker, snapshot.peerTitle) = (Double(composerHeight), emoji != nil, peer?.displayTitle ?? "")
        snapshot.paidMessageStarsPerItem = Int(chat.presentation.sendPaidMessageStars?.value ?? 0)
        if snapshot.paidMessageStarsPerItem > 0 && textView.interactions.presentation.length > 4096 {
            snapshot.paidCommentParts = chatPaidMessageTextCount(preparedInput(textView.interactions.presentation))
        }
        snapshot.effectOrigin = messageEffect?.fromRect != nil
        snapshot.effectId = messageEffect.map { String($0.effect.effectSticker.fileId.id) } ?? ""
        switch chat.mode {
        case .scheduled: snapshot.sendMode = "scheduled"
        case .history, .thread: snapshot.historyOrThread = true
        case .customChatContents: break
        case .pinned, .customLink, .preview: snapshot.sendMode = "disabled"
        }
        (snapshot.slowModeLocked, snapshot.slowModeActive) = (chat.presentation.slowMode?.hasLocked == true, chat.presentation.slowMode != nil)
        (snapshot.isNormalState, snapshot.isSelfChat) = (chat.presentation.state == .normal, peer?.id == context.peerId)
        snapshot.canScheduleWhenOnline = chat.presentation.canScheduleWhenOnline
        snapshot.rows = rowEntries.map { entry in
            if let album = entry.item as? MediaGroupPreviewRowItem { return PreviewSenderRow(entry.key, albumHeight: album.height, photoSide: album.photoSide) }
            let single = entry.item as? MediaPreviewRowItem
            return PreviewSenderRow(entry.key, single?.facts, canHaveCaption: single?.media.canHaveCaption == true)
        }
        snapshot.empty = closedDueToEmpty
        return snapshot.value
    }
}

public final class AttachmentComposer: LoomBoundLibrary, LoomAppDataHost {
    private static let rowPrefix = "previewSender.row:"
    private static let effectPrefix = "previewSender.effect:"

    private let session: PreviewSenderSession
    private let environment: LoomUIEnvironment?

    public init?(_ args: LoomScreenArguments) {
        guard let chat: ChatInteraction = args.native("interaction") else { return nil }
        let presentation: TelegramPresentationTheme? = args.native("presentation")
        let caption: Updated_ChatTextInputState? = args.native("caption")
        session = PreviewSenderSession(urls: args.native("urls") ?? [], appFile: args.native("appFile"), chat: chat,
            asMedia: args.state["asMedia"]?.isTruthy ?? true, caption: caption?.textInputState(), presentation: presentation,
            analyticsContext: args.native("analyticsContext"), storyAttachment: args.state["storyAttachment"]?.isTruthy == true, chatComposer: args.state["chatComposer"]?.isTruthy == true)
        environment = presentation.flatMap { InputDataUIHooks.loomEnvironment($0) }
    }

    public static func validated(_ preview: LoomScreenModal?, journey: AnalyticsMediaJourney?, validate: @escaping () -> Bool) -> LoomScreenModal? {
        guard let preview, let session = session(for: preview) else { journey?.discard(); return nil }
        if let journey { session.analyticsMediaJourney = journey }
        _ = session.bindSendSourceValidation(validate)
        return preview
    }

    public static func add(_ urls: [URL], toWindowOf chat: ChatInteraction) -> Bool {
        guard let open = LoomModals.controllers(in: chat.context.window).lazy.compactMap({ session(for: $0) }).first(where: { $0.chat === chat && !$0.sent }) else { return false }
        open.insertAdditionUrls(urls, route: .addPaste)
        return true
    }

    public static func attachJourney(_ journey: AnalyticsMediaJourney, to controller: AnyObject) {
        guard let session = session(for: controller) else {
            journey.discard()
            return
        }
        session.analyticsMediaJourney = journey
    }

    public static func bindSendSourceValidation(_ isCurrent: @escaping () -> Bool, to controller: AnyObject) -> Bool {
        guard let session = session(for: controller) else { return false }
        return session.bindSendSourceValidation(isCurrent)
    }

    public static func hasPreviewSenderModal(above modal: ModalPresentable?) -> Bool {
        let modals = LoomModals.controllers(in: modal?.modal?.window ?? InputDataUIHooks.mainWindow())
        let candidates: ArraySlice<ModalPresentable>
        if let modal, let index = modals.firstIndex(where: { $0 === modal }) {
            candidates = modals[(index + 1)...]
        } else {
            candidates = modals[...]
        }
        return candidates.contains { ($0 as? LoomScreenModal)?.screen.screenId == "media.preview_sender" }
    }

    private static func session(for controller: AnyObject) -> PreviewSenderSession? {
        ((controller as? LoomScreenModal)?.screen.host() as AttachmentComposer?)?.session
    }

    public func observe(_ request: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        guard request.operation == .attachmentDraft else { return {} }
        session.startMediaPipelineIfNeeded()
        return session.observeDraft(call, update)
    }

    public func perform(_ request: LoomActionRequest, call: LoomCall) {
        switch request.fields {
        case let .prepareAttachments(event):
            session.prepareSend(event: event, call: call)
        case let .sendAttachments(event, silent, schedule, spoiler, via):
            session.send(event: event, silent: silent, schedule: schedule, asSpoiler: spoiler, viaName: via, call: call)
        default: break
        }
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let session = self.session
        let libraries = LoomLibraries([LoomTelegramLibraries.app])
        LoomAttachmentCommand.install(libraries, height: { key, width in
            (session.rowItem(forKey: key) as? MediaPreviewRowItem).map { .double(ChatLayoutUtils.contentSize(for: $0.media, with: width, isFile: $0.facts.kind == "file").height) } ?? .null
        }, perform: session.apply)

        (screen.environment, screen.libraries, screen.images) = (environment, libraries, session.images)
        screen.media = { element, _ in
            let name = element.style.image
            for prefix in [Self.rowPrefix, "previewSender.photo:", "previewSender.thumb:"] where name.hasPrefix(prefix) {
                return PreviewSenderRowControl(key: String(name.dropFirst(prefix.count)), session: session, thumbnail: prefix == "previewSender.thumb:")
            }
            if name == "previewSender.caption" {
                return session.makeCaptionControl()
            }
            return nil
        }
        screen.layers = { [weak session] element in
            guard let session, let effect = session.messageEffect,
                  element.style.image == Self.effectPrefix + String(effect.effect.effectSticker.fileId.id) else { return nil }
            return session.sticker(effect.effect.effectSticker._parse(), size: element.frame.size)
        }

    }

    public func attach(_ screen: LoomScreenController) {
        guard let modal = screen.hostModal else { return }
        session.textView.interactions.filterEvent = { [weak modal] _ in Self.isFrontmost(modal) }
        screen.hostedTextInputResponder = { [weak modal, weak session] in
            guard Self.isFrontmost(modal), let editor = session?.textView, editor.editorWindow != nil else { return nil }
            return editor.responder
        }
        (screen.analyticsContext, modal.analyticsContext) = (session.analyticsContext, session.analyticsContext)
        modal.onAppear = { [weak session] in session?.handleAppear(modal: $0) }
        session.attach(modal: modal)
    }

    public func close() { session.cleanup() }

    fileprivate static func isFrontmost(_ modal: LoomScreenModal?) -> Bool {
        guard let modal, let window = modal.window else { return false }
        return LoomModals.controllers(in: window).last === modal
    }
}
