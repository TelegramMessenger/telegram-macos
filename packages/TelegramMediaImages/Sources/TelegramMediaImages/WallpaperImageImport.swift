import Foundation; import LoomCore
import PlatformServices
import ImageDecodeXPC
import TelegramCore
import SwiftSignalKit
import FoundationUtils

public func importWallpaperImage(account: Account, data: Data) -> Signal<[TelegramMediaImageRepresentation]?, NoError> {
    let load = Signal<(size: CGSize, thumbnail: (bytes: Data, size: CGSize)?)?, NoError> { subscriber in
        if data.count < 10 * 1024 * 1024,
           let image = isolatedImportCGImage(data: data, maxPixelSize: ImageDecodeLimits.maximumSide, preservingSourceColorSpace: true),
           let pixelSize = isolatedImportPixelSize(data: data),
           pixelSize.width > 500 && pixelSize.height > 500 {
            subscriber.putNext((pixelSize, prepareWallpaperThumbnail(image, size: image.pixelSize)))
        } else {
            subscriber.putNext(nil)
        }
        subscriber.putCompletion()
        return EmptyDisposable
    } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> deliverOnMainQueue
    return load |> map { $0.map { storeWallpaper(account, data, size: $0.size, thumbnail: $0.thumbnail) } }
}

public func prepareWallpaperThumbnail(_ image: LoomPixelImage, size: CGSize) -> (bytes: Data, size: CGSize)? {
    let maximumPixelSize = 90
    guard let bytes = Platform.current.jpegData(image, quality: 0.1, maximumPixelSize: maximumPixelSize) else { return nil }
    return (bytes, size.aspectFitted(CGSize(width: maximumPixelSize, height: maximumPixelSize)))
}

public func storeWallpaper(_ account: Account, _ data: Data, size: CGSize, thumbnail: (bytes: Data, size: CGSize)?) -> [TelegramMediaImageRepresentation] {
    func store(_ bytes: Data, _ dimensions: CGSize, preview: Bool) -> TelegramMediaImageRepresentation {
        let resource = LocalFileMediaResource(fileId: arc4random64(), size: preview ? nil : Int64(bytes.count))
        TelegramEngine(account: account).resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: bytes)
        return TelegramMediaImageRepresentation(dimensions: PixelDimensions(dimensions), resource: resource, progressiveSizes: [],
                                                immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
    }
    var images: [TelegramMediaImageRepresentation] = []
    if let thumbnail { images.append(store(thumbnail.bytes, thumbnail.size, preview: true)) }
    images.append(store(data, size, preview: false))
    return images
}
