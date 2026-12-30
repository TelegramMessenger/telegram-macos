import FastBlur; import Foundation
import FoundationUtils
import ImageDecodeXPC
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import LoomCore; import LoomUI

public func chatMessageStickerResource(file: TelegramMediaFile, small: Bool) -> EngineRawMediaResource {
    small ? (file.previewRepresentations.first?.resource ?? file.resource) : file.resource
}

public struct StickerImageResources {
    public typealias Cached = (EngineRawMediaResource, EngineMediaResourceRepresentation, Bool, Bool, Bool) -> Signal<EngineRawMediaResourceData, NoError>
    public typealias Fetch = (FileMediaReference, EngineRawMediaResource) -> Disposable
    fileprivate let cached: Cached, fetch: Fetch

    public init(cached: @escaping Cached, fetch: @escaping Fetch) {
        self.cached = cached
        self.fetch = fetch
    }

    public init(_ engine: TelegramEngine) {
        let resources = engine.resources
        self.init(cached: { resource, representation, complete, fetch, synchronous in
            resources.cachedRepresentation(resource: EngineMediaResource(resource), representation: representation, complete: complete, fetch: fetch, attemptSynchronously: synchronous) |> map(\.mediaResourceData)
        }, fetch: { file, resource in
            resources.fetch(reference: file.stickerResourceReference(resource), userLocation: file.userLocation, userContentType: file.userContentType).start()
        })
    }
}

@inline(__always)
private func stickerData(resources: StickerImageResources, file: FileMediaReference, small: Bool, fetched: Bool, synchronousLoad: Bool, initialRepresentation: EngineMediaResourceRepresentation, fullSizeRepresentation: EngineMediaResourceRepresentation, thumbnailRepresentation: EngineMediaResourceRepresentation, animated: Bool) -> Signal<ImageRenderData, NoError> {
    let resource = chatMessageStickerResource(file: file.media, small: small)
    let thumbnailResource = chatMessageStickerResource(file: file.media, small: true)
    return resources.cached(resource, initialRepresentation, false, false, synchronousLoad)
        |> runOn(synchronousLoad ? .mainQueue() : resourcesQueue)
        |> take(1)
        |> mapToSignal { cachedData in
            let loadedData = animated || cachedData.complete ? cachedData.read() : nil
            if cachedData.complete && (!animated || !(loadedData?.isEmpty ?? true)) {
                return .single(ImageRenderData(nil, loadedData, true, fullSizeIdentity: mediaDecodeIdentity(resource, representation: initialRepresentation, data: loadedData)))
            }
            let fullSizeData = resources.cached(resource, fullSizeRepresentation, true, true, false) |> map { next -> ImageRenderData in
                let data = next.complete ? next.read() : nil
                return ImageRenderData(nil, data, next.complete, fullSizeIdentity: mediaDecodeIdentity(resource, representation: fullSizeRepresentation, data: data, complete: next.complete))
            }
            let customEmoji = file.media.isCustomEmoji
            let renderData: Signal<ImageRenderData, NoError>
            if customEmoji {
                renderData = fullSizeData
            } else {
                let thumbnailData: Signal<EngineRawMediaResourceData?, NoError> = (!animated && resource is LocalFileReferenceMediaResource)
                    ? .single(nil)
                    : resources.cached(thumbnailResource, thumbnailRepresentation, true, true, false) |> map(Optional.init)
                let progressive = Signal.single(ImageRenderData(nil, nil, false)) |> then(fullSizeData)
                renderData = combineLatest(thumbnailData, progressive) |> map { thumbnail, fullSize in
                    guard let thumbnail else { return fullSize }
                    let data = thumbnail.complete && !fullSize.fullSizeComplete ? thumbnail.read() : nil
                    return ImageRenderData(data, fullSize.fullSizeData, fullSize.fullSizeComplete, thumbnailIdentity: mediaDecodeIdentity(thumbnailResource, representation: thumbnailRepresentation, data: data), fullSizeIdentity: fullSize.fullSizeIdentity)
                }
            }
            return Signal { subscriber in
                let fetch = fetched ? resources.fetch(file, resource) : nil
                let fetchThumbnail = customEmoji ? nil : resources.fetch(file, thumbnailResource)
                let disposable = renderData.start(next: subscriber.putNext, completed: subscriber.putCompletion)
                return ActionDisposable {
                    fetch?.dispose()
                    fetchThumbnail?.dispose()
                    disposable.dispose()
                }
            }
        }
}

public extension FileMediaReference {
    func stickerResourceReference(_ resource: EngineRawMediaResource) -> MediaResourceReference {
        guard case let .stickerPack(stickerPack, _) = self, resource is CloudStickerPackThumbnailMediaResource else { return resourceReference(resource) }
        return .stickerPackThumbnail(stickerPack: stickerPack, resource: resource)
    }
}

private func stickerDecodeOptions(_ identity: String?) -> ImageDecodeOptions {
    var options = ImageDecodeOptions()
    options.sourceIdentity = identity
    return options
}

private func decodedStickerImages(_ signal: Signal<ImageRenderData, NoError>, client: ImageDecodeClient = .shared) -> Signal<(ImageRenderData, LoomPixelImage?, LoomPixelImage?), NoError> {
    func image(_ data: Data?, identity: String?) -> Signal<LoomPixelImage?, NoError> {
        guard let data else { return .single(nil) }
        let options = stickerDecodeOptions(identity)
        let cached = ImageDecodeCacheLookup.perform { client.decodeSynchronously(data, options: options)?.image }
        if !cached.missed { return .single(cached.value) }
        return Signal { subscriber in
            let task = client.decodeWithRetry(data, options: options) { result in
                subscriber.putNext(result?.image)
                subscriber.putCompletion()
            }
            return ActionDisposable { task.cancel() }
        }
    }
    return signal |> mapToSignal { data in
        image(data.fullSizeComplete ? data.fullSizeData : nil, identity: data.fullSizeIdentity) |> mapToSignal { fullSize in
            if let fullSize { return .single((data, fullSize, nil)) }
            return image(data.thumbnailData, identity: data.thumbnailIdentity) |> map { (data, nil, $0) }
        }
    }
}

final class DecodedStickerImagesBox {
    private let lock = NSLock()
    private var images: (fullSize: LoomPixelImage?, thumbnail: LoomPixelImage?)?
    private let client: ImageDecodeClient

    init(fullSize: LoomPixelImage?, thumbnail: LoomPixelImage?, client: ImageDecodeClient = .shared) {
        self.images = (fullSize, thumbnail)
        self.client = client
    }

    func take(_ data: ImageRenderData) -> (fullSize: LoomPixelImage?, thumbnail: LoomPixelImage?)? {
        lock.lock()
        let taken = images
        images = nil
        lock.unlock()
        if let taken { return taken }
        if data.fullSizeComplete, let fullSizeData = data.fullSizeData, let fullSize = client.decodeSynchronously(fullSizeData, options: stickerDecodeOptions(data.fullSizeIdentity))?.image {
            return (fullSize, nil)
        }
        let thumbnail = data.thumbnailData.flatMap { client.decodeSynchronously($0, options: stickerDecodeOptions(data.thumbnailIdentity))?.image }
        return thumbnail == nil && (data.fullSizeData != nil || data.thumbnailData != nil) ? nil : (nil, thumbnail)
    }
}

public func chatMessageSticker(engine: TelegramEngine, file: FileMediaReference, small: Bool, scale: CGFloat, fetched: Bool = true, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    chatMessageSticker(resources: StickerImageResources(engine), file: file, small: small, scale: scale, fetched: fetched, synchronousLoad: synchronousLoad)
}

public func chatMessageSticker(resources: StickerImageResources, file: FileMediaReference, small: Bool, scale: CGFloat, fetched: Bool = true, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    let representation = CachedStickerAJpegRepresentation(size: small ? CGSize(width: 120, height: 120) : nil)
    let staticData = stickerData(resources: resources, file: file, small: small, fetched: fetched, synchronousLoad: synchronousLoad, initialRepresentation: representation, fullSizeRepresentation: representation, thumbnailRepresentation: CachedStickerAJpegRepresentation(size: nil), animated: false)
    return renderSticker(staticData, scale: scale, animated: false)
}

public func chatMessageAnimatedSticker(engine: TelegramEngine, file: FileMediaReference, small: Bool, scale: CGFloat, size: NSSize, fetched: Bool = false, synchronousLoad: Bool = false, thumbAtFrame: Int = 0, isVideo: Bool) -> Signal<ImageDataTransformation, NoError> {
    chatMessageAnimatedSticker(resources: StickerImageResources(engine), file: file, small: small, scale: scale, size: size, fetched: fetched, synchronousLoad: synchronousLoad, thumbAtFrame: thumbAtFrame, isVideo: isVideo)
}

public func chatMessageAnimatedSticker(resources: StickerImageResources, file: FileMediaReference, small: Bool, scale: CGFloat, size: NSSize, fetched: Bool = false, synchronousLoad: Bool = false, thumbAtFrame: Int = 0, isVideo: Bool) -> Signal<ImageDataTransformation, NoError> {
    let modifier = file.media.animatedEmojiFitzModifier
    let initial = CachedAnimatedStickerRepresentation(thumb: small, size: size, fitzModifier: modifier, frame: thumbAtFrame, isVideo: isVideo)
    let fullSize = CachedAnimatedStickerRepresentation(thumb: false, size: size, fitzModifier: modifier, frame: thumbAtFrame, isVideo: isVideo)
    let thumbnail = CachedAnimatedStickerRepresentation(thumb: true, size: size.aspectFitted(NSMakeSize(60, 60)), fitzModifier: modifier, frame: thumbAtFrame, isVideo: false)
    let animatedData = stickerData(resources: resources, file: file, small: small, fetched: fetched, synchronousLoad: synchronousLoad, initialRepresentation: initial, fullSizeRepresentation: fullSize, thumbnailRepresentation: thumbnail, animated: true)
    return renderSticker(animatedData, scale: scale, animated: true)
}

public func blurredStickerThumbnail(_ thumbnail: LoomPixelImage, mirrored: Bool = false) -> LoomPixelImage? {
    let size = thumbnail.size.aspectFitted(CGSize(width: 150, height: 150))
    var drawing = LoomPictureDrawing(size: CGSize(width: size.width + stickerThumbnailInset * 2, height: size.height + stickerThumbnailInset * 2))
    if mirrored { drawing.mirror(horizontally: true) }
    drawing.draw(thumbnail, in: CGRect(x: stickerThumbnailInset, y: stickerThumbnailInset, width: size.width, height: size.height), quality: .medium)
    return drawing.image { pixels, width, height, bytesPerRow in stickerThumbnailAlphaBlur(Int32(width), Int32(height), Int32(bytesPerRow), &pixels) }
}

private let stickerThumbnailInset: CGFloat = 10

public func stickerThumbnailRect(_ image: LoomPixelImage, in rect: CGRect) -> CGRect {
    let inset = stickerThumbnailInset * (rect.width / image.size.width)
    return rect.insetBy(dx: -inset, dy: -inset)
}

private func renderSticker(_ signal: Signal<ImageRenderData, NoError>, scale: CGFloat, animated: Bool) -> Signal<ImageDataTransformation, NoError> {
    decodedStickerImages(signal) |> map { data, fullSizeImage, thumbnailImage in
        let decoded = DecodedStickerImagesBox(fullSize: fullSizeImage, thumbnail: thumbnailImage)
        return ImageDataTransformation(data: data, execute: { arguments, data in
            decoded.take(data).flatMap { drawSticker($0.fullSize, thumbnail: $0.thumbnail, arguments: arguments, isHighQuality: data.fullSizeData != nil, scale: scale, animated: animated) }
        })
    }
}

func drawSticker(_ fullSize: LoomPixelImage?, thumbnail: LoomPixelImage?, arguments: TransformImageArguments, isHighQuality: Bool, scale: CGFloat, animated: Bool) -> LoomPicture? {
    let bounds = arguments.drawingRect
    func centered(_ delta: CGFloat) -> CGFloat {
        let offset = floorToScreenPixels(scale, delta / 2)
        return animated ? floorToScreenPixels(scale, offset) : offset
    }
    var rect = CGRect(origin: CGPoint(x: centered(bounds.width - arguments.imageSize.width), y: centered(bounds.height - arguments.imageSize.height)), size: arguments.imageSize)
    var drawing = LoomPictureDrawing(size: arguments.drawingSize, scale: scale.isZero ? System.backingScale : scale)
    drawing.isHighQuality = isHighQuality
    if arguments.mirror { drawing.mirror(horizontally: true) }
    if case let .color(color)? = arguments.emptyColor { drawing.fill(bounds, color) }
    if let image = fullSize ?? thumbnail.flatMap({ blurredStickerThumbnail($0, mirrored: arguments.mirror) }) {
        let quality: LoomPictureDrawing.Quality = fullSize == nil ? .low : animated ? .medium : .automatic
        if fullSize == nil { rect = stickerThumbnailRect(image, in: rect) }
        if fullSize != nil || animated, case let .fill(color)? = arguments.emptyColor {
            drawing.clip(to: rect, mask: image, quality: quality)
            drawing.fill(rect, color)
        } else {
            drawing.draw(image, in: rect, quality: quality, blend: arguments.emptyColor == nil && !(animated && fullSize != nil) ? .copy : .normal)
        }
    }
    return drawing.render()
}
