import LoomCore
import Foundation
import ImageDecodeXPC
import LoomUI; import FoundationUtils; import Colors

func decodeMediaThumbnail(_ data: Data?, identity: String? = nil, maxPixelSize: Int = 150) -> LoomPixelImage? {
    guard let data, !data.isEmpty, data.count <= ImageDecodeLimits.maximumInputBytes,
          maxPixelSize >= 1, maxPixelSize <= ImageDecodeLimits.maximumSide else {
        return nil
    }
    var options = ImageDecodeOptions(maxPixelSize: maxPixelSize, thumbnail: true, transform: false)
    options.sourceIdentity = identity
    return ImageDecodeClient.shared.decodeSynchronously(data, options: options)?.image
}

public func decodeMediaImage(_ data: Data, identity: String? = nil, complete: Bool, maxPixelSize: CGFloat, transform: Bool = false) -> LoomPixelImage? {
    guard !data.isEmpty, data.count <= ImageDecodeLimits.maximumInputBytes,
          maxPixelSize.isFinite, maxPixelSize >= 1, maxPixelSize <= CGFloat(ImageDecodeLimits.maximumSide) else {
        return nil
    }
    var options = ImageDecodeOptions(maxPixelSize: Int(maxPixelSize), thumbnail: true, transform: transform, incremental: !complete)
    options.sourceIdentity = complete ? identity : nil
    return ImageDecodeClient.shared.decodeSynchronously(data, options: options)?.image
}

public func decodeFullMediaImage(_ data: Data, identity: String? = nil) -> LoomPixelImage? {
    guard !data.isEmpty, data.count <= ImageDecodeLimits.maximumInputBytes else {
        return nil
    }
    var options = ImageDecodeOptions(thumbnail: false, transform: false)
    options.sourceIdentity = identity
    return ImageDecodeClient.shared.decodeSynchronously(data, options: options)?.image
}

func decodeDisplayImage(_ data: ImageRenderData, fitting size: CGSize, scale: CGFloat, transform: Bool = false) -> LoomPixelImage? {
    data.fullSizeData.flatMap { decodeMediaImage($0, identity: data.fullSizeIdentity, complete: data.fullSizeComplete, maxPixelSize: max(size.width, size.height) * scale, transform: transform) }
}

func decodeOriginalImage(_ data: ImageRenderData, maxPixelSize: CGFloat) -> LoomPixelImage? {
    guard let bytes = data.fullSizeData, let image = decodeMediaImage(bytes, identity: data.fullSizeIdentity, complete: data.fullSizeComplete, maxPixelSize: maxPixelSize, transform: true) else { return nil }
    if image.isOpaque { return image }
    var drawing = LoomPictureDrawing(size: image.size)
    drawing.fill(image.size.bounds, PlatformColor.white.cgColor, blend: .copy)
    drawing.draw(image, in: image.size.bounds)
    return drawing.image()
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

func prefetchNeedsThumbnail(_ data: ImageRenderData, _ arguments: TransformImageArguments) -> Bool {
    !(data.fullSizeComplete && data.fullSizeData != nil) || arguments.blursBackground
}
