import Foundation
import ImageIO
import ImageDecodeXPC
import LoomUI; import FoundationUtils

func decodeMediaThumbnail(_ data: Data?, identity: String? = nil, maxPixelSize: Int = 150) -> CGImage? {
    guard let data, let source = remoteImageSourceCreateWithData(data as CFData, nil, sourceIdentity: identity) else {
        return nil
    }
    let options: [String: Any] = [kCGImageSourceThumbnailMaxPixelSize as String: maxPixelSize as NSNumber]
    return remoteImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
}

public func decodeMediaImage(_ data: Data, identity: String? = nil, complete: Bool, maxPixelSize: CGFloat, transform: Bool = false) -> CGImage? {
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

public func decodeFullMediaImage(_ data: Data, identity: String? = nil) -> CGImage? {
    guard let source = remoteImageSourceCreateWithData(data as CFData, nil, sourceIdentity: identity) else {
        return nil
    }
    return remoteImageSourceCreateImageAtIndex(source, 0, nil)
}

func decodeDisplayImage(_ data: ImageRenderData, fitting size: CGSize, scale: CGFloat, transform: Bool = false) -> CGImage? {
    data.fullSizeData.flatMap { decodeMediaImage($0, identity: data.fullSizeIdentity, complete: data.fullSizeComplete, maxPixelSize: max(size.width, size.height) * scale, transform: transform) }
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

func prefetchNeedsThumbnail(_ data: ImageRenderData, _ arguments: TransformImageArguments) -> Bool {
    !(data.fullSizeComplete && data.fullSizeData != nil) || arguments.blursBackground
}
