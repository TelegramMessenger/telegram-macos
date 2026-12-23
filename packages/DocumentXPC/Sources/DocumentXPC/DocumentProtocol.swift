import Foundation
import BoundedMemory
import DocumentMessages
@_exported import DocumentRecords

public struct DocumentWarmupParts: OptionSet {
    public let rawValue: Int32
    public init(rawValue: Int32) { self.rawValue = rawValue }
    public static let pdf = DocumentWarmupParts(rawValue: 1)
    public static let text = DocumentWarmupParts(rawValue: 2)
    public static let vision = DocumentWarmupParts(rawValue: 4)
    public static let contact = DocumentWarmupParts(rawValue: 8)
    public static let subject = DocumentWarmupParts(rawValue: 16)
    public static let all: DocumentWarmupParts = [.pdf, .text, .vision, .contact, .subject]

    var isValid: Bool { Self.all.isSuperset(of: self) && (self == .subject || !contains(.subject)) }
}

extension DocumentLimits {
    public static let maximumVectorPixels = 16 * 1024 * 1024
    public static let maximumPendingBytes = 512 * 1024 * 1024
    public static let maximumQueued = 16
    public static let maximumQueuedMessages = 272
    public static let maximumPendingMessageBytes = 32 * 1024 * 1024
    public static let watchdog: TimeInterval = 120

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
