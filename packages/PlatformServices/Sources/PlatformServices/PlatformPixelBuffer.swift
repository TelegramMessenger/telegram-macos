import Foundation

public enum PlatformPixelFormat: Hashable {
    case rgba8, bgra8, rgba16, rgba16Float

    public var bytesPerPixel: Int { self == .rgba8 || self == .bgra8 ? 4 : 8 }
}

public struct PlatformPixelLayout: Hashable {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let offset: Int
    public let format: PlatformPixelFormat
    public let isOpaque: Bool
    public let colorSpace: PlatformColorSpace

    public init(width: Int, height: Int, bytesPerRow: Int, offset: Int = 0, format: PlatformPixelFormat, isOpaque: Bool = false, colorSpace: PlatformColorSpace = .sRGB) {
        (self.width, self.height, self.bytesPerRow, self.offset) = (width, height, bytesPerRow, offset)
        (self.format, self.isOpaque, self.colorSpace) = (format, isOpaque, colorSpace)
    }

    public var byteCount: Int? {
        guard width > 0, height > 0, offset >= 0, width <= Int.max / format.bytesPerPixel, bytesPerRow >= width * format.bytesPerPixel else { return nil }
        let size = bytesPerRow.multipliedReportingOverflow(by: height)
        return size.overflow ? nil : size.partialValue
    }
}

public final class PlatformPixelBuffer: PlatformImageStorage {
    public let data: Data
    public let layout: PlatformPixelLayout
    public let scale: CGFloat
    private let lock = NSLock()
    private var native: AnyObject?

    public init?(data: Data, layout: PlatformPixelLayout, scale: CGFloat = 1) {
        guard let count = layout.byteCount, layout.offset <= data.count, count <= data.count - layout.offset else { return nil }
        (self.data, self.layout, self.scale) = (data, layout, scale)
    }

    public var hasFloatingPointComponents: Bool { layout.format == .rgba16Float }
    public var image: PlatformImage { PlatformImage(width: layout.width, height: layout.height, scale: scale, storage: self) }

    public var bytes: Data {
        let start = data.startIndex + layout.offset
        return layout.offset == 0 && layout.byteCount == data.count ? data : data[start ..< start + layout.bytesPerRow * layout.height]
    }

    public func native<Image: AnyObject>(_ make: (PlatformPixelBuffer) -> Image?) -> Image? {
        lock.withLock {
            if native == nil { native = make(self) }
            return native as? Image
        }
    }

    public func pixels() -> PlatformPixels? {
        guard layout.format != .rgba16Float else { return nil }
        let row = layout.width * 4
        if layout.format == .rgba8, !layout.isOpaque, layout.bytesPerRow == row { return PlatformPixels(premultipliedRGBA: bytes, colorSpace: layout.colorSpace) }
        let source = [UInt8](bytes), step = layout.format.bytesPerPixel
        let channels = layout.format == .rgba8 ? [0, 1, 2, 3] : layout.format == .bgra8 ? [2, 1, 0, 3] : [1, 3, 5, 7]
        var result = [UInt8]()
        result.reserveCapacity(row * layout.height)
        for start in stride(from: 0, to: layout.bytesPerRow * layout.height, by: layout.bytesPerRow) {
            for pixel in stride(from: start, to: start + layout.width * step, by: step) {
                for channel in 0 ..< 3 { result.append(source[pixel + channels[channel]]) }
                result.append(layout.isOpaque ? 255 : source[pixel + channels[3]])
            }
        }
        return PlatformPixels(premultipliedRGBA: Data(result), colorSpace: layout.colorSpace)
    }

    public func blackOverlay(opacity: CGFloat, asMask: Bool) -> PlatformImage? {
        guard opacity.isFinite, layout.width * 4 <= PlatformPixels.byteLimit / layout.height, let value = pixels() else { return nil }
        let source = value.premultipliedRGBA
        let alpha = Int((Float(min(1, max(0, opacity))) * 255).rounded())
        if alpha == 0 && !asMask { return image }
        func product(_ x: Int, _ y: Int) -> Int { (x * y + 127) / 255 }
        var result = Data(capacity: source.count)
        let batchSize = 16_384 * 4
        for start in stride(from: source.startIndex, to: source.endIndex, by: batchSize) {
            let length = min(batchSize, source.endIndex - start)
            var bytes = Array(source[start ..< start + length])
            for i in stride(from: 0, to: length, by: 4) {
                let coverage = Int(bytes[i + 3])
                if asMask {
                    let fill = alpha == 255 ? coverage * coverage / 255 : product(coverage, product(coverage, alpha))
                    bytes[i] = 0
                    bytes[i + 1] = 0
                    bytes[i + 2] = 0
                    bytes[i + 3] = UInt8(255 - coverage + fill)
                } else {
                    for c in i ..< i + 3 { bytes[c] = UInt8(product(Int(bytes[c]), 255 - alpha)) }
                    bytes[i + 3] = UInt8(alpha + product(coverage, 255 - alpha))
                }
            }
            result.append(contentsOf: bytes)
        }
        return PlatformImage(width: layout.width, height: layout.height, scale: scale, pixels: PlatformPixels(premultipliedRGBA: result, colorSpace: value.colorSpace))
    }
}

public protocol PlatformVideoPixels: AnyObject {
    var width: Int { get }
    var height: Int { get }
    func bgra(width: Int, height: Int, bytesPerRow: Int, unpremultiply: Bool) -> Data?
}
