#if !canImport(CoreGraphics)
import DocumentMessages
import DocumentRecords
import Foundation
import LoomCore
import PlatformServices

public typealias DocumentPixelImage = LoomPixelImage
public typealias DocumentColorSpace = LoomColorSpace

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

    var image: LoomPixelImage? {
        let bytes = pixelFormat == Self.bgraFormat ? [UInt8](pixels) : [UInt8](pixels).swappingRedAndBlue()
        return LoomPixelImage(width: width, height: height, bytesPerRow: bytesPerRow, pixels: bytes)
    }
}

extension [UInt8] {
    func swappingRedAndBlue() -> [UInt8] {
        var bytes = self
        for index in stride(from: 0, to: count - 3, by: 4) { bytes.swapAt(index, index + 2) }
        return bytes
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
    static func alignedRow(width: Int) -> Int { width * 4 }
    public static func image(_ surface: DocumentSurface, colorSpace _: LoomColorSpace) -> LoomPixelImage? { validSurface(surface) ? surface.image : nil }
}

extension DocumentClient {
    static func surface(_ image: LoomPixelImage, space _: LoomColorSpace) -> DocumentSurface? {
        DocumentSurface(width: image.width, height: image.height, bytesPerRow: image.bytesPerRow, pixels: Data(image.pixels.prefix(image.bytesPerRow * image.height)))
    }
}

extension DocumentDigest {
    static func strips(of image: LoomPixelImage, rows _: Int, _ visit: (Data) -> Void) -> Bool {
        for row in 0 ..< image.height { visit(Data(image.pixels[row * image.bytesPerRow ..< row * image.bytesPerRow + image.width * 4])) }
        return true
    }
}

public enum DocumentReceivedPDFWire {
    private static let colorSpaces = 7

    static func prewarmDisplayProfile() {}

    private static func frame(_ metadata: Data, _ surface: DocumentSurface) -> DocumentRasterFrame? {
        guard let frame = DocumentRasterFrame.header(metadata, colorSpaces: colorSpaces), frame.pixelBits == 32,
              surface.width == frame.width, surface.height == frame.height,
              surface.pixelFormat == DocumentSurfaceLayout.format(pixelBits: frame.pixelBits, info: frame.info) else { return nil }
        return frame
    }

    static func accepts(metadata: Data, surface: DocumentSurface) -> Bool { frame(metadata, surface) != nil }

    public static func decode(metadata: Data, surface: DocumentSurface) -> DocumentPDFPage? {
        guard let frame = frame(metadata, surface), let image = surface.image else { return nil }
        return DocumentPDFPage(imageSize: frame.metadata.imageSize, image: image, pageCount: frame.metadata.pageCount)
    }
}

public enum DocumentNaturalWire {
    static let maximumReplyBytes = min(DocumentRasterFrame.maximumReplyBytes, IsolatedInlineBulk.maximumBytes)

    public static func decode(_ data: Data) -> DocumentPDFPage? {
        guard let frame = DocumentNaturalFrame.decode(data),
              let image = LoomPixelImage(width: frame.width, height: frame.height, bytesPerRow: frame.width * 4, pixels: [UInt8](data.dropFirst(frame.pixelOffset))) else { return nil }
        return DocumentPDFPage(imageSize: frame.metadata.imageSize, image: image, pageCount: frame.metadata.pageCount)
    }
}

extension DocumentImagePreview {
    public init?(image: LoomPixelImage, size: CGSize) {
        guard let pixels = Self.pixels(of: image) else { return nil }
        self.init(data: pixels, width: image.width, height: image.height, size: size)
        guard isValid else { return nil }
    }

    public static func pixels(of image: LoomPixelImage) -> Data? {
        guard DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4), image.width * image.height * 4 <= DocumentTextAttachment.maximumBytes else { return nil }
        let row = image.width * 4
        return Data((0 ..< image.height).flatMap { image.pixels[$0 * image.bytesPerRow ..< $0 * image.bytesPerRow + row] }.swappingRedAndBlue())
    }

    public func makeImage() -> LoomPixelImage? {
        isValid ? LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: [UInt8](data).swappingRedAndBlue()) : nil
    }
}

extension DocumentSubjectWire {
    static let deviceSpace = LoomColorSpace(name: LoomColorSpace.sRGB)!
    private static let standard = LoomColorSpace(name: LoomColorSpace.sRGB)!

    static func transport(of _: LoomPixelImage) -> (space: LoomColorSpace, data: Data)? { (standard, Data([device])) }

    public static func decode(_ data: Data) -> LoomColorSpace? {
        data == Data([device]) || data == Data([named]) + Data(LoomColorSpace.sRGB.utf8) ? standard : nil
    }

    static func lifted(_ data: Data, surface: DocumentSurface) -> DocumentLiftedSubject? {
        accepts(data, surface: surface).flatMap { metadata in
            DocumentLimits.image(surface, colorSpace: standard).map { DocumentLiftedSubject(image: $0, rect: metadata.rect) }
        }
    }
}
#endif
