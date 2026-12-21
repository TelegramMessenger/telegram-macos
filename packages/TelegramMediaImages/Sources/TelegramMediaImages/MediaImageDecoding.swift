import ImageIO
import ImageDecodeXPC
import LoomAppKit; import FoundationUtils
import ObjcUtils

func decodeMediaThumbnail(_ data: Data?, identity: String? = nil, maxPixelSize: Int = 150) -> CGImage? {
    guard let data, let source = remoteImageSourceCreateWithData(data as CFData, nil, sourceIdentity: identity) else {
        return nil
    }
    let options: [String: Any] = [kCGImageSourceThumbnailMaxPixelSize as String: maxPixelSize as NSNumber]
    return remoteImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
}

func decodeMediaImage(_ data: Data, identity: String? = nil, complete: Bool, maxPixelSize: CGFloat, transform: Bool = false) -> CGImage? {
    var options: [String: Any] = [kCGImageSourceThumbnailMaxPixelSize as String: maxPixelSize as NSNumber]
    if transform {
        options[kCGImageSourceCreateThumbnailWithTransform as String] = true as NSNumber
    }
    let source: RemoteImageSource
    if complete {
        guard let created = remoteImageSourceCreateWithData(data as CFData, nil, sourceIdentity: identity) else {
            return nil
        }
        source = created
    } else {
        source = remoteImageSourceCreateIncremental(nil)
        remoteImageSourceUpdateData(source, data as CFData, false)
    }
    return remoteImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
}

func decodeFullMediaImage(_ data: Data, identity: String? = nil) -> CGImage? {
    guard let source = remoteImageSourceCreateWithData(data as CFData, nil, sourceIdentity: identity) else {
        return nil
    }
    return remoteImageSourceCreateImageAtIndex(source, 0, nil)
}

func mediaDecodePixelSize(_ fittedSize: CGSize, _ context: CGContext) -> CGFloat {
    return max(fittedSize.width * context.scale, fittedSize.height * context.scale)
}

public func snappedToBoundingSize(_ size: CGSize, _ arguments: TransformImageArguments) -> CGSize {
    var size = size
    if abs(size.width - arguments.boundingSize.width).isLessThanOrEqualTo(CGFloat(1.0)) {
        size.width = arguments.boundingSize.width
    }
    if abs(size.height - arguments.boundingSize.height).isLessThanOrEqualTo(CGFloat(1.0)) {
        size.height = arguments.boundingSize.height
    }
    return size
}

func isOpaque(_ image: CGImage) -> Bool {
    switch image.alphaInfo {
    case .none, .noneSkipFirst, .noneSkipLast:
        return true
    default:
        return false
    }
}

func blurredMediaThumbnail(_ image: CGImage, flipped: Bool, strong: Bool) -> CGImage? {
    let thumbnailContextSize = CGSize(width: image.width, height: image.height).aspectFitted(CGSize(width: 150.0, height: 150.0))
    let thumbnailContext = CGContext.bitmap(size: thumbnailContextSize, scale: 1.0, clear: true)
    let draw: (CGContext) -> Void = { c in
        c.interpolationQuality = .none
        c.draw(image, in: CGRect(origin: CGPoint(), size: thumbnailContextSize))
    }
    if flipped {
        thumbnailContext.withFlippedContext(draw)
    } else {
        thumbnailContext.withContext(draw)
    }
    if strong {
        telegramFastBlurMore(Int32(thumbnailContextSize.width), Int32(thumbnailContextSize.height), Int32(thumbnailContext.bytesPerRow), thumbnailContext.data!)
    } else {
        telegramFastBlur(Int32(thumbnailContextSize.width), Int32(thumbnailContextSize.height), Int32(thumbnailContext.bytesPerRow), thumbnailContext.data!)
    }
    return thumbnailContext.makeImage()
}

func prefetchNeedsThumbnail(_ data: ImageRenderData, _ arguments: TransformImageArguments) -> Bool {
    let usesBlurredBackground = arguments.boundingSize != arguments.imageSize && arguments.resizeMode == .blurBackground
    return !(data.fullSizeComplete && data.fullSizeData != nil) || usesBlurredBackground
}
