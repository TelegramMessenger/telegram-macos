import Foundation
import AVFoundation
import CoreVideo
#if canImport(MediaLabBeta)
import MediaLabBeta
#endif

func mediaLabLegacyThumbnail(path: String) throws -> CGImage {
    #if canImport(MediaLabBeta)
    return try mediaLabBetaThumbnail(path: path)
    #else
    let asset = AVURLAsset(url: URL(fileURLWithPath: path), options: nil)
    let imageGenerator = AVAssetImageGenerator(asset: asset)
    imageGenerator.maximumSize = CGSize(width: 800.0, height: 800.0)
    imageGenerator.appliesPreferredTrackTransform = true

    let fullSizeImage = try imageGenerator.copyCGImage(at: CMTime(seconds: 0.0, preferredTimescale: asset.duration.timescale), actualTime: nil)
    return fullSizeImage
    #endif
}

func mediaLabRasterize(_ image: CGImage) throws -> CVPixelBuffer {
    var pixelBuffer: CVPixelBuffer?
    guard CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixelBuffer) == kCVReturnSuccess, let pixelBuffer = pixelBuffer else {
        throw MediaLabFailure.message("Thumbnail pixel allocation failed")
    }
    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
    guard let context = CGContext(data: CVPixelBufferGetBaseAddress(pixelBuffer), width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer), space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else {
        throw MediaLabFailure.message("Thumbnail raster context failed")
    }
    context.interpolationQuality = .none
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return pixelBuffer
}
