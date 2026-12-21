import BoundedMemory

public struct DocumentImagePreview: Codable {
    public let data: Data
    public let width: Int
    public let height: Int
    public let size: CGSize

    public init(data: Data, width: Int, height: Int, size: CGSize) {
        self.data = data
        self.width = width
        self.height = height
        self.size = size
    }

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

    public var isValid: Bool {
        width > 0 && width <= 8192 && height > 0 && height <= 8192 && data.count <= DocumentTextAttachment.maximumBytes && data.count == width * height * 4 && size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0 && size.width <= 8192 && size.height <= 8192
    }

    public func makeImage(maximumDimension: Int? = nil) -> CGImage? {
        guard isValid, let provider = CGDataProvider(data: data as CFData) else { return nil }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        guard let maximumDimension else { return image }
        guard maximumDimension > 0 else { return nil }
        guard max(width, height) > maximumDimension else { return image }
        let scale = Double(maximumDimension) / Double(max(width, height))
        let targetWidth = max(1, Int((Double(width) * scale).rounded()))
        let targetHeight = max(1, Int((Double(height) * scale).rounded()))
        guard let context = CGContext(data: nil, width: targetWidth, height: targetHeight, bitsPerComponent: 8, bytesPerRow: targetWidth * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return nil }
        context.interpolationQuality = .high
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return context.makeImage()
    }
}
