#if canImport(CoreGraphics)
import Foundation
import PlatformRasterMac
import DocumentRecords

extension DocumentImagePreview {
    public init?(image: CGImage, size: CGSize) {
        guard DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4), image.width * image.height * 4 <= DocumentTextAttachment.maximumBytes,
              let pixels = Self.pixels(of: image) else { return nil }
        self.init(data: pixels, width: image.width, height: image.height, size: size)
        guard isValid else { return nil }
    }

    public static func pixels(of image: CGImage) -> Data? {
        image.bytes(in: CGColorSpaceCreateDeviceRGB(), limit: DocumentTextAttachment.maximumBytes)
    }

    public func makeImage() -> CGImage? {
        guard isValid, let provider = CGDataProvider(data: data as CFData) else { return nil }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
#endif
