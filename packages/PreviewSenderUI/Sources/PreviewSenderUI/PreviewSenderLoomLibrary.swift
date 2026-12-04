import AlertsUI
import FoundationUtils
import AppAnalytics
import ArchiveUtils
import AvatarEditorUI
import ChatHistoryModel
import ChatUI
import Cocoa
import ColorPalette
import CoreText
import FilePanels
import ImageCanvasUI
import ImageDecodeXPC
import ImageIO
import InAppSettings
import InlineStickerLayer
import InputDataUI
import InputTextView
import InputView
import LocalAnimations
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import MessageUtils
import Postbox
import ShortPeerRow
import Strings
import SwiftSignalKit
import HostedRows
import TGUIKit
import TelegramContext
import DiceCache
import InlineStickers
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils

private struct PreviewSenderSendingState: Hashable {
    enum Mode: Int32 {
        case media = 0
        case file = 1
        case archive = 3

        var name: String {
            switch self {
            case .media: return "media"
            case .file: return "file"
            case .archive: return "archive"
            }
        }
    }

    enum Sort: Int32 {
        case down
        case up

        var name: String {
            switch self {
            case .down: return "down"
            case .up: return "up"
            }
        }
    }

    let mode: Mode
    let isCollage: Bool
    let isSpoiler: Bool
    let sort: Sort
    let payAmount: Int64?
    var spoilerOverrides: [URL: Bool] = [:]

    func isSpoiler(for url: URL) -> Bool {
        spoilerOverrides[url] ?? isSpoiler
    }

    func canHaveSpoiler(_ media: Media) -> Bool {
        mode == .media && payAmount == nil && Sender.canHaveSpoiler(media)
    }

    func spoiler(for url: URL, media: Media, override: Bool? = nil) -> Bool {
        canHaveSpoiler(media) && (override ?? isSpoiler(for: url))
    }

    func withToggledSpoiler(for url: URL) -> PreviewSenderSendingState {
        var updated = self
        updated.spoilerOverrides[url] = !isSpoiler(for: url)
        return updated
    }

    func withUpdatedSpoilerUrls(_ urls: [URL]) -> PreviewSenderSendingState {
        var updated = self
        let urls = Set(urls)
        updated.spoilerOverrides = spoilerOverrides.filter { urls.contains($0.key) }
        return updated
    }

    func withReplacedSpoilerUrl(_ url: URL, with new: URL) -> PreviewSenderSendingState {
        var updated = self
        updated.spoilerOverrides.removeValue(forKey: url)
        updated.spoilerOverrides[new] = spoilerOverrides[url]
        return updated
    }

    var analyticsMode: AnalyticsMediaJourney.Spec.MediaMode {
        switch mode {
        case .media: return .media
        case .file: return .file
        case .archive: return .archive
        }
    }

    var sortValue: Sort {
        mode != .media ? .down : sort
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(mode)
        hasher.combine(isCollage)
        hasher.combine(isSpoiler)
        hasher.combine(spoilerOverrides)
        if let payAmount {
            hasher.combine(payAmount)
        }
    }

    func withUpdatedMode(_ mode: Mode) -> PreviewSenderSendingState {
        .init(mode: mode, isCollage: isCollage, isSpoiler: isSpoiler, sort: sort, payAmount: payAmount, spoilerOverrides: spoilerOverrides)
    }

    func withUpdatedIsCollage(_ isCollage: Bool) -> PreviewSenderSendingState {
        .init(mode: mode, isCollage: isCollage, isSpoiler: isSpoiler, sort: sort, payAmount: payAmount, spoilerOverrides: spoilerOverrides)
    }

    func withUpdatedIsSpoiler(_ isSpoiler: Bool) -> PreviewSenderSendingState {
        .init(mode: mode, isCollage: isCollage, isSpoiler: isSpoiler, sort: sort, payAmount: payAmount)
    }

    func withUpdatedSort(_ sort: Sort) -> PreviewSenderSendingState {
        .init(mode: mode, isCollage: isCollage, isSpoiler: isSpoiler, sort: sort, payAmount: payAmount, spoilerOverrides: spoilerOverrides)
    }

    func withUpdatedPayAmount(_ payAmount: Int64?) -> PreviewSenderSendingState {
        .init(mode: mode, isCollage: isCollage, isSpoiler: isSpoiler, sort: sort, payAmount: payAmount, spoilerOverrides: spoilerOverrides)
    }
}

private final class PreviewSenderContextState: Equatable {
    let inputQueryResult: ChatPresentationInputQueryResult?

    init(inputQueryResult: ChatPresentationInputQueryResult? = nil) {
        self.inputQueryResult = inputQueryResult
    }

    func updatedInputQueryResult(_ f: (ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?) -> PreviewSenderContextState {
        PreviewSenderContextState(inputQueryResult: f(inputQueryResult))
    }

    static func == (lhs: PreviewSenderContextState, rhs: PreviewSenderContextState) -> Bool {
        lhs.inputQueryResult == rhs.inputQueryResult
    }
}

private final class PreviewSenderContextInteraction {
    struct Update: Equatable {
        let value: PreviewSenderContextState
        let animated: Bool
    }

    private let statePromise = ValuePromise(Update(value: PreviewSenderContextState(), animated: false))

    var updates: Signal<Update, NoError> {
        statePromise.get()
    }

    private(set) var state = PreviewSenderContextState()

    func update(animated: Bool = true, _ f: (PreviewSenderContextState) -> PreviewSenderContextState) {
        let oldValue = state
        state = f(state)
        if oldValue != state {
            statePromise.set(.init(value: state, animated: animated))
        }
    }
}

private struct PreviewSenderMediaState: Equatable {
    let urls: [URL]
    let medias: [Media]
    let currentState: PreviewSenderSendingState
    let editedData: [URL: EditedImageData]
    let renderingPreviews: [URL: CGImage]

    init(
        urls: [URL],
        medias: [Media],
        currentState: PreviewSenderSendingState,
        editedData: [URL: EditedImageData],
        renderingPreviews: [URL: CGImage] = [:]
    ) {
        self.urls = urls
        self.medias = medias
        self.currentState = currentState
        self.editedData = editedData
        self.renderingPreviews = renderingPreviews
    }

    func withUpdatedEditedData(_ f: ([URL: EditedImageData]) -> [URL: EditedImageData]) -> PreviewSenderMediaState {
        PreviewSenderMediaState(urls: urls, medias: medias, currentState: currentState, editedData: f(editedData), renderingPreviews: renderingPreviews)
    }

    func withUpdatedRenderingPreviews(_ f: ([URL: CGImage]) -> [URL: CGImage]) -> PreviewSenderMediaState {
        PreviewSenderMediaState(urls: urls, medias: medias, currentState: currentState, editedData: editedData, renderingPreviews: f(renderingPreviews))
    }

    func apply(transition: UpdateTransition<Media>, urls: [URL], state: PreviewSenderSendingState) -> PreviewSenderMediaState {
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
        return PreviewSenderMediaState(urls: urls, medias: medias, currentState: state, editedData: editedData, renderingPreviews: renderingPreviews)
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
        return lhs.urls == rhs.urls && lhs.currentState == rhs.currentState && lhs.editedData == rhs.editedData && lhs.renderingPreviews == rhs.renderingPreviews
    }
}

private enum PreviewSenderPreparedMediaId: Hashable {
    case container(MediaSenderContainer)

    func hash(into hasher: inout Hasher) {
    }
}

private final class PreviewSenderPreparedMedia: Comparable, Identifiable {
    let container: MediaSenderContainer
    let index: Int
    let isCollage: Bool
    private(set) var media: Media?
    let customPreview: String?

    init(container: MediaSenderContainer, index: Int, media: Media?, isCollage: Bool, customPreview: String?) {
        self.container = container
        self.index = index
        self.media = media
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

    func generateMedia(account: Account, isSecretRelated: Bool, isCollage: Bool, customPreview: String?, runQueue: Queue? = resourcesQueue) -> Media {
        let semaphore = DispatchSemaphore(value: 0)
        var generated: Media!

        if let container = container as? ArchiverSenderContainer {
            for url in container.files {
                try? FileManager.default.copyItem(atPath: url.path, toPath: container.path + "/" + url.path.nsstring.lastPathComponent)
            }
        }

        _ = Sender.generateMedia(for: container, account: account, isSecretRelated: isSecretRelated, isCollage: isCollage, customPreview: customPreview, runQueue: runQueue).start(next: { media, _ in
            generated = media
            semaphore.signal()
        })
        semaphore.wait()

        self.media = generated
        return generated
    }

    func prepareFinalMedia(account: Account, isSecretRelated: Bool, isCollage: Bool, customPreview: String?, randomId: Int64) -> Media {
        var generated: Media!
        _ = Sender.generateMedia(for: container, account: account, isSecretRelated: isSecretRelated, isCollage: isCollage, customPreview: customPreview, runQueue: nil, preferredRandomId: randomId).start(next: { media, _ in
            generated = media
        })
        return generated
    }

    func makePlaceholder(resource: TelegramMediaResource) -> (Media, Int64)? {
        if container.isFile || container is ArchiverSenderContainer || container is VoiceSenderContainer || container is VideoMessageSenderContainer {
            return nil
        }
        let url = URL(fileURLWithPath: container.path)
        guard previewPlaceholderExtensions.contains(url.pathExtension.lowercased()) else {
            return nil
        }
        let mimeType = MIMEType(container.path)
        guard mimeType.hasPrefix("image/"), !mimeType.hasPrefix("image/webp"), !mimeType.hasSuffix("gif") else {
            return nil
        }
        guard let source = remoteImageSourceCreateWithURL(url as CFURL, nil), remoteImageSourceGetCount(source) == 1, let properties = remoteImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], let pixelWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, let pixelHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, pixelWidth > 0, pixelHeight > 0 else {
            return nil
        }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        guard orientation >= 1 && orientation <= 8 else {
            return nil
        }
        let dimension = FastSettings.photoDimension
        var size = orientation >= 5 ? CGSize(width: pixelHeight, height: pixelWidth) : CGSize(width: pixelWidth, height: pixelHeight)
        let longest = max(size.width, size.height)
        if longest > dimension {
            size = CGSize(width: max(1, (size.width * dimension / longest).rounded()), height: max(1, (size.height * dimension / longest).rounded()))
        }
        guard size.width / 10 < size.height - 2, size.height >= 42 else {
            return nil
        }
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
private let previewPlaceholderSuccessors = Atomic<[MediaId: MediaId]>(value: [:])

private func schedulePreviewPreparedMedias(_ apply: @escaping () -> Void, attempt: Int = 0) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: {
        if NSEvent.pressedMouseButtons != 0 && attempt < 40 {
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
    guard let image = generateImage(NSMakeSize(8, 8), contextGenerator: { size, ctx in
        ctx.setFillColor(color.cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
    }, opaque: true, scale: 1.0) else {
        return false
    }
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

private struct PreviewSenderMediaPreparation {
    let item: PreviewSenderPreparedMedia
    let placeholder: Media
    let randomId: Int64
    let isCollage: Bool
}

private let previewSenderMediaQueues = (0 ..< min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 2))).map {
    DispatchQueue(label: "PreviewSender.loom.media.\($0)", qos: .userInitiated)
}

private func buildPreviewMedias(containers: [MediaSenderContainer], savedState: [PreviewSenderPreparedMedia]?, isCollage: Bool, previews: [String: String]) -> [PreviewSenderPreparedMedia] {
    var index = 0
    var result: [PreviewSenderPreparedMedia] = []
    for container in containers {
        let found = savedState?.first(where: { $0.stableId == .container(container) })
        result.append(PreviewSenderPreparedMedia(container: container, index: index, media: found?.media, isCollage: isCollage, customPreview: previews[container.path]))
        index += 1
    }
    return result
}

private func generatePreviewMedias(_ items: [PreviewSenderPreparedMedia], account: Account, isSecretRelated: Bool, isCollage: Bool) -> [PreviewSenderPreparedMediaId: Media] {
    let concurrency = previewSenderMediaQueues.count
    if items.count < 2 || concurrency < 2 || items.contains(where: { $0.container is ArchiverSenderContainer }) {
        var result: [PreviewSenderPreparedMediaId: Media] = [:]
        for item in items {
            result[item.stableId] = item.generateMedia(account: account, isSecretRelated: isSecretRelated, isCollage: isCollage, customPreview: item.customPreview)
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
            let media = item.generateMedia(account: account, isSecretRelated: isSecretRelated, isCollage: isCollage, customPreview: item.customPreview, runQueue: nil)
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

private func preparePreviewMedias(left: [PreviewSenderPreparedMedia], right: [PreviewSenderPreparedMedia], isSecretRelated: Bool, isCollage: Bool, account: Account, placeholderResource: TelegramMediaResource?) -> (UpdateTransition<Media>, [PreviewSenderMediaPreparation]) {
    let (removed, insertedItems, updatedItems) = proccessEntriesWithoutReverse(left, right: right) { $0 }
    let leftIds = Set(left.map { $0.stableId })
    var pending: [PreviewSenderPreparedMedia] = []
    var pendingIds = Set<PreviewSenderPreparedMediaId>()
    var placeholders: [PreviewSenderPreparedMediaId: Media] = [:]
    var preparations: [PreviewSenderMediaPreparation] = []
    for (_, item) in insertedItems + updatedItems {
        if pendingIds.insert(item.stableId).inserted {
            if let placeholderResource, !leftIds.contains(item.stableId), let (placeholder, randomId) = item.makePlaceholder(resource: placeholderResource) {
                placeholders[item.stableId] = placeholder
                preparations.append(PreviewSenderMediaPreparation(item: item, placeholder: placeholder, randomId: randomId, isCollage: isCollage))
            } else {
                pending.append(item)
            }
        }
    }
    var generated = generatePreviewMedias(pending, account: account, isSecretRelated: isSecretRelated, isCollage: isCollage)
    for (id, placeholder) in placeholders {
        generated[id] = placeholder
    }
    let inserted = insertedItems.map { ($0.0, generated[$0.1.stableId]!) }
    let updated = updatedItems.map { ($0.0, generated[$0.1.stableId]!) }
    return (UpdateTransition(deleted: removed, inserted: inserted, updated: updated), preparations)
}

private struct PreviewSenderUrlAndState: Equatable {
    let urls: [URL]
    let state: PreviewSenderSendingState
    let previews: [String: String]
}

private struct PreviewSenderRowEntry {
    let id: String
    let key: String
    let item: HostedRowItem
    let isArchive: Bool
}

private final class PreviewSenderImageSource: LoomImageSource {
    weak var session: PreviewSenderSession?
    private let base: LoomImageSource?

    init(session: PreviewSenderSession, base: LoomImageSource?) {
        self.session = session
        self.base = base
    }

    func handles(_ name: String) -> Bool {
        base?.handles(name) ?? false
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        base?.loadImage(name, size: size, scale: scale, update: update)
    }

    func appliesTransforms(_ name: String) -> Bool {
        base?.appliesTransforms(name) ?? false
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        base?.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        base?.inlineMedia(id, size: size, tint: tint)
    }
}

private final class PreviewSenderRowHostView: View {
    weak var session: PreviewSenderSession?
    let clipContainer = View()
    var rowView: HostedRowView?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear
        clipContainer.backgroundColor = .clear
        clipContainer.layer?.masksToBounds = true
        addSubview(clipContainer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setRowView(_ view: HostedRowView) {
        if rowView !== view {
            rowView?.removeFromSuperview()
            rowView = view
            clipContainer.addSubview(view)
        }
        updateClipLayout()
    }

    func updateClipLayout() {
        let topLimit: CGFloat = 44
        let bottomReserve = (session?.composerHeight ?? 40) + 16
        let superHeight = superview?.bounds.height ?? bounds.height
        let bottomLimit = max(topLimit, superHeight - bottomReserve)
        let localTop = max(0, topLimit - frame.minY)
        let localBottom = min(bounds.height, bottomLimit - frame.minY)
        let clipHeight = max(0, localBottom - localTop)
        clipContainer.frame = NSRect(x: 0, y: localTop, width: bounds.width, height: clipHeight)
        if let rowView {
            let target = NSRect(x: 0, y: -localTop, width: bounds.width, height: bounds.height)
            if rowView.frame != target {
                rowView.frame = target
                rowView.needsLayout = true
            }
        }
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        updateClipLayout()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateClipLayout()
    }

    override func layout() {
        super.layout()
        updateClipLayout()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        let local = convert(point, from: superview)
        guard clipContainer.frame.contains(local) else { return nil }
        return super.hitTest(point)
    }
}

private final class PreviewSenderRowControl: LoomNativeControl {
    let key: String
    weak var session: PreviewSenderSession?
    let view: NSView
    private let clipHost: PreviewSenderRowHostView?
    private(set) var rowView: HostedRowView?
    private var appliedItem: HostedRowItem?

    init?(key: String, session: PreviewSenderSession, singlePhoto: Bool = false) {
        self.key = key
        self.session = session
        let item = session.rowItem(forKey: key)
        if singlePhoto {
            let row: HostedRowView
            if let photo = item as? MediaPreviewRowItem {
                row = photo.makeStandaloneView()
            } else if item is MediaGroupPreviewRowItem {
                row = MediaGroupPreviewRowView(frame: .zero)
            } else {
                return nil
            }
            self.rowView = row
            self.view = row
            self.clipHost = nil
        } else {
            let host = PreviewSenderRowHostView(frame: .zero)
            host.session = session
            self.view = host
            self.clipHost = host
        }
        session.registerRowControl(self, forKey: key)
        if let item {
            apply(item: item, animated: false)
        }
    }

    func updateClipLayout() {
        clipHost?.updateClipLayout()
    }

    deinit {
        session?.unregisterRowControl(self, forKey: key)
    }

    func apply(item: HostedRowItem, animated: Bool) {
        appliedItem = item
        let row: HostedRowView
        if let single = item as? MediaPreviewRowItem {
            if let existing = rowView, !(existing is MediaGroupPreviewRowView) {
                row = existing
            } else {
                row = single.makeStandaloneView()
            }
        } else if item is MediaGroupPreviewRowItem {
            row = (rowView as? MediaGroupPreviewRowView) ?? MediaGroupPreviewRowView(frame: .zero)
        } else {
            return
        }
        rowView = row
        clipHost?.setRowView(row)
        row.set(item: item, animated: animated)
        updateClipLayout()
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if let item = session?.rowItem(forKey: key), item !== appliedItem {
            apply(item: item, animated: animated)
        } else {
            updateClipLayout()
        }
    }
}

private final class PreviewSenderCaptionHostView: View {
    weak var session: PreviewSenderSession?
    private weak var textView: UITextView?

    init(session: PreviewSenderSession) {
        self.session = session
        super.init(frame: .zero)
        backgroundColor = .clear
        attachTextView(session.textView)
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func attachTextView(_ textView: UITextView) {
        if textView.superview !== self {
            textView.removeFromSuperview()
            addSubview(textView)
        }
        self.textView = textView
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let loomView = enclosingLoomView() {
            session?.attachLoomView(loomView)
        }
        if let window = window as? Window {
            session?.installWindowHandlers(on: window)
        }
    }

    private func enclosingLoomView() -> LoomView? {
        var current: NSView? = superview
        while let view = current {
            if let loom = view as? LoomView {
                return loom
            }
            current = view.superview
        }
        return nil
    }

    override func layout() {
        super.layout()
        guard let textView else { return }
        let width = max(0, bounds.width)
        session?.captionWidthDidChange(width)
        let (_, textHeight) = inputTextViewSize(textView, width: width)
        let textBoxHeight = min(textHeight, bounds.height)
        let textY = max(0, floor((bounds.height - textBoxHeight) / 2))
        let target = NSRect(x: 0, y: textY, width: width, height: textBoxHeight)
        textView.frame = target
        textView.updateLayout(size: target.size, textHeight: textHeight, transition: .immediate)
        session?.updateHelperLayout()
    }
}

private final class PreviewSenderCaptionControl: LoomNativeControl {
    let hostView: PreviewSenderCaptionHostView
    var view: NSView { hostView }

    init(session: PreviewSenderSession) {
        self.hostView = PreviewSenderCaptionHostView(session: session)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        hostView.needsLayout = true
    }
}

private final class PreviewSenderEffectHostView: View {
    private var effectView: InputMessageEffectView?
    private var appliedFileId: Int64?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func update(effect: ChatInterfaceMessageEffect?, context: any AccountContextProtocol, interactions: ChatInteraction, animated: Bool) {
        guard let effect else {
            if let view = effectView {
                performSubviewRemoval(view, animated: animated)
                effectView = nil
                appliedFileId = nil
            }
            return
        }
        let fileId = effect.effect.effectSticker.fileId.id
        guard appliedFileId != fileId else { return }
        appliedFileId = fileId
        if let view = effectView {
            performSubviewRemoval(view, animated: animated)
        }
        let current = InputMessageEffectView(account: context.account, file: effect.effect.effectSticker._parse(), size: NSMakeSize(16, 16))
        current.userInteractionEnabled = false
        current.frame = NSRect(x: 0, y: 0, width: 16, height: 16)
        effectView = current
        addSubview(current)

        if let fromRect = effect.fromRect {
            let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: effect.effect.effectSticker._parse(), emoji: ""), size: current.frame.size)
            let toRect = current.convert(current.frame.size.bounds, to: nil)
            let from = fromRect.origin.offsetBy(dx: fromRect.width / 2, dy: fromRect.height / 2)
            let to = toRect.origin.offsetBy(dx: toRect.width / 2, dy: toRect.height / 2)

            current.isHidden = true
            parabollicReactionAnimation(layer, fromPoint: from, toPoint: to, window: context.window, completion: { [weak current] _ in
                DispatchQueue.main.async {
                    guard let current else { return }
                    NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
                    current.isHidden = false
                }
            })

            DispatchQueue.main.async {
                interactions.update {
                    $0.updatedInterfaceState {
                        $0.withRemovedEffectRect()
                    }
                }
            }

            let messageEffect = effect.effect
            let file = messageEffect.effectSticker._parse()
            let animationSize = NSMakeSize(200, 200)
            let signal: Signal<(LottieAnimation, String)?, NoError>
            if let animation = messageEffect.effectAnimation?._parse() {
                signal = context.account.postbox.mediaBox.resourceData(animation.resource) |> filter { $0.complete } |> take(1) |> map { data in
                    if data.complete, let data = data.read() {
                        return (LottieAnimation(compressed: data, key: .init(key: .bundle("_prem_effect_\(animation.fileId.id)"), size: animationSize, backingScale: Int(System.backingScale), mirror: false), cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd), animation.stickerText ?? "")
                    }
                    return nil
                }
            } else if let premium = file.premiumEffect {
                signal = context.account.postbox.mediaBox.resourceData(premium.resource) |> filter { $0.complete } |> take(1) |> map { data in
                    if data.complete, let data = data.read() {
                        return (LottieAnimation(compressed: data, key: .init(key: .bundle("_prem_effect_\(file.fileId.id)"), size: animationSize, backingScale: Int(System.backingScale), mirror: false), cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd), file.stickerText ?? "")
                    }
                    return nil
                }
            } else {
                signal = .single(nil)
            }
            _ = (signal |> deliverOnMainQueue).startStandalone(next: { value in
                if let animation = value?.0 {
                    let player = LottiePlayerView(frame: NSMakeRect(toRect.minX - animationSize.width / 2 - 50, toRect.minY - animationSize.height / 2 + 30, animationSize.width, animationSize.height))
                    animation.triggerOn = (LottiePlayerTriggerFrame.last, { [weak player] in
                        player?.removeFromSuperview()
                    }, {})
                    player.set(animation)
                    context.window.contentView?.addSubview(player)
                }
            })
        }
    }
}

private final class PreviewSenderEffectControl: LoomNativeControl {
    weak var session: PreviewSenderSession?
    let hostView = PreviewSenderEffectHostView(frame: NSMakeRect(0, 0, 16, 16))
    var view: NSView { hostView }

    init(session: PreviewSenderSession) {
        self.session = session
        session.registerEffectControl(self)
        refresh(animated: false)
    }

    deinit {
        session?.unregisterEffectControl(self)
    }

    func refresh(animated: Bool) {
        guard let session else { return }
        hostView.update(effect: session.currentMessageEffect, context: session.context, interactions: session.contextChatInteraction, animated: animated)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        refresh(animated: animated)
    }
}

private final class PreviewSenderDropCaption: Control {
    private static let document = Document(
        state: [StateSlot(name: "spans", initial: .list([]))],
        exprs: [Expr(code: [.slot(0)])],
        nodes: [Node(kind: .text, props: [
            Prop(.spans, .expr(0)),
            Prop(.paddingH, .constant(.int(2))),
            Prop(.paddingV, .constant(.int(3))),
            Prop(.accessibilityRole, .constant(.string("none")))
        ])]
    )

    private let registry: LoomHostText
    private let textView: LoomView
    private var spokenText: String?

    override init() {
        let registry = LoomHostText(limit: 1)
        self.registry = registry
        textView = LoomView(document: Self.document, context: Self.context(), trust: .app,
                            startsSources: false, rendersInitially: false, hostTextRegistry: registry)
        super.init(frame: .zero)
        backgroundColor = .clear
        layer?.masksToBounds = false
        textView.backgroundToken = "clear"
        textView.acceptsFocus = false
        addSubview(textView)
    }

    required init(frame: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func context() -> LoomUIContext {
        var loomTheme = presentation.colors.isDark ? LoomTheme.dark : .light
        let filter = presentation.contentFilter
        if !filter.isIdentity {
            loomTheme.hostTextContentFilter = .init(id: filter, applyBGRA: filter.applyBGRA)
        }
        return LoomUIContext(theme: loomTheme, localize: { $0 })
    }

    func update(_ text: NSAttributedString, centeredIn bounds: CGRect, maxWidth: CGFloat) {
        guard let layout = TextSystem.shapeAttributedText(text, maxWidth: maxWidth, alignment: .center, lineLimit: 2, truncation: .middle) else {
            spokenText = nil
            frame = .zero
            textView.frame = .zero
            registry.unregister("title")
            textView.publish("spans", .list([]))
            textView.updateNow()
            return
        }
        let spoken = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(text))
        spokenText = spoken.isEmpty ? nil : spoken
        let origin = CGPoint(x: round((bounds.width - layout.size.width) / 2), y: round((bounds.height - layout.size.height) / 2))
        frame = CGRect(origin: origin, size: layout.size)
        textView.frame = self.bounds.insetBy(dx: -2, dy: -3)
        let generation = registry.register("title", layout.withFixedColors())
        textView.update(theme: Self.context())
        textView.publish("spans", .list([.record(["text": .string(text.string), "host": .string("title"), "gen": .int(Int(generation))])]))
        textView.updateNow()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !isAccessibilityDecorative && !TGUIKitAccessibility.isVisuallyHidden(self) && spokenText != nil
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityLabel() -> String? { nil }

    override func accessibilityValue() -> Any? { spokenText }
}

private final class PreviewSenderDropCardView: Control {
    private let caption = PreviewSenderDropCaption()
    private let title: String
    let sequenceNumber: Int
    let handler: () -> Void

    init(title: String, sequenceNumber: Int, handler: @escaping () -> Void) {
        self.title = title
        self.sequenceNumber = sequenceNumber
        self.handler = handler
        super.init(frame: .zero)
        addSubview(caption)
        layer?.cornerRadius = 18
        layer?.borderWidth = 2.0
        layer?.backgroundColor = presentation.colors.background.cgColor
        layer?.borderColor = presentation.colors.border.cgColor
        backgroundColor = presentation.colors.background
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseInside() -> Bool {
        guard let window else { return false }
        return NSPointInRect(convert(window.mouseLocationOutsideOfEventStream, from: nil), bounds)
    }

    override func layout() {
        super.layout()
        let text = NSMutableAttributedString()
        _ = text.append(string: title, color: presentation.colors.grayText, font: .normal(.huge))
        _ = text.append(string: "\n")
        caption.update(text, centeredIn: bounds, maxWidth: max(0, frame.width - 20))
    }
}

private final class PreviewSenderDropView: View {
    weak var session: PreviewSenderSession?
    private let container = Control()

    init(session: PreviewSenderSession) {
        self.session = session
        super.init(frame: .zero)
        backgroundColor = .clear
        container.backgroundColor = .clear
        registerForDraggedTypes([.string, .tiff, .kUrl, .kFilenames])
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        unregisterDraggedTypes()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    private func updateHighlight() {
        for case let card as PreviewSenderDropCardView in container.subviews {
            card.layer?.borderColor = (card.mouseInside() ? presentation.colors.accent : presentation.colors.border).cgColor
            card.layer?.animateBorder()
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let item = session?.dragDropItem(for: sender.draggingPasteboard), !sender.draggingSourceOperationMask.isEmpty else {
            return .copy
        }
        container.frame = bounds
        let sequenceNumber = sender.draggingSequenceNumber
        if container.superview == nil || (container.subviews.first as? PreviewSenderDropCardView)?.sequenceNumber != sequenceNumber {
            container.removeAllSubviews()
            let card = PreviewSenderDropCardView(title: item.title, sequenceNumber: sequenceNumber, handler: item.handler)
            card.frame = NSRect(x: 8, y: 8, width: max(0, bounds.width - 16), height: max(0, bounds.height - 16))
            container.addSubview(card)
        }
        if container.superview == nil {
            addSubview(container)
        }
        container.layer?.removeAllAnimations()
        container.layer?.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
        updateHighlight()
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateHighlight()
        return .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard !sender.draggingSourceOperationMask.isEmpty, container.superview != nil,
              let card = container.subviews.first as? PreviewSenderDropCardView,
              card.sequenceNumber == sender.draggingSequenceNumber, card.mouseInside() else {
            return false
        }
        card.handler()
        return true
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        container.layer?.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { [weak self] completed in
            if completed {
                self?.container.removeFromSuperview()
            }
        })
    }

    override func draggingEnded(_ sender: NSDraggingInfo?) {
        draggingExited(sender)
    }
}

private final class PreviewSenderDropControl: LoomNativeControl {
    let hostView: PreviewSenderDropView
    var view: NSView { hostView }

    init(session: PreviewSenderSession) {
        self.hostView = PreviewSenderDropView(session: session)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }
}

private final class PreviewSenderSession: NSObject {
    let context: any AccountContextProtocol
    let chatInteraction: ChatInteraction
    let contextChatInteraction: ChatInteraction
    let resolvedTheme: TelegramPresentationTheme
    let analyticsContext: AnalyticsContext
    let appFile: TelegramMediaFile?
    let asMedia: Bool
    let attributedString: NSAttributedString?
    let emojies: PreviewSenderEmojies?
    var emoji: ViewController? { emojies?.controller }
    let textView: UITextView
    let inputContextHelper: InputContextHelper
    let inputInteraction = PreviewSenderContextInteraction()

    private var mediaJourney: AnalyticsMediaJourney?
    private var sendSourceValidation: (() -> Bool)?
    private let pendingActions = PreviewSenderPendingActions()
    private let pasteActions = PreviewSenderPendingActions()
    private let attachmentEdits = PreviewSenderAttachmentEdits()

    private let disposable = MetaDisposable()
    private let presentationDisposables = DisposableSet()
    private let pasteDisposable = MetaDisposable()
    private let richTextImportDisposable = ChatDocumentPasteCoordinator()
    private let inputSwapDisposable = MetaDisposable()
    let storyAttachment: Bool
    private let chatComposer: Bool
    private let editorDisposable = MetaDisposable()
    private let renderCancelDisposable = MetaDisposable()
    private let senderOptionsDisposable = MetaDisposable()
    private let archiverStatusesDisposable = MetaDisposable()
    private var contextQueryState: (ChatPresentationInputQuery?, Disposable)?

    private var temporaryInputState: ChatTextInputState?
    private var initialCaptionState = ChatTextInputState()
    private var textInputSuggestionsView: InputSwapSuggestionsPanel?

    private var _urls: [URL]
    private var previews: [String: String] = [:]
    private var sendingState: PreviewSenderSendingState = .init(mode: .file, isCollage: FastSettings.isNeedCollage, isSpoiler: false, sort: .down, payAmount: nil)
    private var senderOptionsCache: (key: [String], value: [PreviewOptions])?
    private var senderOptionsPending = false
    private var lockInteractiveChanges = false
    private var editedVideos: [URL: EditedVideoData] = [:]
    private var archiveStatuses: [ArchiveSource: ArchiveStatus] = [:]
    private var cachedArchiveResources: [LocalFileArchiveMediaResource] = []
    private var isRenderingEdit = false
    private var renderCancelAction: (() -> Void)?
    private var pendingRenderSend: (() -> Void)?
    private var agentCaptionBypass = false
    private var agentCaption: (token: Int, disposable: MetaDisposable, glow: ChatAgentGlow?)?
    private var agentCaptionToken = 0
    private var childGuard: (() -> Bool)?
    private var sent = false
    private var closedDueToEmpty = false
    private var cleanedUp = false
    private var appearedOnce = false
    private var focusedOnce = false
    private var isReady = false
    private var scrollAfterTransition = false
    private var removeTransitionAnimation = false
    private var captionWidth: CGFloat = 202
    private(set) var composerHeight: CGFloat = 40
    private var rowEntries: [PreviewSenderRowEntry] = []
    private var reorderRowUrls: [URL] = []
    private var rowItemsByKey: [String: HostedRowItem] = [:]
    private var rowControls: [String: WeakBox<PreviewSenderRowControl>] = [:]
    private weak var effectControl: PreviewSenderEffectControl?
    private weak var loomView: LoomView?
    private weak var registeredWindow: Window?
    private weak var hostModal: LoomModalController?
    private var popoverAnchor: Control?
    private var helperAnchor: View?

    private let urlsAndStateValue = ValuePromise<PreviewSenderUrlAndState>(ignoreRepeated: true)
    private let statePromise = ValuePromise<PreviewSenderMediaState>(ignoreRepeated: true)
    private let stateValue = Atomic<PreviewSenderMediaState>(value: PreviewSenderMediaState(urls: [], medias: [], currentState: .init(mode: .media, isCollage: true, isSpoiler: false, sort: .down, payAmount: nil), editedData: [:]))
    private let placeholderSuccessorIds = Atomic<[MediaId: MediaId]>(value: [:])
    private let mediaPreparationQueues: [OperationQueue] = previewSenderMediaQueues.map { worker in
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        queue.underlyingQueue = worker
        return queue
    }

    private var stateUpdate: ((Value) -> Void)?

    private var currentPreviewState: PreviewSenderMediaState? {
        let preview = stateValue.with { $0 }
        guard preview.urls == _urls, preview.currentState == sendingState else { return nil }
        let mediaCount = preview.currentState.mode == .archive ? 1 : preview.urls.count
        guard !preview.urls.isEmpty, preview.medias.count == mediaCount else { return nil }
        return preview
    }

    private var isSecretChat: Bool {
        chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat || chatInteraction.presentation.peer?.isSecretChat == true
    }

    private func canSendAsSpoiler(_ preview: PreviewSenderMediaState) -> Bool {
        !isRenderingEdit && !senderOptionsPending && !isSecretChat && preview.medias.contains(where: preview.currentState.canHaveSpoiler)
    }

    private var allMediaHaveSpoilers: Bool {
        let preview = stateValue.with { $0 }
        guard preview.urls == _urls, preview.medias.count == preview.urls.count else { return false }
        let eligibleUrls = preview.medias.enumerated().filter { sendingState.canHaveSpoiler($0.element) }.map { preview.urls[$0.offset] }
        return !eligibleUrls.isEmpty && eligibleUrls.allSatisfy { sendingState.isSpoiler(for: $0) }
    }

    private final class WeakBox<T: AnyObject> {
        weak var value: T?
        init(_ value: T) { self.value = value }
    }

    var currentMessageEffect: ChatInterfaceMessageEffect? {
        contextChatInteraction.presentation.interfaceState.messageEffect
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
        chatInteraction: ChatInteraction,
        asMedia: Bool,
        attributedString: NSAttributedString?,
        presentation: TelegramPresentationTheme?,
        analyticsContext: AnalyticsContext?,
        storyAttachment: Bool = false,
        chatComposer: Bool = false
    ) {
        let resolvedAnalytics = chatInteraction.captureAnalyticsContext(inherited: analyticsContext ?? chatInteraction.captureAnalyticsContext())
        let analyticsPresentation = resolvedAnalytics.beginPresentation()
        defer { analyticsPresentation.end() }

        let context = chatInteraction.interactionContext
        self.context = context
        self.chatInteraction = chatInteraction
        self.resolvedTheme = presentation ?? theme
        self.analyticsContext = resolvedAnalytics
        self.storyAttachment = storyAttachment
        self.chatComposer = chatComposer
        self.appFile = appFile
        self.asMedia = appFile != nil ? true : asMedia
        self.attributedString = appFile != nil ? nil : attributedString
        if appFile != nil {
            self._urls = []
        } else {
            self._urls = urls.filter { FileManager.default.fileExists(atPath: $0.path) }.uniqueElements
        }
        self.emojies = AppActions.perform(.previewSenderMakeEmojies, context, presentation ?? theme) ?? nil
        self.contextChatInteraction = ChatInteraction(chatLocation: chatInteraction.chatLocation, context: context)
        self.inputContextHelper = InputContextHelper(chatInteraction: self.contextChatInteraction)
        self.textView = UITextView(frame: NSMakeRect(0, 0, 202, 34))
        super.init()

        self.contextChatInteraction.inheritedAnalyticsContext = resolvedAnalytics
        self.emoji?.analyticsContext = resolvedAnalytics
        configureTextView()
        configureContextInteraction()
        observePresentation()
        self.attachmentEdits.update(self._urls)
        setupMediaPipeline()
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
        archiverStatusesDisposable.dispose()
        inputSwapDisposable.dispose()
        contextQueryState?.1.dispose()
        mediaPreparationQueues.forEach { $0.cancelAllOperations() }
        if !sent {
            for url in editedVideos.keys {
                PendingVideoRenders.shared.cancel(path: url.path)
            }
        }
        let placeholderIds = Array(placeholderSuccessorIds.with { $0 }.keys)
        _ = previewPlaceholderSuccessors.modify { current in
            var current = current
            for id in placeholderIds {
                current.removeValue(forKey: id)
            }
            return current
        }
    }

    func attach(modal: LoomModalController) {
        self.hostModal = modal
    }

    func handleAppear(modal: LoomModalController) {
        if !appearedOnce {
            appearedOnce = true
            closeAllPopovers(for: mainWindow)
            analyticsMediaJourney?.previewShown()
        }
        if let view = modal.screen.loomView {
            attachLoomView(view)
        }
        if !focusedOnce, let window = modal.window ?? textView.window {
            focusedOnce = true
            _ = window.makeFirstResponder(textView.inputView)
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

    func rowItem(forKey key: String) -> HostedRowItem? {
        rowItemsByKey[key]
    }

    func registerEffectControl(_ control: PreviewSenderEffectControl) {
        effectControl = control
    }

    func unregisterEffectControl(_ control: PreviewSenderEffectControl) {
        if effectControl === control {
            effectControl = nil
        }
    }

    private func updateRowClipRects() {
        for box in rowControls.values {
            box.value?.updateClipLayout()
        }
    }

    func captionWidthDidChange(_ width: CGFloat) {
        guard width > 0, abs(width - captionWidth) > 0.5 else { return }
        captionWidth = width
        recomputeComposerHeight()
    }

    private func recomputeComposerHeight() {
        let (textSize, _) = inputTextViewSize(textView, width: captionWidth)
        let next = max(40, min(180, textSize.height))
        if abs(next - composerHeight) > 0.5 {
            composerHeight = next
            updateRowClipRects()
            publishState()
        }
    }

    func updateHelperLayout() {
        if let view = loomView, let box = view.element(id: "composerBox") {
            let anchor = ensureHelperAnchor(in: view)
            anchor.frame = view.rect(of: box)
        }
        textInputSuggestionsView?.updateRect(transition: .immediate)
    }

    private func ensureHelperAnchor(in view: LoomView) -> View {
        if let helperAnchor, helperAnchor.superview === view {
            return helperAnchor
        }
        helperAnchor?.removeFromSuperview()
        let anchor = View(frame: .zero)
        anchor.backgroundColor = .clear
        anchor.userInteractionEnabled = false
        anchor.isEventLess = true
        view.addSubview(anchor)
        helperAnchor = anchor
        return anchor
    }

    private func ensurePopoverAnchor(in view: LoomView, elementId: String) -> Control? {
        guard let element = view.element(id: elementId) else { return nil }
        let control: Control
        if let existing = popoverAnchor, existing.superview === view {
            control = existing
        } else {
            popoverAnchor?.removeFromSuperview()
            let created = Control(frame: .zero)
            created.userInteractionEnabled = false
            view.addSubview(created)
            popoverAnchor = created
            control = created
        }
        control.frame = view.rect(of: element)
        return control
    }

    private func configureTextView() {
        let myPeerColor = chatInteraction.interactionContext.myPeer?.namePeerColor
        let colors: PeerNameColors.Colors
        if let myPeerColor {
            colors = chatInteraction.interactionContext.peerNameColors.get(myPeerColor)
        } else {
            colors = .init(main: resolvedTheme.colors.accent)
        }
        textView.inputTheme = resolvedTheme.inputTheme.withUpdatedQuote(colors).withUpdatedPlaceholderColor(resolvedTheme.colors.darkGrayText)
        textView.interactions.max_height = 180
        textView.interactions.min_height = 40
        textView.context = context
        textView.isSecretChat = chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat || chatInteraction.presentation.peer?.isSecretChat == true
        textView.analyticsContextProvider = { [weak self] in
            guard let self else { return Analytics.shared.unresolvedContext() }
            return self.chatInteraction.captureAnalyticsContext(inherited: self.analyticsContext)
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

        if let attributedString {
            textView.set(.init(attributedText: stateAttributedStringForText(attributedString), selectionRange: attributedString.length ..< attributedString.length))
        } else {
            let input = chatInteraction.presentation.interfaceState.inputState
            let messageEffect = chatInteraction.presentation.interfaceState.messageEffect
            temporaryInputState = input
            contextChatInteraction.update {
                $0.updatedInterfaceState {
                    $0.withUpdatedMessageEffect(messageEffect)
                }
            }
            textView.set(input)
            chatInteraction.update {
                $0.updatedInterfaceState {
                    $0.withUpdatedInputState(ChatTextInputState()).withUpdatedMessageEffect(nil)
                }
            }
        }
        initialCaptionState = textView.inputTextState.textInputState().withUpdatedRange(0..<0)
        textView.placeholder = L.previewSender.commentPlaceholder
        recomputeComposerHeight()
    }

    private func configureContextInteraction() {
        contextChatInteraction.movePeerToInput = { [weak self] peer in
            guard let self else { return }
            let textInputState = self.textView.inputTextState.textInputState()
            self.contextChatInteraction.update { $0.withUpdatedEffectiveInputState(textInputState) }
            if let (range, _, _) = textInputStateContextQueryRangeAndType(textInputState, includeContext: false) {
                let inputText = textInputState.inputText
                let name = peer.addressName ?? peer.compactDisplayTitle
                let distance = inputText.distance(from: range.lowerBound, to: range.upperBound)
                let replacementText = name + " "
                let atLength = peer.addressName != nil ? 0 : 1
                let appended = self.contextChatInteraction.appendText(replacementText, selectedRange: textInputState.selectionRange.lowerBound - distance - atLength ..< textInputState.selectionRange.upperBound)
                if peer.addressName == nil {
                    let state = self.contextChatInteraction.presentation.effectiveInput
                    var attributes = state.attributes
                    attributes.append(.uid(appended.lowerBound ..< appended.upperBound - 1, peer.id.id._internalGetInt64Value()))
                    let updatedState = ChatTextInputState(inputText: state.inputText, selectionRange: state.selectionRange, attributes: attributes)
                    self.contextChatInteraction.update { $0.withUpdatedEffectiveInputState(updatedState) }
                }
            }
        }

        guard let emojies else { return }
        emojies.update(chatInteraction.peerId, { [weak self] emoji, _ in
            _ = self?.contextChatInteraction.appendText(.initialize(string: emoji))
            if let window = self?.textView.window ?? self?.hostModal?.window {
                _ = window.makeFirstResponder(self?.textView.inputView)
            }
        }, { [weak self] sticker, _, _, _, _ in
            let text = (sticker.file._parse().customEmojiText ?? sticker.file._parse().stickerText ?? clown).fixed
            _ = self?.contextChatInteraction.appendText(.makeAnimated(sticker.file._parse(), text: text))
            if let window = self?.textView.window ?? self?.hostModal?.window {
                _ = window.makeFirstResponder(self?.textView.inputView)
            }
        }, contextChatInteraction)
    }

    func installWindowHandlers(on window: Window) {
        guard registeredWindow !== window else { return }
        registeredWindow?.removeAllHandlers(for: self)
        registeredWindow = window

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self else { return .rejected }
            let state = self.stateValue.with { $0.currentState }
            let medias = self.stateValue.with { $0.medias }
            if state.mode == .media, medias.count == 1, let media = medias.first, media is TelegramMediaImage || canEditPreviewVideo(media), let url = self._urls.first {
                self.runEditor(url, paint: false)
            }
            return .invoked
        }, with: self, for: .E, priority: .high, modifierFlags: [.command])

        window.set(handler: { _ -> KeyHandlerResult in
            .invokeNext
        }, with: self, for: .LeftArrow, priority: .modal)

        window.set(handler: { _ -> KeyHandlerResult in
            .invokeNext
        }, with: self, for: .RightArrow, priority: .modal)

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.inputInteraction.state.inputQueryResult != nil ? .rejected : .invokeNext
        }, with: self, for: .UpArrow, priority: .modal)

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.inputInteraction.state.inputQueryResult != nil ? .rejected : .invokeNext
        }, with: self, for: .DownArrow, priority: .modal)

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self else { return .invoked }
            if window.firstResponder !== self.textView.inputView {
                _ = window.makeFirstResponder(self.textView.inputView)
            }
            return .invoked
        }, with: self, for: .Tab, priority: .modal)

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.textView.inputApplyTransform(.attribute(TextInputAttributes.bold))
            return .invoked
        }, with: self, for: .B, priority: .modal, modifierFlags: [.command])

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.textView.inputApplyTransform(.attribute(TextInputAttributes.underline))
            return .invoked
        }, with: self, for: .U, priority: .modal, modifierFlags: [.shift, .command])

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.textView.inputApplyTransform(.attribute(TextInputAttributes.spoiler))
            return .invoked
        }, with: self, for: .P, priority: .modal, modifierFlags: [.shift, .command])

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.textView.inputApplyTransform(.attribute(TextInputAttributes.strikethrough))
            return .invoked
        }, with: self, for: .X, priority: .modal, modifierFlags: [.shift, .command])

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.textView.inputApplyTransform(.url)
            return .invoked
        }, with: self, for: .U, priority: .modal, modifierFlags: [.command])

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.textView.inputApplyTransform(.attribute(TextInputAttributes.italic))
            return .invoked
        }, with: self, for: .I, priority: .modal, modifierFlags: [.command])

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.textView.inputApplyTransform(.attribute(TextInputAttributes.quote))
            return .invoked
        }, with: self, for: .I, priority: .high, modifierFlags: [.shift, .command])

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.textView.inputApplyTransform(.attribute(TextInputAttributes.monospace))
            return .invoked
        }, with: self, for: .K, priority: .modal, modifierFlags: [.command, .shift])

        window.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            guard let self else { return .rejected }
            for box in self.rowControls.values {
                if let groupView = box.value?.rowView as? MediaGroupPreviewRowView, groupView.draggingIndex != nil {
                    groupView.mouseUp(with: event)
                    return .invoked
                }
            }
            return .rejected
        }, with: self, for: .leftMouseUp, priority: .high)

        window.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            guard let self else { return .rejected }
            let location = event.locationInWindow
            for entry in self.rowEntries {
                if let rowView = self.rowControls[entry.key]?.value?.rowView {
                    let point = rowView.convert(location, from: nil)
                    if rowView.bounds.contains(point) {
                        rowView.pressureChange(with: event)
                        return .invoked
                    }
                }
            }
            if let firstKey = self.rowEntries.first?.key, let rowView = self.rowControls[firstKey]?.value?.rowView {
                rowView.pressureChange(with: event)
            }
            return .invoked
        }, with: self, for: .pressure, priority: .high)

        window.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
            guard let self else { return .rejected }
            for box in self.rowControls.values {
                box.value?.rowView?.updateMouse(animated: true)
            }
            return .invokeNext
        }, with: self, for: .mouseMoved, priority: .high)
    }

    private func setupMediaPipeline() {
        let actionsDisposable = DisposableSet()
        disposable.set(actionsDisposable)

        if let appFile {
            let item = MediaPreviewRowItem(NSMakeSize(320, 300), media: appFile, context: context, theme: resolvedTheme, isSpoiler: false, payAmount: nil, maxSingleHeight: maxSingleTableHeight())
            let entry = PreviewSenderRowEntry(id: "appFile", key: "appFile", item: item, isArchive: false)
            rowEntries = [entry]
            rowItemsByKey = [entry.key: item]
            sendingState = .init(mode: .file, isCollage: false, isSpoiler: false, sort: .down, payAmount: nil)
            textView.placeholder = currentPlaceholderText()
            isReady = true
            return
        }

        let archiveRandomId = arc4random()
        let isSecretRelated = chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat
        let previousMedias = Atomic<[PreviewSenderPreparedMedia]>(value: [])
        let savedStateMedias = Atomic<[PreviewSenderSendingState: [PreviewSenderPreparedMedia]]>(value: [:])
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
                return PreviewSenderMediaState(urls: state.urls, medias: medias, currentState: state.currentState, editedData: state.editedData, renderingPreviews: state.renderingPreviews)
            }
        }

        let startPreparations: ([PreviewSenderMediaPreparation]) -> Void = { [weak self] preparations in
            guard let self else { return }
            for (index, preparation) in preparations.enumerated() {
                if let placeholderId = preparation.placeholder.id {
                    _ = self.placeholderSuccessorIds.modify { current in
                        var current = current
                        current[placeholderId] = MediaId(namespace: Namespaces.Media.LocalImage, id: preparation.randomId)
                        return current
                    }
                    _ = previewPlaceholderSuccessors.modify { current in
                        var current = current
                        current[placeholderId] = MediaId(namespace: Namespaces.Media.LocalImage, id: preparation.randomId)
                        return current
                    }
                }
                self.mediaPreparationQueues[index % self.mediaPreparationQueues.count].addOperation { [weak self] in
                    guard let self else { return }
                    let isDisplayed = self.stateValue.with { state in
                        state.medias.contains(where: { $0 === preparation.placeholder })
                    }
                    if isDisplayed {
                        let media = preparation.item.prepareFinalMedia(account: self.context.account, isSecretRelated: isSecretRelated, isCollage: preparation.isCollage, customPreview: preparation.item.customPreview, randomId: preparation.randomId)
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
        let urlsTransition: Signal<(UpdateTransition<Media>, [URL], PreviewSenderSendingState, [PreviewSenderPreparedMedia], [PreviewSenderMediaPreparation]), NoError> = urlSignal |> map { urlsAndState -> ([PreviewSenderPreparedMedia], [URL], PreviewSenderSendingState) in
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
                let dir = NSTemporaryDirectory() + "tg_temp_archive_\(archiveRandomId)"
                try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: nil)
                containers.append(ArchiverSenderContainer(path: dir, files: urls))
            }
            return (buildPreviewMedias(containers: containers, savedState: savedStateMedias.with { $0[state.withUpdatedIsSpoiler(false)] }, isCollage: state.isCollage, previews: urlsAndState.previews), urls, state)
        } |> map { [weak self] previews, urls, state in
            guard let self else {
                return (UpdateTransition(deleted: [], inserted: [], updated: []), urls, state, previews, [])
            }
            let (transition, preparations) = preparePreviewMedias(left: previousMedias.swap(previews), right: previews, isSecretRelated: isSecretRelated, isCollage: state.isCollage, account: self.context.account, placeholderResource: placeholderResource)
            return (transition, urls, state, previews, preparations)
        }

        actionsDisposable.add(urlsTransition.start(next: { transition, urls, state, previews, preparations in
            updateState {
                $0.apply(transition: transition, urls: urls, state: state)
            }
            _ = savedStateMedias.modify { current in
                var current = current
                current[state.withUpdatedIsSpoiler(false)] = previews
                return current
            }
            startPreparations(preparations)
        }))

        actionsDisposable.add((combineLatest(statePromise.get(), appearanceSignal) |> deliverOnMainQueue).start(next: { [weak self] mediaState, _ in
            self?.applyMediaState(mediaState)
        }))

        prepareSenderOptions(_urls) { [weak self] options in
            guard let self else { return }
            var canCollage = canCollagesFromUrl(self._urls)
            let mediaMode: PreviewSenderSendingState.Mode = self.asMedia && options == [.media] ? .media : .file
            switch mediaMode {
            case .media:
                canCollage = canCollage && options == [.media]
            case .archive:
                canCollage = false
            default:
                break
            }
            var state = PreviewSenderSendingState(mode: mediaMode, isCollage: canCollage, isSpoiler: false, sort: .down, payAmount: nil)
            if self.chatInteraction.presentation.slowMode != nil {
                if state.mode != .archive && self._urls.count > 1 && !state.isCollage {
                    state = PreviewSenderSendingState(mode: .archive, isCollage: false, isSpoiler: false, sort: .down, payAmount: nil)
                }
            }
            self.sendingState = state
            self.urlsAndStateValue.set(PreviewSenderUrlAndState(urls: self._urls, state: state, previews: self.previews))
        }
    }

    private func maxSingleTableHeight() -> CGFloat? {
        guard let windowHeight = (hostModal?.window ?? context.window).contentView?.frame.height, windowHeight > 0 else {
            return nil
        }
        let maxModalHeight = min(windowHeight - 130, 900)
        let available = maxModalHeight - (composerHeight + 60)
        return available > 0 ? available : nil
    }

    private func applyMediaState(_ mediaState: PreviewSenderMediaState) {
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
        let sources: [ArchiveSource] = archiveResources.map { .resource($0) }
        archiverStatusesDisposable.set(combineLatest(sources.map { archiver.archive($0) }).start(next: { [weak self] statuses in
            guard let self else { return }
            self.archiveStatuses.removeAll()
            for i in 0 ..< sources.count {
                self.archiveStatuses[sources[i]] = statuses[i]
            }
        }))

        let isPreparing = senderOptionsPending || medias.contains(where: isPreviewPlaceholder)
        if !isPreparing {
            flushPendingRenderSend()
        }

        let animated = !removeTransitionAnimation
        removeTransitionAnimation = false
        rebuildRows(from: mediaState, animated: animated)
        textView.placeholder = currentPlaceholderText()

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

    private func rebuildRows(from mediaState: PreviewSenderMediaState, animated: Bool) {
        let state = mediaState.currentState
        let initialSize = NSMakeSize(320, 300)
        var nextEntries: [PreviewSenderRowEntry] = []

        switch state.mode {
        case .archive:
            if let media = mediaState.medias.first {
                let item = MediaPreviewRowItem(initialSize, media: media, context: context, theme: resolvedTheme, editedData: nil, isSpoiler: false, payAmount: nil, maxSingleHeight: maxSingleTableHeight(), edit: {}, delete: {})
                nextEntries.append(PreviewSenderRowEntry(id: "archive", key: "archive", item: item, isArchive: true))
            }
        case .media:
            if state.isCollage {
                var messages: [Message] = []
                for (i, media) in mediaState.medias.enumerated() {
                    messages.append(Message(media, stableId: UInt32(i), messageId: MessageId(peerId: PeerId(0), namespace: 0, id: MessageId.Id(i))))
                }
                for (chunkIndex, collage) in messages.chunks(10).enumerated() {
                    let urls = collage.map { mediaState.urls[Int($0.id.id)] }
                    let item = MediaGroupPreviewRowItem(
                        initialSize,
                        messages: collage,
                        urls: urls,
                        editedData: mediaState.editedData,
                        renderingPreviews: mediaState.renderingPreviews,
                        spoilers: collage.enumerated().map { !isSecretChat && state.spoiler(for: urls[$0.offset], media: $0.element.media[0]) },
                        payAmount: state.payAmount,
                        toggleSpoiler: !isSecretChat && state.payAmount == nil ? { [weak self] url in self?.toggleSpoiler(for: url) } : nil,
                        edit: { [weak self] url in self?.runEditor(url, paint: false) },
                        paint: { [weak self] url in self?.runEditor(url, paint: true) },
                        delete: { [weak self] url in self?.deleteUrl(url) },
                        context: context,
                        reorder: { [weak self] from, to in self?.reorderUrls(from: from, to: to) }
                    )
                    let key = "group_\(chunkIndex)"
                    nextEntries.append(PreviewSenderRowEntry(id: key, key: key, item: item, isArchive: false))
                }
            } else {
                let singleMax = mediaState.medias.count == 1 ? maxSingleTableHeight() : nil
                for (i, media) in mediaState.medias.enumerated() where i < mediaState.urls.count {
                    let url = mediaState.urls[i]
                    let item = MediaPreviewRowItem(
                        initialSize,
                        media: media,
                        context: context,
                        theme: resolvedTheme,
                        editedData: mediaState.editedData[url],
                        isSpoiler: !isSecretChat && state.spoiler(for: url, media: media),
                        payAmount: state.payAmount,
                        renderingPreview: mediaState.renderingPreviews[url],
                        maxSingleHeight: singleMax,
                        toggleSpoiler: !isSecretChat && state.canHaveSpoiler(media) ? { [weak self] in self?.toggleSpoiler(for: url) } : nil,
                        edit: { [weak self] in self?.runEditor(url, paint: false) },
                        paint: { [weak self] in self?.runEditor(url, paint: true) },
                        delete: { [weak self] in self?.deleteUrl(url) }
                    )
                    let key = "single_\(url.path)"
                    nextEntries.append(PreviewSenderRowEntry(id: key, key: key, item: item, isArchive: false))
                }
            }
        case .file:
            let singleMax = mediaState.medias.count == 1 ? maxSingleTableHeight() : nil
            for (i, media) in mediaState.medias.enumerated() where i < mediaState.urls.count {
                let url = mediaState.urls[i]
                let item = MediaPreviewRowItem(
                    initialSize,
                    media: media,
                    context: context,
                    theme: resolvedTheme,
                    editedData: mediaState.editedData[url],
                    isSpoiler: false,
                    payAmount: state.payAmount,
                    renderingPreview: nil,
                    maxSingleHeight: singleMax,
                    edit: { [weak self] in self?.runEditor(url, paint: false) },
                    paint: { [weak self] in self?.runEditor(url, paint: true) },
                    delete: { [weak self] in self?.deleteUrl(url) }
                )
                let key = "single_\(url.path)"
                nextEntries.append(PreviewSenderRowEntry(id: key, key: key, item: item, isArchive: false))
            }
        }

        rowEntries = nextEntries
        reorderRowUrls = state.mode == .archive || (state.mode == .media && state.isCollage) ? [] : mediaState.urls
        var nextItems: [String: HostedRowItem] = [:]
        for entry in nextEntries {
            nextItems[entry.key] = entry.item
        }
        rowItemsByKey = nextItems

        for entry in nextEntries {
            if let control = rowControls[entry.key]?.value {
                control.apply(item: entry.item, animated: animated)
            }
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

    private func replaceAttachmentUrl(at index: Int, with url: URL) {
        sendingState = sendingState.withReplacedSpoilerUrl(_urls[index], with: url)
        var updated = _urls
        updated[index] = url
        setUrls(updated)
    }

    private func setUrls(_ newUrls: [URL]) {
        let uniqueUrls = newUrls.uniqueElements
        if _urls != uniqueUrls { pendingActions.invalidate() }
        _urls = uniqueUrls
        sendingState = sendingState.withUpdatedSpoilerUrls(_urls)
        attachmentEdits.update(_urls)
        prepareSenderOptions(uniqueUrls) { [weak self] options in
            guard let self else { return }
            var canCollage = canCollagesFromUrl(self._urls)
            if self.sendingState.mode == .media {
                canCollage = canCollage && options == [.media]
            }
            if !self.lockInteractiveChanges, self.sendingState.isCollage, !canCollage {
                self.sendingState = self.sendingState.withUpdatedIsCollage(false)
            }
            self.urlsAndStateValue.set(PreviewSenderUrlAndState(urls: self._urls, state: self.sendingState, previews: self.previews))
        }
    }

    private func updateInteractiveState(_ f: (PreviewSenderSendingState) -> PreviewSenderSendingState) {
        var next = f(sendingState)
        var canCollage = canCollagesFromUrl(_urls)
        let options = cachedSenderOptions(_urls)
        switch next.mode {
        case .media:
            canCollage = canCollage && options == [.media]
        case .archive:
            canCollage = false
        default:
            break
        }
        if !canCollage && next.isCollage {
            next = next.withUpdatedIsCollage(false)
        }
        sendingState = next
        if let view = loomView, let scroll = view.firstScroll() {
            view.scroll(scroll, toOffset: 0, animated: true)
        }
        pendingActions.invalidate()
        urlsAndStateValue.set(PreviewSenderUrlAndState(urls: _urls, state: next, previews: previews))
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
            urlsAndStateValue.set(PreviewSenderUrlAndState(urls: _urls, state: sendingState, previews: previews))
        }
    }

    private func deleteUrl(_ url: URL) {
        lockInteractiveChanges = true
        let previousCount = _urls.count
        var updated = _urls
        updated.removeAll(where: { $0 == url })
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

    func reorderIndex(from: Int, to: Int) {
        guard reorderRowUrls.indices.contains(from), reorderRowUrls.indices.contains(to) else { return }
        reorderUrls(from: reorderRowUrls[from], to: reorderRowUrls[to])
    }

    private func reorderUrls(from: URL, to: URL) {
        guard !pendingActions.isClosed, !sent, let from = _urls.firstIndex(of: from), let to = _urls.firstIndex(of: to), from != to else { return }
        removeTransitionAnimation = true
        lockInteractiveChanges = true
        let previous = _urls
        var updated = _urls
        updated.move(at: from, to: to)
        setUrls(updated)
        if previous != _urls {
            analyticsMediaJourney?.step(.reorderMedia)
        }
        lockInteractiveChanges = false
    }

    func insertAdditionUrls(_ list: [URL], route: AnalyticsMediaJourney.Spec.Step) {
        guard !pendingActions.isClosed, !sent, appFile == nil else { return }
        let previous = _urls
        scrollAfterTransition = true
        setUrls(_urls + list)
        if previous == _urls {
            scrollAfterTransition = false
            if !list.isEmpty {
                switch route {
                case .addPaste:
                    analyticsMediaJourney?.step(.addPasteUnchanged)
                case .addDrop:
                    analyticsMediaJourney?.step(.addDropUnchanged)
                default:
                    break
                }
            }
            NSSound.beep()
        } else {
            analyticsMediaJourney?.step(route)
            analyticsMediaJourney?.selected(count: _urls.count, mode: sendingState.analyticsMode)
        }
    }

    func dragDropItem(for pasteboard: NSPasteboard) -> (title: String, handler: () -> Void)? {
        guard !pendingActions.isClosed, !sent, appFile == nil else { return nil }
        let dropAction = chatInteraction.captureDeferredSendAction()
        guard let types = pasteboard.types, types.contains(.kFilenames), let list = pasteboard.propertyList(forType: .kFilenames) as? [String] else {
            return nil
        }
        return (L.preview.draggingAddItems(list.count), { [weak self] in
            guard let self, !self.pendingActions.isClosed, !self.sent, dropAction.takeIfCurrent() else { return }
            self.insertAdditionUrls(list.map { URL(fileURLWithPath: $0) }, route: .addDrop)
        })
    }

    private func capturePendingAction() -> () -> Bool {
        let previewAction = pendingActions.capture()
        let chatAction = chatInteraction.captureDeferredSendAction()
        return { previewAction() && chatAction.takeIfCurrent() }
    }

    private func capturePendingSendAction() -> () -> Bool {
        let pendingAction = capturePendingAction()
        return { [weak self] in
            guard let self, self.validateSendSource() else { return false }
            return pendingAction()
        }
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
        guard !isRenderingEdit, let pending = pendingRenderSend, let preview = currentPreviewState, !preview.medias.contains(where: isPreviewPlaceholder) else { return }
        pendingRenderSend = nil
        publishStateIfReady()
        pending()
    }

    func cancelRender() {
        renderCancelAction?()
    }

    func setMode(_ modeName: String) {
        let target: PreviewSenderSendingState.Mode
        switch modeName {
        case "media":
            target = .media
            if sendingState.mode != .media { analyticsMediaJourney?.step(.selectMedia) }
        case "archive":
            target = .archive
            if sendingState.mode != .archive { analyticsMediaJourney?.step(.selectArchive) }
        default:
            target = .file
            if sendingState.mode != .file { analyticsMediaJourney?.step(.selectFile) }
        }
        updateInteractiveState { $0.withUpdatedMode(target) }
    }

    func setCollage(_ grouped: Bool) {
        if grouped {
            if !sendingState.isCollage { analyticsMediaJourney?.step(.selectGrouped) }
        } else {
            if sendingState.isCollage { analyticsMediaJourney?.step(.selectUngrouped) }
        }
        updateInteractiveState { $0.withUpdatedIsCollage(grouped) }
        FastSettings.isNeedCollage = grouped
    }

    func toggleSpoiler() {
        guard !pendingActions.isClosed, !sent, let preview = currentPreviewState, canSendAsSpoiler(preview) else { return }
        let allSpoilers = allMediaHaveSpoilers
        analyticsMediaJourney?.step(.toggleSpoiler)
        updateInteractiveState { $0.withUpdatedIsSpoiler(!allSpoilers) }
    }

    private func toggleSpoiler(for url: URL) {
        guard !pendingActions.isClosed, !sent, !isSecretChat, !isRenderingEdit, !senderOptionsPending, _urls.contains(url) else { return }
        let preview = stateValue.with { $0 }
        guard preview.urls == _urls, preview.currentState.mode == sendingState.mode, let index = preview.urls.firstIndex(of: url), preview.medias.indices.contains(index), sendingState.canHaveSpoiler(preview.medias[index]) else { return }
        sendingState = sendingState.withToggledSpoiler(for: url)
        pendingActions.invalidate()
        analyticsMediaJourney?.step(.toggleSpoiler)
        urlsAndStateValue.set(PreviewSenderUrlAndState(urls: _urls, state: sendingState, previews: previews))
        publishStateIfReady()
    }

    func toggleSort() {
        updateInteractiveState { $0.withUpdatedSort($0.sort == .down ? .up : .down) }
    }

    func toggleLargePhotos() {
        FastSettings.sendLargePhotos(!FastSettings.sendLargePhotos)
        publishStateIfReady()
    }

    func togglePaid() {
        guard !pendingActions.isClosed, !sent else { return }
        if sendingState.payAmount == nil {
            let childAction = PreviewSenderChildAction(context: analyticsContext, isCurrent: capturePendingAction())
            analyticsMediaJourney?.step(.openPrice)
            let cancelled: () -> Void = { [weak self] in
                childAction.resolve {
                    guard let self, !self.pendingActions.isClosed, !self.sent else { return }
                    self.analyticsMediaJourney?.step(.cancelPrice)
                }
            }
            guard let controller = LoomScreens.controller(
                "media.paidprice",
                context: context,
                native: ["cancelled": cancelled],
                onResult: { [weak self] result in
                    guard case let .int(rawAmount) = result else { return }
                    let amount = Int64(rawAmount)
                    childAction.resolve {
                        guard let self, !self.pendingActions.isClosed, !self.sent, amount > 0 else { return }
                        let previous = self.sendingState.payAmount
                        self.updateInteractiveState { $0.withUpdatedPayAmount(amount).withUpdatedIsSpoiler(false) }
                        if previous != amount, self.sendingState.payAmount == amount {
                            self.analyticsMediaJourney?.step(.applyPrice)
                        }
                    }
                },
                onClose: {
                    childAction.dismissed()
                }
            ) as? LoomModalController else {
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
            showModal(with: controller, for: context.window)
        } else {
            pendingActions.invalidate()
            updateInteractiveState { $0.withUpdatedPayAmount(nil).withUpdatedIsSpoiler(false) }
            if sendingState.payAmount == nil {
                analyticsMediaJourney?.step(.removePrice)
            }
        }
    }

    func editVideoCover() {
        guard !pendingActions.isClosed, !sent else { return }
        guard !isRenderingEdit else {
            NSSound.beep()
            return
        }
        let medias = stateValue.with { $0.medias }
        guard let url = _urls.first, let media = medias.first as? TelegramMediaFile, media.isVideo else { return }
        guard let edit = attachmentEdits.begin(for: url, urls: _urls) else { return }
        editorDisposable.set(nil)
        let selectionAction = capturePendingAction()
        analyticsMediaJourney?.step(.openCoverPicker)
        filePanel(with: photoExts, allowMultiple: false, for: context.window, analyticsContext: analyticsContext, cancelled: { [weak self] in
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
            let settings: EditControllerSettings
            if let size = media.dimensions?.size {
                settings = .disableSizes(dimensions: SelectionRectDimensions.bestDimension(for: size), circle: false)
            } else {
                settings = .plain
            }
            let resultAction = self.chatInteraction.captureDeferredSendAction()
            let active = Atomic(value: true)
            loadEditImageModalController(URL(fileURLWithPath: first), context: self.context, settings: settings, analyticsContext: self.analyticsContext, onResult: { [weak self] new, _ in
                guard let self, active.swap(false) else { return }
                let presentation = self.analyticsContext.beginPresentation()
                defer { presentation.end() }
                guard !self.pendingActions.isClosed, !self.sent, edit.apply(), resultAction.takeIfCurrent(), self._urls.contains(url) else { return }
                let previous = self.previews[url.path]
                self.updateCustomPreview(url.path, new.path)
                if previous != self.previews[url.path] {
                    self.analyticsMediaJourney?.step(.applyCover)
                }
            }, onCancelled: { [weak self] in
                guard edit.cancel(), resultAction.takeIfCurrent() else { return }
                self?.analyticsMediaJourney?.step(.cancelEditor)
            }, onClose: {
                _ = active.swap(false)
                edit.discard()
            }) { [weak self] editor in
                guard let self, !self.pendingActions.isClosed, !self.sent, edit.isActive, resultAction.isAvailable, self._urls.contains(url) else {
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
                showModal(with: editor, for: self.context.window, animationType: .scaleCenter)
            }
        })
    }

    func removeVideoCover() {
        guard !pendingActions.isClosed, !sent else { return }
        guard !isRenderingEdit else {
            NSSound.beep()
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
        guard let peer = chatInteraction.peer else { return false }
        let sticker = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 0), partialReference: nil, resource: LocalFileMediaResource(fileId: 0), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil)], alternativeRepresentations: [])
        return peer.canSendMessage(chatInteraction.mode.isThreadMode, media: sticker, threadData: chatInteraction.presentation.threadInfo, cachedData: chatInteraction.presentation.cachedData)
    }

    private func runEditor(_ url: URL, paint: Bool) {
        guard !pendingActions.isClosed, !sent else { return }
        guard !isRenderingEdit else {
            NSSound.beep()
            return
        }
        let editedData = stateValue.with { $0.editedData }
        if MIMEType(url.path).hasPrefix("video/"), editedData[url] == nil {
            runVideoEditor(url)
            return
        }
        guard let edit = attachmentEdits.begin(for: url, urls: _urls) else { return }
        editorDisposable.set(nil)
        let chatAction = chatInteraction.captureDeferredSendAction()
        let data = editedData[url] ?? EditedImageData(originalUrl: url)
        let decoded: Signal<CGImage?, NoError> = Signal { subscriber in
            subscriber.putNext(isolatedEditorImage(contentsOf: data.originalUrl))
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
                let options = EditImageCanvasOptions(
                    onCancelled: { [weak self] in
                        guard edit.isActive else { return }
                        edit.discard()
                        guard chatAction.takeIfCurrent() else { return }
                        self?.analyticsMediaJourney?.step(.cancelEditor)
                    },
                    exportImage: { [weak self] updatedPaintings, updatedEntities, isCurrent, completion in
                        guard let self, !self.pendingActions.isClosed, !self.sent, edit.commit(), edit.startRendering() else {
                            completion(false)
                            return EmptyDisposable
                        }
                        var editedData = data
                        editedData.paintings = updatedPaintings
                        editedData.entities = updatedEntities
                        var applied = false
                        var finished = false
                        let new = EditedImageData.generateNewUrl(data: editedData, selectedRect: CGRect(origin: .zero, size: image.size), selectedImageSize: image.size, allowsAnimation: true) |> deliverOnMainQueue |> afterDisposed { [weak self] in
                            Queue.mainQueue().justDispatch {
                                finished = true
                                updateState {
                                    $0.withUpdatedRenderingPreviews { previews in
                                        var previews = previews
                                        previews.removeValue(forKey: url)
                                        return previews
                                    }
                                }
                                self?.finishRenderingEdit(applied: applied)
                            }
                        }
                        let subscription = DisposableSet()
                        self.editorDisposable.set(subscription)
                        self.startRenderingEdit(cancel: { [weak self] in
                            self?.pendingRenderSend = nil
                            self?.editorDisposable.set(nil)
                            if edit.retryEditing() {
                                completion(false)
                            }
                        })
                        if editedData.hasAnimatedStickers {
                            let preview: Signal<CGImage, NoError> = Signal { subscriber in
                                subscriber.putNext(editedData.makeImage(image, interface: false))
                                subscriber.putCompletion()
                                return EmptyDisposable
                            } |> runOn(resourcesQueue) |> deliverOnMainQueue
                            subscription.add(preview.start(next: { preview in
                                guard !finished else { return }
                                updateState {
                                    $0.withUpdatedRenderingPreviews { previews in
                                        var previews = previews
                                        previews[url] = preview
                                        return previews
                                    }
                                }
                            }))
                        }
                        subscription.add(self.analyticsContext.preservingPresentation(new).start(next: { [weak self] result in
                            guard let self, !self.pendingActions.isClosed, !self.sent else { return }
                            guard case let .success(new) = result, isCurrent() else {
                                if edit.retryEditing() {
                                    completion(false)
                                }
                                return
                            }
                            guard edit.apply(), chatAction.takeIfCurrent() else { return }
                            applied = true
                            if let index = self._urls.firstIndex(of: url) {
                                updateState {
                                    $0.withUpdatedEditedData { data in
                                        var data = data
                                        data[new] = editedData
                                        if editedData.hasntData {
                                            data.removeValue(forKey: new)
                                        }
                                        return data
                                    }
                                }
                                self.replaceAttachmentUrl(at: index, with: new)
                                self.analyticsMediaJourney?.step(.applyEditor)
                                self.context.engine.accountData.addAppLogEvent(time: Date().timeIntervalSince1970, type: AppLogEvents.imageEditor.rawValue, peerId: self.context.peerId, data: [:])
                            }
                            completion(true)
                        }))
                        return subscription
                    },
                    alone: true,
                    analyticsContext: self.analyticsContext
                )
                guard let editor = EditImageCanvasController(image: image, actions: data.paintings, entities: data.entities, context: self.context, updatedImage: { _, _ in }, closeHandler: {}, alone: true, options: options) else {
                    return
                }
                self.analyticsMediaJourney?.step(.openEditor)
                showModal(with: editor, for: self.context.window, animationType: .scaleCenter)
            } else {
                let active = Atomic(value: true)
                guard let editor = EditImageModalController(data.originalUrl, context: self.context, defaultData: data, canCutOut: self.canSendStickers, allowsAnimation: true, decodedImage: image, analyticsContext: self.analyticsContext, onResult: { [weak self] new, editedData in
                    guard let self, active.swap(false) else { return }
                    let presentation = self.analyticsContext.beginPresentation()
                    defer { presentation.end() }
                    guard !self.pendingActions.isClosed, !self.sent, edit.apply(), chatAction.takeIfCurrent() else { return }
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
                        self.replaceAttachmentUrl(at: index, with: new)
                        self.analyticsMediaJourney?.step(.applyEditor)
                        self.context.engine.accountData.addAppLogEvent(time: Date().timeIntervalSince1970, type: AppLogEvents.imageEditor.rawValue, peerId: self.context.peerId, data: [:])
                    }
                }, onCancelled: { [weak self] in
                    guard edit.cancel(), chatAction.takeIfCurrent() else { return }
                    self?.analyticsMediaJourney?.step(.cancelEditor)
                }, onClose: {
                    _ = active.swap(false)
                }) else { return }
                self.editorDisposable.set(ActionDisposable {
                    _ = active.swap(false)
                })
                self.analyticsMediaJourney?.step(.openEditor)
                showModal(with: editor, for: self.context.window, animationType: .scaleCenter)
            }
        }))
    }

    private func runVideoEditor(_ url: URL) {
        guard !pendingActions.isClosed, !sent, let edit = attachmentEdits.begin(for: url, urls: _urls) else { return }
        editorDisposable.set(nil)
        let chatAction = chatInteraction.captureDeferredSendAction()
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        let onCancelled: () -> Void = { [weak self] in
            guard edit.cancel(), chatAction.takeIfCurrent() else { return }
            self?.analyticsMediaJourney?.step(.cancelEditor)
        }
        let completion: (URL, EditedVideoData?) -> Void = { [weak self] new, data in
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
            self.replaceAttachmentUrl(at: index, with: new)
            self.analyticsMediaJourney?.step(.applyEditor)
        }
        var native: [String: Any] = [
            "context": context,
            "url": url,
            "analyticsContext": analyticsContext,
            "onCancelled": onCancelled,
            "completion": completion,
        ]
        if storyAttachment {
            native["storyAttachment"] = true
        }
        if let edited = editedVideos[url] {
            native["edited"] = edited
        }
        guard let base = InputDataUIHooks.shared.loomEnvironment(TelegramThemeHooks.shared.darkAppearance()),
              let editor = LoomScreens.modal("media.video_editor", environment: base, native: native) else {
            edit.discard()
            return
        }
        analyticsMediaJourney?.step(.openEditor)
        showModal(with: editor, for: context.window, animationType: .scaleCenter)
    }

    func showEmoji(anchorId: String, call: LoomCall) {
        guard let emoji, let view = (call.origin as? LoomView) ?? loomView, let control = ensurePopoverAnchor(in: view, elementId: anchorId) else { return }
        showPopover(for: control, with: emoji)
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

    func openSendMenu(event: String, anchorId: String, fromEffect: Bool, call: LoomCall) {
        guard let view = (call.origin as? LoomView) ?? loomView, let anchorControl = ensurePopoverAnchor(in: view, elementId: anchorId) else { return }
        let presentation = chatInteraction.presentation
        guard let peer = presentation.peer else { return }
        if let slowMode = presentation.slowMode, slowMode.hasLocked { return }
        if presentation.state != .normal { return }

        let triggerEvent: NSEvent?
        if let menuEvent = view.menuEvent {
            triggerEvent = menuEvent
        } else if let current = NSApp.currentEvent, current.window === view.window, current.type == .leftMouseDown || current.type == .rightMouseDown {
            triggerEvent = current
        } else if let window = view.window {
            let point = view.convert(NSPoint(x: anchorControl.frame.midX, y: anchorControl.frame.midY), to: nil)
            triggerEvent = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        } else {
            triggerEvent = nil
        }
        guard let triggerEvent else { return }

        var items: [ContextMenuItem] = []
        if peer.id != context.account.peerId, !fromEffect {
            items.append(ContextMenuItem(L.chat.sendWithoutSound, handler: {
                call.send(event, [.string("silent")])
            }, itemImage: MenuAnimation.menu_mute.value))
        }
        switch chatInteraction.mode {
        case .history, .thread:
            if fromEffect {
                items.append(ContextMenuItem(L.modal.remove, handler: { [weak self] in
                    self?.contextChatInteraction.update {
                        $0.updatedInterfaceState {
                            $0.withUpdatedMessageEffect(nil)
                        }
                    }
                }, itemMode: .destruct, itemImage: MenuAnimation.menu_clear_history.value))
            } else if !peer.isSecretChat {
                let text = peer.id == context.peerId ? L.chat.sendSetReminder : L.chat.sendScheduledMessage
                items.append(ContextMenuItem(text, handler: {
                    call.send(event, [.string("schedule")])
                }, itemImage: MenuAnimation.menu_schedule_message.value))

                if peer.id != context.peerId, presentation.canScheduleWhenOnline {
                    items.append(ContextMenuItem(L.chat.sendSendWhenOnline, handler: {
                        call.send(event, [.string("online")])
                    }, itemImage: MenuAnimation.menu_online.value))
                }

                if let preview = currentPreviewState, canSendAsSpoiler(preview) {
                    items.append(ContextMenuItem(L.previewSender.sendAsSpoiler, handler: {
                        call.send(event, [.string("spoiler")])
                    }, itemImage: MenuAnimation.menu_send_spoiler.value))
                }
            }
        default:
            break
        }

        let reactions: Signal<[AvailableMessageEffects.MessageEffect], NoError> = context.diceCache.availableMessageEffects |> map { view in
            view?.messageEffects ?? []
        } |> deliverOnMainQueue |> take(1)

        let peerId = chatInteraction.peerId
        let context = self.context
        let resolvedTheme = self.resolvedTheme
        _ = reactions.startStandalone(next: { [weak self, weak anchorControl] reactions in
            guard let self, let anchorControl, anchorControl.window != nil else { return }
            let openPremium = self.makeEffectPremiumAction()
            let width = ContextAddReactionsListView.width(for: reactions.count, maxCount: 7, allowToAll: true)
            let w_width = width + 20
            let color = resolvedTheme.colors.darkGrayText.withAlphaComponent(0.8)
            let link = resolvedTheme.colors.link.withAlphaComponent(0.8)
            let attributed = parseMarkdownIntoAttributedString(L.chat.contextMessageEffectAdd, attributes: .init(body: .init(font: .normal(.text), textColor: color), bold: .init(font: .medium(.text), textColor: color), link: .init(font: .normal(.text), textColor: link), linkAttribute: { _ in
                (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink("", { _ in
                    openPremium()
                }))
            })).detectBold(with: .medium(.text))
            let aboveLayout = TextViewLayout(attributed, maximumNumberOfLines: 2, alignment: .center)
            aboveLayout.measure(width: w_width - 24)
            aboveLayout.interactions = LinkHooks.shared.globalLinkExecutor()

            let rect = NSMakeRect(0, 0, w_width, 40 + 20 + aboveLayout.layoutSize.height + 4)
            let panel = MenuPanelWindow(contentRect: rect, styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
            panel._canBecomeMain = false
            panel._canBecomeKey = false
            panel.level = .popUpMenu
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false

            let current = self.contextChatInteraction.presentation.interfaceState.messageEffect
            var selectedItems: [PreviewSenderEmojiSelectedItem] = []
            if let effect = current {
                selectedItems.append(.init(source: .custom(effect.effect.effectSticker.fileId.id), type: .transparent))
            }

            let updateEffect: (Int64, NSRect?) -> Void = { [weak self] fileId, fromRect in
                let effect = reactions.first(where: { $0.effectSticker.fileId.id == fileId })
                let current = self?.contextChatInteraction.presentation.interfaceState.messageEffect
                let value: ChatInterfaceMessageEffect?
                if let effect, current?.effect != effect {
                    value = ChatInterfaceMessageEffect(effect: effect, fromRect: fromRect)
                } else {
                    value = nil
                }
                self?.contextChatInteraction.update {
                    $0.updatedInterfaceState {
                        $0.withUpdatedMessageEffect(value)
                    }
                }
            }

            let reveal: (ContextAddReactionsListView & StickerFramesCollector) -> Void = { view in
                AppActions.perform(.previewSenderShowMessageEffectsWindow, context, (peerId, selectedItems, { sticker, fromRect in
                    updateEffect(sticker.file.fileId.id, fromRect)
                }, view))
            }

            let available: [ContextReaction] = Array(reactions.map { value in
                .custom(value: .custom(value.effectSticker.fileId.id), fileId: value.effectSticker.fileId.id, value.effectSticker._parse(), isSelected: current?.effect.effectSticker.fileId.id == value.effectSticker.fileId.id)
            }.prefix(7))

            let reactionsView = ContextAddReactionsListView(frame: rect, context: context, list: available, add: { value, _, fromRect in
                if case let .custom(fileId) = value {
                    updateEffect(fileId, fromRect)
                }
            }, radiusLayer: nil, revealReactions: reveal, aboveText: aboveLayout)
            panel.contentView?.addSubview(reactionsView)
            panel.contentView?.wantsLayer = true
            reactionsView.autoresizingMask = [.width, .height]

            let menu = ContextMenu(bottomAnchor: true)
            if peer.isUser, peer.id != context.peerId {
                menu.topWindow = panel
            }
            for item in items {
                menu.addItem(item)
            }
            AppMenu.show(menu: menu, event: triggerEvent, for: anchorControl)
        })
    }

    private func mediaSendFlightSource() -> ChatMediaSendFlightSource? {
        guard let view = loomView else { return nil }
        var rect: NSRect?
        for entry in rowEntries {
            guard let rowView = rowControls[entry.key]?.value?.rowView else { continue }
            for subview in rowView.subviews where subview is ChatMediaContentView && !subview.isHidden {
                let frame = view.convert(subview.bounds, from: subview)
                rect = rect.map { $0.union(frame) } ?? frame
            }
        }
        guard let rect else { return nil }
        let visibleBounds = NSRect(x: 0, y: 44, width: view.bounds.width, height: max(0, view.bounds.height - (composerHeight + 60)))
        return ChatMediaSendFlightSource(view: view, rect: rect.intersection(visibleBounds), sourceLayer: view.layer)
    }

    private func shakeRow(at index: Int) {
        if rowEntries.indices.contains(index) {
            rowControls[rowEntries[index].key]?.value?.rowView?.shakeView()
        } else if sendingState.isCollage {
            let chunkIndex = index / 10
            if rowEntries.indices.contains(chunkIndex) {
                rowControls[rowEntries[chunkIndex].key]?.value?.rowView?.shakeView()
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
        if appFile == nil, isRenderingEdit || currentPreviewState == nil {
            pendingRenderSend = {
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
            guard let peer = chatInteraction.peer else { return }
            let scheduleAction = capturePendingAction()
            analyticsMediaJourney?.step(.openSchedule)
            FeatureNavigationAppActions.selectDateObserved(context, context.window, nil, nil, .schedule(peer.id), analyticsContext: analyticsContext, selectedAt: { [weak self] date, repeatPeriod in
                guard scheduleAction() else { return }
                self?.executeSend(event: event, silent: silent, atDate: .init(date: date, repeatPeriod: repeatPeriod), asSpoiler: asSpoiler, via: via, call: call)
            }, cancelled: { [weak self] in
                guard scheduleAction() else { return }
                self?.analyticsMediaJourney?.step(.cancelSchedule)
            }, dismissed: { [journey = analyticsMediaJourney] in
                guard scheduleAction() else { return }
                journey?.discard()
            })
            return
        }

        let atDate: ChatInteraction.Schedule? = schedule == "online" ? .init(date: scheduleWhenOnlineDate, repeatPeriod: nil) : nil
        executeSend(event: event, silent: silent, atDate: atDate, asSpoiler: asSpoiler, via: via, call: call)
    }

    private func executeSend(event: String, silent: Bool, atDate: ChatInteraction.Schedule?, asSpoiler: Bool?, via: AnalyticsMediaJourney.Spec.SubmitVia, call: LoomCall) {
        guard !pendingActions.isClosed, !sent, !senderOptionsPending else { return }
        guard validateSendSource() else {
            call.send(event, [.string("sourceInvalid"), .string("")])
            return
        }

        if let appFile {
            guard asSpoiler != true else {
                call.send(event, [.string("sourceInvalid"), .string("")])
                return
            }
            let inputState = textView.interactions.presentation
            var input = inputState.textInputState().subInputState(from: NSMakeRange(0, inputState.inputText.length))
            if input.attributes.isEmpty {
                input = ChatTextInputState(inputText: input.inputText.trimmed)
            }
            let caption: ChatTextInputState? = input.inputText.isEmpty ? nil : input
            sent = true
            pendingActions.invalidate()
            if atDate == nil, let source = mediaSendFlightSource() {
                chatInteraction.mediaSendFlight?.launch(source)
            }
            chatInteraction.sendAppFile(appFile, silent, nil, false, nil, caption, atDate)
            emoji?.popover?.hide()
            cleanup()
            call.send(event, [.string("sent"), .string("")])
            return
        }

        guard !isRenderingEdit, let preview = currentPreviewState, !preview.medias.contains(where: isPreviewPlaceholder) else {
            analyticsMediaJourney?.submissionBlocked(.preparation)
            call.send(event, [.string("sourceInvalid"), .string("")])
            return
        }
        guard asSpoiler != true || canSendAsSpoiler(preview) else {
            call.send(event, [.string("sourceInvalid"), .string("")])
            return
        }
        let state = preview.currentState
        let medias = preview.medias
        let urls = preview.urls
        let spoilers = medias.enumerated().map { index, media in
            !isSecretChat && state.spoiler(for: urls[index], media: media, override: asSpoiler)
        }

        let slowMode = chatInteraction.presentation.slowMode
        let inputState = textView.interactions.presentation
        let canHaveCaption = medias.count == 1 ? medias[0].canHaveCaption : state.isCollage && !medias.isEmpty

        if let slowMode, slowMode.hasLocked {
            analyticsMediaJourney?.submissionBlocked(.slowMode)
            textView.shake()
            call.send(event, [.string("blocked"), .string("")])
            return
        }
        if (!canHaveCaption || medias.count > 10) && slowMode != nil && inputState.inputText.length > 0 {
            analyticsMediaJourney?.submissionBlocked(.slowMode)
            showSlowModeTooltip(anchorId: "sendButton", text: L.slowMode.multipleError, call: call)
            textView.selectAll()
            textView.shake()
            call.send(event, [.string("blocked"), .string("")])
            return
        }

        let peer = chatInteraction.peer
        var permissions: [(String, Int)] = []
        for i in 0 ..< medias.count {
            if let media = medias[i] as? TelegramMediaFile, let resource = media.resource as? LocalFileArchiveMediaResource {
                if let status = archiveStatuses[.resource(resource)] {
                    switch status {
                    case .waiting, .fail, .none:
                        analyticsMediaJourney?.submissionBlocked(.preparation)
                        shakeRow(at: i)
                        call.send(event, [.string("blocked"), .string("")])
                        return
                    default:
                        break
                    }
                } else {
                    analyticsMediaJourney?.submissionBlocked(.preparation)
                    shakeRow(at: i)
                    call.send(event, [.string("blocked"), .string("")])
                    return
                }
            }
            if let string = checkMediaPermission(medias[i], for: peer) {
                permissions.append((string, i))
            }
        }

        var input = inputState.textInputState().subInputState(from: NSMakeRange(0, inputState.inputText.length))
        if input.attributes.isEmpty {
            input = ChatTextInputState(inputText: input.inputText.trimmed)
        }
        var additionalMessage: ChatTextInputState? = nil
        if !canHaveCaption && !state.isCollage && !medias.isEmpty && !input.inputText.isEmpty {
            additionalMessage = input
            input = ChatTextInputState()
        }
        if additionalMessage != nil, let text = permissionText(from: peer, for: .banSendText, cachedData: chatInteraction.presentation.cachedData) {
            permissions.insert((text, -1), at: 0)
        }

        for (_, i) in permissions {
            if i != -1 {
                shakeRow(at: i)
            } else {
                textView.shake(beep: true)
            }
        }

        if let first = permissions.first {
            if let totalBoostNeed = chatInteraction.presentation.totalBoostNeed {
                if totalBoostNeed > 0 {
                    analyticsMediaJourney?.submissionBlocked(.permission)
                    childGuard = capturePendingAction()
                    call.send(event, [.string("boostNeeded"), .string(String(totalBoostNeed))])
                    return
                }
            } else {
                analyticsMediaJourney?.submissionBlocked(.permission)
                call.send(event, [.string("permissionError"), .string(first.0)])
                return
            }
        }

        let amount = state.payAmount
        let makeMedia: ([Media], Bool) -> [Media] = { media, collage in
            if let amount {
                if collage {
                    return [TelegramMediaPaidContent(amount: amount, extendedMedia: media.map { .full(media: $0) })]
                }
                return media.map { TelegramMediaPaidContent(amount: amount, extendedMedia: [.full(media: $0)]) }
            }
            return media
        }

        let effect = contextChatInteraction.presentation.messageEffect
        let submissionAction = capturePendingSendAction()
        let submissionContext = analyticsContext
        let invoke: (Bool?) -> Void = { [weak self] alwaysPaidMessage in
            guard let self, !self.pendingActions.isClosed, !self.sent, (self.hostModal?.window ?? self.loomView?.window) != nil, submissionAction() else {
                return
            }
            self.sent = true
            self.pendingActions.invalidate()
            if let alwaysPaidMessage {
                self.chatInteraction.update { $0.withUpdatedAlwaysPaidMessage(alwaysPaidMessage) }
            }
            let batchCount = state.isCollage && medias.count > 1 ? medias.chunks(10).count : 1
            self.analyticsMediaJourney?.selected(count: self._urls.count, mode: state.analyticsMode)
            let submission = self.analyticsMediaJourney?.beginSubmission(parts: batchCount + 1, via: via, scheduled: atDate != nil, silent: silent)
            self.chatInteraction.sendMessageObserved(silent, atDate, effect, submission: submission, part: 0)
            if atDate == nil, let source = self.mediaSendFlightSource() {
                self.chatInteraction.mediaSendFlight?.launch(source)
            }
            if state.isCollage && medias.count > 1 {
                let collages = medias.chunks(10)
                for (index, collage) in collages.enumerated() {
                    guard self.validateSendSource() else {
                        submission?.discard()
                        self.cleanup()
                        call.send(event, [.string("sent"), .string("")])
                        return
                    }
                    let spoilerIndices = Set(collage.indices.filter { spoilers[index * 10 + $0] })
                    self.chatInteraction.sendMediasObserved(makeMedia(collage, true), input, state.isCollage && state.payAmount == nil, additionalMessage, silent, atDate, false, effect, state.sortValue == .up, submission: submission, part: index + 1, spoilerIndices: spoilerIndices)
                    additionalMessage = nil
                }
            } else {
                guard self.validateSendSource() else {
                    submission?.discard()
                    self.cleanup()
                    call.send(event, [.string("sent"), .string("")])
                    return
                }
                let spoilerIndices = Set(medias.indices.filter { spoilers[$0] })
                self.chatInteraction.sendMediasObserved(makeMedia(medias, false), input, false, additionalMessage, silent, atDate, false, effect, state.sortValue == .up, submission: submission, part: 1, spoilerIndices: spoilerIndices)
            }
            self.emoji?.popover?.hide()
            self.cleanup()
            call.send(event, [.string("sent"), .string("")])
        }

        let presentation = chatInteraction.presentation
        let messagesCount = medias.count + (additionalMessage != nil ? 1 : 0)
        if messagesCount > 0, let payStars = presentation.sendPaidMessageStars, let peer = presentation.peer, let starsState = presentation.starsState {
            let starsPrice = Int(payStars.value * Int64(messagesCount))
            let amountText = L.star.listItemCount(starsPrice)
            if !presentation.alwaysPaidMessage {
                let messageCountText = L.chat.payStarsConfirmMedias(messagesCount)
                analyticsMediaJourney?.step(.openConfirmation)
                verifyChatSendPayment(for: chatInteraction.interactionContext.window, header: L.chat.payStarsConfirmTitle, information: L.chat.payStarsConfirmText(peer.displayTitle, amountText, amountText, messageCountText), ok: L.chat.payStarsConfirmPayMedia(messagesCount), option: L.chat.payStarsConfirmCheckbox, analyticsContext: submissionContext, successHandler: { [weak self] result in
                    guard let self, !self.pendingActions.isClosed, !self.sent else { return }
                    guard chatPaidMessagePriceIsCurrent(self.chatInteraction, payStars) else { return }
                    if starsState.balance.value >= starsPrice {
                        invoke(result == .thrid)
                    } else {
                        guard submissionAction() else { return }
                        AppActions.perform(.featureShowStarsPurchase, self.context, (self.context.window, .stars, nil, Int64(starsPrice), submissionContext))
                    }
                }, cancelHandler: { [weak self] in
                    guard submissionAction() else { return }
                    self?.analyticsMediaJourney?.step(.cancelConfirmation)
                }, dismissed: { [journey = analyticsMediaJourney] in
                    if submissionAction() { journey?.discard() }
                })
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
        guard chatInteraction.mode.customChatContents == nil,
              !state.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let marked = ChatAgentMarkup.encode(state),
              let hook = ChatAgentHooks.shared.transform,
              let signal = hook(chatInteraction.peerId, .caption, marked) else {
            return false
        }
        let original = state.inputText
        agentCaptionToken += 1
        let token = agentCaptionToken
        let disposable = MetaDisposable()
        var glow: ChatAgentGlow?
        if let view = loomView, let host = view.layer, let box = view.element(id: "composerBox") {
            let rect = view.rect(of: box)
            if rect.width > 0, rect.height > 0 {
                glow = ChatAgentGlow(host: host, rect: rect, cornerRadius: min(18, rect.height / 2))
                glow?.show()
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

    func shakeCaption(selectAll: Bool) {
        if selectAll {
            textView.selectAll()
        }
        textView.shake()
    }

    func showSlowModeTooltip(anchorId: String, text: String, call: LoomCall) {
        guard let view = (call.origin as? LoomView) ?? loomView, let element = view.element(id: anchorId) else { return }
        LoomPlainTooltip.present(for: view, text: text, rect: view.rect(of: element))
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
        guard let totalBoostNeed = chatInteraction.presentation.totalBoostNeed, totalBoostNeed > 0 else { return }
        chatInteraction.boostToUnrestrict(.unblockText(totalBoostNeed))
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
        guard let currentEvent = NSApp.currentEvent, FastSettings.checkSendingAbility(for: currentEvent), isReady, !textView.inputView.hasMarkedText() else { return }
        call.send(event, [.string(currentEvent.modifierFlags.contains(.command) ? "cmdEnter" : "enter")])
    }

    func closeSent() {
        hostModal?.closeDirectly(animationType: .noMorph)
    }

    func confirmDiscard(event: String, call: LoomCall) {
        guard !pendingActions.isClosed, !sent else { return }
        analyticsMediaJourney?.step(.openConfirmation)
        let childAction = PreviewSenderChildAction(context: analyticsContext, isCurrent: capturePendingAction())
        verifyAlert_button(for: context.window, header: L.mediaSender.discardChangesHeader, information: L.mediaSender.discardChangesText, ok: L.mediaSender.discardChangesOK, successHandler: { _ in
            childAction.resolve { call.send(event, []) }
        }, cancelHandler: { [weak self] in
            childAction.resolve { self?.analyticsMediaJourney?.step(.cancelConfirmation) }
        }, onDeinit: {
            childAction.dismissed()
        })
    }

    func prepareClose() {
        if !sent {
            analyticsMediaJourney?.cancel()
        }
        cleanup()
    }

    func cleanup() {
        guard !cleanedUp else { return }
        cleanedUp = true
        presentationDisposables.dispose()
        pendingActions.close()
        pasteActions.close()
        pasteDisposable.dispose()
        richTextImportDisposable.dispose()
        attachmentEdits.close()
        editorDisposable.dispose()
        renderCancelDisposable.dispose()
        senderOptionsDisposable.dispose()
        if let pending = agentCaption {
            agentCaption = nil
            pending.disposable.dispose()
            pending.glow?.finish()
        }
        if !sent {
            analyticsMediaJourney?.discard()
            chatInteraction.update {
                $0.updatedInterfaceState { state in
                    var state = state
                    if let temp = temporaryInputState {
                        state = state.withUpdatedInputState(temp)
                    }
                    state = state.withUpdatedMessageEffect(self.contextChatInteraction.presentation.interfaceState.messageEffect)
                    return state
                }
            }
            if closedDueToEmpty && chatInteraction.presentation.effectiveInput.inputText.isEmpty {
                let input = textView.interactions.presentation.textInputState()
                chatInteraction.update { $0.withUpdatedEffectiveInputState(input) }
            }
            for resource in cachedArchiveResources {
                archiver.remove(.resource(resource))
            }
        }
        textInputSuggestionsView?.close(animated: false)
        textInputSuggestionsView = nil
        popoverAnchor?.removeFromSuperview()
        popoverAnchor = nil
        helperAnchor?.removeFromSuperview()
        helperAnchor = nil
        registeredWindow?.removeAllHandlers(for: self)
        registeredWindow = nil
    }

    private func handleCaptionUpdated(_ state: Updated_ChatTextInputState) {
        contextChatInteraction.update {
            $0.withUpdatedEffectiveInputState(state.textInputState())
        }
        recomputeComposerHeight()
        publishStateIfReady()
    }

    private func processEnter(_ event: NSEvent) -> Bool {
        guard FastSettings.checkSendingAbility(for: event) else { return false }
        if !textView.inputView.hasMarkedText(), isReady {
            let via = event.modifierFlags.contains(.command) ? "cmdEnter" : "enter"
            _ = loomView?.handle("enterPressed", [.string(via)])
        }
        return true
    }

    private func receivePasteURLs(_ signal: Signal<[URL], NoError>, completion: @escaping ([URL]) -> Void) {
        guard !pendingActions.isClosed, !sent else { return }
        let pasteAction = pasteActions.captureToken()
        let chatAction = chatInteraction.captureDeferredSendAction()
        let subscription = MetaDisposable()
        pasteDisposable.set(subscription)
        guard !pendingActions.isClosed, !sent, pasteAction.isCurrent, chatAction.isAvailable else { return }
        subscription.set(analyticsContext.preservingPresentation(signal |> deliverOnMainQueue).start(next: { [weak self] urls in
            guard let self, !self.pendingActions.isClosed, !self.sent, pasteAction.take(), chatAction.takeIfCurrent() else { return }
            completion(urls)
        }))
    }

    private func processPaste(_ pasteboard: NSPasteboard) -> Bool {
        guard !pendingActions.isClosed, !sent else { return false }
        let result = InputPasteboardParser.canProccessPasteboard(pasteboard, context: context)
        let pasteRtf: () -> Bool = { [weak self] in
            guard let self, !self.pendingActions.isClosed, !self.sent else { return false }
            if let data = pasteboard.data(forType: .kInApp) {
                let decoder = AdaptedPostboxDecoder()
                if let decoded = try? decoder.decode(ChatTextInputState.self, from: data) {
                    let state = decoded.unique(isPremium: self.contextChatInteraction.interactionContext.isPremium)
                    self.contextChatInteraction.appendText(state.attributedString())
                    return true
                }
            }
            if let imported = InputPasteboardParser.attributedText(pasteboard) {
                self.richTextImportDisposable.paste(imported, interaction: self.contextChatInteraction) { [weak self] attributed, insert in
                    guard let self, !self.pendingActions.isClosed, !self.sent else { return }
                    let (attributed, attachments) = attributed.applyRtf()
                    insert(attributed)
                    if !attachments.isEmpty {
                        self.receivePasteURLs(prepareTextAttachments(attachments), completion: { [weak self] urls in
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
            receivePasteURLs(InputPasteboardParser.getPasteboardUrls(pasteboard, context: context), completion: { [weak self] urls in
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
        var previousQuery = inputInteraction.state.inputQueryResult
        let queries = inputInteraction.updates
            |> map { (result: $0.value.inputQueryResult, animated: $0.animated) }
            |> distinctUntilChanged(isEqual: { $0.result == $1.result })
            |> deliverOnMainQueue
        presentationDisposables.add(queries.start(next: { [weak self] update in
            let changed = update.result != previousQuery
            previousQuery = update.result
            guard changed, let self, let view = self.loomView else { return }
            self.updateHelperLayout()
            let anchor = self.ensureHelperAnchor(in: view)
            self.inputContextHelper.context(with: update.result, for: view, relativeView: anchor, animated: update.animated)
        }))

        var previousContext = contextChatInteraction.presentation
        let contextUpdates = contextChatInteraction.presentationUpdates |> distinctUntilChanged(isEqual: {
            $0.value.effectiveInput == $1.value.effectiveInput && $0.value.interfaceState.messageEffect == $1.value.interfaceState.messageEffect
        }) |> deliverOnMainQueue
        presentationDisposables.add(contextUpdates.start(next: { [weak self] update in
            let previous = previousContext
            previousContext = update.value
            self?.applyCaption(update.value, previous: previous, animated: update.animated)
        }))

        var previousChat = chatInteraction.presentation
        let chatUpdates = chatInteraction.presentationUpdates |> distinctUntilChanged(isEqual: {
            $0.value.slowMode == $1.value.slowMode && $0.value.sendPaidMessageStars == $1.value.sendPaidMessageStars
                && $0.value.effectiveInput == $1.value.effectiveInput
        }) |> deliverOnMainQueue
        presentationDisposables.add(chatUpdates.start(next: { [weak self] update in
            let previous = previousChat
            previousChat = update.value
            self?.applySendRestrictions(update.value, previous: previous)
        }))
    }

    private func applyCaption(_ value: ChatPresentationInterfaceState, previous: ChatPresentationInterfaceState, animated: Bool) {
        let input = value.effectiveInput
        let oldInput = previous.effectiveInput
        let changedEffect = value.interfaceState.messageEffect != previous.interfaceState.messageEffect
        if input.inputText != oldInput.inputText || input.attributes != oldInput.attributes || changedEffect {
            pendingActions.invalidate()
        }
        if input != oldInput {
            updateInput(value, animated: animated)
        }
        if changedEffect {
            effectControl?.refresh(animated: animated)
            publishStateIfReady()
        }
        if input != oldInput {
            textView.scrollToCursor()
        }
    }

    private func applySendRestrictions(_ value: ChatPresentationInterfaceState, previous: ChatPresentationInterfaceState) {
        if value.slowMode != previous.slowMode {
            if appFile == nil {
                setUrls(_urls)
            }
            publishStateIfReady()
        }
        if value.sendPaidMessageStars != previous.sendPaidMessageStars {
            publishStateIfReady()
        }
        if value.effectiveInput != previous.effectiveInput {
            textView.scrollToCursor()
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
                current = InputSwapSuggestionsPanel(inputView: textView, textContent: textView.scrollView.contentView, relativeView: view, window: context.window, context: context, presentation: resolvedTheme, highlightRect: { [weak self] range, whole in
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

    private func updateInput(_ state: ChatPresentationInterfaceState, animated: Bool) {
        let input = state.effectiveInput
        let textInputContextState = textInputStateContextQueryRangeAndType(input, includeContext: false)
        var cleanupSuggestions = true
        if let textInputContextState, textInputContextState.1.contains(.swapEmoji) {
            let stringRange = textInputContextState.0
            let range = NSRange(string: input.inputText, range: stringRange)
            if !input.isAnimatedEmoji(at: range) {
                let query = String(input.inputText[stringRange])
                let signal = InputSwapSuggestionsPanelItems(query, peerId: contextChatInteraction.peerId, context: context) |> deliverOnMainQueue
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
        if let peer = chatInteraction.peer, let (possibleQueryRange, possibleTypes, _) = textInputStateContextQueryRangeAndType(state, includeContext: false) {
            if (possibleTypes.contains(.mention) && (peer.isGroup || peer.isSupergroup)) || possibleTypes.contains(.emoji) || possibleTypes.contains(.emojiFast) {
                let query = String(state.inputText[possibleQueryRange])
                if let (updatedContextQueryState, updatedContextQuerySignal) = chatContextQueryForSearchMention(chatLocations: [chatInteraction.chatLocation], possibleTypes.contains(.emoji) ? .emoji(query, firstWord: false) : possibleTypes.contains(.emojiFast) ? .emoji(query, firstWord: true) : .mention(query: query, includeRecent: false), currentQuery: contextQueryState?.0, context: context, filter: .filterSelf(includeNameless: true, includeInlineBots: false)) {
                    contextQueryState?.1.dispose()
                    var inScope = true
                    var inScopeResult: ((ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?)?
                    contextQueryState = (updatedContextQueryState, (updatedContextQuerySignal |> deliverOnMainQueue).start(next: { [weak self] result in
                        guard let self else { return }
                        if Thread.isMainThread && inScope {
                            inScope = false
                            inScopeResult = result
                        } else {
                            self.inputInteraction.update(animated: true) {
                                $0.updatedInputQueryResult { previousResult in
                                    result(previousResult)
                                }
                            }
                        }
                    }))
                    inScope = false
                    if let inScopeResult {
                        inputInteraction.update(animated: true) {
                            $0.updatedInputQueryResult { previousResult in
                                inScopeResult(previousResult)
                            }
                        }
                    }
                }
            } else {
                contextQueryState?.1.dispose()
                inputInteraction.update(animated: true) { $0.updatedInputQueryResult { _ in nil } }
            }
        } else {
            contextQueryState?.1.dispose()
            inputInteraction.update(animated: true) { $0.updatedInputQueryResult { _ in nil } }
        }
    }

    private func currentPlaceholderKey() -> String {
        if rowEntries.count == 1, let first = rowEntries.first?.item {
            if let item = first as? MediaPreviewRowItem {
                if item.media.canHaveCaption {
                    return "PreviewSender.CaptionPlaceholder"
                }
            } else if first is MediaGroupPreviewRowItem {
                return "PreviewSender.CaptionPlaceholder"
            }
        }
        return "PreviewSender.CommentPlaceholder"
    }

    private func currentPlaceholderText() -> String {
        currentPlaceholderKey() == "PreviewSender.CaptionPlaceholder"
            ? L.previewSender.captionPlaceholder
            : L.previewSender.commentPlaceholder
    }

    func subscribeState(_ update: @escaping (Value) -> Void) -> () -> Void {
        stateUpdate = update
        if isReady {
            update(stateValueRecord())
        }
        return { [weak self] in
            self?.stateUpdate = nil
            self?.cleanup()
        }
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
        let preview = currentPreviewState
        let medias = stateValue.with { $0.medias }
        let options = isAppFile ? [] : cachedSenderOptions(_urls)
        let totalCount = isAppFile ? 1 : _urls.count
        var canCollage = !isAppFile && canCollagesFromUrl(_urls)
        switch sendingState.mode {
        case .media:
            canCollage = canCollage && options == [.media]
        case .archive:
            canCollage = false
        default:
            break
        }
        let peer = chatInteraction.peer
        let canSpoiler = !isAppFile && preview.map(canSendAsSpoiler) == true
        let isSingleVideo = !isAppFile && totalCount == 1 && sendingState.mode == .media && (medias.first as? TelegramMediaFile)?.isVideo == true
        let hasVideoCover = isSingleVideo && (medias.first as? TelegramMediaFile)?.videoCover != nil
        let cachedData = chatInteraction.presentation.cachedData as? CachedChannelData
        let canMakePaid = peer?.isChannel == true && cachedData?.flags.contains(.paidMediaAllowed) == true
        let isPreparing = !isAppFile && (senderOptionsPending || preview == nil || medias.contains(where: isPreviewPlaceholder))
        let canHaveCaption = isAppFile ? true : (medias.count == 1 ? medias[0].canHaveCaption : (sendingState.isCollage && !medias.isEmpty))
        let captionText = textView.string().trimmed
        let captionDirty = initialCaptionState != textView.inputTextState.textInputState().withUpdatedRange(0..<0)
        let captionLimit = Int(context.isPremium ? context.premiumLimits.caption_length_limit_premium : context.premiumLimits.caption_length_limit_default)
        let paidStarsValue = totalCount > 0 ? Int((chatInteraction.presentation.sendPaidMessageStars?.value ?? 0) * Int64(totalCount)) : 0
        let paidStarsText = paidStarsValue > 0 ? Int64(paidStarsValue).prettyNumber : ""
        let effectId = contextChatInteraction.presentation.interfaceState.messageEffect.map { String($0.effect.effectSticker.fileId.id) } ?? ""
        let sendMode: String
        switch chatInteraction.mode {
        case .scheduled:
            sendMode = "scheduled"
        case .history, .thread, .customChatContents:
            sendMode = "normal"
        case .pinned, .customLink, .preview:
            sendMode = "disabled"
        }
        let canScheduleInMenu: Bool
        switch chatInteraction.mode {
        case .history, .thread:
            canScheduleInMenu = peer?.isSecretChat != true
        default:
            canScheduleInMenu = false
        }
        let presentation = chatInteraction.presentation
        let canUseSendMenu = peer != nil && presentation.slowMode?.hasLocked != true && presentation.state == .normal
        let rows: [Value] = rowEntries.map { entry in
            .record([
                "id": .string(entry.id),
                "key": .string(entry.key),
                "height": .double(Double(entry.item.height)),
                "isArchive": .bool(entry.isArchive),
            ])
        }

        return .record([
            "ready": .bool(isReady),
            "isAppFile": .bool(isAppFile),
            "mode": .string(sendingState.mode.name),
            "isCollage": .bool(sendingState.isCollage),
            "isSpoiler": .bool(allMediaHaveSpoilers),
            "sort": .string(sendingState.sort.name),
            "payAmount": sendingState.payAmount.map { .int(Int($0)) } ?? .null,
            "canMedia": .bool(options.contains(.media)),
            "canCollage": .bool(canCollage),
            "canSpoiler": .bool(canSpoiler),
            "totalCount": .int(totalCount),
            "mediaCount": .int(isAppFile ? 1 : medias.count),
            "canHaveCaption": .bool(canHaveCaption),
            "hasPeer": .bool(peer != nil),
            "isSecretChat": .bool(isSecretChat),
            "isChannel": .bool(peer?.isChannel == true),
            "canMakePaid": .bool(canMakePaid),
            "isSingleVideo": .bool(isSingleVideo),
            "hasVideoCover": .bool(hasVideoCover),
            "sendLargePhotos": .bool(FastSettings.sendLargePhotos),
            "isPreparing": .bool(isPreparing),
            "isRenderingEdit": .bool(isRenderingEdit),
            "canCancelRender": .bool(renderCancelAction != nil),
            "pendingRenderSend": .bool(pendingRenderSend != nil),
            "captionLength": .int(captionText.length),
            "captionDirty": .bool(captionDirty),
            "captionPlaceholder": .string(currentPlaceholderKey()),
            "composerHeight": .double(Double(composerHeight)),
            "hasEmojiPicker": .bool(emoji != nil),
            "isPremium": .bool(context.isPremium),
            "captionLimit": .int(captionLimit),
            "paidMessageStars": .int(paidStarsValue),
            "paidMessageStarsText": .string(paidStarsText),
            "effectId": .string(effectId),
            "sendMode": .string(sendMode),
            "slowModeLocked": .bool(presentation.slowMode?.hasLocked == true),
            "slowModeActive": .bool(presentation.slowMode != nil),
            "totalBoostNeed": .int(Int(presentation.totalBoostNeed ?? 0)),
            "canSendSilent": .bool(peer != nil && peer?.id != context.account.peerId),
            "isSelfChat": .bool(peer?.id == context.peerId),
            "canScheduleWhenOnline": .bool(presentation.canScheduleWhenOnline),
            "canUseSendMenu": .bool(canUseSendMenu),
            "canScheduleInMenu": .bool(canScheduleInMenu),
            "hasMessageEffectsPanel": .bool(peer?.isUser == true && peer?.id != context.peerId),
            "rows": .list(rows),
            "singlePhoto": .bool(chatComposer && sendingState.mode == .media && totalCount == 1
                && rowEntries.count == 1 && medias.first is TelegramMediaImage),
            "empty": .bool(closedDueToEmpty),
        ])
    }
}

public enum PreviewSenderLoomLibrary {
    struct ScreenConfig {
        let state: [String: Value]
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let mediaMeasure: LoomNativeControlMeasure
        let images: LoomImageSource
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
        let onClose: () -> Void
    }

    private static let rowPrefix = "previewSender.row:"
    private static let effectPrefix = "previewSender.effect:"

    static func make(
        urls: [URL],
        chatInteraction: ChatInteraction,
        asMedia: Bool,
        attributedString: NSAttributedString?,
        presentation: TelegramPresentationTheme?,
        analyticsContext: AnalyticsContext?,
        openEditorOnAppear: Bool,
        storyAttachment: Bool,
        chatComposer: Bool
    ) -> ScreenConfig {
        let session = PreviewSenderSession(
            urls: urls,
            appFile: nil,
            chatInteraction: chatInteraction,
            asMedia: asMedia,
            attributedString: attributedString,
            presentation: presentation,
            analyticsContext: analyticsContext,
            storyAttachment: storyAttachment,
            chatComposer: chatComposer
        )
        return buildConfig(session: session, openEditorOnAppear: openEditorOnAppear)
    }

    static func make(
        appFile: TelegramMediaFile,
        chatInteraction: ChatInteraction,
        presentation: TelegramPresentationTheme?,
        analyticsContext: AnalyticsContext?
    ) -> ScreenConfig {
        let session = PreviewSenderSession(
            urls: [],
            appFile: appFile,
            chatInteraction: chatInteraction,
            asMedia: true,
            attributedString: nil,
            presentation: presentation,
            analyticsContext: analyticsContext
        )
        return buildConfig(session: session, openEditorOnAppear: false)
    }

    public static func attachJourney(_ journey: AnalyticsMediaJourney, to controller: ModalViewController) {
        guard let session = session(for: controller) else {
            journey.discard()
            return
        }
        session.analyticsMediaJourney = journey
    }

    public static func bindSendSourceValidation(_ isCurrent: @escaping () -> Bool, to controller: ModalViewController) -> Bool {
        guard let session = session(for: controller) else { return false }
        return session.bindSendSourceValidation(isCurrent)
    }

    public static func isPreviewSenderModal(_ controller: ViewController) -> Bool {
        (controller as? LoomModalController)?.screen.screenId == "media.preview_sender"
    }

    private static func session(for controller: ModalViewController) -> PreviewSenderSession? {
        guard let modal = controller as? LoomModalController, modal.screen.screenId == "media.preview_sender" else {
            return nil
        }
        return (modal.screen.images as? PreviewSenderImageSource)?.session
    }

    private static func buildConfig(session: PreviewSenderSession, openEditorOnAppear: Bool) -> ScreenConfig {
        let libraries = LoomLibraries([LoomTelegramLibraries.previewSender])
        libraries.implementSource("previewSender.state") { _, call, update in
            if let view = call.origin as? LoomView {
                session.attachLoomView(view)
            }
            return session.subscribeState(update)
        }
        libraries.implementAction("previewSender.setMode") { args, _ in
            session.setMode(args.first?.asString ?? "file")
        }
        libraries.implementAction("previewSender.setCollage") { args, _ in
            session.setCollage(args.first?.isTruthy ?? false)
        }
        libraries.implementAction("previewSender.toggleSpoiler") { _, _ in
            session.toggleSpoiler()
        }
        libraries.implementAction("previewSender.toggleSort") { _, _ in
            session.toggleSort()
        }
        libraries.implementAction("previewSender.togglePaid") { _, _ in
            session.togglePaid()
        }
        libraries.implementAction("previewSender.toggleLargePhotos") { _, _ in
            session.toggleLargePhotos()
        }
        libraries.implementAction("previewSender.editVideoCover") { _, _ in
            session.editVideoCover()
        }
        libraries.implementAction("previewSender.removeVideoCover") { _, _ in
            session.removeVideoCover()
        }
        libraries.implementAction("previewSender.openPrimaryEditor") { _, _ in
            session.openPrimaryEditor()
        }
        libraries.implementAction("previewSender.reorder") { args, _ in
            guard let from = args[0].asInt, let to = args[1].asInt else { return }
            session.reorderIndex(from: from, to: to)
        }
        libraries.implementAction("previewSender.showEmoji") { args, call in
            session.showEmoji(anchorId: args.first?.asString ?? "emojiButton", call: call)
        }
        libraries.implementAction("previewSender.cancelRender") { _, _ in
            session.cancelRender()
        }
        libraries.implementAction("previewSender.openSendMenu") { args, call in
            let event = args[0].asString ?? "sendMenuPicked"
            let anchor = args[1].asString ?? "sendButton"
            let fromEffect = args[2].isTruthy
            session.openSendMenu(event: event, anchorId: anchor, fromEffect: fromEffect, call: call)
        }
        libraries.implementAction("previewSender.prepareSend") { args, call in
            session.prepareSend(event: args.first?.asString ?? "sendResult", call: call)
        }
        libraries.implementAction("previewSender.returnKey") { args, call in
            session.returnKey(event: args.first?.asString ?? "enterPressed", call: call)
        }
        libraries.implementAction("previewSender.closeSent") { _, _ in
            session.closeSent()
        }
        libraries.implementAction("previewSender.confirmDiscard") { args, call in
            session.confirmDiscard(event: args.first?.asString ?? "discardConfirmed", call: call)
        }
        libraries.implementAction("previewSender.send") { args, call in
            let event = args[0].asString ?? "sendResult"
            let silent = args[1].isTruthy
            let schedule = args[2].asString ?? ""
            let spoiler: Bool?
            if case let .bool(value) = args[3] {
                spoiler = value
            } else {
                spoiler = nil
            }
            let via = args[4].asString ?? "unknown"
            session.send(event: event, silent: silent, schedule: schedule, asSpoiler: spoiler, viaName: via, call: call)
        }
        libraries.implementAction("previewSender.shakeCaption") { args, _ in
            session.shakeCaption(selectAll: args.first?.isTruthy ?? false)
        }
        libraries.implementAction("previewSender.slowModeTooltip") { args, call in
            session.showSlowModeTooltip(anchorId: args[0].asString ?? "sendButton", text: args[1].asString ?? "", call: call)
        }
        libraries.implementAction("previewSender.openCaptionLimitPremium") { args, _ in
            session.openCaptionLimitPremium(length: args.first?.asInt ?? 0)
        }
        libraries.implementAction("previewSender.boostToUnrestrict") { _, _ in
            session.boostToUnrestrict()
        }
        libraries.implementAction("previewSender.trackStep") { args, _ in
            session.trackStep(args.first?.asString ?? "")
        }
        libraries.implementAction("previewSender.prepareClose") { _, _ in
            session.prepareClose()
        }

        let images = PreviewSenderImageSource(session: session, base: (session.context as? LoomUIContextProviding)?.loomImages)

        let media: LoomNativeControlFactory = { element, _ in
            let name = element.style.image
            if name.hasPrefix(rowPrefix) {
                let key = String(name.dropFirst(rowPrefix.count))
                return PreviewSenderRowControl(key: key, session: session)
            }
            if name.hasPrefix("previewSender.photo:") {
                let key = String(name.dropFirst("previewSender.photo:".count))
                return PreviewSenderRowControl(key: key, session: session, singlePhoto: true)
            }
            if name == "previewSender.caption" {
                return PreviewSenderCaptionControl(session: session)
            }
            if name.hasPrefix(effectPrefix) {
                return PreviewSenderEffectControl(session: session)
            }
            if name == "previewSender.dropzone" {
                return PreviewSenderDropControl(session: session)
            }
            return nil
        }

        let mediaMeasure: LoomNativeControlMeasure = { element, width in
            let name = element.style.image
            if name.hasPrefix(rowPrefix) {
                let key = String(name.dropFirst(rowPrefix.count))
                if let item = session.rowItem(forKey: key) {
                    return CGSize(width: width, height: item.height)
                }
            }
            return nil
        }

        let modal = makeModal(caption: { [weak session] in session?.textView.inputView }) { screen, controller in
            screen.analyticsContext = session.analyticsContext
            controller.analyticsContext = session.analyticsContext
            controller.onAppear = { [weak session] modal in
                session?.handleAppear(modal: modal)
            }
            session.attach(modal: controller)
        }

        return ScreenConfig(
            state: openEditorOnAppear ? ["openEditor": .bool(true)] : [:],
            libraries: libraries,
            media: media,
            mediaMeasure: mediaMeasure,
            images: images,
            modal: modal,
            onClose: { [weak session] in
                session?.cleanup()
            }
        )
    }

    static func makeModal(
        caption: @escaping () -> NSView?,
        configure: @escaping (LoomScreenController, LoomModalController) -> Void
    ) -> (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController {
        return { screen, interactions, size in
            let controller = LoomModalController(screen, modalInteractions: interactions, size: size)
            screen.hostedTextInputResponder = {
                guard let input = caption(), input.window != nil else { return nil }
                return input
            }
            configure(screen, controller)
            return controller
        }
    }
}
