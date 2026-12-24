#if canImport(CoreGraphics)
import Foundation
import PlatformRasterMac
import DocumentRecords

extension DocumentImagePreview {
    public init?(image: DocumentPixelImage, size: CGSize) {
        guard DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4), image.width * image.height * 4 <= DocumentTextAttachment.maximumBytes,
              let pixels = Self.pixels(of: image) else { return nil }
        self.init(data: pixels, width: image.width, height: image.height, size: size)
        guard isValid else { return nil }
    }

    public static func pixels(of image: DocumentPixelImage) -> Data? {
        image.bytes(in: MacRaster.deviceRGBColorSpace, limit: DocumentTextAttachment.maximumBytes)
    }

    public func makeImage() -> DocumentPixelImage? {
        guard isValid, let provider = CGDataProvider(data: data as CFData) else { return nil }
        return MacRaster.makeImage(width: width, height: height, bytesPerRow: width * 4, space: MacRaster.deviceRGBColorSpace, bitmapInfo: MacRasterLayout.rgba.info, provider: provider)
    }
}
#endif
