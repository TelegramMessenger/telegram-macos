import DocumentRecords
import Foundation
#if canImport(CoreGraphics)
import MacPixels
#endif
import PlatformServices

extension DocumentImagePreview {
    public init?(image: PlatformImage, size: CGSize) {
        guard DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4), let pixels = image.deviceRGBA(limit: DocumentTextAttachment.maximumBytes) else { return nil }
        self.init(data: pixels, width: image.width, height: image.height, size: size)
        guard isValid else { return nil }
    }

    public func makeImage() -> PlatformImage? {
        guard isValid else { return nil }
        return PlatformImage(data: data, layout: PlatformPixelLayout(width: width, height: height, bytesPerRow: width * 4, format: .rgba8, colorSpace: DocumentLimits.previewColorSpace), scale: size.width > 0 ? CGFloat(width) / size.width : 1)
    }
}
