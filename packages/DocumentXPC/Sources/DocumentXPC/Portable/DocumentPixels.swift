import DocumentMessages
import DocumentRecords
import Foundation
import PlatformServices

public struct DocumentSurface {
    public static let bgraFormat: UInt32 = 0x42475241
    public static let rgbaFormat: UInt32 = 0x52474241
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let pixelFormat: UInt32
    public let pixels: Data
    public var bytesPerElement: Int { 4 }
    public var planeCount: Int { 0 }
    public var allocationSize: Int { pixels.count }

    public init?(width: Int, height: Int, bytesPerRow: Int, pixelFormat: UInt32 = Self.bgraFormat, pixels: Data) {
        guard DocumentLimits.validPixels(width: width, height: height, bytesPerRow: bytesPerRow), pixels.count == bytesPerRow * height,
              pixelFormat == Self.bgraFormat || pixelFormat == Self.rgbaFormat else { return nil }
        (self.width, self.height, self.bytesPerRow, self.pixelFormat, self.pixels) = (width, height, bytesPerRow, pixelFormat, pixels)
    }

    init(_ reader: inout IsolatedReader) throws {
        let sides = (0 ..< 4).map { _ in Result { try reader.integer(UInt32.self) } }
        let values = try sides.map { try $0.get() }
        guard let surface = Self(width: Int(values[0]), height: Int(values[1]), bytesPerRow: Int(values[2]), pixelFormat: values[3],
                                 pixels: try reader.slice(maximum: IsolatedInlineBulk.maximumBytes)) else { throw IsolatedFailureCode.malformedInput }
        self = surface
    }

    func write(to writer: inout IsolatedWriter) {
        for value in [UInt32(width), UInt32(height), UInt32(bytesPerRow), pixelFormat] { writer.put(value) }
        writer.put(pixels)
    }

    func image(colorSpace: PlatformColorSpace) -> PlatformImage? {
        PlatformImage(data: pixels, layout: PlatformPixelLayout(width: width, height: height, bytesPerRow: bytesPerRow, format: pixelFormat == Self.bgraFormat ? .bgra8 : .rgba8, colorSpace: colorSpace))
    }
}

struct DocumentBulkMessage {
    let head: Data
    let surface: DocumentSurface?
    private let bytes: Data
    var count: Int { bytes.count }
    func copyBytes() -> Data? { bytes }

    init?(_ message: IsolatedMessage) {
        guard let parts = IsolatedInlineBulk(message), let body = parts.copyBytes(), let content = IsolatedReader.read(body, { reader in
            (try reader.slice(maximum: body.count), try reader.optional { try DocumentSurface(&$0) })
        }) else { return nil }
        head = parts.head
        (bytes, surface) = content
    }
}

extension IsolatedMessage {
    init(head: Data, bulk: Data, surface: DocumentSurface?) {
        var writer = IsolatedWriter(capacity: bulk.count + (surface?.allocationSize ?? 0) + 32)
        writer.put(bulk)
        writer.put(surface) { $1.write(to: &$0) }
        self = IsolatedInlineBulk.message(head: head, bulk: writer.data)
    }
}

extension DocumentLimits {
    static let pageSize = 1
    static let maximumCarriedBytes = IsolatedInlineBulk.maximumBytes
    static let previewColorSpace = PlatformColorSpace.sRGB
    static let requestAttachments = IsolatedAttachmentCount.none
    static let replyAttachments = IsolatedAttachmentCount.none
    static func alignedRow(width: Int) -> Int { width * 4 }
    public static func image(_ surface: DocumentSurface, colorSpace: PlatformColorSpace = .sRGB) -> PlatformImage? { validSurface(surface) ? surface.image(colorSpace: colorSpace) : nil }
}

extension DocumentClient {
    static func surface(_ image: PlatformImage, space: PlatformColorSpace) -> DocumentSurface? {
        let space = space == .deviceRGB ? nil : space
        guard let pixels = image.pixels(width: image.width, height: image.height, colorSpace: space) else { return nil }
        return DocumentSurface(width: image.width, height: image.height, bytesPerRow: image.width * 4, pixelFormat: DocumentSurface.rgbaFormat, pixels: pixels.premultipliedRGBA)
    }
}

extension DocumentDigest {
    static func strips(of image: PlatformImage, rows _: Int, _ visit: (Data) -> Void) -> Bool {
        image.pixels.map { visit($0.premultipliedRGBA) } != nil
    }
}

extension PlatformImage {
    var isDrawable: Bool { true }
    var colorSpace: PlatformColorSpace? { (storage as? PlatformPixelBuffer)?.layout.colorSpace }
    var png: Data? { Platform.current.pngData(storage.identity) }
    func deviceRGBA(limit: Int) -> Data? { width * height * 4 <= limit ? pixels?.premultipliedRGBA : nil }
}

extension PlatformColorSpace {
    var isDrawable: Bool { self == .deviceRGB || self == .sRGB }
}
