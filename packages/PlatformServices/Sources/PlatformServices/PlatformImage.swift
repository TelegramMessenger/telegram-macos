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

public protocol PlatformImageSource: AnyObject {
    var platformImage: PlatformImage { get }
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
        if let buffer = source as? PlatformPixelBuffer {
            self = buffer.image
        } else if let source = source as? PlatformImageSource {
            self = source.platformImage
        } else {
            return nil
        }
    }

    public static let empty = PlatformImage(width: 1, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data(count: 4)))!

    public init?(width: Int, height: Int, scale: CGFloat = 1, pixels: PlatformPixels) {
        let layout = PlatformPixelLayout(width: width, height: height, bytesPerRow: width.multipliedReportingOverflow(by: 4).partialValue, format: .rgba8, colorSpace: pixels.colorSpace)
        guard layout.byteCount == pixels.premultipliedRGBA.count else { return nil }
        self.init(data: pixels.premultipliedRGBA, layout: layout, scale: scale)
    }

    public init?(data: Data, layout: PlatformPixelLayout, scale: CGFloat = 1) {
        guard scale > 0, let buffer = PlatformPixelBuffer(data: data, layout: layout, scale: scale) else { return nil }
        self = buffer.image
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
