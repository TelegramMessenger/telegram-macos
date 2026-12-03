import Foundation
import AppKit
import IOSurface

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

public enum DocumentTextFormat: Int32, Codable {
    case rtf = 1, rtfd, html, markdown
    case sanitizedRTF, sanitizedRTFD, sanitizedHTML, sanitizedMarkdown
    case inlineMarkdown, streamingMarkdown
    case preparedMarkdown
    case outgoingMarkdown
}

public enum DocumentRecognitionMode: Int32 {
    case text = 1, qr, textAndQR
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

public enum DocumentLimits {
    public static let bundleName = "DocumentService.xpc"
    public static let maximumInputBytes = 64 * 1024 * 1024
    public static let maximumRichTextBytes = maximumInputBytes
    public static let maximumContactBytes = 256 * 1024
    public static let maximumReplyBytes = 96 * 1024 * 1024
    public static let maximumTextUnits = 1024 * 1024
    public static let maximumRuns = 16 * 1024
    public static let maximumObservations = 4096
    public static let maximumPixelBytes = 256 * 1024 * 1024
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

    public static func validPixels(width: Int, height: Int, bytesPerRow: Int) -> Bool {
        width > 0 && height > 0 && width <= 8192 && height <= 8192 && bytesPerRow >= width * 4 && bytesPerRow <= maximumPixelBytes / height
    }

    public static func validSurface(_ surface: IOSurface) -> Bool {
        validPixels(width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow) && surface.bytesPerElement == 4 && surface.allocationSize >= surface.bytesPerRow * surface.height && surface.allocationSize <= maximumPixelBytes && surface.planeCount == 0
    }

    public static func makeSurface(width: Int, height: Int, clear: Bool = true, bgra: Bool = false) -> IOSurface? {
        guard width > 0, width <= 8192 else { return nil }
        let row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4)
        guard validPixels(width: width, height: height, bytesPerRow: row), let result = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .bytesPerRow: row, .pixelFormat: bgra ? 0x42475241 : 0x52474241]), validSurface(result) else { return nil }
        if clear { memset(result.baseAddress, 0, result.allocationSize) }
        return result
    }

    public static func makeBoard() -> IOSurface? {
        guard let board = IOSurface(properties: [.width: 16, .height: 1, .bytesPerElement: 4, .bytesPerRow: 64]) else { return nil }
        board.baseAddress.storeBytes(of: UInt32(0), as: UInt32.self)
        return board
    }

    public static func boardAddress(_ board: IOSurface) -> UnsafeMutablePointer<UInt32>? {
        guard board.width == 16, board.height == 1, board.bytesPerRow == 64, board.bytesPerElement == 4, board.planeCount == 0, board.allocationSize >= 64, board.allocationSize <= 65536 else { return nil }
        return board.baseAddress.assumingMemoryBound(to: UInt32.self)
    }

    public static func context(_ surface: IOSurface) -> CGContext? {
        context(surface, colorSpace: CGColorSpaceCreateDeviceRGB())
    }

    public static func context(_ surface: IOSurface, colorSpace: CGColorSpace) -> CGContext? {
        guard validSurface(surface) else { return nil }
        let info = surface.pixelFormat == 0x42475241 ? CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        return CGContext(data: surface.baseAddress, width: surface.width, height: surface.height, bitsPerComponent: 8, bytesPerRow: surface.bytesPerRow, space: colorSpace, bitmapInfo: info)
    }

    public static func image(_ surface: IOSurface) -> CGImage? {
        image(surface, colorSpace: CGColorSpaceCreateDeviceRGB())
    }

    public static func image(_ surface: IOSurface, colorSpace: CGColorSpace) -> CGImage? {
        guard validSurface(surface) else { return nil }
        let data = Data(bytes: surface.baseAddress, count: surface.bytesPerRow * surface.height)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let info = surface.pixelFormat == 0x42475241 ? CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        return CGImage(width: surface.width, height: surface.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: surface.bytesPerRow, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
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
        guard let data = try? JSONEncoder().encode(value), data.count <= DocumentLimits.maximumReplyBytes else { return nil }
        return data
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
        return try? JSONDecoder().decode(type, from: data)
    }
}

public struct DocumentPDFMetadata: Codable {
    public let text: String
    public let pageCount: Int
    public let pageSize: CGSize
    public let renderedSize: CGSize
    public let imageSize: CGSize

    public init(text: String, pageCount: Int, pageSize: CGSize, renderedSize: CGSize? = nil, imageSize: CGSize? = nil) {
        self.text = text
        self.pageCount = pageCount
        self.pageSize = pageSize
        self.renderedSize = renderedSize ?? pageSize
        self.imageSize = imageSize ?? renderedSize ?? pageSize
    }

    public var isValid: Bool {
        imageSize.width.isFinite && imageSize.height.isFinite && imageSize.width > 0 && imageSize.height > 0 && imageSize.width <= 1000000 && imageSize.height <= 1000000 && text.utf16.count <= DocumentLimits.maximumTextUnits && pageCount > 0 && pageCount <= 100000 && pageSize.width.isFinite && pageSize.height.isFinite && pageSize.width > 0 && pageSize.height > 0 && pageSize.width <= 1000000 && pageSize.height <= 1000000 && renderedSize.width.isFinite && renderedSize.height.isFinite && renderedSize.width > 0 && renderedSize.height > 0 && renderedSize.width <= 8192 && renderedSize.height <= 8192
    }
}

public struct DocumentPDFPage {
    public let imageSize: CGSize
    public let image: CGImage
    public let text: String
    public let pageCount: Int
    public let pageSize: CGSize
}

public struct DocumentRecognition: Codable {
    public enum Kind: String, Codable { case text, qr }
    public let kind: Kind
    public let text: String
    public let topLeft: CGPoint
    public let topRight: CGPoint
    public let bottomLeft: CGPoint
    public let bottomRight: CGPoint
    public let boundingBox: CGRect

    public init(kind: Kind, text: String, topLeft: CGPoint, topRight: CGPoint, bottomLeft: CGPoint, bottomRight: CGPoint, boundingBox: CGRect) {
        self.kind = kind
        self.text = text
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomLeft = bottomLeft
        self.bottomRight = bottomRight
        self.boundingBox = boundingBox
    }

    public var isValid: Bool {
        let values = [topLeft.x, topLeft.y, topRight.x, topRight.y, bottomLeft.x, bottomLeft.y, bottomRight.x, bottomRight.y, boundingBox.minX, boundingBox.minY, boundingBox.maxX, boundingBox.maxY]
        return text.utf16.count <= DocumentLimits.maximumTextUnits && values.allSatisfy { $0.isFinite && $0 >= -0.01 && $0 <= 1.01 } && boundingBox.width >= 0 && boundingBox.height >= 0
    }
}
