import ChatPermissions
import FoundationUtils
import AppAnalytics
import ChatHistoryModel
import Cocoa
import ColorPalette
import ImageDecodeXPC
import ImageIO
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
import Strings
import SwiftSignalKit
import LoomAppKit; import Colors
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramMediaImages
import TelegramMedia
import ChatModeTypes
import TelegramTheme
import TelegramUtils

private struct PreviewSenderSendingState: Equatable {
    enum Mode: String {
        case media
        case file
        case archive
    }

    var mode: Mode
    var isCollage: Bool
    var isSpoiler: Bool
    var captionAbove = false
    var payAmount: Int64?
    var spoilerOverrides: [URL: Bool] = [:]

    func canHaveSpoiler(_ media: Media) -> Bool {
        mode == .media && payAmount == nil && Sender.canHaveSpoiler(media)
    }

    func isSpoiler(_ url: URL, media: Media) -> Bool {
        canHaveSpoiler(media) && (spoilerOverrides[url] ?? isSpoiler)
    }

    var analyticsMode: AnalyticsMediaJourney.Spec.MediaMode {
        switch mode {
        case .media: return .media
        case .file: return .file
        case .archive: return .archive
        }
    }

    mutating func setSpoilers(_ hide: Bool) {
        isSpoiler = hide
        spoilerOverrides.removeAll()
    }
}

private struct PreviewSenderMediaState: Equatable {
    let request: PreviewSenderUrlAndState
    let medias: [Media]
    let editedData: [URL: OpaqueEditedImageData]
    let renderingPreviews: [URL: CGImage]

    var urls: [URL] { request.urls }
    var currentState: PreviewSenderSendingState { request.state }

    func withUpdatedEditedData(_ f: ([URL: OpaqueEditedImageData]) -> [URL: OpaqueEditedImageData]) -> PreviewSenderMediaState {
        PreviewSenderMediaState(request: request, medias: medias, editedData: f(editedData), renderingPreviews: renderingPreviews)
    }

    func withUpdatedRenderingPreviews(_ f: ([URL: CGImage]) -> [URL: CGImage]) -> PreviewSenderMediaState {
        PreviewSenderMediaState(request: request, medias: medias, editedData: editedData, renderingPreviews: f(renderingPreviews))
    }

    func apply(transition: EntryChanges<Media>, request: PreviewSenderUrlAndState) -> PreviewSenderMediaState {
        var medias = self.medias
        for rdx in transition.deleted.reversed() {
            medias.remove(at: rdx)
        }
        for (idx, media) in transition.inserted {
            medias.insert(media, at: idx)
        }
        for (idx, item) in transition.updated {
            medias[idx] = item
        }
        return PreviewSenderMediaState(request: request, medias: medias, editedData: editedData, renderingPreviews: renderingPreviews)
    }

    static func == (lhs: PreviewSenderMediaState, rhs: PreviewSenderMediaState) -> Bool {
        if lhs.medias.count != rhs.medias.count {
            return false
        }
        for i in 0 ..< lhs.medias.count {
            if !lhs.medias[i].isEqual(to: rhs.medias[i]) {
                return false
            }
        }
        return lhs.request == rhs.request && lhs.editedData == rhs.editedData && lhs.renderingPreviews == rhs.renderingPreviews
    }
}

private enum PreviewSenderPreparedMediaId: Hashable {
    case container(MediaSenderContainer)

    func hash(into hasher: inout Hasher) {
    }
}

private final class PreviewSenderPreparedMedia: Comparable {
    let container: MediaSenderContainer
    let index: Int
    let isCollage: Bool
    let customPreview: String?

    init(container: MediaSenderContainer, index: Int, isCollage: Bool, customPreview: String?) {
        self.container = container
        self.index = index
        self.isCollage = isCollage
        self.customPreview = customPreview
    }

    var stableId: PreviewSenderPreparedMediaId {
        .container(container)
    }

    static func < (lhs: PreviewSenderPreparedMedia, rhs: PreviewSenderPreparedMedia) -> Bool {
        lhs.index < rhs.index
    }

    static func == (lhs: PreviewSenderPreparedMedia, rhs: PreviewSenderPreparedMedia) -> Bool {
        lhs.container == rhs.container && lhs.isCollage == rhs.isCollage && lhs.customPreview == rhs.customPreview
    }

    func generateMedia(account: Account, isSecretRelated: Bool, runQueue: Queue? = resourcesQueue) -> Media {
        let semaphore = DispatchSemaphore(value: 0)
        var generated: Media!

        _ = Sender.generateMedia(for: container, account: account, isSecretRelated: isSecretRelated, isCollage: isCollage, customPreview: customPreview, runQueue: runQueue).start(next: { media, _ in
            generated = media
            semaphore.signal()
        })
        semaphore.wait()

        return generated
    }

    func prepareFinalMedia(account: Account, isSecretRelated: Bool, randomId: Int64) -> Media {
        var generated: Media!
        _ = Sender.generateMedia(for: container, account: account, isSecretRelated: isSecretRelated, isCollage: isCollage, customPreview: customPreview, runQueue: nil, preferredRandomId: randomId).start(next: { media, _ in
            generated = media
        })
        return generated
    }

    func makePlaceholder(resource: TelegramMediaResource, dimension: CGFloat) -> (Media, Int64)? {
        if container.isFile || container is ArchiverSenderContainer || container is VoiceSenderContainer || container is VideoMessageSenderContainer {
            return nil
        }
        let url = URL(fileURLWithPath: container.path)
        guard previewPlaceholderExtensions.contains(url.pathExtension.lowercased()) else { return nil }
        let mimeType = MIMEType(container.path)
        guard mimeType.hasPrefix("image/"), !mimeType.hasPrefix("image/webp"), !mimeType.hasSuffix("gif") else { return nil }
        guard let source = remoteImageSourceCreateWithURL(url as CFURL, nil), remoteImageSourceGetCount(source) == 1, let properties = remoteImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], let pixelWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, let pixelHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, pixelWidth > 0, pixelHeight > 0 else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        guard (1...8).contains(orientation) else { return nil }
        var size = orientation >= 5 ? CGSize(width: pixelHeight, height: pixelWidth) : CGSize(width: pixelWidth, height: pixelHeight)
        let longest = max(size.width, size.height)
        if longest > dimension {
            size = CGSize(width: max(1, (size.width * dimension / longest).rounded()), height: max(1, (size.height * dimension / longest).rounded()))
        }
        guard size.width / 10 < size.height - 2, size.height >= 42 else { return nil }
        var randomId: Int64 = 0
        arc4random_buf(&randomId, 8)
        var placeholderId: Int64 = 0
        arc4random_buf(&placeholderId, 8)
        let placeholder = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: placeholderId), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(size), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        return (placeholder, randomId)
    }
}

private let previewPlaceholderExtensions: Set<String> = ["jpg", "jpeg", "jpe", "jfif", "png", "heic", "heif"]
private let previewPlaceholderResources = Atomic<[UInt32: LocalFileReferenceMediaResource]>(value: [:])

private func schedulePreviewPreparedMedias(_ apply: @escaping () -> Void, attempt: Int = 0) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: {
        if Platform.current.input.pressedMouseButtons != 0 && attempt < 40 {
            schedulePreviewPreparedMedias(apply, attempt: attempt + 1)
        } else {
            prepareQueue.async(apply)
        }
    })
}

private func isPreviewPlaceholder(_ media: Media) -> Bool {
    guard let image = media as? TelegramMediaImage, image.representations.count == 1, let resource = image.representations.first?.resource as? LocalFileReferenceMediaResource else {
        return false
    }
    return previewPlaceholderResources.with { resources in
        resources.values.contains(where: { $0.randomId == resource.randomId && $0.localFilePath == resource.localFilePath })
    }
}

private func writePreviewPlaceholderImage(color: NSColor, path: String) -> Bool {
    let image = generateShapeImage(NSMakeSize(8, 8), fill: .rect(color, inset: 0), scale: 1)
    guard let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil) else {
        return false
    }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination)
}

private func previewPlaceholderResource(color: NSColor) -> TelegramMediaResource? {
    let key = color.argb
    let path = NSTemporaryDirectory() + "tg_preview_placeholder_\(key).png"
    if let current = previewPlaceholderResources.with({ $0[key] }) {
        if !FileManager.default.fileExists(atPath: path) {
            _ = writePreviewPlaceholderImage(color: color, path: path)
        }
        return current
    }
    guard writePreviewPlaceholderImage(color: color, path: path) else {
        return nil
    }
    var randomId: Int64 = 0
    arc4random_buf(&randomId, 8)
    let resource = LocalFileReferenceMediaResource(localFilePath: path, randomId: randomId, isUniquelyReferencedTemporaryFile: false)
    return previewPlaceholderResources.modify { current in
        var current = current
        if current[key] == nil {
            current[key] = resource
        }
        return current
    }[key]
}

func previewArchive(id: UInt32, files: [URL]) -> ArchiverSenderContainer {
    let dir = NSTemporaryDirectory() + "tg_temp_archive_\(id)_\(UInt(bitPattern: files.hashValue))"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    return ArchiverSenderContainer(path: dir, files: files)
}

private struct PreviewSenderMediaPreparation {
    let item: PreviewSenderPreparedMedia
    let placeholder: Media
    let randomId: Int64
}

private let previewSenderMediaQueues = (0 ..< min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 2))).map {
    DispatchQueue(label: "PreviewSender.loom.media.\($0)", qos: .userInitiated)
}

private func generatePreviewMedias(_ items: [PreviewSenderPreparedMedia], account: Account, isSecretRelated: Bool) -> [PreviewSenderPreparedMediaId: Media] {
    let concurrency = previewSenderMediaQueues.count
    if items.count < 2 || concurrency < 2 || items.contains(where: { $0.container is ArchiverSenderContainer }) {
        var result: [PreviewSenderPreparedMediaId: Media] = [:]
        for item in items {
            result[item.stableId] = item.generateMedia(account: account, isSecretRelated: isSecretRelated)
        }
        return result
    }
    let lock = NSLock()
    var result: [PreviewSenderPreparedMediaId: Media] = [:]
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

private func preparePreviewMedias(left: [PreviewSenderPreparedMedia], right: [PreviewSenderPreparedMedia], isSecretRelated: Bool, account: Account, placeholderResource: TelegramMediaResource?, dimension: CGFloat) -> (EntryChanges<Media>, [PreviewSenderMediaPreparation]) {
    let (removed, insertedItems, updatedItems) = entryChanges(left, right: right, id: \.stableId) { $0 }
    let leftIds = Set(left.map { $0.stableId })
    var pending: [PreviewSenderPreparedMedia] = []
    var pendingIds = Set<PreviewSenderPreparedMediaId>()
    var placeholders: [PreviewSenderPreparedMediaId: Media] = [:]
    var preparations: [PreviewSenderMediaPreparation] = []
    for (_, item) in insertedItems + updatedItems {
        if pendingIds.insert(item.stableId).inserted {
            if let placeholderResource, !leftIds.contains(item.stableId), let (placeholder, randomId) = item.makePlaceholder(resource: placeholderResource, dimension: dimension) {
                placeholders[item.stableId] = placeholder
                preparations.append(PreviewSenderMediaPreparation(item: item, placeholder: placeholder, randomId: randomId))
            } else {
                pending.append(item)
            }
        }
    }
    var generated = generatePreviewMedias(pending, account: account, isSecretRelated: isSecretRelated)
    for (id, placeholder) in placeholders {
        generated[id] = placeholder
    }
    let inserted = insertedItems.map { ($0.0, generated[$0.1.stableId]!) }
    let updated = updatedItems.map { ($0.0, generated[$0.1.stableId]!) }
    return ((deleted: removed, inserted: inserted, updated: updated), preparations)
}

private struct PreviewSenderUrlAndState: Equatable {
    let urls: [URL]
    let state: PreviewSenderSendingState
    let previews: [String: String]
    var revision = 0
}

private struct PreviewSenderRowEntry {
    let key: String
    let item: any PreviewSenderItem
}

private final class PreviewSenderRowControl: LoomNativeControl {
    let key: String
    weak var session: PreviewSenderSession?
    let view: NSView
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
            view = host.view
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
            view = screen.view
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

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if let item = session?.rowItem(forKey: key), item !== appliedItem || size != element.frame.size {
            size = element.frame.size
            apply(item: item)
        }
    }
}

final class PreviewSenderCaptionControl: LoomNativeControl {
    private static let document = try? LoomScreenSource.bundled(id: "media.preview_sender.caption", bundle: .module).bundledDocument()

    private let textView: InputEditingSession
    let view: NSView
    fileprivate weak var session: PreviewSenderSession?

    init(textView: InputEditingSession) {
        self.textView = textView
        guard let document = Self.document, let surface = textView.makeLoomSurface(document: document) else {
            preconditionFailure("Preview sender caption document is missing")
        }
        self.view = surface
        surface.onFrameSizeChange = { [weak surface] _, _ in surface?.needsLayout = true }
        surface.onHostLayout = { [weak self] in self?.layoutCaption() }
        surface.onWindowChange = { [weak self] change in
            guard let self, case let .attachment(window as Window) = change else { return }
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
        surface.runtime.handle("requestCaretReveal", [])
        surface.needsLayout = true
    }

    private func layoutCaption() {
        guard let surface = view as? LoomView else { return }
        let width = surface.bounds.width
        session?.captionWidthDidChange(width)
        let textHeight = textView.height(for: width)
        surface.handle("placeEditor", [.double(Double(width)), .double(Double(surface.bounds.height)), .double(Double(textHeight))])
        textView.view.updateLayout(size: textView.scrollView.frame.size, textHeight: textHeight, transition: .immediate)
        let selection = textView.selectedRange
        surface.runtime.handle("finishLayout", [
            .bool(selection.location != NSNotFound),
            .int(selection.length),
            .bool(textView.hasMarkedText),
        ])
        if surface.runtime.value(of: "revealCaret")?.isTruthy == true {
            textView.reveal(selection)
        }
        session?.updateHelperLayout()
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        view.needsLayout = true
    }
}

final class PreviewSenderArchiveReadiness {
    private let disposable = MetaDisposable()
    private var ready: [MediaResourceId: Bool] = [:]

    func observe(_ resources: [LocalFileArchiveMediaResource], files: [URL] = []) {
        let ids = resources.map { $0.id }
        let rendered = combineLatest(files.compactMap { PendingVideoRenders.shared.result(for: $0.path) }) |> deliverOnPrepareQueue
        disposable.set((rendered |> mapToSignal { _ in
            combineLatest(resources.map { resource -> Signal<Bool, NoError> in
                for url in files {
                    let copy = resource.path + "/" + url.lastPathComponent
                    guard !FileManager.default.fileExists(atPath: copy) else { continue }
                    do { try FileManager.default.copyItem(atPath: url.path, toPath: copy) } catch {
                        try? FileManager.default.removeItem(atPath: copy)
                        return .single(false)
                    }
                }
                return PreviewSenderChatHooks.shared.archiveResourceReady(resource)
            })
        } |> deliverOnMainQueue).start(next: { [weak self] statuses in
            guard let self else { return }
            self.ready.removeAll()
            for i in 0 ..< ids.count {
                self.ready[ids[i]] = statuses[i]
            }
        }))
    }

    func isReady(_ id: MediaResourceId) -> Bool {
        ready[id] == true
    }

    func dispose() {
        disposable.dispose()
    }
}

private final class PreviewSenderSession: NSObject, LoomAttachmentDraft {
    fileprivate var preferences: (() -> (Bool, CGFloat))?
    fileprivate var filePath: ((TelegramMediaFile) -> Signal<String, NoError>)?
    fileprivate var logImageEdit: (() -> Void)?
    let context: any AccountContextProtocol
    let chatSession: any PreviewSenderChatSession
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
    private lazy var presentation = LoomRuntime(document: Self.presentationDocument, trust: .app)

    private let disposable = MetaDisposable()
    private let presentationDisposables = DisposableSet()
    private let pasteDisposable = MetaDisposable()
    private let richTextImportDisposable: any PreviewSenderDocumentPasteCoordinator = PreviewSenderChatHooks.shared.makeDocumentPasteCoordinator()
    private let inputSwapDisposable = MetaDisposable()
    let storyAttachment: Bool
    private let chatComposer: Bool
    private let editorDisposable = MetaDisposable()
    private let renderCancelDisposable = MetaDisposable()
    private let senderOptionsDisposable = MetaDisposable()
    private let appFilePromoteDisposable = MetaDisposable()
    private var promotedAppFileUrls: [URL] = []

    private var temporaryInputState: ChatTextInputState?
    private var initialCaptionState = ChatTextInputState()
    private var textInputSuggestionsView: InputSwapSuggestionsPanel?

    private var _urls: [URL]
    private var previews: [String: String] = [:]
    private var sendingState: PreviewSenderSendingState = .init(mode: .file, isCollage: false, isSpoiler: false, payAmount: nil)
    private var senderOptionsCache: (key: [String], value: [PreviewOptions])?
    private var senderOptionsPending = false
    private var lockInteractiveChanges = false
    private var editedVideos: [URL: Any] = [:]
    private let archiveReadiness = PreviewSenderArchiveReadiness()
    private var cachedArchiveResources: [LocalFileArchiveMediaResource] = []
    private var isRenderingEdit = false
    private var renderCancelAction: (() -> Void)?
    private var pendingRenderSend: (() -> Void)?
    private var agentCaptionBypass = false
    private var agentCaption: (token: Int, disposable: MetaDisposable, glow: (any PreviewSenderAgentGlowHost)?)?
    private var agentCaptionToken = 0
    private var childGuard: (() -> Bool)?
    private var paymentConfirmation: (context: AnalyticsContext, result: (ConfirmResult) -> Void, cancelled: () -> Void, dismissed: () -> Void)?
    private var sent = false
    private var heldDrop: PreviewSenderDeferredSendAction?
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
    private var rowItemsByKey: [String: any PreviewSenderItem] = [:]
    private var rowControls: [String: WeakBox<PreviewSenderRowControl>] = [:]
    private var effectOverlay: LoomEmbeddedScreen?
    private(set) weak var loomView: LoomView?
    private weak var registeredWindow: Window?
    private weak var hostModal: LoomScreenModal?
    private var helperAnchor: LoomPresentationHost?

    private let urlsAndStateValue = ValuePromise<PreviewSenderUrlAndState>(ignoreRepeated: true)
    private let statePromise = ValuePromise<PreviewSenderMediaState>(ignoreRepeated: true)
    private let stateValue = Atomic<PreviewSenderMediaState>(value: PreviewSenderMediaState(
        request: .init(urls: [], state: .init(mode: .media, isCollage: true, isSpoiler: false, payAmount: nil), previews: [:]),
        medias: [], editedData: [:], renderingPreviews: [:]
    ))
    private let mediaPreparationQueues: [OperationQueue] = previewSenderMediaQueues.map { worker in
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        queue.underlyingQueue = worker
        return queue
    }

    private var stateUpdate: ((Value) -> Void)?

    private final class WeakBox<T: AnyObject> {
        weak var value: T?
        init(_ value: T) { self.value = value }
    }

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
        chatSession: any PreviewSenderChatSession,
        asMedia: Bool,
        caption: ChatTextInputState?,
        presentation: TelegramPresentationTheme?,
        analyticsContext: AnalyticsContext?,
        storyAttachment: Bool = false,
        chatComposer: Bool = false
    ) {
        let resolvedAnalytics = chatSession.captureAnalyticsContext(inherited: analyticsContext)
        let analyticsPresentation = resolvedAnalytics.beginPresentation()
        defer { analyticsPresentation.end() }

        let context = chatSession.context
        self.context = context
        self.chatSession = chatSession
        self.resolvedTheme = presentation ?? theme
        self.analyticsContext = resolvedAnalytics
        self.storyAttachment = storyAttachment
        self.chatComposer = chatComposer
        self.appFile = appFile
        self.asMedia = appFile != nil ? true : asMedia
        self.caption = appFile != nil ? nil : caption
        if appFile != nil {
            self._urls = []
        } else {
            self._urls = urls.filter { FileManager.default.fileExists(atPath: $0.path) }.uniqueElements
        }
        self.emojies = AppActions.perform(.previewSenderMakeEmojies, context, presentation ?? theme) ?? nil
        let captionSize = NSMakeSize(202, 34)
        self.textView = InputEditingSession(size: captionSize)
        super.init()

        self.chatSession.setInheritedAnalyticsContext(resolvedAnalytics)
        self.emoji?.analyticsContext = resolvedAnalytics
        configureTextView()
        configureContextInteraction()
        observePresentation()
        self.attachmentEdits.update(self._urls)
    }

    deinit {
        cleanup()
        agentCaption?.disposable.dispose()
        disposable.dispose()
        pasteDisposable.dispose()
        richTextImportDisposable.dispose()
        editorDisposable.dispose()
        renderCancelDisposable.dispose()
        senderOptionsDisposable.dispose()
        archiveReadiness.dispose()
        inputSwapDisposable.dispose()
        chatSession.disposeContextQuery()
        mediaPreparationQueues.forEach { $0.cancelAllOperations() }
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
            LoomPopovers.closeAll(in: mainWindow)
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
        if loomView !== view {
            loomView = view
        }
        if let window = view.window as? Window {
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

    func registerRowControl(_ control: PreviewSenderRowControl, forKey key: String) {
        rowControls[key] = WeakBox(control)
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

    func image(_ name: String) -> CGImage? {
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

    private func decidePresentation(_ name: String, _ arguments: Value...) -> Value {
        presentation.handle(name, arguments)
        return presentation.value(of: "decision") ?? .null
    }

    private func recomputeComposerHeight() {
        let height = storyAttachment
            ? inputTextViewSize(textView, width: captionWidth).0.height
            : textView.height(for: captionWidth)
        guard let next = decidePresentation("measureCaption", .double(height), .double(composerHeight)).asFiniteDouble else { return }
        composerHeight = next
        publishState()
    }

    func makeCaptionControl() -> PreviewSenderCaptionControl {
        let control = PreviewSenderCaptionControl(textView: textView)
        control.session = self
        captionControl = control
        return control
    }

    private var captionAnchor: NSView { textView.scrollView }

    func updateHelperLayout() {
        if let view = loomView, let box = view.element(id: "composerBox") {
            let anchor = ensureHelperAnchor(in: view)
            anchor.frame = view.rect(of: box)
        }
        textInputSuggestionsView?.updateRect(transition: .immediate)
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
        textView.isSecretChat = chatSession.peerId.namespace == Namespaces.Peer.SecretChat || chatSession.isSecretChat
        textView.analyticsContextProvider = { [weak self] in
            guard let self else { return Analytics.shared.unresolvedContext() }
            return self.chatSession.captureAnalyticsContext(inherited: self.analyticsContext)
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
            LinkHooks.shared.globalLinkExecutor().copyAttributedString(attributedString)
        }

        if let caption {
            textView.set(caption)
        } else {
            let input = chatSession.inputState
            let messageEffect = chatSession.chatMessageEffect
            temporaryInputState = input
            chatSession.setContextMessageEffect(messageEffect)
            textView.set(input)
            chatSession.clearChatInputAndEffect()
        }
        initialCaptionState = textView.inputTextState.textInputState().withUpdatedRange(0..<0)
        textView.placeholder = L.previewSender.commentPlaceholder
        recomputeComposerHeight()
    }

    private func configureContextInteraction() {
        chatSession.setContextMovePeerToInput { [weak self] peer in
            guard let self else { return }
            let textInputState = self.textView.inputTextState.textInputState()
            self.chatSession.replaceContextMention(peer: peer, in: textInputState)
        }

        guard let emojies else { return }
        emojies.update(chatSession.peerId, { [weak self] emoji, _ in
            self?.chatSession.appendContextText(Updated_ChatTextInputState(string: emoji))
            if let window = self?.captionAnchor.window ?? self?.hostModal?.window {
                _ = window.makeFirstResponder(self?.textView.responder)
            }
        }, { [weak self] sticker, _, _, _, _ in
            let text = (sticker.file._parse().customEmojiText ?? sticker.file._parse().stickerText ?? clown).fixed
            self?.chatSession.appendContextText(.animated(sticker.file._parse(), text: text))
            if let window = self?.captionAnchor.window ?? self?.hostModal?.window {
                _ = window.makeFirstResponder(self?.textView.responder)
            }
        }, chatSession.contextUnderlyingObject)
    }

    func installWindowHandlers(on window: Window) {
        guard registeredWindow !== window else { return }
        registeredWindow?.removeAllHandlers(for: self)
        registeredWindow = window

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self, AttachmentComposer.isFrontmost(self.hostModal) else { return .rejected }
            let state = self.stateValue.with { $0.currentState }
            let medias = self.stateValue.with { $0.medias }
            if state.mode == .media, medias.count == 1, let media = medias.first, media is TelegramMediaImage || canEditPreviewVideo(media), let url = self._urls.first {
                self.runEditor(url, paint: false)
            }
            return .invoked
        }, with: self, for: .E, priority: .high, modifierFlags: [.command])

        for key in [KeyboardKey.LeftArrow, .RightArrow] {
            window.set(handler: { _ in .invokeNext }, with: self, for: key, priority: .modal)
        }
        for key in [KeyboardKey.UpArrow, .DownArrow] {
            window.set(handler: { [weak self] _ in
                self?.chatSession.hasContextQueryResult == true ? .rejected : .invokeNext
            }, with: self, for: key, priority: .modal)
        }

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self, AttachmentComposer.isFrontmost(self.hostModal) else { return .rejected }
            if window.firstResponder !== self.textView.responder {
                _ = window.makeFirstResponder(self.textView.responder)
            }
            return .invoked
        }, with: self, for: .Tab, priority: .modal)

        let formats: [(String, InputViewTransformReason)] = [
            ("bold", .attribute(.bold)), ("underline", .attribute(.underline)), ("spoiler", .attribute(.spoiler)),
            ("strikethrough", .attribute(.strikethrough)), ("url", .url), ("italic", .attribute(.italic)),
            ("quote", .attribute(.quote)), ("monospace", .attribute(.code))
        ]
        for (name, transform) in formats {
            window.set(shortcut: "markdown_" + name, with: self, priority: name == "quote" ? .high : .modal) { [weak self] _ in
                self?.textView.inputApplyTransform(transform)
                return .invoked
            }
        }

        window.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            guard let self else { return .rejected }
            let location = event.locationInWindow
            for entry in self.rowEntries {
                if let rowView = self.rowControls[entry.key]?.value?.view {
                    let point = rowView.convert(location, from: nil)
                    if rowView.visibleRect.contains(point) {
                        rowView.pressureChange(with: event)
                        return .invoked
                    }
                }
            }
            if let firstKey = self.rowEntries.first?.key, let rowView = self.rowControls[firstKey]?.value?.view {
                rowView.pressureChange(with: event)
            }
            return .invoked
        }, with: self, for: .pressure, priority: .high)

    }

    private var previewWindowHeight: Value {
        let window = hostModal?.window ?? context.window
        return window.contentView.map { .double($0.frame.height) } ?? .null
    }

    fileprivate func setupMediaPipeline() {
        guard let preferences else { return }
        let actionsDisposable = DisposableSet()
        disposable.set(actionsDisposable)

        if let appFile {
            let height = decidePresentation("singleHeight", previewWindowHeight, .double(composerHeight)).asDouble.map { CGFloat($0) }
            let item = MediaPreviewRowItem(NSMakeSize(320, 300), media: appFile, context: context, isSpoiler: false, payAmount: nil, maxSingleHeight: height)
            let entry = PreviewSenderRowEntry(key: "appFile", item: item)
            rowEntries = [entry]
            rowItemsByKey = [entry.key: item]
            sendingState = .init(mode: .file, isCollage: false, isSpoiler: false, payAmount: nil)
            isReady = true
            return
        }

        let archiveRandomId = arc4random()
        let isSecretRelated = chatSession.peerId.namespace == Namespaces.Peer.SecretChat
        let previousMedias = Atomic<[PreviewSenderPreparedMedia]>(value: [])
        let placeholderResource = previewPlaceholderResource(color: resolvedTheme.colors.grayBackground)
        let preparedMedias = Atomic<[(Media, Media)]>(value: [])

        let updateState: ((PreviewSenderMediaState) -> PreviewSenderMediaState) -> Void = { [weak self] f in
            guard let self else { return }
            self.statePromise.set(self.stateValue.modify(f))
        }

        let applyPreparedMedias: () -> Void = {
            let prepared = preparedMedias.swap([])
            if prepared.isEmpty { return }
            updateState { state in
                var medias = state.medias
                var changed = false
                for (placeholder, media) in prepared {
                    if let index = medias.firstIndex(where: { $0 === placeholder }) {
                        medias[index] = media
                        changed = true
                    }
                }
                if !changed { return state }
                return PreviewSenderMediaState(request: state.request, medias: medias, editedData: state.editedData, renderingPreviews: state.renderingPreviews)
            }
        }

        let startPreparations: ([PreviewSenderMediaPreparation]) -> Void = { [weak self] preparations in
            guard let self else { return }
            for (index, preparation) in preparations.enumerated() {
                self.mediaPreparationQueues[index % self.mediaPreparationQueues.count].addOperation { [weak self] in
                    guard let self else { return }
                    let isDisplayed = self.stateValue.with { state in
                        state.medias.contains(where: { $0 === preparation.placeholder })
                    }
                    if isDisplayed {
                        let media = preparation.item.prepareFinalMedia(account: self.context.account, isSecretRelated: isSecretRelated, randomId: preparation.randomId)
                        let isFirst = preparedMedias.modify { current in
                            var current = current
                            current.append((preparation.placeholder, media))
                            return current
                        }.count == 1
                        if isFirst {
                            schedulePreviewPreparedMedias(applyPreparedMedias)
                        }
                    }
                }
            }
        }

        let urlSignal = urlsAndStateValue.get() |> deliverOnPrepareQueue
        let urlsTransition: Signal<(EntryChanges<Media>, PreviewSenderUrlAndState, [PreviewSenderMediaPreparation]), NoError> = urlSignal |> map { urlsAndState -> ([PreviewSenderPreparedMedia], PreviewSenderUrlAndState) in
            let urls = urlsAndState.urls
            let state = urlsAndState.state
            var containers = urls.compactMap { url -> MediaSenderContainer? in
                switch state.mode {
                case .media:
                    return MediaSenderContainer(path: url.path, isFile: false)
                case .file:
                    return MediaSenderContainer(path: url.path, isFile: true)
                case .archive:
                    return nil
                }
            }
            if state.mode == .archive {
                containers.append(previewArchive(id: archiveRandomId, files: urls))
            }
            let effectiveCollage = state.isCollage && urls.count > 1
            let previews = containers.enumerated().map { index, container in
                PreviewSenderPreparedMedia(container: container, index: index, isCollage: effectiveCollage, customPreview: urlsAndState.previews[container.path])
            }
            return (previews, urlsAndState)
        } |> map { [weak self] previews, request in
            guard let self else {
                return ((deleted: [], inserted: [], updated: []), request, [])
            }
            let (transition, preparations) = preparePreviewMedias(left: previousMedias.swap(previews), right: previews, isSecretRelated: isSecretRelated, account: self.context.account, placeholderResource: placeholderResource, dimension: preferences().1)
            return (transition, request, preparations)
        }

        actionsDisposable.add(urlsTransition.start(next: { transition, request, preparations in
            updateState {
                $0.apply(transition: transition, request: request)
            }
            startPreparations(preparations)
        }))

        actionsDisposable.add((combineLatest(statePromise.get(), appearanceSignal) |> deliverOnMainQueue).start(next: { [weak self] mediaState, _ in
            self?.applyMediaState(mediaState)
        }))

        prepareSenderOptions(_urls) { [weak self] options in
            guard let self else { return }
            guard case let .record(selection) = self.decidePresentation("initialMode",
                .bool(self.asMedia), .bool(options == [.media]), .bool(canCollagesFromUrl(self._urls)),
                .bool(preferences().0), .bool(self.chatSession.slowMode != nil), .int(self._urls.count)
            ) else { return }
            let mode = PreviewSenderSendingState.Mode(rawValue: selection["mode"]?.text ?? "") ?? .file
            let state = PreviewSenderSendingState(mode: mode, isCollage: selection["grouped"] == .bool(true), isSpoiler: false, payAmount: nil)
            self.sendingState = state
            self.submitMediaRequest()
        }
    }

    private var requestedMedia: PreviewSenderUrlAndState?

    private func submitMediaRequest() {
        var request = PreviewSenderUrlAndState(urls: _urls, state: sendingState, previews: previews, revision: requestedMedia?.revision ?? 0)
        guard request != requestedMedia else {
            flushPendingRenderSend()
            return
        }
        request.revision += 1
        requestedMedia = request
        urlsAndStateValue.set(request)
    }

    private func isCurrentMedia(_ preview: PreviewSenderMediaState) -> Bool {
        preview.urls == _urls && preview.request == requestedMedia
    }

    private func applyMediaState(_ mediaState: PreviewSenderMediaState) {
        let state = mediaState.currentState
        let medias = mediaState.medias

        let archiveResources: [LocalFileArchiveMediaResource] = medias.compactMap { media in
            guard let file = media as? TelegramMediaFile, let resource = file.resource as? LocalFileArchiveMediaResource else {
                return nil
            }
            return resource
        }
        for resource in archiveResources where !cachedArchiveResources.contains(where: { $0.id == resource.id }) {
            cachedArchiveResources.append(resource)
        }
        guard isCurrentMedia(mediaState) else { return }
        archiveReadiness.observe(archiveResources, files: state.mode == .archive ? mediaState.urls : [])

        let isPreparing = senderOptionsPending || medias.contains(where: isPreviewPlaceholder)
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
        let state = mediaState.currentState
        guard case let .record(plan) = decidePresentation("planRows",
            .string(state.mode.rawValue), .bool(state.isCollage), .int(mediaState.medias.count), .int(mediaState.urls.count),
            previewWindowHeight, .double(composerHeight), .bool(LoomSkinHost.token("mediaSendDialog", screen: "media.preview_sender") == 1)
        ), let kind = plan["kind"]?.asString, let count = plan["count"]?.asInt, let step = plan["stride"]?.asInt,
           count >= 0, step > 0 else { return }
        let maxHeight = plan["maxHeight"]?.asDouble.map { CGFloat($0) }
        let showsRenderingPreview = plan["showsRenderingPreview"] == .bool(true)
        let initialSize = NSMakeSize(CGFloat(plan["previewWidth"]?.asDouble ?? 320), 300)
        var nextEntries: [PreviewSenderRowEntry] = []

        if kind == "archive" {
            if count > 0, let media = mediaState.medias.first {
                let item = MediaPreviewRowItem(initialSize, media: media, context: context, isSpoiler: false, payAmount: nil, maxSingleHeight: maxHeight, delete: {})
                nextEntries.append(PreviewSenderRowEntry(key: "archive", item: item))
            }
        } else if kind == "album" {
            for (row, start) in stride(from: 0, to: count, by: step).enumerated() {
                let indices = start ..< min(start + step, count)
                let urls = indices.map { mediaState.urls[$0] }
                let messages = indices.map { index in
                    Message(mediaState.medias[index], stableId: UInt32(index), messageId: MessageId(peerId: PeerId(0), namespace: 0, id: MessageId.Id(index)))
                }
                let item = MediaGroupPreviewRowItem(
                    initialSize,
                    messages: messages,
                    urls: urls, keyForURL: attachmentEdits.key,
                    renderingPreviews: mediaState.renderingPreviews,
                    spoilers: indices.map { isAttachmentSpoiler(state, mediaState.urls[$0], mediaState.medias[$0]) },
                    payAmount: state.payAmount,
                    edit: { [weak self] url in self?.runEditor(url, paint: false) },
                    paint: { [weak self] url in self?.runEditor(url, paint: true) },
                    delete: { [weak self] url in self?.deleteUrl(url) },
                    context: context
                )
                let key = "group_\(row)"
                nextEntries.append(PreviewSenderRowEntry(key: key, item: item))
            }
        } else {
            for index in 0 ..< count {
                let url = mediaState.urls[index]
                let media = mediaState.medias[index]
                let item = MediaPreviewRowItem(
                    initialSize,
                    media: media,
                    context: context,
                    isSpoiler: isAttachmentSpoiler(state, url, media),
                    payAmount: state.payAmount,
                    renderingPreview: showsRenderingPreview ? mediaState.renderingPreviews[url] : nil,
                    maxSingleHeight: maxHeight,
                    edit: { [weak self] in self?.runEditor(url, paint: false) },
                    paint: { [weak self] in self?.runEditor(url, paint: true) },
                    delete: { [weak self] in self?.deleteUrl(url) }
                )
                let key = attachmentEdits.key(url)
                nextEntries.append(PreviewSenderRowEntry(key: key, item: item))
            }
        }

        rowEntries = nextEntries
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

    private func senderOptionsKey(_ urls: [URL]) -> [String] {
        urls.map { url -> String in
            var info = stat()
            guard stat(url.path, &info) == 0 else {
                return "\(url.path)|missing"
            }
            return "\(url.path)|\(info.st_ino)|\(info.st_size)|\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)|\(info.st_ctimespec.tv_sec).\(info.st_ctimespec.tv_nsec)"
        }
    }

    private func cachedSenderOptions(_ urls: [URL]) -> [PreviewOptions] {
        guard let cached = senderOptionsCache, cached.key == senderOptionsKey(urls) else { return [.file] }
        return cached.value
    }

    private func prepareSenderOptions(_ urls: [URL], completion: @escaping ([PreviewOptions]) -> Void) {
        let key = senderOptionsKey(urls)
        if let cached = senderOptionsCache, cached.key == key {
            senderOptionsDisposable.set(nil)
            senderOptionsPending = false
            completion(cached.value)
            return
        }
        senderOptionsPending = true
        publishStateIfReady()
        let options: Signal<[PreviewOptions], NoError> = Signal { subscriber in
            subscriber.putNext(takeSenderOptions(for: urls))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(prepareQueue) |> deliverOnMainQueue
        senderOptionsDisposable.set(options.start(next: { [weak self] value in
            guard let self, !self.pendingActions.isClosed, !self.sent, self._urls == urls else { return }
            guard self.senderOptionsKey(urls) == key else {
                self.prepareSenderOptions(urls, completion: completion)
                return
            }
            self.senderOptionsCache = (key: key, value: value)
            self.senderOptionsPending = false
            self.publishStateIfReady()
            completion(value)
        }))
    }

    private var canHideAttachments: Bool {
        appFile == nil && !chatSession.isSecretChat
    }

    private func isAttachmentSpoiler(_ state: PreviewSenderSendingState, _ url: URL, _ media: Media) -> Bool {
        canHideAttachments && state.isSpoiler(url, media: media)
    }

    private func replaceUrl(at index: Int, with new: URL) {
        guard _urls.indices.contains(index) else { return }
        let override = sendingState.spoilerOverrides.removeValue(forKey: _urls[index])
        sendingState.spoilerOverrides[new] = override
        var updated = _urls
        updated[index] = new
        setUrls(updated)
    }

    private func reconciledCollage(_ state: PreviewSenderSendingState, options: [PreviewOptions]) -> PreviewSenderSendingState {
        guard state.isCollage else { return state }
        let keepCollage = decidePresentation("reconcileCollage", .string(state.mode.rawValue),
            .bool(state.mode != .archive && canCollagesFromUrl(_urls)), .bool(options == [.media]))
        var result = state
        result.isCollage = keepCollage == .bool(true)
        return result
    }

    private func setUrls(_ newUrls: [URL]) {
        let uniqueUrls = newUrls.uniqueElements
        if _urls != uniqueUrls { pendingActions.invalidate() }
        _urls = uniqueUrls
        let kept = Set(uniqueUrls)
        sendingState.spoilerOverrides = sendingState.spoilerOverrides.filter { kept.contains($0.key) }
        attachmentEdits.update(_urls)
        prepareSenderOptions(uniqueUrls) { [weak self] options in
            guard let self else { return }
            if !self.lockInteractiveChanges {
                self.sendingState = self.reconciledCollage(self.sendingState, options: options)
            }
            self.submitMediaRequest()
        }
    }

    private func updateInteractiveState(_ update: (inout PreviewSenderSendingState) -> Void) {
        var requested = sendingState
        update(&requested)
        let next = requested.isCollage ? reconciledCollage(requested, options: cachedSenderOptions(_urls)) : requested
        sendingState = next
        if let view = loomView, let scroll = view.firstScroll() {
            view.scroll(scroll, toOffset: 0, animated: true)
        }
        pendingActions.invalidate()
        submitMediaRequest()
    }

    private func updateCustomPreview(_ path: String, _ preview: String?) {
        let old = previews
        if let preview {
            previews[path] = preview
        } else {
            previews.removeValue(forKey: path)
        }
        if previews != old {
            pendingActions.invalidate()
            submitMediaRequest()
        }
    }

    private func deleteUrl(_ url: URL) {
        lockInteractiveChanges = true
        let previousCount = _urls.count
        var updated = _urls
        updated.removeAll(where: { $0 == url })
        previews.removeValue(forKey: url.path)
        setUrls(updated)
        if previousCount != _urls.count {
            analyticsMediaJourney?.step(.removeMedia)
            analyticsMediaJourney?.selected(count: _urls.count, mode: sendingState.analyticsMode)
        }
        if editedVideos.removeValue(forKey: url) != nil {
            PendingVideoRenders.shared.cancel(path: url.path)
        }
        lockInteractiveChanges = false
    }

    func moveAttachment(from: String, to: String) {
        guard let fromIndex = _urls.firstIndex(where: { attachmentEdits.key($0) == from }),
              let toIndex = _urls.firstIndex(where: { attachmentEdits.key($0) == to }) else { return }
        reorderIndex(from: fromIndex, to: toIndex)
    }

    func reorderIndex(from: Int, to: Int) {
        guard _urls.indices.contains(from), _urls.indices.contains(to), from != to else { return }
        lockInteractiveChanges = true
        let previous = _urls
        var updated = _urls
        updated.move(at: from, to: to)
        setUrls(updated)
        if previous != _urls { analyticsMediaJourney?.step(.reorderMedia) }
        lockInteractiveChanges = false
    }

    private func canAcceptAdditionalMedia() -> Bool {
        guard let file = appFile else { return true }
        return file.isAnimated || file.isVideo
    }

    private func promoteAppFileAndInsert(_ list: [URL], route: AnalyticsMediaJourney.Spec.Step) {
        guard !pendingActions.isClosed, !sent, let file = appFile, canAcceptAdditionalMedia(), !list.isEmpty else { return }
        guard let filePath else { return }
        appFilePromoteDisposable.set((filePath(file) |> deliverOnMainQueue).start(next: { [weak self] path in
            guard let self, !self.pendingActions.isClosed, !self.sent, self.appFile != nil else { return }
            let ext: String
            if let nameExt = file.fileName?.nsstring.pathExtension, !nameExt.isEmpty {
                ext = nameExt
            } else if file.mimeType.hasSuffix("gif") {
                ext = "gif"
            } else {
                ext = "mp4"
            }
            let tempUrl = URL(fileURLWithPath: NSTemporaryDirectory() + "tg_preview_\(file.fileId.id)_\(arc4random()).\(ext)")
            do {
                try FileManager.default.copyItem(atPath: path, toPath: tempUrl.path)
            } catch {
                Platform.current.sounds.beep()
                return
            }
            self.promotedAppFileUrls.append(tempUrl)
            self.appFile = nil
            self._urls = ([tempUrl] + list).uniqueElements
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
        let previous = _urls
        scrollAfterTransition = true
        setUrls(_urls + list)
        if previous == _urls {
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

    func holdDrop() { heldDrop = chatSession.captureDeferredSendAction() }

    func chooseAttachments(replacing key: String? = nil) {
        guard !pendingActions.isClosed, !sent, canAcceptAdditionalMedia() else { return }
        let current = capturePendingAction()
        FeatureFilePanelsHooks.filePanel(allowMultiple: key == nil, for: context.window, analyticsContext: analyticsContext) { [weak self] paths in
            guard let self, let paths, !paths.isEmpty, current(), self.canAcceptAdditionalMedia() else { return }
            guard let key else { return self.insertAdditionUrls(paths.map { URL(fileURLWithPath: $0) }, route: .addPicker) }
            let url = URL(fileURLWithPath: paths[0])
            guard !self.isRenderingEdit, let index = self._urls.firstIndex(where: { self.attachmentEdits.key($0) == key }), !self._urls.contains(url) else { return }
            let old = self._urls[index]
            if self.editedVideos.removeValue(forKey: old) != nil { PendingVideoRenders.shared.cancel(path: old.path) }
            self.previews.removeValue(forKey: old.path)
            self.replaceUrl(at: index, with: url)
        }
    }

    func addDroppedFiles(_ paths: [String]) {
        let dropAction = heldDrop
        heldDrop = nil
        guard !pendingActions.isClosed, !sent, canAcceptAdditionalMedia(), !paths.isEmpty, dropAction?.takeIfCurrent() == true else { return }
        insertAdditionUrls(paths.map { URL(fileURLWithPath: $0) }, route: .addDrop)
    }

    private func capturePendingAction() -> () -> Bool {
        let previewAction = pendingActions.capture()
        let chatAction = chatSession.captureDeferredSendAction()
        return { previewAction() && chatAction.takeIfCurrent() }
    }

    private func capturePendingSendAction() -> () -> Bool {
        let pendingAction = capturePendingAction()
        return { [weak self] in self?.validateSendSource() == true && pendingAction() }
    }

    private func startRenderingEdit(cancel: @escaping () -> Void) {
        isRenderingEdit = true
        renderCancelAction = nil
        publishStateIfReady()
        renderCancelDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(2.0, queue: .mainQueue())).start(next: { [weak self] in
            guard let self, self.isRenderingEdit else { return }
            self.renderCancelAction = cancel
            self.publishStateIfReady()
        }))
    }

    private func finishRenderingEdit(applied: Bool) {
        guard isRenderingEdit else { return }
        isRenderingEdit = false
        renderCancelDisposable.set(nil)
        renderCancelAction = nil
        if applied {
            flushPendingRenderSend()
            publishStateIfReady()
        } else if pendingRenderSend != nil {
            pendingRenderSend = nil
            publishStateIfReady()
            loomView?.shake(id: "sendButton")
        } else {
            publishStateIfReady()
        }
    }

    private func flushPendingRenderSend() {
        guard !isRenderingEdit, !senderOptionsPending, let pending = pendingRenderSend else { return }
        let preview = stateValue.with { $0 }
        guard isCurrentMedia(preview), !preview.medias.contains(where: isPreviewPlaceholder) else { return }
        pendingRenderSend = nil
        publishStateIfReady()
        pending()
    }

    func cancelRender() {
        renderCancelAction?()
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
        updateInteractiveState { $0.isCollage = grouped }
    }

    func setSpoiler(_ key: String?, hidden: Bool) {
        guard !pendingActions.isClosed, !sent, canHideAttachments else { return }
        if let key {
            let preview = stateValue.with { $0 }
            guard preview.urls == _urls, preview.urls.count == preview.medias.count,
                  let index = _urls.firstIndex(where: { attachmentEdits.key($0) == key }),
                  sendingState.canHaveSpoiler(preview.medias[index]), !isPreviewPlaceholder(preview.medias[index]) else { return }
            sendingState.spoilerOverrides[_urls[index]] = hidden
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
                        self.updateInteractiveState { $0.payAmount = amount; $0.setSpoilers(false) }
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
            pendingActions.invalidate()
            updateInteractiveState { $0.payAmount = nil; $0.setSpoilers(false) }
            if sendingState.payAmount == nil {
                analyticsMediaJourney?.step(.removePrice)
            }
        }
    }

    func editVideoCover() {
        guard !pendingActions.isClosed, !sent else { return }
        guard !isRenderingEdit else {
            Platform.current.sounds.beep()
            return
        }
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
            let resultAction = self.chatSession.captureDeferredSendAction()
            let active = Atomic(value: true)
            let loadCompletion: (ModalPresentable?) -> Void = { [weak self] editor in
                guard let self, !self.pendingActions.isClosed, !self.sent, edit.isActive, resultAction.isAvailable(), self._urls.contains(url) else {
                    edit.discard()
                    return
                }
                guard let editor else {
                    edit.discard()
                    self.analyticsMediaJourney?.blocked(.preparation)
                    return
                }
                self.editorDisposable.set(ActionDisposable {
                    _ = active.swap(false)
                })
                self.analyticsMediaJourney?.step(.openEditor)
                LoomScreens.present(editor, for: self.context.window, style: .alert)
            }
            if AppActions.perform(.previewSenderLoadEditImageModal, self.context, (URL(fileURLWithPath: first), dimensions, self.analyticsContext, { [weak self] new, _ in
                guard let self, active.swap(false) else { return }
                let presentation = self.analyticsContext.beginPresentation()
                defer { presentation.end() }
                guard !self.pendingActions.isClosed, !self.sent, edit.apply(), resultAction.takeIfCurrent(), self._urls.contains(url) else { return }
                let previous = self.previews[url.path]
                self.updateCustomPreview(url.path, new.path)
                if previous != self.previews[url.path] {
                    self.analyticsMediaJourney?.step(.applyCover)
                }
            }, { [weak self] in
                guard edit.cancel(), resultAction.takeIfCurrent() else { return }
                self?.analyticsMediaJourney?.step(.cancelEditor)
            }, {
                _ = active.swap(false)
                edit.discard()
            }, loadCompletion)) == nil {
                loadCompletion(nil)
            }
        })
    }

    func removeVideoCover() {
        guard !pendingActions.isClosed, !sent else { return }
        guard !isRenderingEdit else {
            Platform.current.sounds.beep()
            return
        }
        guard let url = _urls.first else { return }
        guard let edit = attachmentEdits.begin(for: url, urls: _urls), edit.apply() else { return }
        editorDisposable.set(nil)
        let previous = previews[url.path]
        updateCustomPreview(url.path, nil)
        if previous != previews[url.path] {
            analyticsMediaJourney?.step(.removeCover)
        }
    }

    func openPrimaryEditor() {
        guard let url = _urls.first else { return }
        runEditor(url, paint: false)
    }

    private var canSendStickers: Bool {
        guard let peer = chatSession.peer else { return false }
        let sticker = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 0), partialReference: nil, resource: LocalFileMediaResource(fileId: 0), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil)], alternativeRepresentations: [])
        return peer.canSendMessage(chatSession.isThreadMode, media: sticker, threadData: chatSession.threadInfo, cachedData: chatSession.cachedData)
    }

    private func runEditor(_ url: URL, paint: Bool) {
        guard !pendingActions.isClosed, !sent else { return }
        guard !isRenderingEdit else {
            Platform.current.sounds.beep()
            return
        }
        let editedData = stateValue.with { $0.editedData }
        if MIMEType(url.path).hasPrefix("video/"), editedData[url] == nil {
            runVideoEditor(url)
            return
        }
        guard let edit = attachmentEdits.begin(for: url, urls: _urls) else { return }
        editorDisposable.set(nil)
        let chatAction = chatSession.captureDeferredSendAction()
        let existingData = editedData[url]
        let originalUrl = existingData.flatMap { PreviewSenderImageEditorHooks.shared.originalUrl($0) } ?? url
        let decoded: Signal<CGImage?, NoError> = Signal { subscriber in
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
            let presentation = self.analyticsContext.beginPresentation()
            defer { presentation.end() }

            let updateState: ((PreviewSenderMediaState) -> PreviewSenderMediaState) -> Void = { [weak self] f in
                guard let self else { return }
                self.statePromise.set(self.stateValue.modify(f))
            }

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
                        guard let self, !self.pendingActions.isClosed, !self.sent, edit.commit(), edit.startRendering() else {
                            return false
                        }
                        return true
                    },
                    setDisposable: { [weak self] disposable in
                        self?.editorDisposable.set(disposable)
                    },
                    startRendering: { [weak self] cancel in
                        self?.startRenderingEdit(cancel: { [weak self] in
                            self?.pendingRenderSend = nil
                            self?.editorDisposable.set(nil)
                            cancel()
                        })
                    },
                    updatePreview: { preview in
                        updateState {
                            $0.withUpdatedRenderingPreviews { previews in
                                var previews = previews
                                if let preview {
                                    previews[url] = preview
                                } else {
                                    previews.removeValue(forKey: url)
                                }
                                return previews
                            }
                        }
                    },
                    finishRendering: { [weak self] applied in
                        self?.finishRenderingEdit(applied: applied)
                    },
                    applyResult: { [weak self] new, editedData in
                        guard let self, !self.pendingActions.isClosed, !self.sent, edit.apply(), chatAction.takeIfCurrent() else {
                            return false
                        }
                        if let index = self._urls.firstIndex(of: url) {
                            updateState {
                                $0.withUpdatedEditedData { data in
                                    var data = data
                                    if let editedData {
                                        data[new] = editedData
                                    } else {
                                        data.removeValue(forKey: new)
                                    }
                                    return data
                                }
                            }
                            self.replaceUrl(at: index, with: new)
                            self.analyticsMediaJourney?.step(.applyEditor)
                            self.logImageEdit?()
                        }
                        return true
                    },
                    retryEditing: {
                        edit.retryEditing()
                    }
                )
                guard let editor = LoomScreens.modal("media.image_canvas", context: self.context, native: ["image": image, "paint": request]) else {
                    return
                }
                self.analyticsMediaJourney?.step(.openEditor)
                LoomScreens.present(editor, for: self.context.window, style: .alert)
            } else {
                let active = Atomic(value: true)
                guard let editor = LoomScreens.modal("avatar.editimage", context: self.context,
                    state: ["canCutOut": .bool(self.canSendStickers), "allowsAnimation": true],
                    native: ["url": originalUrl, "data": existingData?.unwrap(as: Any.self) as Any, "image": image, "analytics": self.analyticsContext,
                    "apply": { [weak self] (new: URL, editedData: (any Equatable)?) in
                    guard let self, active.swap(false) else { return }
                    let presentation = self.analyticsContext.beginPresentation()
                    defer { presentation.end() }
                    guard !self.pendingActions.isClosed, !self.sent, edit.apply(), chatAction.takeIfCurrent() else { return }
                    if let index = self._urls.firstIndex(of: url) {
                        updateState {
                            $0.withUpdatedEditedData { data in
                                var data = data
                                if let editedData {
                                    data[new] = OpaqueEditedImageData(editedData)
                                } else {
                                    data.removeValue(forKey: new)
                                }
                                return data
                            }
                        }
                        self.replaceUrl(at: index, with: new)
                        self.analyticsMediaJourney?.step(.applyEditor)
                        self.logImageEdit?()
                    }
                }, "cancelled": { [weak self] in
                    guard edit.cancel(), chatAction.takeIfCurrent() else { return }
                    self?.analyticsMediaJourney?.step(.cancelEditor)
                }, "close": {
                    _ = active.swap(false)
                }]) else { return }
                self.editorDisposable.set(ActionDisposable {
                    _ = active.swap(false)
                })
                self.analyticsMediaJourney?.step(.openEditor)
                LoomScreens.present(editor, for: self.context.window, style: .alert)
            }
        }))
    }

    private func runVideoEditor(_ url: URL) {
        guard !pendingActions.isClosed, !sent, let edit = attachmentEdits.begin(for: url, urls: _urls) else { return }
        editorDisposable.set(nil)
        let chatAction = chatSession.captureDeferredSendAction()
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        let onCancelled: () -> Void = { [weak self] in
            guard edit.cancel(), chatAction.takeIfCurrent() else { return }
            self?.analyticsMediaJourney?.step(.cancelEditor)
        }
        let completion: (URL, Any?) -> Void = { [weak self] new, data in
            guard let self, !self.pendingActions.isClosed, !self.sent, edit.apply(), chatAction.takeIfCurrent(), let index = self._urls.firstIndex(of: url) else {
                return
            }
            if new != url, self.editedVideos[url] != nil {
                PendingVideoRenders.shared.cancel(path: url.path)
            }
            self.editedVideos.removeValue(forKey: url)
            if let data {
                self.editedVideos[new] = data
            }
            if new != url, let preview = self.previews[url.path] {
                self.previews.removeValue(forKey: url.path)
                self.previews[new.path] = preview
            }
            self.replaceUrl(at: index, with: new)
            self.analyticsMediaJourney?.step(.applyEditor)
        }
        guard let base = InputDataUIHooks.shared.loomEnvironment(TelegramThemeHooks.shared.darkAppearance()),
              let editor = LoomScreens.modal("media.video_editor", environment: base, native: ["context": context, "url": url, "edited": editedVideos[url] as Any,
                "analyticsContext": analyticsContext, "onCancelled": onCancelled, "apply": completion]) else {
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
            FeatureNavigationAppActions.showPremiumBoardingObserved(self.context, self.context.window, .messageEffects, false, nil, analyticsContext: self.analyticsContext)
        }
    }

    func openSendMenu(event: String, anchorId: String, entries: [Value], showEffects: Bool, effectsTitle: String, call: LoomCall) {
        guard let view = (call.origin as? LoomView) ?? loomView, let anchorControl = view.popoverAnchor(id: anchorId) else { return }
        guard chatSession.peer != nil, chatSession.slowMode?.hasLocked != true, chatSession.isNormalState else { return }

        let triggerEvent: NSEvent?
        if let menuEvent = view.menuEvent {
            triggerEvent = menuEvent
        } else if let current = Platform.current.input.nativeEvent, current.window === view.window, current.type == .leftMouseDown || current.type == .rightMouseDown {
            triggerEvent = current
        } else if let window = view.window {
            let point = view.convert(NSPoint(x: anchorControl.frame.midX, y: anchorControl.frame.midY), to: nil)
            triggerEvent = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        } else { return }
        guard let triggerEvent else { return }

        let items = LoomMenuHost.items(.list(entries)) { id in call.send(event, [id]) }

        let reactions: Signal<[AvailableMessageEffects.MessageEffect], NoError> = (AppActions.perform(.previewSenderAvailableMessageEffects, context) ?? .single([])) |> deliverOnMainQueue |> take(1)

        let peerId = chatSession.peerId
        let context = self.context
        let resolvedTheme = self.resolvedTheme
        _ = reactions.startStandalone(next: { [weak self, weak anchorControl] reactions in
            guard let self, let anchorControl, anchorControl.window != nil else { return }
            let openPremium = self.makeEffectPremiumAction()
            let current = self.chatSession.contextMessageEffect
            var selectedItems: [PreviewSenderEmojiSelectedItem] = []
            if let effect = current {
                selectedItems.append(.init(source: .custom(effect.effect.effectSticker.fileId.id), type: .transparent))
            }

            let updateEffect: (Int64, NSRect?) -> Void = { [weak self] fileId, fromRect in
                let effect = reactions.first(where: { $0.effectSticker.fileId.id == fileId })
                let current = self?.chatSession.contextMessageEffect
                let value: ChatInterfaceMessageEffect?
                if let effect, current?.effect != effect {
                    value = ChatInterfaceMessageEffect(effect: effect, fromRect: fromRect)
                } else {
                    value = nil
                }
                self?.chatSession.setContextMessageEffect(value)
            }

            let panel = PreviewSenderChatHooks.shared.makeMessageEffectsPanel(context, peerId, reactions, selectedItems, current, resolvedTheme, effectsTitle, openPremium, updateEffect)

            LoomMenuHost.present(items, event: triggerEvent, for: anchorControl, topWindow: showEffects ? panel : nil, bottomAnchor: anchorId != "actionsButton")
        })
    }

    private func mediaSendFlightRect() -> (NSView, NSRect)? {
        guard let view = loomView else { return nil }
        var rect: NSRect?
        for (key, item) in rowItemsByKey where item is MediaPreviewRowItem {
            guard let surface = rowControls[key]?.value?.view, !surface.isHidden else { continue }
            let frame = view.convert(surface.bounds, from: surface)
            rect = rect.map { $0.union(frame) } ?? frame
        }
        guard let rect, let viewport = view.element(id: "mediaScroll") else { return nil }
        return (view, rect.intersection(view.rect(of: viewport)))
    }

    private func shakeRow(at index: Int) {
        if rowEntries.indices.contains(index) {
            rowControls[rowEntries[index].key]?.value?.shake()
        } else if sendingState.isCollage {
            let chunkIndex = index / 10
            if rowEntries.indices.contains(chunkIndex) {
                rowControls[rowEntries[chunkIndex].key]?.value?.shake()
            }
        }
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
        guard !pendingActions.isClosed, !sent else { return }
        let bypassAgent = agentCaptionBypass
        agentCaptionBypass = false
        guard validateSendSource() else {
            call.send(event, [.string("sourceInvalid"), .string("")])
            return
        }
        if appFile == nil, isRenderingEdit || !isCurrentMedia(stateValue.with { $0 }) {
            let current = isRenderingEdit ? nil : pendingActions.capture()
            pendingRenderSend = {
                guard current?() != false else { return }
                call.send(event, [.string("resend"), .string("")])
            }
            publishStateIfReady()
            return
        }
        if !bypassAgent, beginAgentCaption(resend: {
            call.send(event, [.string("resend"), .string("")])
        }) {
            return
        }
        pendingActions.invalidate()
        analyticsMediaJourney?.retrySubmissionIfBlocked()
        call.send(event, [.string("ready"), .string("")])
    }

    func send(event: String, silent: Bool, schedule: String, asSpoiler: Bool?, viaName: String, call: LoomCall) {
        guard !pendingActions.isClosed, !sent else { return }
        guard validateSendSource() else {
            call.send(event, [.string("sourceInvalid"), .string("")])
            return
        }
        let via = submitVia(from: viaName)

        if schedule == "pick" {
            guard let peer = chatSession.peer else { return }
            let scheduleAction = capturePendingAction()
            analyticsMediaJourney?.step(.openSchedule)
            FeatureNavigationAppActions.selectDateObserved(context, context.window, nil, nil, .schedule(peer.id), analyticsContext: analyticsContext, selectedAt: { [weak self] date, repeatPeriod in
                guard scheduleAction() else { return }
                self?.executeSend(event: event, silent: silent, atDate: PreviewSenderSchedule(date: date, repeatPeriod: repeatPeriod), asSpoiler: asSpoiler, via: via, call: call)
            }, cancelled: { [weak self] in
                guard scheduleAction() else { return }
                self?.analyticsMediaJourney?.step(.cancelSchedule)
            }, dismissed: { [journey = analyticsMediaJourney] in
                guard scheduleAction() else { return }
                journey?.discard()
            })
            return
        }

        let atDate: PreviewSenderSchedule? = schedule == "online" ? PreviewSenderSchedule(date: Date(timeIntervalSince1970: TimeInterval(scheduleWhenOnlineTimestamp)), repeatPeriod: nil) : nil
        executeSend(event: event, silent: silent, atDate: atDate, asSpoiler: asSpoiler, via: via, call: call)
    }

    private func executeSend(event: String, silent: Bool, atDate: PreviewSenderSchedule?, asSpoiler: Bool?, via: AnalyticsMediaJourney.Spec.SubmitVia, call: LoomCall) {
        guard !pendingActions.isClosed, !sent, !senderOptionsPending else { return }
        guard validateSendSource() else {
            call.send(event, [.string("sourceInvalid"), .string("")])
            return
        }

        let inputState = textView.interactions.presentation
        var input = inputState.textInputState().subInputState(from: NSMakeRange(0, inputState.length))
        if input.attributes.isEmpty { input = ChatTextInputState(inputText: input.inputText.trimmed) }
        if let appFile {
            let caption: ChatTextInputState? = input.inputText.isEmpty ? nil : input
            sent = true
            pendingActions.invalidate()
            if atDate == nil, let source = mediaSendFlightRect() {
                chatSession.launchMediaSendFlight(view: source.0, rect: source.1)
            }
            chatSession.sendAppFile(appFile, silent: silent, caption: caption, atDate: atDate)
            emoji?.closePopover()
            cleanup()
            call.send(event, [.string("sent"), .string("")])
            return
        }

        let preview = stateValue.with { $0 }
        let state = preview.currentState
        let medias = preview.medias
        if !isCurrentMedia(preview) || medias.contains(where: isPreviewPlaceholder) {
            analyticsMediaJourney?.submissionBlocked(.preparation)
            call.send(event, [.string("sourceInvalid"), .string("")])
            return
        }

        let slowMode = chatSession.slowMode
        let canHaveCaption = medias.count == 1 ? medias[0].canHaveCaption : state.isCollage && !medias.isEmpty

        if let slowMode, slowMode.hasLocked {
            analyticsMediaJourney?.submissionBlocked(.slowMode)
            captionAnchor.shake()
            call.send(event, [.string("blocked"), .string("")])
            return
        }
        if (!canHaveCaption || medias.count > 10) && slowMode != nil && inputState.length > 0 {
            analyticsMediaJourney?.submissionBlocked(.slowMode)
            textView.selectAll()
            captionAnchor.shake()
            call.send(event, [.string("slowModeMultiple"), .string("")])
            return
        }

        let peer = chatSession.peer
        var permissions: [(String, Int)] = []
        for i in 0 ..< medias.count {
            if let media = medias[i] as? TelegramMediaFile, let resource = media.resource as? LocalFileArchiveMediaResource {
                if !archiveReadiness.isReady(resource.id) {
                    analyticsMediaJourney?.submissionBlocked(.preparation)
                    shakeRow(at: i)
                    call.send(event, [.string("blocked"), .string("")])
                    return
                }
            }
            if let string = checkMediaPermission(medias[i], for: peer, cachedData: chatSession.cachedData) {
                permissions.append((string, i))
            }
        }

        var additionalMessage: ChatTextInputState? = nil
        if !canHaveCaption && !state.isCollage && !medias.isEmpty && !input.inputText.isEmpty {
            additionalMessage = input
            input = ChatTextInputState()
        }
        if additionalMessage != nil, let text = permissionText(from: peer, for: .banSendText, cachedData: chatSession.cachedData) {
            permissions.insert((text, -1), at: 0)
        }

        for (_, i) in permissions {
            if i != -1 {
                shakeRow(at: i)
            } else {
                captionAnchor.shake(beep: true)
            }
        }

        if let first = permissions.first {
            analyticsMediaJourney?.submissionBlocked(.permission)
            if let totalBoostNeed = chatSession.totalBoostNeed, totalBoostNeed > 0,
               let channelData = chatSession.cachedData as? CachedChannelData {
                let boosted = channelData.withUpdatedAppliedBoosts(totalBoostNeed)
                let boostsLiftAll = permissions.allSatisfy { _, index in
                    if index == -1 {
                        return permissionText(from: peer, for: .banSendText, cachedData: boosted) == nil
                    }
                    return checkMediaPermission(medias[index], for: peer, cachedData: boosted) == nil
                }
                if boostsLiftAll {
                    childGuard = capturePendingAction()
                    call.send(event, [.string("boostNeeded"), .string(String(totalBoostNeed))])
                    return
                }
            }
            call.send(event, [.string("permissionError"), .string(first.0)])
            return
        }

        let first = medias.firstIndex(where: { $0.isInteractiveMedia })
        let plan = decidePresentation("delivery", .string(state.mode.rawValue), .bool(state.isCollage), .int(medias.count),
            first.map(Value.int) ?? .null, .bool(state.payAmount != nil), .bool(state.captionAbove))
        guard let delivery = LoomAttachmentDelivery(plan, count: medias.count) else {
            call.send(event, [.string("sourceInvalid"), .string("")])
            return
        }
        let canHide = canHideAttachments
        let spoilers: [Bool] = preview.urls.count == medias.count ? zip(preview.urls, medias).map { url, media in
            canHide && state.canHaveSpoiler(media) && (asSpoiler ?? state.isSpoiler(url, media: media))
        } : []
        let effect = chatSession.contextMessageEffectValue
        let submissionAction = capturePendingSendAction()
        let submissionContext = analyticsContext
        let invoke: (Bool?) -> Void = { [weak self] alwaysPaidMessage in
            guard let self, !self.pendingActions.isClosed, !self.sent, (self.hostModal?.window ?? self.loomView?.window) != nil, submissionAction() else {
                return
            }
            self.sent = true
            self.pendingActions.invalidate()
            if let alwaysPaidMessage {
                self.chatSession.setAlwaysPaidMessage(alwaysPaidMessage)
            }
            self.analyticsMediaJourney?.selected(count: self._urls.count, mode: state.analyticsMode)
            let submission = self.analyticsMediaJourney?.beginSubmission(parts: delivery.parts.count + 1, via: via, scheduled: atDate != nil, silent: silent)
            self.chatSession.sendMessageObserved(silent: silent, atDate: atDate, effect: effect, submission: submission, part: 0)
            if atDate == nil, let source = self.mediaSendFlightRect() {
                self.chatSession.launchMediaSendFlight(view: source.0, rect: source.1)
            }
            for (index, part) in delivery.parts.enumerated() {
                guard self.validateSendSource() else {
                    submission?.discard()
                    break
                }
                var batch = Array(medias[part.range])
                if let amount = state.payAmount {
                    batch = delivery.album ? [TelegramMediaPaidContent(amount: amount, extendedMedia: batch.map { .full(media: $0) })]
                        : batch.map { TelegramMediaPaidContent(amount: amount, extendedMedia: [.full(media: $0)]) }
                }
                let hidden = Set(part.range.compactMap { spoilers.indices.contains($0) && spoilers[$0] ? $0 - part.range.lowerBound : nil })
                self.chatSession.sendMediasObserved(batch, input: part.caption ? input : ChatTextInputState(),
                    isCollage: delivery.album && state.payAmount == nil, additionalMessage: index == 0 ? additionalMessage : nil,
                    silent: silent, atDate: atDate, isSpoiler: false, spoilerIndices: hidden, effect: effect,
                    leadingText: delivery.leading, submission: submission, part: index + 1)
            }
            self.emoji?.closePopover()
            self.cleanup()
            call.send(event, [.string("sent"), .string("")])
        }

        let messagesCount = medias.count + (additionalMessage != nil ? 1 : 0)
        if messagesCount > 0, let payStars = chatSession.sendPaidMessageStars, chatSession.peer != nil, let starsState = chatSession.starsState {
            let starsPrice = Int(payStars.value * Int64(messagesCount))
            if !chatSession.alwaysPaidMessage {
                paymentConfirmation = (submissionContext, { [weak self] result in
                    guard let self, !self.pendingActions.isClosed, !self.sent else { return }
                    guard self.chatSession.isPaidMessagePriceCurrent(payStars) else { return }
                    if starsState.balance.value >= starsPrice {
                        invoke(result == .thrid)
                    } else {
                        guard submissionAction() else { return }
                        AppActions.perform(.featureShowStarsPurchase, self.context, (self.context.window, .stars, nil, Int64(starsPrice), submissionContext))
                    }
                }, { [weak self] in
                    guard submissionAction() else { return }
                    self?.analyticsMediaJourney?.step(.cancelConfirmation)
                }, { [journey = analyticsMediaJourney] in
                    if submissionAction() { journey?.discard() }
                })
                call.send(event, [.string("confirmPayment"), .record(["messages": .int(messagesCount), "stars": .int(starsPrice)])])
            } else if starsState.balance.value >= starsPrice {
                invoke(nil)
            } else {
                guard submissionAction() else { return }
                AppActions.perform(.featureShowStarsPurchase, context, (context.window, .stars, nil, Int64(starsPrice), submissionContext))
            }
        } else {
            invoke(nil)
        }
    }

    private func beginAgentCaption(resend: @escaping () -> Void) -> Bool {
        if let pending = agentCaption {
            agentCaption = nil
            pending.disposable.dispose()
            pending.glow?.finish()
            return false
        }
        let state = textView.interactions.presentation.textInputState()
        guard !chatSession.hasCustomChatContents,
              !state.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let transformed = PreviewSenderChatHooks.shared.transformAgentCaption(chatSession.context.peerId.toInt64(), chatSession.peerId, state) else {
            return false
        }
        let marked = transformed.marked
        let signal = transformed.signal
        let original = state.inputText
        agentCaptionToken += 1
        let token = agentCaptionToken
        let disposable = MetaDisposable()
        var glow: (any PreviewSenderAgentGlowHost)?
        if let view = loomView, let host = view.layer, let box = view.element(id: "composerBox") {
            let rect = view.rect(of: box)
            if rect.width > 0, rect.height > 0 {
                glow = PreviewSenderChatHooks.shared.makeAgentGlow(host, rect, min(18, rect.height / 2))
                glow?.show()
            }
        }
        agentCaption = (token, disposable, glow)
        disposable.set((signal |> take(1) |> deliverOnMainQueue).start(next: { [weak self] text in
            guard let self, let pending = self.agentCaption, pending.token == token else { return }
            self.agentCaption = nil
            pending.glow?.finish()
            guard self.textView.interactions.presentation.textInputState().inputText == original else { return }
            if text != marked, let updated = PreviewSenderChatHooks.shared.decodeAgentCaption(text, state) {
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
        PreviewSenderChatHooks.shared.verifyChatSendPayment(context.window, title, text, ok, checkbox, pending.context, pending.result, pending.cancelled, pending.dismissed)
    }

    func shakeCaption(selectAll: Bool) {
        if selectAll {
            textView.selectAll()
        }
        captionAnchor.shake()
    }

    func openCaptionLimitPremium(length: Int) {
        guard let guardAction = childGuard else { return }
        childGuard = nil
        guard guardAction() else { return }
        FeatureNavigationAppActions.showPremiumLimitObserved(context, .caption(length), analyticsContext: analyticsContext)
    }

    func boostToUnrestrict() {
        guard let guardAction = childGuard else { return }
        childGuard = nil
        guard guardAction() else { return }
        guard let totalBoostNeed = chatSession.totalBoostNeed, totalBoostNeed > 0 else { return }
        chatSession.boostToUnrestrict(totalBoostNeed: totalBoostNeed)
    }

    func trackStep(_ step: String) {
        switch step {
        case "blocked:preparation":
            analyticsMediaJourney?.retrySubmissionIfBlocked()
            analyticsMediaJourney?.submissionBlocked(.preparation)
        case "blocked:captionLimit":
            analyticsMediaJourney?.retrySubmissionIfBlocked()
            analyticsMediaJourney?.submissionBlocked(.captionLimit)
            childGuard = capturePendingAction()
        case "blocked:slowMode":
            analyticsMediaJourney?.retrySubmissionIfBlocked()
            analyticsMediaJourney?.submissionBlocked(.slowMode)
        case "openConfirmation":
            analyticsMediaJourney?.step(.openConfirmation)
        case "cancelConfirmation":
            analyticsMediaJourney?.step(.cancelConfirmation)
        default:
            break
        }
    }

    func returnKey(event: String, call: LoomCall) {
        guard AttachmentComposer.isFrontmost(hostModal),
              let currentEvent = Platform.current.input.nativeEvent, FastSettings.checkSendingAbility(keyCode: currentEvent.keyCode, modifierFlags: currentEvent.modifierFlags.rawValue, isKeyEvent: currentEvent.type == .keyDown || currentEvent.type == .keyUp),
              isReady, !textView.hasMarkedText else { return }
        call.send(event, [.string(currentEvent.modifierFlags.contains(.command) ? "cmdEnter" : "enter")])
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
            guard let self, !self.cleanedUp, let effect = self.chatSession.contextMessageEffect,
                  String(effect.effect.effectSticker.fileId.id) == id, let origin = effect.fromRect,
                  let view = self.loomView, let provider = self.context as? LoomUIContextProviding,
                  let content = self.context.window.contentView else {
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
            content.addSubview(overlay.view)
            let start = overlay.view.convert(NSPoint(x: origin.midX, y: origin.midY), from: nil)
            let target = view.convert(view.rect(of: anchor), to: overlay.view)
            if !overlay.handle("play", [.double(start.x), .double(start.y), .double(target.minX), .double(target.minY), .double(target.width), .double(target.height), .bool(animation != nil || file.premiumEffect != nil)]) {
                self.removeEffectOverlay()
                call.send(event, [.string(id)])
            }
            self.chatSession.removeContextMessageEffectRect()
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
        chatSession.disposeContextQuery()
        pendingActions.close()
        pasteActions.close()
        pasteDisposable.dispose()
        richTextImportDisposable.dispose()
        attachmentEdits.close()
        editorDisposable.dispose()
        renderCancelDisposable.dispose()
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
            chatSession.restoreChatInputAndEffect(temporaryInputState)
            if closedDueToEmpty && chatSession.effectiveInput.inputText.isEmpty {
                let input = textView.interactions.presentation.textInputState()
                chatSession.setChatEffectiveInput(input)
            }
            for resource in cachedArchiveResources {
                PreviewSenderChatHooks.shared.removeArchiveResource(resource)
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
        chatSession.setContextEffectiveInput(state.textInputState())
        captionControl?.requestCaretReveal()
        recomputeComposerHeight()
        publishStateIfReady()
    }

    private func processEnter(_ event: NSEvent) -> Bool {
        guard FastSettings.checkSendingAbility(keyCode: event.keyCode, modifierFlags: event.modifierFlags.rawValue, isKeyEvent: event.type == .keyDown || event.type == .keyUp) else { return false }
        if !textView.hasMarkedText, isReady {
            let via = event.modifierFlags.contains(.command) ? "cmdEnter" : "enter"
            _ = loomView?.handle("enterPressed", [.string(via)])
        }
        return true
    }

    private func receivePasteURLs(_ signal: Signal<[URL], NoError>, completion: @escaping ([URL]) -> Void) {
        guard !pendingActions.isClosed, !sent else { return }
        let pasteAction = pasteActions.captureToken()
        let chatAction = chatSession.captureDeferredSendAction()
        let subscription = MetaDisposable()
        pasteDisposable.set(subscription)
        guard !pendingActions.isClosed, !sent, pasteAction.isCurrent, chatAction.isAvailable() else { return }
        subscription.set(analyticsContext.preservingPresentation(signal |> deliverOnMainQueue).start(next: { [weak self] urls in
            guard let self, !self.pendingActions.isClosed, !self.sent, pasteAction.take(), chatAction.takeIfCurrent() else { return }
            completion(urls)
        }))
    }

    private func processPaste(_ pasteboard: PlatformPasteboard) -> Bool {
        guard !pendingActions.isClosed, !sent else { return false }
        let result = PreviewSenderChatHooks.shared.canProcessPasteboard(pasteboard, context)
        let pasteRtf: () -> Bool = { [weak self] in
            guard let self, !self.pendingActions.isClosed, !self.sent else { return false }
            if let data = pasteboard.data(forType: PlatformPasteboardType("TelegramTextPboardType")) {
                let decoder = AdaptedPostboxDecoder()
                if let decoded = try? decoder.decode(ChatTextInputState.self, from: data) {
                    let state = decoded.unique(isPremium: self.context.isPremium)
                    self.chatSession.appendContextText(state.textInputState())
                    return true
                }
            }
            if let imported = PreviewSenderChatHooks.shared.pasteboardRichText(pasteboard) {
                self.richTextImportDisposable.paste(imported, chatSession: self.chatSession) { [weak self] paste, insert in
                    guard let self, !self.pendingActions.isClosed, !self.sent else { return }
                    insert(paste.state)
                    if !paste.attachments.isEmpty {
                        self.receivePasteURLs(prepareTextAttachments(paste.attachments), completion: { [weak self] urls in
                            if !urls.isEmpty {
                                self?.insertAdditionUrls(urls, route: .addPaste)
                            } else {
                                self?.analyticsMediaJourney?.blocked(.preparation)
                            }
                        })
                    }
                }
                return true
            }
            return false
        }

        if !result {
            receivePasteURLs(PreviewSenderChatHooks.shared.pasteboardUrls(pasteboard, context), completion: { [weak self] urls in
                if urls.isEmpty {
                    _ = pasteRtf()
                } else {
                    self?.insertAdditionUrls(urls, route: .addPaste)
                }
            })
        } else if pasteRtf() {
            return true
        }
        return !result
    }

    private func observePresentation() {
        presentationDisposables.add(chatSession.observeContextUpdates { [weak self] input, oldInput, changedEffect, animated in
            self?.applyCaption(input, previous: oldInput, changedEffect: changedEffect, animated: animated)
        })
        presentationDisposables.add(chatSession.observeChatRestrictions { [weak self] slowModeChanged, paidStarsChanged, effectiveInputChanged in
            self?.applySendRestrictions(slowModeChanged: slowModeChanged, paidStarsChanged: paidStarsChanged, effectiveInputChanged: effectiveInputChanged)
        })
    }

    private func applyCaption(_ input: ChatTextInputState, previous oldInput: ChatTextInputState, changedEffect: Bool, animated: Bool) {
        if input.inputText != oldInput.inputText || input.attributes != oldInput.attributes || changedEffect {
            pendingActions.invalidate()
        }
        if input != oldInput {
            updateInput(input, animated: animated)
        }
        if changedEffect {
            if chatSession.contextMessageEffect == nil { removeEffectOverlay() }
            publishStateIfReady()
        }
        if input != oldInput {
            captionControl?.requestCaretReveal()
        }
    }

    private func applySendRestrictions(slowModeChanged: Bool, paidStarsChanged: Bool, effectiveInputChanged: Bool) {
        if slowModeChanged {
            if appFile == nil {
                setUrls(_urls)
            }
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
            let current: InputSwapSuggestionsPanel
            let isNew: Bool
            if let existing = textInputSuggestionsView {
                current = existing
                isNew = false
            } else {
                current = InputSwapSuggestionsPanel(inputView: textView, anchorView: captionAnchor, textContent: textView.scrollView.contentView, relativeView: view, window: context.window, context: context, presentation: resolvedTheme, highlightRect: { [weak self] range, whole in
                    self?.textView.highlight(for: range, whole: whole) ?? .zero
                })
                textInputSuggestionsView = current
                isNew = true
            }
            current.apply(files, range: range, animated: animated, isNew: isNew)
        } else if let existing = textInputSuggestionsView {
            existing.close(animated: animated)
            textInputSuggestionsView = nil
        }
    }

    private func updateInput(_ input: ChatTextInputState, animated: Bool) {
        var cleanupSuggestions = true
        if let stringRange = PreviewSenderChatHooks.shared.swapEmojiQueryRange(input) {
            let range = NSRange(string: input.inputText, range: stringRange)
            if !input.isAnimatedEmoji(at: range) {
                let query = String(input.inputText[stringRange])
                let signal = InputSwapSuggestionsPanelItems(query, peerId: chatSession.peerId, context: context) |> deliverOnMainQueue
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
        chatSession.updateContextQuery(state: state, hostView: { [weak self] in
            self?.loomView
        }, anchorView: { [weak self] view in
            guard let self, let loomView = view as? LoomView else { return view }
            self.updateHelperLayout()
            return self.ensureHelperAnchor(in: loomView)
        })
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
        case .clearMessageEffect: chatSession.setContextMessageEffect(nil)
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
        let peer = chatSession.peer
        struct Attachment: Encodable { let id: String, spoiler: Bool }
        let eligible = canHideAttachments && mediaState.urls.count == medias.count ? zip(mediaState.urls, medias).compactMap { url, media -> Attachment? in
            guard sendingState.canHaveSpoiler(media) else { return nil }
            return Attachment(id: attachmentEdits.key(url), spoiler: sendingState.isSpoiler(url, media: media))
        } : []
        let firstVideo = medias.first as? TelegramMediaFile
        let cachedData = chatSession.cachedData as? CachedChannelData
        let rows = rowEntries.map { entry in
            let single = entry.item as? MediaPreviewRowItem
            return PreviewAttachmentRow(id: entry.key, key: entry.key, height: (entry.item as? MediaGroupPreviewRowItem)?.height,
                album: entry.item is MediaGroupPreviewRowItem, canHaveCaption: single?.media.canHaveCaption == true, attachment: single?.facts)
        }

        struct Snapshot: Encodable {
            let ready: Bool, isAppFile: Bool, acceptsMoreMedia: Bool
            let mode: String, isCollage: Bool, captionAbove: Bool
            let payAmount: Int64?, canMedia: Bool, mediaOnlyOptions: Bool
            let urlsCanCollage: Bool, spoilerAttachments: [Attachment]
            let totalCount: Int, mediaCount: Int, firstCanHaveCaption: Bool
            let firstIsVideo: Bool, firstHasVideoCover: Bool, firstIsImage: Bool
            let chatComposer: Bool, hasPeer: Bool, isSecretChat: Bool
            let isChannel: Bool, isUserPeer: Bool, paidMediaAllowed: Bool
            let isPreparing: Bool, canCancelRender: Bool, pendingRenderSend: Bool
            let captionLength: Int, captionDirty: Bool, composerHeight: Double
            let hasEmojiPicker: Bool, peerTitle: String, paidMessageStarsPerItem: Int
            let effectOrigin: Bool, effectId: String, sendMode: String
            let slowModeLocked: Bool, slowModeActive: Bool, isNormalState: Bool
            let isSelfChat: Bool, canScheduleWhenOnline: Bool, historyOrThread: Bool
            let rows: [PreviewAttachmentRow], empty: Bool
        }
        let snapshot = Snapshot(
            ready: isReady, isAppFile: isAppFile, acceptsMoreMedia: !sent && canAcceptAdditionalMedia(), mode: sendingState.mode.rawValue,
            isCollage: sendingState.isCollage, captionAbove: sendingState.captionAbove, payAmount: sendingState.payAmount,
            canMedia: options.contains(.media), mediaOnlyOptions: options == [.media],
            urlsCanCollage: !isAppFile && canCollagesFromUrl(_urls), spoilerAttachments: eligible,
            totalCount: isAppFile ? 1 : _urls.count, mediaCount: isAppFile ? 1 : medias.count,
            firstCanHaveCaption: medias.first?.canHaveCaption == true, firstIsVideo: firstVideo?.isVideo == true,
            firstHasVideoCover: firstVideo?.videoCover != nil, firstIsImage: medias.first is TelegramMediaImage, chatComposer: chatComposer,
            hasPeer: peer != nil, isSecretChat: chatSession.isSecretChat, isChannel: peer?.isChannel == true,
            isUserPeer: peer?.isUser == true, paidMediaAllowed: cachedData?.flags.contains(.paidMediaAllowed) == true,
            isPreparing: !isAppFile && (senderOptionsPending || !isCurrentMedia(mediaState) || medias.contains(where: isPreviewPlaceholder)),
            canCancelRender: renderCancelAction != nil, pendingRenderSend: pendingRenderSend != nil,
            captionLength: textView.string().trimmed.length,
            captionDirty: initialCaptionState != textView.inputTextState.textInputState().withUpdatedRange(0..<0),
            composerHeight: Double(composerHeight), hasEmojiPicker: emoji != nil, peerTitle: peer?.displayTitle ?? "",
            paidMessageStarsPerItem: Int(chatSession.sendPaidMessageStars?.value ?? 0),
            effectOrigin: chatSession.contextMessageEffect?.fromRect != nil,
            effectId: chatSession.contextMessageEffect.map { String($0.effect.effectSticker.fileId.id) } ?? "",
            sendMode: chatSession.sendMode.rawValue, slowModeLocked: chatSession.slowMode?.hasLocked == true,
            slowModeActive: chatSession.slowMode != nil, isNormalState: chatSession.isNormalState, isSelfChat: peer?.id == context.peerId,
            canScheduleWhenOnline: chatSession.canScheduleWhenOnline, historyOrThread: chatSession.isHistoryOrThreadMode, rows: rows,
            empty: closedDueToEmpty
        )
        return (try? LoomValueEncoder.encode(snapshot)) ?? .null
    }
}

public enum AttachmentComposer {
    private static let rowPrefix = "previewSender.row:"
    private static let effectPrefix = "previewSender.effect:"

    static func configuration(_ args: LoomScreenArguments) -> LoomScreenConfiguration? {
        guard let interaction: AnyObject = args.native("interaction"), let chatSession = PreviewSenderChatHooks.shared.makeChatSession(interaction) else { return nil }
        let presentation: TelegramPresentationTheme? = args.native("presentation")
        let caption: Updated_ChatTextInputState? = args.native("caption")
        let session = PreviewSenderSession(urls: args.native("urls") ?? [], appFile: args.native("appFile"), chatSession: chatSession,
            asMedia: args.state["asMedia"]?.isTruthy ?? true, caption: caption?.textInputState(), presentation: presentation,
            analyticsContext: args.native("analyticsContext"), storyAttachment: args.state["storyAttachment"]?.isTruthy == true, chatComposer: args.state["chatComposer"]?.isTruthy == true)
        var config = buildConfig(session: session, openEditorOnAppear: args.state["openEditor"]?.isTruthy == true)
        config.environment = presentation.flatMap { InputDataUIHooks.shared.loomEnvironment($0) }
        return config
    }

    public static func validated(_ preview: LoomScreenModal?, journey: AnalyticsMediaJourney?, validate: @escaping () -> Bool) -> LoomScreenModal? {
        guard let preview, let session = session(for: preview) else { journey?.discard(); return nil }
        if let journey { session.analyticsMediaJourney = journey }
        _ = session.bindSendSourceValidation(validate)
        return preview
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

    public static func isPreviewSenderModal(_ controller: AnyObject) -> Bool {
        (controller as? LoomScreenModal)?.screen.screenId == "media.preview_sender"
    }

    public static func hasPreviewSenderModal(above modal: ModalPresentable?) -> Bool {
        let modals = LoomModals.controllers(in: modal?.modal?.window ?? mainWindow)
        let candidates: ArraySlice<ModalPresentable>
        if let modal, let index = modals.firstIndex(where: { $0 === modal }) {
            candidates = modals[(index + 1)...]
        } else {
            candidates = modals[...]
        }
        return candidates.contains { isPreviewSenderModal($0) }
    }

    private static func session(for controller: AnyObject) -> PreviewSenderSession? {
        (controller as? LoomScreenModal)?.screen.hostObject("attachments")
    }

    public static func draft(_ call: LoomCall) -> ((any LoomAttachmentDraft), (@escaping () -> (Bool, CGFloat), @escaping (TelegramMediaFile) -> Signal<String, NoError>, @escaping () -> Void) -> Void)? {
        guard let session: PreviewSenderSession = call.ownerScreen?.hostObject("attachments") else { return nil }
        return (session, { preferences, path, log in
            guard session.preferences == nil else { return }
            session.preferences = preferences
            session.filePath = path
            session.logImageEdit = log
            session.setupMediaPipeline()
        })
    }

    private static func buildConfig(session: PreviewSenderSession, openEditorOnAppear: Bool) -> LoomScreenConfiguration {
        let libraries = LoomLibraries([LoomTelegramLibraries.app])
        LoomAttachmentCommand.install(libraries, height: { key, width in
            guard let item = session.rowItem(forKey: key) as? MediaPreviewRowItem else { return .null }
            return .double(PreviewSenderChatHooks.shared.mediaContentSize(item.media, width).height)
        }, perform: session.apply)

        let images = session.images

        let media: LoomNativeControlFactory = { element, _ in
            let name = element.style.image
            for prefix in [rowPrefix, "previewSender.photo:", "previewSender.thumb:"] where name.hasPrefix(prefix) {
                return PreviewSenderRowControl(key: String(name.dropFirst(prefix.count)), session: session, thumbnail: prefix == "previewSender.thumb:")
            }
            if name == "previewSender.caption" {
                return session.makeCaptionControl()
            }
            return nil
        }
        let layers: LoomHostedLayerFactory = { [weak session] element in
            guard let session, let effect = session.chatSession.contextMessageEffect,
                  element.style.image == effectPrefix + String(effect.effect.effectSticker.fileId.id) else { return nil }
            return session.sticker(effect.effect.effectSticker._parse(), size: element.frame.size)
        }

        let modal = makeModal(caption: { [weak session] in session?.textView }) { screen, controller in
            _ = screen.hostObject("attachments") { session }
            screen.analyticsContext = session.analyticsContext
            controller.analyticsContext = session.analyticsContext
            controller.onAppear = { [weak session] modal in
                session?.handleAppear(modal: modal)
            }
            session.attach(modal: controller)
        }

        return LoomScreenConfiguration(
            state: openEditorOnAppear ? ["openEditor": .bool(true)] : [:],
            libraries: libraries,
            media: media,
            layers: layers,
            images: images,
            modal: modal,
            onClose: { [weak session] in
                session?.cleanup()
            }
        )
    }

    fileprivate static func isFrontmost(_ modal: LoomScreenModal?) -> Bool {
        guard let modal, let window = modal.window else { return false }
        return LoomModals.controllers(in: window).last === modal
    }

    static func makeModal(
        caption: @escaping () -> InputEditingSession?,
        configure: @escaping (LoomScreenController, LoomScreenModal) -> Void
    ) -> (LoomScreenController, ModalInteractions?, NSSize) -> LoomScreenModal {
        return { screen, interactions, size in
            let controller = LoomScreenModal(screen, modalInteractions: interactions, size: size)
            caption()?.interactions.filterEvent = { [weak controller] _ in
                isFrontmost(controller)
            }
            screen.hostedTextInputResponder = { [weak controller] in
                guard isFrontmost(controller), let editor = caption(), editor.editorWindow != nil else { return nil }
                return editor.responder
            }
            configure(screen, controller)
            return controller
        }
    }
}
