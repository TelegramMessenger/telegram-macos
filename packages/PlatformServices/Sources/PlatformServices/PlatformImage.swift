import Foundation

public struct PlatformPixels: Equatable {
    static let byteLimit = 64 * 1024 * 1024

    public let premultipliedRGBA: Data
    public let colorSpace: PlatformColorSpace

    public init(premultipliedRGBA: Data, colorSpace: PlatformColorSpace = .sRGB) {
        (self.premultipliedRGBA, self.colorSpace) = (premultipliedRGBA, colorSpace)
    }
}

private extension PlatformPixels {
    func averaged(from source: (width: Int, height: Int), to target: (width: Int, height: Int)) -> PlatformPixels {
        let bytes = [UInt8](premultipliedRGBA)
        var result = [UInt8]()
        result.reserveCapacity(target.width * target.height * 4)
        func span(_ index: Int, _ count: Int, _ length: Int) -> Range<Int> {
            let start = index * length / count
            return start ..< max(start + 1, (index + 1) * length / count)
        }
        for y in 0 ..< target.height {
            let rows = span(y, target.height, source.height)
            for x in 0 ..< target.width {
                let columns = span(x, target.width, source.width)
                for channel in 0 ..< 4 {
                    let sum = rows.reduce(0) { sum, row in columns.reduce(sum) { $0 + Int(bytes[(row * source.width + $1) * 4 + channel]) } }
                    result.append(UInt8(sum / (rows.count * columns.count)))
                }
            }
        }
        return PlatformPixels(premultipliedRGBA: Data(result), colorSpace: colorSpace)
    }
}

public protocol PlatformImageStorage: AnyObject {
    var identity: AnyObject { get }
    var hasFloatingPointComponents: Bool { get }
    func eightBitChannels() -> PlatformImage?
    func blackOverlay(opacity: CGFloat, asMask: Bool) -> PlatformImage?
    func pixels() -> PlatformPixels?
    func pixels(width: Int, height: Int, colorSpace: PlatformColorSpace?) -> PlatformPixels?
}

public extension PlatformImageStorage {
    var identity: AnyObject { self }
    var hasFloatingPointComponents: Bool { false }
    func eightBitChannels() -> PlatformImage? { nil }
    func blackOverlay(opacity: CGFloat, asMask: Bool) -> PlatformImage? { nil }
    func pixels(width: Int, height: Int, colorSpace: PlatformColorSpace?) -> PlatformPixels? { nil }
}

public struct PlatformImage: Equatable {
    public let width: Int
    public let height: Int
    public let scale: CGFloat
    public let storage: PlatformImageStorage

    public init(width: Int, height: Int, scale: CGFloat = 1, storage: PlatformImageStorage) {
        (self.width, self.height, self.scale, self.storage) = (width, height, scale, storage)
    }

    init?(memory source: AnyObject) {
        guard let storage = source as? MemoryImage else { return nil }
        self = storage.image
    }

    public static let empty = MemoryImage(PlatformPixels(premultipliedRGBA: Data(count: 4)), width: 1, height: 1, scale: 1).image

    public init?(width: Int, height: Int, scale: CGFloat = 1, pixels: PlatformPixels) {
        let row = width.multipliedReportingOverflow(by: 4), size = row.partialValue.multipliedReportingOverflow(by: height)
        guard width > 0, height > 0, scale > 0, !row.overflow, !size.overflow, pixels.premultipliedRGBA.count == size.partialValue else { return nil }
        self.init(width: width, height: height, scale: scale, storage: MemoryImage(pixels, width: width, height: height, scale: scale))
    }

    public static func == (lhs: PlatformImage, rhs: PlatformImage) -> Bool {
        lhs.storage.identity === rhs.storage.identity && lhs.width == rhs.width && lhs.height == rhs.height && lhs.scale == rhs.scale
    }
    public var pixels: PlatformPixels? { storage.pixels() }
    public func pixels(width: Int, height: Int, colorSpace: PlatformColorSpace? = nil) -> PlatformPixels? {
        guard width > 0, height > 0 else { return nil }
        if let native = storage.pixels(width: width, height: height, colorSpace: colorSpace) { return native }
        guard self.width > 0, self.height > 0, let source = pixels,
              self.width <= source.premultipliedRGBA.count / 4 / self.height,
              self.width * self.height * 4 == source.premultipliedRGBA.count,
              width <= PlatformPixels.byteLimit / 4 / height,
              let matched = source.converted(to: colorSpace ?? source.colorSpace) else { return nil }
        if width == self.width, height == self.height { return matched }
        return matched.averaged(from: (self.width, self.height), to: (width, height))
    }
    public func resized(width: Int, height: Int) -> PlatformImage? {
        pixels(width: width, height: height).flatMap { PlatformImage(width: width, height: height, pixels: $0) }
    }
    public var size: CGSize { CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale) }
}

private final class MemoryImage: PlatformImageStorage {
    private let width, height: Int
    private let scale: CGFloat
    private let value: PlatformPixels

    init(_ value: PlatformPixels, width: Int, height: Int, scale: CGFloat) {
        (self.value, self.width, self.height, self.scale) = (value, width, height, scale)
    }

    var image: PlatformImage { PlatformImage(width: width, height: height, scale: scale, storage: self) }
    func pixels() -> PlatformPixels? { value }

    func blackOverlay(opacity: CGFloat, asMask: Bool) -> PlatformImage? {
        let source = value.premultipliedRGBA
        guard opacity.isFinite, source.count <= PlatformPixels.byteLimit else { return nil }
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
        return PlatformImage(width: width, height: height, scale: scale, pixels: PlatformPixels(premultipliedRGBA: result, colorSpace: value.colorSpace))
    }
}
