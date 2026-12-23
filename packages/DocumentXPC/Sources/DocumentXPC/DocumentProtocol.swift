import Foundation
import BoundedMemory
import DocumentMessages
@_exported import DocumentRecords

@objc public protocol DocumentServiceXPC {
    func ping(reply: @escaping (Bool) -> Void)
    @objc optional func retainWarmth(reply: @escaping () -> Void)
    @objc optional func releaseWarmth()
    @objc optional func prewarm(_ recognition: Bool, reply: @escaping (Bool) -> Void)
    @objc optional func prewarmParts(_ parts: Int32, reply: @escaping (Bool) -> Void)
    func attachBoard(_ board: IOSurface)
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void)
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void)
    @objc optional func renderReceivedPDFSurface(_ data: Data, request: Int64, reply: @escaping (Data?, IOSurface?) -> Void)
    @objc optional func acknowledgeReceivedPDFSurface(_ request: Int64)
    @objc optional func renderReceivedPDFPreview(_ data: Data, request: Int64, reply: @escaping (Data?, NSData?) -> Void)
    @objc optional func renderReceivedPDFMappedPreview(_ data: Data, request: Int64, reply: @escaping (Data?, NSData?) -> Void)
    @objc optional func prepareReceivedPDFBuffers(reply: @escaping ([IOSurface]?) -> Void)
    @objc optional func releaseReceivedPDFBuffers()
    @objc optional func renderReceivedPDFBuffer(_ data: Data, request: Int64, reply: @escaping (Data?, Int32, NSData?) -> Void)
    @objc optional func importLockdownMarkdown(_ data: Data, request: Int64, arriving: Bool, imageWithAlt: String, image: String, reply: @escaping (Data?) -> Void)
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void)
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void)
    @objc optional func recognizePixels(_ pixels: NSData, offset: Int32, request: Int64, width: Int32, height: Int32, bytesPerRow: Int32, bgra: Bool, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void)
    @objc optional func liftSubject(_ surface: IOSurface, request: Int64, colorSpace: Data, x: Double, y: Double, reply: @escaping (Data?, IOSurface?) -> Void)
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void)
    func cancel(_ request: Int64)
}

@objc public protocol DocumentProgressXPC {
    func progress(_ request: Int64, fraction: Double)
}

public struct DocumentWarmupParts: OptionSet {
    public let rawValue: Int32
    public init(rawValue: Int32) { self.rawValue = rawValue }
    public static let pdf = DocumentWarmupParts(rawValue: 1)
    public static let text = DocumentWarmupParts(rawValue: 2)
    public static let vision = DocumentWarmupParts(rawValue: 4)
    public static let contact = DocumentWarmupParts(rawValue: 8)
    public static let subject = DocumentWarmupParts(rawValue: 16)
    public static let all: DocumentWarmupParts = [.pdf, .text, .vision, .contact, .subject]
}

extension DocumentLimits {
    public static let bundleName = "DocumentService.xpc"
    public static let maximumVectorPixels = 16 * 1024 * 1024
    public static let maximumPendingBytes = 512 * 1024 * 1024
    public static let maximumQueued = 16
    public static let watchdog: TimeInterval = 120
    public static let boardSlotIdle: UInt32 = 0
    public static let boardSlotBusy: UInt32 = 1
    public static let boardSlotCulprit: UInt32 = 2
    public static let boardSlotSuspect: UInt32 = 3

    public static func interface() -> NSXPCInterface {
        let interface = NSXPCInterface(with: DocumentServiceXPC.self)
        interface.setClasses(NSSet(objects: NSArray.self, IOSurface.self) as! Set<AnyHashable>, for: #selector(DocumentServiceXPC.prepareReceivedPDFBuffers(reply:)), argumentIndex: 0, ofReply: true)
        return interface
    }
    public static func progressInterface() -> NSXPCInterface { NSXPCInterface(with: DocumentProgressXPC.self) }

    public static func validSurface(_ surface: IOSurface) -> Bool {
        validPixels(width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow) && surface.bytesPerElement == 4 && surface.allocationSize >= surface.bytesPerRow * surface.height && surface.allocationSize <= maximumPixelBytes && surface.planeCount == 0
    }

    public static func makeSurface(width: Int, height: Int, clear: Bool = true, bgra: Bool = false) -> IOSurface? {
        guard width > 0, width <= 8192 else { return nil }
        let row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4)
        guard validPixels(width: width, height: height, bytesPerRow: row), let result = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .bytesPerRow: row, .pixelFormat: bgra ? 0x42475241 : 0x52474241]), validSurface(result) else { return nil }
        if clear, !SurfaceBytes.zero(result) { return nil }
        return result
    }

    public static func makeBoard() -> IOSurface? {
        guard let board = IOSurface(properties: [.width: 16, .height: 1, .bytesPerElement: 4, .bytesPerRow: 64]), let word = BoardWord(board, offset: 0) else { return nil }
        word.value = 0
        return board
    }

    public static func boardWord(_ board: IOSurface) -> BoardWord? {
        guard board.width == 16, board.height == 1, board.bytesPerRow == 64, board.bytesPerElement == 4, board.planeCount == 0, board.allocationSize >= 64, board.allocationSize <= 65536 else { return nil }
        return BoardWord(board, offset: 0)
    }

    public static func mapIntoProcess(_ surface: IOSurface) -> Bool {
        SurfaceBytes.contains(surface, offset: 0, count: surface.allocationSize)
    }

    public static func context(_ surface: IOSurface) -> CGContext? {
        context(surface, colorSpace: CGColorSpaceCreateDeviceRGB())
    }

    public static func context(_ surface: IOSurface, colorSpace: CGColorSpace) -> CGContext? {
        guard validSurface(surface) else { return nil }
        let info = surface.pixelFormat == 0x42475241 ? CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        return SurfaceBytes.context(surface, width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow, space: colorSpace, bitmapInfo: info)
    }

    public static func image(_ surface: IOSurface, colorSpace: CGColorSpace) -> CGImage? {
        guard validSurface(surface) else { return nil }
        guard let data = SurfaceBytes.copy(surface, offset: 0, count: surface.bytesPerRow * surface.height), let provider = CGDataProvider(data: data as CFData) else { return nil }
        let info = surface.pixelFormat == 0x42475241 ? CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        return CGImage(width: surface.width, height: surface.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: surface.bytesPerRow, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

extension DocumentSubjectWire {
    public static func transport(_ space: CGColorSpace?) -> (space: CGColorSpace, data: Data)? {
        if let space, drawable(space), let data = record(space)?.data {
            return (space, data)
        }
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB), let data = record(srgb)?.data else { return nil }
        return (srgb, data)
    }

    private static func record(_ space: CGColorSpace) -> DocumentColorSpaceRecord? {
        if CFEqual(space, CGColorSpaceCreateDeviceRGB()) { return .device }
        if let name = space.name as String?, let resolved = CGColorSpace(name: name as CFString), CFEqual(resolved, space) { return .named(name) }
        return (space.copyICCData() as Data?).map(DocumentColorSpaceRecord.profile)
    }

    public static func decode(_ data: Data) -> CGColorSpace? {
        let space: CGColorSpace?
        switch DocumentColorSpaceRecord(data: data) {
        case .device: space = CGColorSpaceCreateDeviceRGB()
        case let .named(name): space = CGColorSpace(name: name as CFString)
        case let .profile(bytes): space = CGColorSpace(iccData: bytes as CFData)
        case nil: space = nil
        }
        return space.flatMap { drawable($0) ? $0 : nil }
    }

    private static func drawable(_ space: CGColorSpace) -> Bool {
        guard space.model == .rgb, space.numberOfComponents == 3, !CGColorSpaceUsesExtendedRange(space) else { return false }
        return CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) != nil
    }

    public static func image(metadata: DocumentSubject, surface: IOSurface) -> CGImage? {
        guard validReply(metadata, width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow, maximumBytesPerRow: IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, surface.width * 4), format: surface.pixelFormat), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return DocumentLimits.image(surface, colorSpace: space)
    }
}

extension DocumentRecognitionPixels {
    static func snapshot(_ image: CGImage) -> DocumentMappedData? {
        guard canShare(width: image.width, height: image.height, bytesPerRow: image.bytesPerRow, bitsPerComponent: image.bitsPerComponent, bitsPerPixel: image.bitsPerPixel, info: image.bitmapInfo.rawValue),
              image.decode == nil, !image.isMask, image.colorSpace == CGColorSpaceCreateDeviceRGB(),
              let source = image.dataProvider?.data, CFDataGetLength(source) == image.bytesPerRow * image.height else { return nil }
        return DocumentMappedData(snapshot: source)
    }
}

public typealias DocumentRecognitionImage = CGImage

public struct DocumentLiftedSubject {
    public let image: CGImage
    public let rect: CGRect
}

public enum DocumentWire {
    public static func encode<T: Encodable>(_ value: T) -> Data? {
        if let value = value as? DocumentWallpaperInput { return DocumentWallpaperWire.encode(value) }
        if let value = value as? DocumentWallpaperResult { return DocumentWallpaperWire.encode(value) }
        if let value = value as? DocumentFaviconInput { return DocumentImageWire.encode(value) }
        if let value = value as? DocumentImagePreview { return DocumentImageWire.encode(value) }
        if let value = value as? DocumentAttributedText { return DocumentTextWire.encode(value) }
        if let value = value as? DocumentPDFMetadata { return DocumentPDFWire.encode(value) }
        if #available(macOS 12.0, *), let value = value as? DocumentMarkdownText { return DocumentMarkdownWire.encode(value) }
        if #available(macOS 12.0, *), let value = value as? DocumentPreparedMarkdown { return DocumentPreparedMarkdownWire.encode(value) }
        if let value = value as? DocumentContact { return DocumentContactWire.encode(value) }
        if let value = value as? DocumentInlineMarkdown { return DocumentInlineMarkdownWire.encode(value) }
        return DocumentRecordWire.encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, data: Data?) -> T? {
        guard let data, data.count <= DocumentLimits.maximumReplyBytes else { return nil }
        if type == DocumentWallpaperInput.self { return DocumentWallpaperWire.decodeInput(data) as? T }
        if type == DocumentWallpaperResult.self { return DocumentWallpaperWire.decodeResult(data) as? T }
        if type == DocumentFaviconInput.self { return DocumentImageWire.decodeInput(data) as? T }
        if type == DocumentImagePreview.self { return DocumentImageWire.decodePreview(data) as? T }
        if type == DocumentAttributedText.self { return DocumentTextWire.decode(data) as? T }
        if type == DocumentPDFMetadata.self { return DocumentPDFWire.decode(data) as? T }
        if #available(macOS 12.0, *), type == DocumentMarkdownText.self { return DocumentMarkdownWire.decode(data) as? T }
        if #available(macOS 12.0, *), type == DocumentPreparedMarkdown.self { return DocumentPreparedMarkdownWire.decode(data) as? T }
        if type == DocumentContact.self { return DocumentContactWire.decode(data) as? T }
        if type == DocumentInlineMarkdown.self { return DocumentInlineMarkdownWire.decode(data) as? T }
        return DocumentRecordWire.decode(type, data: data)
    }
}

public struct DocumentPDFPage {
    public let imageSize: CGSize
    public let image: CGImage
    public let pageCount: Int
}
