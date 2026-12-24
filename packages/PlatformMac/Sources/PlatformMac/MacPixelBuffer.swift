import CoreVideo
import Foundation
import PlatformServices

private func withPixelContext<Result>(_ buffer: CVPixelBuffer, _ layout: UInt32, _ flags: CVPixelBufferLockFlags = [], space: CGColorSpace? = nil, _ body: (CGContext, CGRect) -> Result?) -> Result? {
    guard CVPixelBufferLockBaseAddress(buffer, flags) == kCVReturnSuccess else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(buffer, flags) }
    let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
    guard let data = CVPixelBufferGetBaseAddress(buffer),
          let context = CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: space ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: layout) else { return nil }
    return body(context, CGRect(x: 0, y: 0, width: width, height: height))
}

private let videoLayout = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

public extension PlatformImage {
    init?(videoFrame buffer: CVPixelBuffer) {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              let image = withPixelContext(buffer, videoLayout, .readOnly, { context, _ in context.makeImage() }) else { return nil }
        self.init(image)
    }

    func fill(videoFrame buffer: CVPixelBuffer, space: CGColorSpace? = nil) -> Bool {
        guard let image = cgImage, CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return false }
        return withPixelContext(buffer, videoLayout, space: space) { context, bounds in
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(bounds)
            context.interpolationQuality = .high
            context.draw(image, in: bounds)
            return true
        } ?? false
    }

    var opaquePixelBuffer: CVPixelBuffer? {
        guard let image = cgImage else { return nil }
        let attributes = [kCVPixelBufferCGImageCompatibilityKey: kCFBooleanTrue, kCVPixelBufferCGBitmapContextCompatibilityKey: kCFBooleanTrue] as CFDictionary
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, image.width, image.height, kCVPixelFormatType_32ARGB, attributes, &buffer) == kCVReturnSuccess, let buffer else { return nil }
        return withPixelContext(buffer, CGImageAlphaInfo.noneSkipFirst.rawValue) { context, bounds in
            context.clear(bounds)
            context.draw(image, in: bounds)
            return buffer
        }
    }
}
