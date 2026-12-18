import BasicAlerts
import ChatPermissions
import FoundationUtils
import AppAnalytics
import ChatHistoryModel
import Cocoa
import ColorPalette
import CoreText
import ImageDecodeXPC
import ImageIO
import InAppSettings
import InlineStickerLayer
import FilePanelHooks
import FeatureNavigation
import InputDataUI
import InputTextView
import InputView
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import Strings
import SwiftSignalKit
import HostedRows
import TGUIKit
import TelegramContext
import InlineStickers
import TelegramCore
import LottiePlayer
import TelegramMediaResources
import TelegramMediaImages
import StickerPreview
import MediaSenderTypes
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

    var preparationKey: PreviewSenderSendingState {
        .init(mode: mode, isCollage: isCollage, isSpoiler: false, sort: sort, payAmount: payAmount)
    }

    func canHaveSpoiler(_ media: Media) -> Bool {
        mode == .media && payAmount == nil && Sender.canHaveSpoiler(media)
    }

    func isSpoiler(_ url: URL, media: Media) -> Bool {
        canHaveSpoiler(media) && (spoilerOverrides[url] ?? isSpoiler)
    }

    func withToggledSpoiler(_ url: URL, media: Media) -> PreviewSenderSendingState {
        var updated = self
        updated.spoilerOverrides[url] = !isSpoiler(url, media: media)
        return updated
    }

    func withSpoilerOverrides(keptFor urls: [URL]) -> PreviewSenderSendingState {
        let kept = Set(urls)
        var updated = self
        updated.spoilerOverrides = spoilerOverrides.filter { kept.contains($0.key) }
        return updated
    }

    func withSpoilerOverride(movedFrom url: URL, to new: URL) -> PreviewSenderSendingState {
        var updated = self
        let value = updated.spoilerOverrides.removeValue(forKey: url)
        updated.spoilerOverrides[new] = value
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

private struct PreviewSenderMediaState: Equatable {
    let urls: [URL]
    let medias: [Media]
    let currentState: PreviewSenderSendingState
    let editedData: [URL: OpaqueEditedImageData]
    let renderingPreviews: [URL: CGImage]

    init(
        urls: [URL],
        medias: [Media],
        currentState: PreviewSenderSendingState,
        editedData: [URL: OpaqueEditedImageData],
        renderingPreviews: [URL: CGImage] = [:]
    ) {
        self.urls = urls
        self.medias = medias
        self.currentState = currentState
        self.editedData = editedData
        self.renderingPreviews = renderingPreviews
    }

    func withUpdatedEditedData(_ f: ([URL: OpaqueEditedImageData]) -> [URL: OpaqueEditedImageData]) -> PreviewSenderMediaState {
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

    func matchesArchiveSelection(_ urls: [URL], mode: PreviewSenderSendingState.Mode) -> Bool {
        guard currentState.mode == .archive || mode == .archive else { return true }
        return currentState.mode == mode && self.urls == urls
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

func preparePreviewArchive(files: [URL], previous: ArchiverSenderContainer?, in parent: URL = FileManager.default.temporaryDirectory) throws -> ArchiverSenderContainer {
    if let previous, previous.files == files {
        return previous
    }

    let manager = FileManager.default
    let directory = parent.appendingPathComponent("tg_temp_archive_\(UUID().uuidString)", isDirectory: true)
    try manager.createDirectory(at: directory, withIntermediateDirectories: false)
    do {
        for file in files {
            let name = file.lastPathComponent as NSString
            var destination = directory.appendingPathComponent(file.lastPathComponent)
            var suffix = 1
            while manager.fileExists(atPath: destination.path) {
                let ext = name.pathExtension
                let candidate = "\(name.deletingPathExtension) (\(suffix))" + (ext.isEmpty ? "" : ".\(ext)")
                destination = directory.appendingPathComponent(candidate)
                suffix += 1
            }
            try manager.copyItem(at: file, to: destination)
        }
        return ArchiverSenderContainer(path: directory.path, files: files)
    } catch {
        try? manager.removeItem(at: directory)
        throw error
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
    private var effectView: NSView?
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

    func update(effect: ChatInterfaceMessageEffect?, context: any AccountContextProtocol, chatSession: any PreviewSenderChatSession, animated: Bool) {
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
        guard let current = PreviewSenderChatHooks.shared.makeMessageEffectView(context.account, effect.effect.effectSticker._parse(), NSMakeSize(16, 16)) else { return }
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
                chatSession.removeContextMessageEffectRect()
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
        hostView.update(effect: session.currentMessageEffect, context: session.context, chatSession: session.chatSession, animated: animated)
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
    let chatSession: any PreviewSenderChatSession
    let resolvedTheme: TelegramPresentationTheme
    let analyticsContext: AnalyticsContext
    private(set) var appFile: TelegramMediaFile?
    let asMedia: Bool
    let attributedString: NSAttributedString?
    let emojies: PreviewSenderEmojies?
    var emoji: ViewController? { emojies?.controller }
    let textView: UITextView

    private var mediaJourney: AnalyticsMediaJourney?
    private var sendSourceValidation: (() -> Bool)?
    private let pendingActions = PreviewSenderPendingActions()
    private let pasteActions = PreviewSenderPendingActions()
    private let attachmentEdits = PreviewSenderAttachmentEdits()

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
    private let archiverStatusesDisposable = MetaDisposable()
    private let appFilePromoteDisposable = MetaDisposable()
    private var promotedAppFileUrls: [URL] = []

    private var temporaryInputState: ChatTextInputState?
    private var initialCaptionState = ChatTextInputState()
    private var textInputSuggestionsView: InputSwapSuggestionsPanel?

    private var _urls: [URL]
    private var previews: [String: String] = [:]
    private var sendingState: PreviewSenderSendingState = .init(mode: .file, isCollage: FastSettings.isNeedCollage, isSpoiler: false, sort: .down, payAmount: nil)
    private var senderOptionsCache: (key: [String], value: [PreviewOptions])?
    private var senderOptionsPending = false
    private var lockInteractiveChanges = false
    private var editedVideos: [URL: Any] = [:]
    private var archiveReady: [MediaResourceId: Bool] = [:]
    private var cachedArchiveResources: [LocalFileArchiveMediaResource] = []
    private let unpresentedArchivePaths = Atomic<Set<String>>(value: [])
    private var isRenderingEdit = false
    private var renderCancelAction: (() -> Void)?
    private var pendingRenderSend: (() -> Void)?
    private var agentCaptionBypass = false
    private var agentCaption: (token: Int, disposable: MetaDisposable, glow: (any PreviewSenderAgentGlowHost)?)?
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

    private final class WeakBox<T: AnyObject> {
        weak var value: T?
        init(_ value: T) { self.value = value }
    }

    var currentMessageEffect: ChatInterfaceMessageEffect? {
        chatSession.contextMessageEffect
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
        attributedString: NSAttributedString?,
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
        self.attributedString = appFile != nil ? nil : attributedString
        if appFile != nil {
            self._urls = []
        } else {
            self._urls = urls.filter { FileManager.default.fileExists(atPath: $0.path) }.uniqueElements
        }
        self.emojies = AppActions.perform(.previewSenderMakeEmojies, context, presentation ?? theme) ?? nil
        self.textView = UITextView(frame: NSMakeRect(0, 0, 202, 34))
        super.init()

        self.chatSession.setInheritedAnalyticsContext(resolvedAnalytics)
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
        chatSession.disposeContextQuery()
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

        if let attributedString {
            textView.set(.init(attributedText: stateAttributedStringForText(attributedString), selectionRange: attributedString.length ..< attributedString.length))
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
            self?.chatSession.appendContextAttributedText(.initialize(string: emoji))
            if let window = self?.textView.window ?? self?.hostModal?.window {
                _ = window.makeFirstResponder(self?.textView.inputView)
            }
        }, { [weak self] sticker, _, _, _, _ in
            let text = (sticker.file._parse().customEmojiText ?? sticker.file._parse().stickerText ?? clown).fixed
            self?.chatSession.appendContextAttributedText(.makeAnimated(sticker.file._parse(), text: text))
            if let window = self?.textView.window ?? self?.hostModal?.window {
                _ = window.makeFirstResponder(self?.textView.inputView)
            }
        }, chatSession.contextUnderlyingObject)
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
            self?.chatSession.hasContextQueryResult == true ? .rejected : .invokeNext
        }, with: self, for: .UpArrow, priority: .modal)

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.chatSession.hasContextQueryResult == true ? .rejected : .invokeNext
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

        let isSecretRelated = chatSession.peerId.namespace == Namespaces.Peer.SecretChat
        let previousMedias = Atomic<[PreviewSenderPreparedMedia]>(value: [])
        let unpresentedArchivePaths = self.unpresentedArchivePaths
        actionsDisposable.add(ActionDisposable {
            prepareQueue.async {
                for path in unpresentedArchivePaths.swap([]) {
                    try? FileManager.default.removeItem(atPath: path)
                }
            }
        })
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
        let urlsTransition: Signal<(UpdateTransition<Media>, [URL], PreviewSenderSendingState, [PreviewSenderPreparedMedia], [PreviewSenderMediaPreparation]), NoError> = urlSignal |> mapToSignal { [weak self] urlsAndState -> Signal<([PreviewSenderPreparedMedia], [URL], PreviewSenderSendingState), NoError> in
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
                let previous = previousMedias.with { $0.first?.container as? ArchiverSenderContainer }
                do {
                    let archive = try preparePreviewArchive(files: urls, previous: previous)
                    if archive !== previous {
                        _ = unpresentedArchivePaths.modify { $0.union([archive.path]) }
                    }
                    containers.append(archive)
                } catch {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, !self.pendingActions.isClosed, !self.sent, self._urls == urls, self.sendingState.mode == .archive else { return }
                        self.pendingRenderSend = nil
                        self.updateInteractiveState { $0.withUpdatedMode(.file) }
                        alert(for: self.context.window, info: L.message.statusArchiveFailed)
                    }
                    return .complete()
                }
            }
            let effectiveCollage = state.isCollage && urls.count > 1
            let cacheKey = state.withUpdatedIsCollage(effectiveCollage).preparationKey
            let previews = buildPreviewMedias(containers: containers, savedState: savedStateMedias.with { $0[cacheKey] }, isCollage: effectiveCollage, previews: urlsAndState.previews)
            return .single((previews, urls, state))
        } |> map { [weak self] previews, urls, state in
            guard let self else {
                return (UpdateTransition(deleted: [], inserted: [], updated: []), urls, state, previews, [])
            }
            let effectiveCollage = state.isCollage && urls.count > 1
            let (transition, preparations) = preparePreviewMedias(left: previousMedias.swap(previews), right: previews, isSecretRelated: isSecretRelated, isCollage: effectiveCollage, account: self.context.account, placeholderResource: placeholderResource)
            return (transition, urls, state, previews, preparations)
        }

        actionsDisposable.add(urlsTransition.start(next: { transition, urls, state, previews, preparations in
            updateState {
                $0.apply(transition: transition, urls: urls, state: state)
            }
            let cacheState = state.withUpdatedIsCollage(state.isCollage && urls.count > 1)
            _ = savedStateMedias.modify { current in
                var current = current
                current[cacheState.preparationKey] = previews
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
            var state = PreviewSenderSendingState(mode: mediaMode, isCollage: canCollage && (FastSettings.isNeedCollage || self.chatSession.slowMode != nil), isSpoiler: false, sort: .down, payAmount: nil)
            if self.chatSession.slowMode != nil {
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
        let state = mediaState.currentState
        let medias = mediaState.medias

        let archiveResources: [LocalFileArchiveMediaResource] = medias.compactMap { media in
            guard let file = media as? TelegramMediaFile, let resource = file.resource as? LocalFileArchiveMediaResource else {
                return nil
            }
            return resource
        }
        guard mediaState.matchesArchiveSelection(_urls, mode: sendingState.mode) else { return }
        for resource in archiveResources where !cachedArchiveResources.contains(where: { $0.id == resource.id }) {
            _ = unpresentedArchivePaths.modify { $0.subtracting([resource.path]) }
            cachedArchiveResources.append(resource)
        }
        let archiveIds: [MediaResourceId] = archiveResources.map { $0.id }
        archiverStatusesDisposable.set((combineLatest(archiveResources.map { PreviewSenderChatHooks.shared.archiveResourceReady($0) }) |> deliverOnMainQueue).start(next: { [weak self] statuses in
            guard let self else { return }
            self.archiveReady.removeAll()
            for i in 0 ..< archiveIds.count {
                self.archiveReady[archiveIds[i]] = statuses[i]
            }
        }))

        sendingState = state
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
                        spoilers: zip(urls, collage).map { isAttachmentSpoiler(state, $0.0, $0.1.media[0]) },
                        payAmount: state.payAmount,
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
                        isSpoiler: isAttachmentSpoiler(state, url, media),
                        payAmount: state.payAmount,
                        renderingPreview: mediaState.renderingPreviews[url],
                        maxSingleHeight: singleMax,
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

    private var canHideAttachments: Bool {
        appFile == nil && !chatSession.isSecretChat
    }

    private func isAttachmentSpoiler(_ state: PreviewSenderSendingState, _ url: URL, _ media: Media) -> Bool {
        canHideAttachments && state.isSpoiler(url, media: media)
    }

    private func spoilerAttachments(_ preview: PreviewSenderMediaState) -> (eligible: Int, hidden: Int) {
        guard canHideAttachments, preview.urls.count == preview.medias.count else { return (0, 0) }
        var eligible = 0
        var hidden = 0
        for (url, media) in zip(preview.urls, preview.medias) where sendingState.canHaveSpoiler(media) {
            eligible += 1
            if sendingState.isSpoiler(url, media: media) {
                hidden += 1
            }
        }
        return (eligible, hidden)
    }

    private func replaceUrl(at index: Int, with new: URL) {
        guard _urls.indices.contains(index) else { return }
        sendingState = sendingState.withSpoilerOverride(movedFrom: _urls[index], to: new)
        var updated = _urls
        updated[index] = new
        setUrls(updated)
    }

    private func setUrls(_ newUrls: [URL]) {
        let uniqueUrls = newUrls.uniqueElements
        if _urls != uniqueUrls { pendingActions.invalidate() }
        _urls = uniqueUrls
        sendingState = sendingState.withSpoilerOverrides(keptFor: _urls)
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

    private func reorderUrls(from: URL, to: URL) {
        guard let fromIndex = _urls.firstIndex(of: from), let toIndex = _urls.firstIndex(of: to) else { return }
        reorderIndex(from: fromIndex, to: toIndex)
    }

    func reorderIndex(from: Int, to: Int) {
        guard _urls.indices.contains(from), _urls.indices.contains(to), from != to else { return }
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

    private func canAcceptAdditionalMedia() -> Bool {
        guard let file = appFile else { return true }
        return file.isAnimated || file.isVideo
    }

    private func promoteAppFileAndInsert(_ list: [URL], route: AnalyticsMediaJourney.Spec.Step) {
        guard !pendingActions.isClosed, !sent, let file = appFile, canAcceptAdditionalMedia(), !list.isEmpty else { return }
        let mediaBox = context.account.postbox.mediaBox
        appFilePromoteDisposable.set((mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] data in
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
                try FileManager.default.copyItem(atPath: data.path, toPath: tempUrl.path)
            } catch {
                NSSound.beep()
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
        if appFile != nil {
            promoteAppFileAndInsert(list, route: route)
            return
        }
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
        guard !pendingActions.isClosed, !sent, canAcceptAdditionalMedia() else { return nil }
        let dropAction = chatSession.captureDeferredSendAction()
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
        let chatAction = chatSession.captureDeferredSendAction()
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
        let medias = stateValue.with { $0.medias }
        let mediaUrls = stateValue.with { $0.urls }
        guard !isRenderingEdit, let pending = pendingRenderSend, mediaUrls == _urls, !medias.contains(where: isPreviewPlaceholder) else { return }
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
        let attachments = spoilerAttachments(stateValue.with { $0 })
        let hideAll = attachments.eligible == 0 || attachments.hidden < attachments.eligible
        analyticsMediaJourney?.step(.toggleSpoiler)
        updateInteractiveState { $0.withUpdatedIsSpoiler(hideAll) }
    }

    func toggleAttachmentSpoiler(_ path: String) {
        guard !pendingActions.isClosed, !sent, canHideAttachments, let url = _urls.first(where: { $0.path == path }) else { return }
        let preview = stateValue.with { $0 }
        guard preview.urls == _urls, preview.urls.count == preview.medias.count, let index = preview.urls.firstIndex(of: url) else { return }
        let media = preview.medias[index]
        guard sendingState.canHaveSpoiler(media), !isPreviewPlaceholder(media) else { return }
        sendingState = sendingState.withToggledSpoiler(url, media: media)
        pendingActions.invalidate()
        analyticsMediaJourney?.step(.toggleSpoiler)
        urlsAndStateValue.set(PreviewSenderUrlAndState(urls: _urls, state: sendingState, previews: previews))
    }

    func attachment(rowKey: String, point: NSPoint) -> Value {
        guard let entry = rowEntries.first(where: { $0.key == rowKey }), !entry.isArchive else { return .null }
        let url: URL?
        if entry.item is MediaGroupPreviewRowItem {
            url = (rowControls[rowKey]?.value?.rowView as? MediaGroupPreviewRowView)?.attachmentUrl(at: point)
        } else {
            url = _urls.first(where: { "single_\($0.path)" == rowKey })
        }
        let preview = stateValue.with { $0 }
        guard let url, preview.urls.count == preview.medias.count, let index = preview.urls.firstIndex(of: url) else { return .null }
        let media = preview.medias[index]
        let canHide = canHideAttachments && preview.currentState.canHaveSpoiler(media) && !isPreviewPlaceholder(media)
        return .record([
            "id": .string(url.path),
            "canSpoiler": .bool(canHide),
            "spoiler": .bool(canHide && preview.currentState.isSpoiler(url, media: media)),
        ])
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
            let dimensions: SelectionRectDimensions? = media.dimensions.map { SelectionRectDimensions.bestDimension(for: $0.size) }
            let resultAction = self.chatSession.captureDeferredSendAction()
            let active = Atomic(value: true)
            let loadCompletion: (ModalViewController?) -> Void = { [weak self] editor in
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
                showModal(with: editor, for: self.context.window, animationType: .scaleCenter)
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
        guard let peer = chatSession.peer else { return false }
        let sticker = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 0), partialReference: nil, resource: LocalFileMediaResource(fileId: 0), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil)], alternativeRepresentations: [])
        return peer.canSendMessage(chatSession.isThreadMode, media: sticker, threadData: chatSession.threadInfo, cachedData: chatSession.cachedData)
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
                            self.context.engine.accountData.addAppLogEvent(time: Date().timeIntervalSince1970, type: AppLogEvents.imageEditor.rawValue, peerId: self.context.peerId, data: [:])
                        }
                        return true
                    },
                    retryEditing: {
                        edit.retryEditing()
                    }
                )
                guard let editor = PreviewSenderImageEditorHooks.shared.makePaintCanvasModal(request) else {
                    return
                }
                self.analyticsMediaJourney?.step(.openEditor)
                showModal(with: editor, for: self.context.window, animationType: .scaleCenter)
            } else {
                let active = Atomic(value: true)
                guard let editor = AppActions.perform(.previewSenderMakeEditImageModal, self.context, (originalUrl, existingData, self.canSendStickers, true, image, self.analyticsContext, { [weak self] new, editedData in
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
                        self.replaceUrl(at: index, with: new)
                        self.analyticsMediaJourney?.step(.applyEditor)
                        self.context.engine.accountData.addAppLogEvent(time: Date().timeIntervalSince1970, type: AppLogEvents.imageEditor.rawValue, peerId: self.context.peerId, data: [:])
                    }
                }, { [weak self] in
                    guard edit.cancel(), chatAction.takeIfCurrent() else { return }
                    self?.analyticsMediaJourney?.step(.cancelEditor)
                }, {
                    _ = active.swap(false)
                })) ?? nil else { return }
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
        guard let editor = AppActions.perform(.previewSenderMakeVideoEditorModal, context, (url, editedVideos[url], storyAttachment, analyticsContext, onCancelled, completion)) ?? nil else {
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
        guard let peer = chatSession.peer else { return }
        if let slowMode = chatSession.slowMode, slowMode.hasLocked { return }
        if !chatSession.isNormalState { return }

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
            }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_mute")))
        }
        if chatSession.isHistoryOrThreadMode {
            if fromEffect {
                items.append(ContextMenuItem(L.modal.remove, handler: { [weak self] in
                    self?.chatSession.setContextMessageEffect(nil)
                }, itemMode: .destruct, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_clear_history")))
            } else if !peer.isSecretChat {
                let text = peer.id == context.peerId ? L.chat.sendSetReminder : L.chat.sendScheduledMessage
                items.append(ContextMenuItem(text, handler: {
                    call.send(event, [.string("schedule")])
                }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_schedule_message")))

                if peer.id != context.peerId, chatSession.canScheduleWhenOnline {
                    items.append(ContextMenuItem(L.chat.sendSendWhenOnline, handler: {
                        call.send(event, [.string("online")])
                    }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_online")))
                }

                if spoilerAttachments(stateValue.with { $0 }).eligible > 0 {
                    items.append(ContextMenuItem(L.previewSender.sendAsSpoiler, handler: {
                        call.send(event, [.string("spoiler")])
                    }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_send_spoiler")))
                }
            }
        }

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

            let panel = PreviewSenderChatHooks.shared.makeMessageEffectsPanel(context, peerId, reactions, selectedItems, current, resolvedTheme, L.chat.contextMessageEffectAdd, openPremium, updateEffect)

            let menu = ContextMenu(bottomAnchor: true)
            if peer.isUser, peer.id != context.peerId, let panel {
                menu.topWindow = panel
            }
            for item in items {
                menu.addItem(item)
            }
            AppMenu.show(menu: menu, event: triggerEvent, for: anchorControl)
        })
    }

    private func mediaSendFlightRect() -> (NSView, NSRect)? {
        guard let view = loomView else { return nil }
        var rect: NSRect?
        for entry in rowEntries {
            guard let rowView = rowControls[entry.key]?.value?.rowView else { continue }
            for subview in rowView.subviews where PreviewSenderChatHooks.shared.isMediaContentView(subview) && !subview.isHidden {
                let frame = view.convert(subview.bounds, from: subview)
                rect = rect.map { $0.union(frame) } ?? frame
            }
        }
        guard let rect else { return nil }
        let visibleBounds = NSRect(x: 0, y: 44, width: view.bounds.width, height: max(0, view.bounds.height - (composerHeight + 60)))
        return (view, rect.intersection(visibleBounds))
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
        if appFile == nil, isRenderingEdit || stateValue.with({ $0.urls }) != _urls {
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

        if let appFile {
            let inputState = textView.interactions.presentation
            var input = inputState.textInputState().subInputState(from: NSMakeRange(0, inputState.inputText.length))
            if input.attributes.isEmpty {
                input = ChatTextInputState(inputText: input.inputText.trimmed)
            }
            let caption: ChatTextInputState? = input.inputText.isEmpty ? nil : input
            sent = true
            pendingActions.invalidate()
            if atDate == nil, let source = mediaSendFlightRect() {
                chatSession.launchMediaSendFlight(view: source.0, rect: source.1)
            }
            chatSession.sendAppFile(appFile, silent: silent, caption: caption, atDate: atDate)
            emoji?.popover?.hide()
            cleanup()
            call.send(event, [.string("sent"), .string("")])
            return
        }

        let preview = stateValue.with { $0 }
        let state = preview.currentState
        let medias = preview.medias
        if !preview.matchesArchiveSelection(_urls, mode: sendingState.mode) || medias.contains(where: isPreviewPlaceholder) {
            analyticsMediaJourney?.submissionBlocked(.preparation)
            call.send(event, [.string("sourceInvalid"), .string("")])
            return
        }

        let slowMode = chatSession.slowMode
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

        let peer = chatSession.peer
        var permissions: [(String, Int)] = []
        for i in 0 ..< medias.count {
            if let media = medias[i] as? TelegramMediaFile, let resource = media.resource as? LocalFileArchiveMediaResource {
                if archiveReady[resource.id] != true {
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

        var input = inputState.textInputState().subInputState(from: NSMakeRange(0, inputState.inputText.length))
        if input.attributes.isEmpty {
            input = ChatTextInputState(inputText: input.inputText.trimmed)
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
                textView.shake(beep: true)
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

        let canHide = canHideAttachments
        let spoilers: [Bool] = preview.urls.count == medias.count ? zip(preview.urls, medias).map { url, media in
            canHide && state.canHaveSpoiler(media) && (asSpoiler ?? state.isSpoiler(url, media: media))
        } : []
        let spoilerIndices: (Int, Int) -> Set<Int> = { start, count in
            Set((0 ..< count).filter { spoilers.indices.contains(start + $0) && spoilers[start + $0] })
        }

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
            let batchCount = state.isCollage && medias.count > 1 ? medias.chunks(10).count : 1
            self.analyticsMediaJourney?.selected(count: self._urls.count, mode: state.analyticsMode)
            let submission = self.analyticsMediaJourney?.beginSubmission(parts: batchCount + 1, via: via, scheduled: atDate != nil, silent: silent)
            self.chatSession.sendMessageObserved(silent: silent, atDate: atDate, effect: effect, submission: submission, part: 0)
            if atDate == nil, let source = self.mediaSendFlightRect() {
                self.chatSession.launchMediaSendFlight(view: source.0, rect: source.1)
            }
            if state.isCollage && medias.count > 1 {
                let collages = medias.chunks(10)
                let captionCollage = (medias.firstIndex(where: { $0.isInteractiveMedia }) ?? medias.count - 1) / 10
                for (index, collage) in collages.enumerated() {
                    guard self.validateSendSource() else {
                        submission?.discard()
                        self.cleanup()
                        call.send(event, [.string("sent"), .string("")])
                        return
                    }
                    let caption = index == captionCollage || state.payAmount != nil ? input : ChatTextInputState()
                    self.chatSession.sendMediasObserved(makeMedia(collage, true), input: caption, isCollage: state.isCollage && state.payAmount == nil, additionalMessage: additionalMessage, silent: silent, atDate: atDate, isSpoiler: false, spoilerIndices: spoilerIndices(index * 10, collage.count), effect: effect, leadingText: state.sortValue == .up, submission: submission, part: index + 1)
                    additionalMessage = nil
                }
            } else {
                guard self.validateSendSource() else {
                    submission?.discard()
                    self.cleanup()
                    call.send(event, [.string("sent"), .string("")])
                    return
                }
                self.chatSession.sendMediasObserved(makeMedia(medias, false), input: input, isCollage: false, additionalMessage: additionalMessage, silent: silent, atDate: atDate, isSpoiler: false, spoilerIndices: spoilerIndices(0, medias.count), effect: effect, leadingText: state.sortValue == .up, submission: submission, part: 1)
            }
            self.emoji?.popover?.hide()
            self.cleanup()
            call.send(event, [.string("sent"), .string("")])
        }

        let messagesCount = medias.count + (additionalMessage != nil ? 1 : 0)
        if messagesCount > 0, let payStars = chatSession.sendPaidMessageStars, let peer = chatSession.peer, let starsState = chatSession.starsState {
            let starsPrice = Int(payStars.value * Int64(messagesCount))
            let amountText = L.star.listItemCount(starsPrice)
            if !chatSession.alwaysPaidMessage {
                let messageCountText = L.chat.payStarsConfirmMedias(messagesCount)
                analyticsMediaJourney?.step(.openConfirmation)
                PreviewSenderChatHooks.shared.verifyChatSendPayment(context.window, L.chat.payStarsConfirmTitle, L.chat.payStarsConfirmText(peer.displayTitle, amountText, amountText, messageCountText), L.chat.payStarsConfirmPayMedia(messagesCount), L.chat.payStarsConfirmCheckbox, submissionContext, { [weak self] result in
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
              let transformed = PreviewSenderChatHooks.shared.transformAgentCaption(chatSession.peerId, state) else {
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
        popoverAnchor?.removeFromSuperview()
        popoverAnchor = nil
        helperAnchor?.removeFromSuperview()
        helperAnchor = nil
        registeredWindow?.removeAllHandlers(for: self)
        registeredWindow = nil
    }

    private func handleCaptionUpdated(_ state: Updated_ChatTextInputState) {
        chatSession.setContextEffectiveInput(state.textInputState())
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
        let chatAction = chatSession.captureDeferredSendAction()
        let subscription = MetaDisposable()
        pasteDisposable.set(subscription)
        guard !pendingActions.isClosed, !sent, pasteAction.isCurrent, chatAction.isAvailable() else { return }
        subscription.set(analyticsContext.preservingPresentation(signal |> deliverOnMainQueue).start(next: { [weak self] urls in
            guard let self, !self.pendingActions.isClosed, !self.sent, pasteAction.take(), chatAction.takeIfCurrent() else { return }
            completion(urls)
        }))
    }

    private func processPaste(_ pasteboard: NSPasteboard) -> Bool {
        guard !pendingActions.isClosed, !sent else { return false }
        let result = PreviewSenderChatHooks.shared.canProcessPasteboard(pasteboard, context)
        let pasteRtf: () -> Bool = { [weak self] in
            guard let self, !self.pendingActions.isClosed, !self.sent else { return false }
            if let data = pasteboard.data(forType: .kInApp) {
                let decoder = AdaptedPostboxDecoder()
                if let decoded = try? decoder.decode(ChatTextInputState.self, from: data) {
                    let state = decoded.unique(isPremium: self.context.isPremium)
                    self.chatSession.appendContextAttributedText(state.attributedString())
                    return true
                }
            }
            if let imported = PreviewSenderChatHooks.shared.pasteboardAttributedText(pasteboard) {
                self.richTextImportDisposable.paste(imported, chatSession: self.chatSession) { [weak self] attributed, insert in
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
            effectControl?.refresh(animated: animated)
            publishStateIfReady()
        }
        if input != oldInput {
            textView.scrollToCursor()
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
        let peer = chatSession.peer
        let isSecretChat = chatSession.isSecretChat
        let spoilers = spoilerAttachments(stateValue.with { $0 })
        let canSpoiler = !isAppFile && options.contains(.media) && sendingState.mode == .media && !isSecretChat && sendingState.payAmount == nil && spoilers.eligible > 0
        let isSingleVideo = !isAppFile && totalCount == 1 && sendingState.mode == .media && (medias.first as? TelegramMediaFile)?.isVideo == true
        let hasVideoCover = isSingleVideo && (medias.first as? TelegramMediaFile)?.videoCover != nil
        let cachedData = chatSession.cachedData as? CachedChannelData
        let canMakePaid = peer?.isChannel == true && cachedData?.flags.contains(.paidMediaAllowed) == true
        let isPreparing = !isAppFile && (senderOptionsPending || medias.contains(where: isPreviewPlaceholder))
        let canHaveCaption = isAppFile ? true : (medias.count == 1 ? medias[0].canHaveCaption : (sendingState.isCollage && !medias.isEmpty))
        let captionText = textView.string().trimmed
        let captionDirty = initialCaptionState != textView.inputTextState.textInputState().withUpdatedRange(0..<0)
        let captionLimit = Int(context.isPremium ? context.premiumLimits.caption_length_limit_premium : context.premiumLimits.caption_length_limit_default)
        let paidStarsValue = totalCount > 0 ? Int((chatSession.sendPaidMessageStars?.value ?? 0) * Int64(totalCount)) : 0
        let paidStarsText = paidStarsValue > 0 ? Int64(paidStarsValue).prettyNumber : ""
        let effectId = chatSession.contextMessageEffect.map { String($0.effect.effectSticker.fileId.id) } ?? ""
        let sendMode: String
        switch chatSession.sendMode {
        case .scheduled:
            sendMode = "scheduled"
        case .normal:
            sendMode = "normal"
        case .disabled:
            sendMode = "disabled"
        }
        let canScheduleInMenu = chatSession.canScheduleInMenu
        let canUseSendMenu = peer != nil && chatSession.slowMode?.hasLocked != true && chatSession.isNormalState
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
            "isSpoiler": .bool(spoilers.eligible > 0 && spoilers.hidden == spoilers.eligible),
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
            "slowModeLocked": .bool(chatSession.slowMode?.hasLocked == true),
            "slowModeActive": .bool(chatSession.slowMode != nil),
            "totalBoostNeed": .int(Int(chatSession.totalBoostNeed ?? 0)),
            "canSendSilent": .bool(peer != nil && peer?.id != context.account.peerId),
            "isSelfChat": .bool(peer?.id == context.peerId),
            "canScheduleWhenOnline": .bool(chatSession.canScheduleWhenOnline),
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
        chatSession: any PreviewSenderChatSession,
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
            chatSession: chatSession,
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
        chatSession: any PreviewSenderChatSession,
        presentation: TelegramPresentationTheme?,
        analyticsContext: AnalyticsContext?
    ) -> ScreenConfig {
        let session = PreviewSenderSession(
            urls: [],
            appFile: appFile,
            chatSession: chatSession,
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

    public static func hasPreviewSenderModal(above modal: ModalViewController?) -> Bool {
        let modals = activeModalControllers(for: modal?.window ?? mainWindow)
        let candidates: ArraySlice<ViewController>
        if let modal, let index = modals.firstIndex(where: { $0 === modal }) {
            candidates = modals[(index + 1)...]
        } else {
            candidates = modals[...]
        }
        return candidates.contains(where: isPreviewSenderModal)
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
        libraries.implementAction("previewSender.toggleAttachmentSpoiler") { args, _ in
            session.toggleAttachmentSpoiler(args.first?.asString ?? "")
        }
        libraries.implement("previewSender.attachmentAt") { args in
            guard args.count >= 3, let rowKey = args[0].asString, let x = args[1].asDouble, let y = args[2].asDouble else { return .null }
            return session.attachment(rowKey: rowKey, point: NSPoint(x: x, y: y))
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
