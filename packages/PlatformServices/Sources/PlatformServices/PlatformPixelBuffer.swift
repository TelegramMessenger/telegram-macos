import Foundation
import TelegramRust

public enum PlatformPixelFormat: Hashable {
    case rgba8, bgra8, rgba16, rgba16Float

    public var bytesPerPixel: Int { self == .rgba8 || self == .bgra8 ? 4 : 8 }
    var rustCode: UInt64 { self == .rgba8 ? 0 : self == .bgra8 ? 1 : self == .rgba16 ? 2 : 3 }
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
    private enum Storage {
        case data(Data)
        case rgba([UInt8])
    }

    private let storage: Storage
    var framePixels: [UInt8]? {
        if case let .rgba(bytes) = storage { return bytes }
        return nil
    }
    public var data: Data {
        switch storage {
        case let .data(data): return data
        case let .rgba(bytes): return Data(bytes)
        }
    }
    public let layout: PlatformPixelLayout
    public let scale: CGFloat
    private let lock = NSLock()
    private var native: AnyObject?

    public init?(data: Data, layout: PlatformPixelLayout, scale: CGFloat = 1) {
        guard let count = layout.byteCount, layout.offset <= data.count, count <= data.count - layout.offset else { return nil }
        (storage, self.layout, self.scale) = (.data(data), layout, scale)
    }

    init?(width: Int, height: Int, framePixels: [UInt8]) {
        let layout = PlatformPixelLayout(width: width, height: height, bytesPerRow: width.multipliedReportingOverflow(by: 4).partialValue, format: .rgba8)
        guard layout.byteCount == framePixels.count else { return nil }
        (storage, self.layout, scale) = (.rgba(framePixels), layout, 1)
    }

    public var hasFloatingPointComponents: Bool { layout.format == .rgba16Float }
    public var image: PlatformImage { PlatformImage(width: layout.width, height: layout.height, scale: scale, storage: self) }

    public var bytes: Data {
        let data = self.data, start = data.startIndex + layout.offset
        return layout.offset == 0 && layout.byteCount == data.count ? data : data[start ..< start + layout.bytesPerRow * layout.height]
    }

    public func native<Image: AnyObject>(_ make: (PlatformPixelBuffer) -> Image?) -> Image? {
        lock.withLock {
            if native == nil { native = make(self) }
            return native as? Image
        }
    }

    public func pixels() -> PlatformPixels? {
        if layout.format == .rgba8, !layout.isOpaque, layout.bytesPerRow == layout.width * 4 {
            return PlatformPixels(premultipliedRGBA: bytes, colorSpace: layout.colorSpace)
        }
        return render(mode: 0, opacity: 0).map { PlatformPixels(premultipliedRGBA: $0, colorSpace: layout.colorSpace) }
    }

    public func blackOverlay(opacity: CGFloat, asMask: Bool) -> PlatformImage? {
        guard let result = render(mode: asMask ? 2 : 1, opacity: Double(opacity)) else { return nil }
        return result.isEmpty ? image : PlatformImage(width: layout.width, height: layout.height, scale: scale, pixels: PlatformPixels(premultipliedRGBA: result, colorSpace: layout.colorSpace))
    }

    private func render(mode: UInt64, opacity: Double) -> Data? {
        let header: [UInt64] = [UInt64(layout.width), UInt64(layout.height), UInt64(layout.bytesPerRow), layout.format.rustCode, layout.isOpaque ? 1 : 0, mode, opacity.bitPattern]
        let answer = telegram_pixel_open(0, header, header.count * 8)
        guard let plan = answer.object else { return nil }
        defer { _ = loom_bridge_free(plan) }
        if answer.length == 0 { return Data() }
        let source = bytes, strideBytes = layout.bytesPerRow, rowBytes = layout.width * 4
        let batchRows = max(1, min(layout.height, (256 * 1024) / max(1, strideBytes)))
        var result = Data(capacity: answer.length), output = [UInt8](repeating: 0, count: batchRows * rowBytes)
        var remaining = layout.height, cursor = source.startIndex
        while remaining > 0 {
            let rows = min(batchRows, remaining), inBytes = rows * strideBytes, outBytes = rows * rowBytes
            let input = [UInt8](source[cursor ..< cursor + inBytes])
            if output.count != outBytes { output = [UInt8](repeating: 0, count: outBytes) }
            guard telegram_pixel_rows(plan, input, inBytes, &output, outBytes) == TELEGRAM_RUST_DONE else { return nil }
            result.append(contentsOf: output)
            cursor += inBytes
            remaining -= rows
        }
        return result
    }
}

public protocol PlatformVideoPixels: AnyObject {
    var width: Int { get }
    var height: Int { get }
    func bgra(width: Int, height: Int, bytesPerRow: Int, unpremultiply: Bool) -> Data?
}
