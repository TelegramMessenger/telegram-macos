import Cocoa
import ImageDecodeXPC
import TelegramCore
import Postbox
import SwiftSignalKit
import TGUIKit

public func importWallpaperImage(postbox: Postbox, data: Data) -> Signal<[TelegramMediaImageRepresentation]?, NoError> {
    let load = Signal<(CGImage, CGSize)?, NoError> { subscriber in
        var result: (CGImage, CGSize)?
        if data.count < 10 * 1024 * 1024,
           let image = isolatedImportCGImage(data: data, maxPixelSize: ImageDecodeLimits.maximumSide, preservingSourceColorSpace: true),
           let pixelSize = isolatedImportPixelSize(data: data),
           pixelSize.width > 500 && pixelSize.height > 500 {
            result = (image, pixelSize)
        }
        subscriber.putNext(result)
        subscriber.putCompletion()
        return EmptyDisposable
    } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> deliverOnMainQueue

    return load |> map { result -> [TelegramMediaImageRepresentation]? in
        guard let (image, pixelSize) = result else {
            return nil
        }
        var representations: [TelegramMediaImageRepresentation] = []
        let options = NSMutableDictionary()
        options.setValue(90 as NSNumber, forKey: kCGImageDestinationImageMaxPixelSize as String)
        options.setObject(0.1 as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
        let thumbnail: CFMutableData = NSMutableData() as CFMutableData
        if let destination = CGImageDestinationCreateWithData(thumbnail, kUTTypeJPEG, 1, nil) {
            CGImageDestinationAddImage(destination, image, options as CFDictionary)
            if CGImageDestinationFinalize(destination) {
                let resource = LocalFileMediaResource(fileId: arc4random64())
                postbox.mediaBox.storeResourceData(resource.id, data: thumbnail as Data)
                representations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(image.size.aspectFitted(NSMakeSize(90, 90))), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
            }
        }
        let resource = LocalFileMediaResource(fileId: arc4random64(), size: Int64(data.count))
        postbox.mediaBox.storeResourceData(resource.id, data: data)
        representations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(pixelSize), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
        return representations
    }
}
