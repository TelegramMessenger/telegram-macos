import Foundation
import CoreMedia
import CoreVideo
import CoreGraphics
import MediaDecodeXPC

func mediaLabWebMImageSample(_ image: CGImage, pts: CMTime, duration: CMTime) throws -> CMSampleBuffer {
    var buffer: CVPixelBuffer?
    guard CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer) == kCVReturnSuccess,
          let buffer, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw MediaLabFailure.message("WebM display allocation") }
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { throw MediaLabFailure.message("WebM display context") }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return try mediaLabSample(.video(MediaDecodeVideoFrame(pixelBuffer: buffer, pts: pts, duration: duration, hardwareAccelerated: false)))
}

func mediaLabWebMRenderedSample(_ sample: CMSampleBuffer) throws -> CMSampleBuffer {
    let side = 192
    guard let buffer = CMSampleBufferGetImageBuffer(sample),
          let data = MediaDecodePixels.webm(buffer, width: side, height: side, bytesPerRow: side * 4, unpremultiply: false),
          let provider = CGDataProvider(data: data as CFData),
          let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { throw MediaLabFailure.message("WebM production pixels") }
    return try mediaLabWebMImageSample(image, pts: CMSampleBufferGetPresentationTimeStamp(sample), duration: CMSampleBufferGetDuration(sample))
}
