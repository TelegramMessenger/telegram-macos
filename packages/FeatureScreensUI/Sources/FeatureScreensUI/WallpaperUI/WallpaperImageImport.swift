import Foundation
import LoomCore
import PlatformServices
import ImageDecodeXPC
import TelegramCore
import Postbox
import SwiftSignalKit
import FoundationUtils

public func importWallpaperImage(postbox: Postbox, data: Data) -> Signal<[TelegramMediaImageRepresentation]?, NoError> {
    let load = Signal<(LoomPixelImage, CGSize)?, NoError> { subscriber in
        var result: (LoomPixelImage, CGSize)?
        if data.count < 10 * 1024 * 1024,
           let image = isolatedImportCGImage(data: data, maxPixelSize: ImageDecodeLimits.maximumSide, preservingSourceColorSpace: true),
           let pixelSize = isolatedImportPixelSize(data: data),
           pixelSize.width > 500 && pixelSize.height > 500 { result = (image, pixelSize) }
        subscriber.putNext(result)
        subscriber.putCompletion()
        return EmptyDisposable
    } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> deliverOnMainQueue
    return load |> map { $0.map { storeWallpaper(postbox, data, size: $0.1, thumbnail: $0.0, thumbnailSize: $0.0.pixelSize) } }
}

func storeWallpaper(_ postbox: Postbox, _ data: Data, size: CGSize, thumbnail: LoomPixelImage?, thumbnailSize: CGSize) -> [TelegramMediaImageRepresentation] {
    func store(_ bytes: Data, _ dimensions: CGSize, preview: Bool) -> TelegramMediaImageRepresentation {
        let resource = LocalFileMediaResource(fileId: arc4random64(), size: preview ? nil : Int64(bytes.count))
        postbox.mediaBox.storeResourceData(resource.id, data: bytes)
        return TelegramMediaImageRepresentation(dimensions: PixelDimensions(dimensions), resource: resource, progressiveSizes: [],
                                                immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
    }
    var images: [TelegramMediaImageRepresentation] = []
    if let thumbnail, let bytes = Platform.current.jpegThumbnail(thumbnail, maximumPixelSize: 90, quality: 0.1) {
        images.append(store(bytes, thumbnailSize.aspectFitted(CGSize(width: 90, height: 90)), preview: true))
    }
    images.append(store(data, size, preview: false))
    return images
}
