import Cocoa
import ImageDecodeXPC
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramUtils

private let customWallpaperMaxFileSize = 10 * 1024 * 1024
let customWallpaperMaxPixelSide: CGFloat = 4096
private let customWallpaperDownscaledQuality: Float = 0.9

func importCustomWallpaperImage(postbox: Postbox, path: String) -> Signal<[TelegramMediaImageRepresentation]?, NoError> {
    let read = Signal<Data?, NoError> { subscriber in
        subscriber.putNext(customWallpaperData(path: path))
        subscriber.putCompletion()
        return EmptyDisposable
    } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue))
    return read |> mapToSignal { data -> Signal<[TelegramMediaImageRepresentation]?, NoError> in
        return data.map { importWallpaperImage(postbox: postbox, data: $0) } ?? .single(nil)
    } |> deliverOnMainQueue
}

private func customWallpaperData(path: String) -> Data? {
    guard let data = isolatedImageData(contentsOf: URL(fileURLWithPath: path)), let pixelSize = isolatedImportPixelSize(data: data) else {
        return nil
    }
    if data.count < customWallpaperMaxFileSize, max(pixelSize.width, pixelSize.height) <= customWallpaperMaxPixelSide {
        return data
    }
    guard let downscaled = isolatedImportCGImage(data: data, maxPixelSize: Int(customWallpaperMaxPixelSide), preservingSourceColorSpace: true), max(downscaled.width, downscaled.height) <= Int(customWallpaperMaxPixelSide), let downscaledData = compressImageToJPEG(downscaled, quality: customWallpaperDownscaledQuality), downscaledData.count < customWallpaperMaxFileSize else {
        return nil
    }
    return downscaledData
}
