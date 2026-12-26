import Foundation
import DocumentMessages
import PlatformServices
@_exported import DocumentClientCore
@_exported import DocumentRecords

extension DocumentLimits {
    public static let maximumPendingBytes = 512 * 1024 * 1024
    public static let maximumQueuedMessages = 272
    public static let maximumPendingMessageBytes = 32 * 1024 * 1024

    public static func surfaceLayout(_ surface: DocumentSurface) -> DocumentSurfaceLayout {
        DocumentSurfaceLayout(width: surface.width, height: surface.height, pixelBytes: surface.bytesPerElement, bytesPerRow: surface.bytesPerRow, allocationSize: surface.allocationSize, planeCount: surface.planeCount, pixelFormat: surface.pixelFormat)
    }

    public static func validSurface(_ surface: DocumentSurface) -> Bool {
        surfaceLayout(surface).isBitmap
    }

    public static func pixelLayout(_ surface: DocumentSurface, colorSpace: PlatformColorSpace) -> PlatformPixelLayout? {
        guard validSurface(surface) else { return nil }
        return PlatformPixelLayout(width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow, format: surface.pixelFormat == 0x42475241 ? .bgra8 : .rgba8, colorSpace: colorSpace)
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
    public let raster: PlatformImage
    public let pageCount: Int

    init?(imageSize: CGSize, raster: PlatformImage?, pageCount: Int) {
        guard let raster, raster.isDrawable else { return nil }
        (self.imageSize, self.raster, self.pageCount) = (imageSize, raster, pageCount)
    }
}
