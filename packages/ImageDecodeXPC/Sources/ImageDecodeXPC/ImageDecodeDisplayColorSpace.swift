import CoreGraphics
import ImageDecodeTransport

public extension ImageDecodeColorSpace {
    static let displayP3 = ImageDecodeColorSpace(CGColorSpace(name: CGColorSpace.displayP3)!)!
}

public extension ImageDecodeOptions {
    init?(displayThumbnail maxPixelSize: CGFloat, colorSpace: CGColorSpace) {
        guard maxPixelSize.isFinite, maxPixelSize >= 1, maxPixelSize <= CGFloat(ImageDecodeLimits.maximumSide) else { return nil }
        self.init(maxPixelSize: Int(maxPixelSize), thumbnail: true, transform: true)
        if !CFEqual(colorSpace, ImageDecodeLimits.colorSpace) {
            guard let space = ImageDecodeColorSpace(colorSpace) else { return nil }
            self.displayColorSpace = space
        }
    }
}
