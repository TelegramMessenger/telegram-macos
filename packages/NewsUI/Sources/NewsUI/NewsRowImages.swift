import Cocoa
import InAppSettings
import Localization
import LoomUI
import MessageTextUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

final class NewsRowImages: LoomImageSource {
    static let prefix = "newsmedia:"
    private static let gridSide: CGFloat = 120

    struct Spec {
        let account: Account
        let message: Message
        let media: Media
        let square: CGSize
        var fits = false

        var isProtected: Bool {
            message.isCopyProtected() || message.paidContent != nil
        }

        var dimensions: CGSize {
            if let image = media as? TelegramMediaImage, let largest = largestImageRepresentation(image.representations) {
                return largest.dimensions.size
            }
            if let file = media as? TelegramMediaFile, let value = file.dimensions {
                return value.size
            }
            return NSMakeSize(100, 100)
        }

        var drawsWholePicture: Bool {
            guard NewsPictureGeometry.drawingSize(dimensions: dimensions, square: square) != nil else { return false }
            return !isProtected && !message.containsSecretMedia && !message.attributes.contains(where: { $0 is MediaSpoilerMessageAttribute })
        }

        var drawingSize: CGSize {
            drawsWholePicture ? NewsPictureGeometry.drawingSize(dimensions: dimensions, square: square) ?? square : square
        }

        var renderSize: CGSize {
            let drawing = drawingSize
            guard fits, drawsWholePicture, abs(drawing.width - square.width) > 1 || abs(drawing.height - square.height) > 1 else { return drawing }
            let fitted = dimensions.aspectFitted(square)
            return CGSize(width: max(1, fitted.width.rounded()), height: max(1, fitted.height.rounded()))
        }

        var duration: String {
            guard let file = media as? TelegramMediaFile, !file.isAnimated, let duration = file.duration, duration > 0 else { return "" }
            return stringForDuration(Int32(duration))
        }

        var accessibilityLabel: String {
            if let file = media as? TelegramMediaFile, file.isVideo {
                return file.isAnimated ? L.chat.listGIF : L.voiceOver.commonVideo
            }
            return L.voiceOver.commonPhoto
        }
    }

    private final class Load {
        let disposable = MetaDisposable()
        var prefix: PrefixFetch?
        var generation = 0

        deinit {
            disposable.dispose()
        }
    }

    private final class PrefixFetch {
        let message: Message
        let start: () -> Signal<Never, NoError>
        var disposable: Disposable?

        init(message: Message, start: @escaping () -> Signal<Never, NoError>) {
            self.message = message
            self.start = start
        }
    }

    static func identity(message: Message, media: Media) -> String {
        "\(message.id.peerId.toInt64())_\(message.id.id)_\(media.id?.id ?? 0)"
    }

    static func name(message: Message, media: Media, size: CGSize) -> String {
        prefix + identity(message: message, media: media) + "/" + "\(Double(size.width))x\(Double(size.height))"
    }

    static let blurSuffix = "/blur"
    private static let firstFrameChunk: Int64 = 1024 * 1024
    private static let prefixLimit = 2
    private var prefixPending: [PrefixFetch] = []
    private var prefixActive: [PrefixFetch] = []
    private var downloadSettings: AutomaticMediaDownloadSettings?
    private var downloadSettingsAccount: AccountRecordId?
    private let downloadSettingsDisposable = MetaDisposable()
    private static var videoRequests = 0
    private static var videoFrames = 0
    private static let blurSide: CGFloat = 48
    private static let blurSource: CGFloat = 10
    private static let blurCacheLimit = 200

    static func blurName(_ name: String) -> String {
        name + blurSuffix
    }

    private static func isSizeComponent(_ part: Substring) -> Bool {
        let sides = part.split(separator: "x", omittingEmptySubsequences: false)
        return sides.count == 2 && sides.allSatisfy { Double($0) != nil }
    }

    private final class BlurWaiter {
        let update: (CGImage?, Bool) -> Void

        init(_ update: @escaping (CGImage?, Bool) -> Void) {
            self.update = update
        }
    }

    private let blurLock = NSLock()
    private let blurCache = NSCache<NSString, CGImage>()
    private var sharpBlurs = Set<String>()
    private var mediaNames: [String: Int] = [:]
    private var blurWaiters: [String: [BlurWaiter]] = [:]
    private var wantedBlurs = Set<String>()

    private let fallback: LoomImageSource?
    private let lock = NSLock()
    private var specs: [String: Spec] = [:]
    private var namesByRow: [Int: Set<String>] = [:]
    private var owners: [String: Int] = [:]

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
        blurCache.countLimit = Self.blurCacheLimit
    }

    deinit {
        downloadSettingsDisposable.dispose()
        for prefix in prefixActive {
            prefix.disposable?.dispose()
        }
    }

    func replace(row: Int, specs next: [String: Spec]) {
        lock.lock()
        defer { lock.unlock() }
        let previous = namesByRow[row] ?? []
        for stale in previous.subtracting(next.keys) {
            release(stale)
        }
        for (name, spec) in next {
            if specs[name] == nil {
                noteMedia(name, added: true)
            }
            specs[name] = spec
            if !previous.contains(name) {
                owners[name, default: 0] += 1
            }
        }
        namesByRow[row] = next.isEmpty ? nil : Set(next.keys)
    }

    func retain(rows live: Set<Int>, scope: Int) {
        lock.lock()
        defer { lock.unlock() }
        for (row, names) in namesByRow where NewsFeedRows.scope(of: row) == scope && !live.contains(row) {
            for name in names {
                release(name)
            }
            namesByRow[row] = nil
        }
    }

    private func release(_ name: String) {
        guard let count = owners[name] else {
            if specs.removeValue(forKey: name) != nil {
                noteMedia(name, added: false)
            }
            return
        }
        if count <= 1 {
            owners[name] = nil
            if specs.removeValue(forKey: name) != nil {
                noteMedia(name, added: false)
            }
        } else {
            owners[name] = count - 1
        }
    }

    private func noteMedia(_ name: String, added: Bool) {
        let key = Self.mediaKey(name)
        let count = (mediaNames[key] ?? 0) + (added ? 1 : -1)
        if count > 0 {
            mediaNames[key] = count
            return
        }
        mediaNames[key] = nil
        blurLock.lock()
        sharpBlurs.remove(key)
        if blurWaiters[key]?.isEmpty != false {
            wantedBlurs.remove(key)
        }
        blurLock.unlock()
        blurCache.removeObject(forKey: key as NSString)
    }

    static let hiddenReleaseDelay: TimeInterval = 5

    func thumbnailImage(_ name: String, size: CGSize, scale: CGFloat) -> CGImage? {
        guard name.hasPrefix(Self.prefix) else {
            return fallback?.thumbnailImage(name, size: size, scale: scale)
        }
        let base = name.hasSuffix(Self.blurSuffix) ? String(name.dropLast(Self.blurSuffix.count)) : name
        return blurCache.object(forKey: Self.mediaKey(base) as NSString)
    }

    func purge() {
        lock.lock()
        let kept = Set(namesByRow.values.joined().map { Self.mediaKey($0) })
        lock.unlock()
        let keptBlurs = kept.compactMap { key in blurCache.object(forKey: key as NSString).map { (key, $0) } }
        blurLock.lock()
        sharpBlurs.formIntersection(kept)
        wantedBlurs = Set(blurWaiters.compactMap { $0.value.isEmpty ? nil : $0.key })
        blurLock.unlock()
        blurCache.removeAllObjects()
        for (key, image) in keptBlurs {
            blurCache.setObject(image, forKey: key as NSString)
        }
        prefixPending.removeAll()
    }

    private func spec(_ name: String) -> Spec? {
        lock.lock()
        defer { lock.unlock() }
        return specs[name]
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix) || fallback?.handles(name) == true
    }

    func contentIdentity(_ name: String) -> String {
        guard name.hasPrefix(Self.prefix) else { return fallback?.contentIdentity(name) ?? name }
        return name.split(separator: "/", omittingEmptySubsequences: false)
            .filter { !Self.isSizeComponent($0) }
            .joined(separator: "/")
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix(Self.prefix) && fallback?.appliesTransforms(name) == true
    }

    func drawsRowThumbInWindowSpace(_ name: String) -> Bool {
        !name.hasPrefix(Self.prefix) && fallback?.drawsRowThumbInWindowSpace(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        name.hasPrefix(Self.prefix) ? nil : fallback?.imageSize(name, scale: scale)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else {
            guard let fallback else { return nil }
            return fallback.appliesTransforms(name)
                ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update)
                : fallback.loadImage(name, size: size, scale: scale, update: update)
        }
        return loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        if name.hasSuffix(Self.blurSuffix) {
            return loadBlur(String(name.dropLast(Self.blurSuffix.count)), scale: scale, update: update)
        }
        guard let spec = spec(name) else {
            NewsFeedTrace.log("image spec missing \(name)")
            update(nil, false)
            return nil
        }
        let media = spec.media
        let drawing = spec.renderSize
        let sharp = max(drawing.width, drawing.height) > Self.gridSide
        let arguments = Self.arguments(spec)
        var cached: TransformImageResult?
        _ = cachedMedia(media: media, arguments: arguments, scale: scale, positionFlags: nil).start(next: { cached = $0 })
        var presented = false
        let video = (media as? TelegramMediaFile).map { $0.isVideo || $0.isAnimated } ?? false
        if let result = cached, let image = result.image {
            update(image, false)
            deriveBlur(name, image: image)
            presented = true
            if result.highQuality {
                if video {
                    Self.videoRequests += 1
                    Self.videoFrames += 1
                    NewsFeedTrace.log("video thumb cached \(Int(drawing.width))x\(Int(drawing.height)) framed \(Self.videoFrames)/\(Self.videoRequests)")
                }
                return LoomImageRequest {}
            }
        }
        let load = Load()
        var route = "photo"
        let signal: Signal<ImageDataTransformation, NoError>
        if let image = media as? TelegramMediaImage {
            let reference = ImageMediaReference.message(message: MessageReference(spec.message), media: image)
            if sharp {
                signal = chatMessagePhoto(account: spec.account, imageReference: reference, toRepresentationSize: NSSize(width: ceil(drawing.width * scale), height: ceil(drawing.height * scale)), scale: scale, autoFetchFullSize: true)
            } else {
                signal = mediaGridMessagePhoto(account: spec.account, imageReference: reference, scale: scale, autoFetchFullSize: true)
            }
        } else if let file = media as? TelegramMediaFile {
            let reference = FileMediaReference.message(message: MessageReference(spec.message), media: file)
            if file.videoCover == nil, let poster = Self.poster(file) {
                route = "poster"
                signal = chatMessagePhoto(account: spec.account, imageReference: .message(message: MessageReference(spec.message), media: poster), toRepresentationSize: NSSize(width: ceil(drawing.width * scale), height: ceil(drawing.height * scale)), scale: scale, autoFetchFullSize: true)
            } else if sharp {
                route = file.videoCover != nil ? "cover" : "frame"
                signal = chatMessageVideo(account: spec.account, fileReference: reference, scale: scale, autoFetchFullSize: true)
            } else {
                route = file.videoCover != nil ? "cover" : "frame"
                signal = mediaGridMessageVideo(account: spec.account, fileReference: reference, scale: scale)
            }
            if file.videoCover == nil, file.previewRepresentations.isEmpty, let size = file.size, size > 0 {
                route = "frame+fetch"
                let range: Range<Int64> = 0 ..< min(size, Self.firstFrameChunk)
                let account = spec.account
                let peerId = spec.message.id.peerId
                let prefix = PrefixFetch(message: spec.message, start: {
                    fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .peer(peerId), userContentType: MediaResourceUserContentType(file: file), reference: reference.resourceReference(file.resource), range: (range, .default), statsCategory: .video)
                        |> ignoreValues
                        |> `catch` { _ in Signal<Never, NoError>.complete() }
                })
                load.prefix = prefix
                enqueuePrefix(prefix, account: account)
            }
        } else {
            update(nil, false)
            return nil
        }
        load.generation += 1
        let generation = load.generation
        let requestedAt = CACurrentMediaTime()
        var framed = false
        if video {
            Self.videoRequests += 1
            NewsFeedTrace.log("video thumb request \(route) \(Int(drawing.width))x\(Int(drawing.height)) framed \(Self.videoFrames)/\(Self.videoRequests)")
        }
        load.disposable.set((signal |> mapToSignal { (data: ImageDataTransformation) -> Signal<TransformImageResult?, NoError> in Self.render(data, arguments: arguments) } |> deliverOnMainQueue).start(next: { [weak self, weak load] result in
            NewsFeedTrace.section("image.deliver") {
                guard let load, load.generation == generation, let result, let image = result.image else { return }
                update(image, presented || video)
                self?.deriveBlur(name, image: image)
                presented = true
                if video, result.highQuality, !framed {
                    framed = true
                    Self.videoFrames += 1
                    if let prefix = load.prefix {
                        load.prefix = nil
                        self?.finishPrefix(prefix)
                    }
                    NewsFeedTrace.log("video thumb frame \(route) after \(String(format: "%.0f", (CACurrentMediaTime() - requestedAt) * 1000)) ms framed \(Self.videoFrames)/\(Self.videoRequests)")
                }
                cacheMedia(result, media: media, arguments: arguments, scale: scale, positionFlags: nil)
            }
        }))
        return LoomImageRequest { [weak self] in
            load.generation += 1
            load.disposable.dispose()
            if let prefix = load.prefix {
                load.prefix = nil
                self?.finishPrefix(prefix)
            }
        }
    }

    private func enqueuePrefix(_ prefix: PrefixFetch, account: Account) {
        if downloadSettingsAccount != account.id {
            downloadSettingsAccount = account.id
            downloadSettings = nil
            downloadSettingsDisposable.set((automaticDownloadSettings(postbox: account.postbox) |> deliverOnMainQueue).startStrict(next: { [weak self] settings in
                self?.downloadSettings = settings
                self?.pumpPrefixes()
            }))
        }
        prefixPending.append(prefix)
        pumpPrefixes()
    }

    private func finishPrefix(_ prefix: PrefixFetch) {
        prefix.disposable?.dispose()
        prefix.disposable = nil
        prefixPending.removeAll { $0 === prefix }
        let wasActive = prefixActive.contains { $0 === prefix }
        prefixActive.removeAll { $0 === prefix }
        if wasActive {
            pumpPrefixes()
        }
    }

    private func pumpPrefixes() {
        guard let settings = downloadSettings else { return }
        while prefixActive.count < Self.prefixLimit, let next = prefixPending.popLast() {
            guard settings.isDownloable(next.message) else {
                NewsFeedTrace.log("video thumb prefix skipped by auto-download settings")
                continue
            }
            prefixActive.append(next)
            next.disposable = (next.start() |> deliverOnMainQueue).startStrict(completed: { [weak self, weak next] in
                guard let self, let next else { return }
                self.finishPrefix(next)
            })
        }
    }

    static func poster(_ file: TelegramMediaFile) -> TelegramMediaImage? {
        guard file.isVideo, !file.previewRepresentations.isEmpty else { return nil }
        return TelegramMediaImage(imageId: file.fileId, representations: file.previewRepresentations, immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: nil, flags: [])
    }

    private static func arguments(_ spec: Spec) -> TransformImageArguments {
        let drawing = spec.renderSize
        let sharp = max(drawing.width, drawing.height) > gridSide
        return TransformImageArguments(corners: ImageCorners(radius: 0), imageSize: spec.dimensions.aspectFilled(drawing), boundingSize: drawing, intrinsicInsets: NSEdgeInsets(), someObject: sharp ? 1 : 0)
    }

    private static func mediaKey(_ name: String) -> String {
        name.split(separator: "/", omittingEmptySubsequences: false)
            .filter { !isSizeComponent($0) }
            .joined(separator: "/")
    }

    private func isWanted(_ key: String) -> Bool {
        blurLock.lock()
        defer { blurLock.unlock() }
        return wantedBlurs.contains(key) || blurWaiters[key]?.isEmpty == false
    }

    private func notifyBlur(_ key: String, _ image: CGImage) {
        blurLock.lock()
        let waiters = blurWaiters[key] ?? []
        blurLock.unlock()
        NewsFeedTrace.log("blur notify \(key) waiters \(waiters.count)")
        for waiter in waiters {
            waiter.update(image, true)
        }
    }

    private func deriveBlur(_ name: String, image: CGImage) {
        let key = Self.mediaKey(name)
        let cached = blurCache.object(forKey: key as NSString) != nil
        blurLock.lock()
        let wanted = (wantedBlurs.contains(key) || blurWaiters[key]?.isEmpty == false) && !(sharpBlurs.contains(key) && cached)
        if wanted {
            sharpBlurs.insert(key)
        }
        blurLock.unlock()
        guard wanted else { return }
        Queue.concurrentDefaultQueue().async { [weak self] in
            guard let blurred = Self.blurred(image) else { return }
            DispatchQueue.main.async {
                NewsFeedTrace.section("blur.deliver") {
                    guard let self, self.isWanted(key) else { return }
                    self.blurCache.setObject(blurred, forKey: key as NSString)
                    self.notifyBlur(key, blurred)
                }
            }
        }
    }

    private static func scaled(_ image: CGImage, side: CGFloat) -> CGImage? {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let factor = side / max(width, height)
        let pixelWidth = max(1, Int((width * factor).rounded()))
        let pixelHeight = max(1, Int((height * factor).rounded()))
        guard let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        return context.makeImage()
    }

    private func loadBlur(_ base: String, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let key = Self.mediaKey(base)
        let waiter = BlurWaiter(update)
        let cachedBlur = blurCache.object(forKey: key as NSString)
        blurLock.lock()
        wantedBlurs.insert(key)
        blurWaiters[key, default: []].append(waiter)
        if cachedBlur == nil {
            sharpBlurs.remove(key)
        }
        let derived = sharpBlurs.contains(key)
        let waiting = blurWaiters[key]?.count ?? 0
        blurLock.unlock()
        NewsFeedTrace.log("blur request \(base) cached \(cachedBlur != nil) waiters \(waiting)")
        let forget: () -> Void = { [weak self] in
            guard let self else { return }
            blurLock.lock()
            self.blurWaiters[key]?.removeAll { $0 === waiter }
            if self.blurWaiters[key]?.isEmpty == true {
                self.blurWaiters[key] = nil
            }
            blurLock.unlock()
        }
        if let cached = cachedBlur {
            update(cached, false)
            if derived {
                return LoomImageRequest(cancel: forget)
            }
        }
        guard let spec = spec(base) else {
            NewsFeedTrace.log("blur spec missing \(base)")
            return LoomImageRequest(cancel: forget)
        }
        var sharp: TransformImageResult?
        _ = cachedMedia(media: spec.media, arguments: Self.arguments(spec), scale: scale, positionFlags: nil).start(next: { sharp = $0 })
        if let image = sharp?.image {
            deriveBlur(base, image: image)
            return LoomImageRequest(cancel: forget)
        }
        let dimensions = spec.dimensions
        let side = Self.blurSide
        let small: CGSize
        if dimensions.width >= dimensions.height {
            small = CGSize(width: side, height: max(1, (side * dimensions.height / max(1, dimensions.width)).rounded()))
        } else {
            small = CGSize(width: max(1, (side * dimensions.width / max(1, dimensions.height)).rounded()), height: side)
        }
        let arguments = TransformImageArguments(corners: ImageCorners(radius: 0), imageSize: small, boundingSize: small, intrinsicInsets: NSEdgeInsets(), scale: 1, someObject: 2)
        let signal: Signal<ImageDataTransformation, NoError>
        if let image = spec.media as? TelegramMediaImage {
            signal = mediaGridMessagePhoto(account: spec.account, imageReference: .message(message: MessageReference(spec.message), media: image), scale: 1, autoFetchFullSize: false, drawsPlaceholder: false)
        } else if let file = spec.media as? TelegramMediaFile {
            signal = mediaGridMessageVideo(account: spec.account, fileReference: .message(message: MessageReference(spec.message), media: file), scale: 1, autoFetchFullSize: false)
                |> filter { $0.data.fullSizeData != nil || $0.data.thumbnailData != nil }
        } else {
            return LoomImageRequest(cancel: forget)
        }
        let load = Load()
        let blurred: Signal<CGImage?, NoError> = signal
            |> mapToSignal { (data: ImageDataTransformation) -> Signal<TransformImageResult?, NoError> in Self.render(data, arguments: arguments) }
            |> map { result -> CGImage? in result?.image.flatMap(Self.blurred) }
        load.disposable.set((blurred |> deliverOnMainQueue).start(next: { [weak self] image in
            NewsFeedTrace.section("blur.deliver") {
                guard let self, let image else { return }
                let cachedSharp = self.blurCache.object(forKey: key as NSString) != nil
                self.blurLock.lock()
                let superseded = self.sharpBlurs.contains(key) && cachedSharp
                self.blurLock.unlock()
                guard !superseded, self.isWanted(key) else { return }
                self.blurCache.setObject(image, forKey: key as NSString)
                self.notifyBlur(key, image)
            }
        }))
        return LoomImageRequest {
            load.disposable.dispose()
            forget()
        }
    }

    private static func blurred(_ image: CGImage) -> CGImage? {
        guard let tiny = scaled(image, side: blurSource) else { return nil }
        return scaled(tiny, side: blurSide)
    }

    private static func render(_ data: ImageDataTransformation, arguments: TransformImageArguments) -> Signal<TransformImageResult?, NoError> {
        Signal { subscriber in
            let cancelled = Atomic(value: false)
            let draw = {
                Queue.concurrentDefaultQueue().async {
                    guard !cancelled.with({ $0 }) else { return }
                    var result: TransformImageResult?
                    if let context = data.execute(arguments, data.data) {
                        context.isContent = true
                        result = TransformImageResult(context.generateDisplayImage(), context.isHighQuality)
                    }
                    subscriber.putNext(result)
                    subscriber.putCompletion()
                }
            }
            if let prepare = data.prepare {
                prepare(arguments, data.data, draw)
            } else {
                draw()
            }
            return ActionDisposable {
                _ = cancelled.swap(true)
            }
        }
    }
}
