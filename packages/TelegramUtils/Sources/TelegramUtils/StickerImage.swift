import ObjcUtils
import FoundationUtils
import ImageDecodeXPC
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import LoomUI

public func chatMessageStickerResource(file: TelegramMediaFile, small: Bool) -> MediaResource {
    small ? (file.previewRepresentations.first?.resource ?? file.resource) : file.resource
}

@inline(__always)
private func stickerData(
    postbox: Postbox,
    file: FileMediaReference,
    small: Bool,
    fetched: Bool,
    synchronousLoad: Bool,
    initialRepresentation: CachedMediaResourceRepresentation,
    fullSizeRepresentation: CachedMediaResourceRepresentation,
    thumbnailRepresentation: CachedMediaResourceRepresentation,
    animated: Bool
) -> Signal<ImageRenderData, NoError> {
    let resource = chatMessageStickerResource(file: file.media, small: small)
    let thumbnailResource = chatMessageStickerResource(file: file.media, small: true)
    let mediaBox = postbox.mediaBox
    return mediaBox.cachedResourceRepresentation(resource, representation: initialRepresentation, complete: false, fetch: false, attemptSynchronously: synchronousLoad)
        |> runOn(synchronousLoad ? .mainQueue() : resourcesQueue)
        |> take(1)
        |> mapToSignal { cachedData in
            let loadedData = animated || cachedData.complete ? cachedData.read() : nil
            if cachedData.complete && (!animated || !(loadedData?.isEmpty ?? true)) {
                return .single(ImageRenderData(nil, loadedData, true, fullSizeIdentity: mediaDecodeIdentity(resource, representation: initialRepresentation, data: loadedData)))
            }
            let fullSizeData = mediaBox.cachedResourceRepresentation(resource, representation: fullSizeRepresentation, complete: true) |> map { next -> ImageRenderData in
                let data = next.complete ? next.read() : nil
                return ImageRenderData(nil, data, next.complete, fullSizeIdentity: mediaDecodeIdentity(resource, representation: fullSizeRepresentation, data: data, complete: next.complete))
            }
            let customEmoji = file.media.isCustomEmoji
            let renderData: Signal<ImageRenderData, NoError>
            if customEmoji {
                renderData = fullSizeData
            } else {
                let thumbnailData: Signal<MediaResourceData?, NoError> = (!animated && resource is LocalFileReferenceMediaResource)
                    ? .single(nil)
                    : mediaBox.cachedResourceRepresentation(thumbnailResource, representation: thumbnailRepresentation, complete: true) |> map(Optional.init)
                let progressive = Signal.single(ImageRenderData(nil, nil, false)) |> then(fullSizeData)
                renderData = combineLatest(thumbnailData, progressive) |> map { thumbnail, fullSize in
                    guard let thumbnail else { return fullSize }
                    let data = thumbnail.complete && !fullSize.fullSizeComplete ? thumbnail.read() : nil
                    return ImageRenderData(data, fullSize.fullSizeData, fullSize.fullSizeComplete, thumbnailIdentity: mediaDecodeIdentity(thumbnailResource, representation: thumbnailRepresentation, data: data), fullSizeIdentity: fullSize.fullSizeIdentity)
                }
            }
            return Signal { subscriber in
                let fetch = fetched ? fetchedMediaResource(mediaBox: mediaBox, userLocation: file.userLocation, userContentType: file.userContentType, reference: file.stickerResourceReference(resource)).start() : nil
                let fetchThumbnail = customEmoji ? nil : fetchedMediaResource(mediaBox: mediaBox, userLocation: file.userLocation, userContentType: file.userContentType, reference: file.stickerResourceReference(thumbnailResource)).start()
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
    func stickerResourceReference(_ resource: MediaResource) -> MediaResourceReference {
        guard case let .stickerPack(stickerPack, _) = self, resource is CloudStickerPackThumbnailMediaResource else { return resourceReference(resource) }
        return .stickerPackThumbnail(stickerPack: stickerPack, resource: resource)
    }
}

private func stickerDecodeOptions(_ identity: String?) -> ImageDecodeOptions {
    var options = ImageDecodeOptions()
    options.sourceIdentity = identity
    return options
}

private func decodedStickerImages(_ signal: Signal<ImageRenderData, NoError>, client: ImageDecodeClient = .shared) -> Signal<(ImageRenderData, CGImage?, CGImage?), NoError> {
    func image(_ data: Data?, identity: String?) -> Signal<CGImage?, NoError> {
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
    private var images: (fullSize: CGImage?, thumbnail: CGImage?)?
    private let client: ImageDecodeClient

    init(fullSize: CGImage?, thumbnail: CGImage?, client: ImageDecodeClient = .shared) {
        self.images = (fullSize, thumbnail)
        self.client = client
    }

    func take(_ data: ImageRenderData) -> (fullSize: CGImage?, thumbnail: CGImage?)? {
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

public func chatMessageSticker(postbox: Postbox, file: FileMediaReference, small: Bool, scale: CGFloat, fetched: Bool = true, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    let representation = CachedStickerAJpegRepresentation(size: small ? CGSize(width: 120, height: 120) : nil)
    let staticData = stickerData(postbox: postbox, file: file, small: small, fetched: fetched, synchronousLoad: synchronousLoad, initialRepresentation: representation, fullSizeRepresentation: representation, thumbnailRepresentation: CachedStickerAJpegRepresentation(size: nil), animated: false)
    return renderSticker(staticData, scale: scale, animated: false)
}

public func chatMessageAnimatedSticker(postbox: Postbox, file: FileMediaReference, small: Bool, scale: CGFloat, size: NSSize, fetched: Bool = false, synchronousLoad: Bool = false, thumbAtFrame: Int = 0, isVideo: Bool) -> Signal<ImageDataTransformation, NoError> {
    let modifier = file.media.animatedEmojiFitzModifier
    let initial = CachedAnimatedStickerRepresentation(thumb: small, size: size, fitzModifier: modifier, frame: thumbAtFrame, isVideo: isVideo)
    let fullSize = CachedAnimatedStickerRepresentation(thumb: false, size: size, fitzModifier: modifier, frame: thumbAtFrame, isVideo: isVideo)
    let thumbnail = CachedAnimatedStickerRepresentation(thumb: true, size: size.aspectFitted(NSMakeSize(60, 60)), fitzModifier: modifier, frame: thumbAtFrame, isVideo: false)
    let animatedData = stickerData(postbox: postbox, file: file, small: small, fetched: fetched, synchronousLoad: synchronousLoad, initialRepresentation: initial, fullSizeRepresentation: fullSize, thumbnailRepresentation: thumbnail, animated: true)
    return renderSticker(animatedData, scale: scale, animated: true)
}

@inline(__always)
private func renderSticker(_ signal: Signal<ImageRenderData, NoError>, scale: CGFloat, animated: Bool) -> Signal<ImageDataTransformation, NoError> {
    decodedStickerImages(signal) |> map { data, fullSizeImage, thumbnailImage in
        let decoded = DecodedStickerImagesBox(fullSize: fullSizeImage, thumbnail: thumbnailImage)
        return ImageDataTransformation(data: data, execute: { arguments, data in
            guard let (fullSizeImage, thumbnailImage) = decoded.take(data) else { return nil }
            let context = CGContext.bitmap(size: arguments.drawingSize, scale: scale, clear: arguments.emptyColor == nil)
            let drawingRect = arguments.drawingRect
            let fittedSize = arguments.imageSize
            func fittedOffset(_ delta: CGFloat) -> CGFloat {
                let offset = floorToScreenPixels(scale, delta / 2)
                return animated ? floorToScreenPixels(scale, offset) : offset
            }
            let fittedRect = CGRect(
                origin: CGPoint(x: drawingRect.origin.x + fittedOffset(drawingRect.size.width - fittedSize.width), y: drawingRect.origin.y + fittedOffset(drawingRect.size.height - fittedSize.height)),
                size: fittedSize
            )

            let thumbnailInset: CGFloat = 10.0
            let blurredThumbnailImage: CGImage? = thumbnailImage.flatMap { thumbnailImage in
                let drawingSize = thumbnailImage.size.aspectFitted(CGSize(width: 150.0, height: 150.0))
                let contextSize = CGSize(width: drawingSize.width + thumbnailInset * 2.0, height: drawingSize.height + thumbnailInset * 2.0)
                let thumbnailContext = CGContext.bitmap(size: contextSize, scale: 1.0, clear: true)
                thumbnailContext.withFlippedContext(isHighQuality: false, horizontal: arguments.mirror) { c in
                    c.setBlendMode(.normal)
                    c.interpolationQuality = .medium
                    c.draw(thumbnailImage, in: CGRect(origin: CGPoint(x: thumbnailInset, y: thumbnailInset), size: drawingSize))
                }
                stickerThumbnailAlphaBlur(Int32(contextSize.width), Int32(contextSize.height), Int32(thumbnailContext.bytesPerRow), thumbnailContext.data!)
                return thumbnailContext.makeImage()
            }

            context.withFlippedContext(isHighQuality: data.fullSizeData != nil, horizontal: arguments.mirror) { c in
                if let color = arguments.emptyColor {
                    c.clear(drawingRect)
                    c.setBlendMode(.normal)
                    if case let .color(color) = color {
                        c.setFillColor(color)
                        c.fill(drawingRect)
                    }
                } else {
                    c.setBlendMode(.copy)
                }
                guard let image = fullSizeImage ?? blurredThumbnailImage else { return }
                var rect = fittedRect
                if fullSizeImage == nil {
                    c.interpolationQuality = .low
                    let scaledInset = thumbnailInset * (fittedRect.width / image.size.width)
                    rect = fittedRect.insetBy(dx: -scaledInset, dy: -scaledInset)
                } else if animated {
                    c.setBlendMode(.normal)
                    c.interpolationQuality = .medium
                }
                if fullSizeImage != nil || animated, case let .fill(color) = arguments.emptyColor {
                    c.clip(to: rect, mask: image)
                    c.setFillColor(color)
                    c.fill(rect)
                } else {
                    c.draw(image, in: rect)
                }
            }
            return context
        })
    }
}
