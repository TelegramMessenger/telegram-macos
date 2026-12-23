import BoundedMemory
import DocumentRecords

extension DocumentImagePreview {
    public init?(image: CGImage, size: CGSize) {
        guard DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4), image.width * image.height * 4 <= DocumentTextAttachment.maximumBytes,
              let pixels = Self.pixels(of: image) else { return nil }
        self.init(data: pixels, width: image.width, height: image.height, size: size)
        guard isValid else { return nil }
    }

    public static func pixels(of image: CGImage) -> Data? {
        HeapBytes.render(width: image.width, height: image.height, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue, limit: DocumentTextAttachment.maximumBytes) { context in
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
    }

    public func makeImage() -> CGImage? {
        guard isValid, let provider = CGDataProvider(data: data as CFData) else { return nil }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
