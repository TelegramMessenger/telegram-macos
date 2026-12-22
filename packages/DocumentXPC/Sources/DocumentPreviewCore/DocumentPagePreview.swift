import DocumentMessages
import DocumentRecords
import Foundation

public protocol DocumentRaster {
    var width: Int { get }
    var height: Int { get }
}

public protocol DocumentPageSource {
    associatedtype Image: DocumentRaster

    init?(data: Data)
    var pageCount: Int? { get }
    var isBitmap: Bool { get }
    var size: CGSize { get }
    func select(_ page: Int)
    func image(scale: CGFloat?) -> Image?
    func content(page: Int, includeText: Bool) -> (text: String, size: CGSize)?
}

public enum DocumentPagePreview {
    public static func render<Source: DocumentPageSource>(_ source: Source.Type, request: DocumentPageRequest, bounds: CGSize? = nil, scale: CGFloat = 2, rejected: (String) -> Void = { _ in }) -> (metadata: DocumentPDFMetadata, image: Source.Image)? {
        guard let source = Source(data: request.data) else { rejected("image import"); return nil }
        let paged = source.pageCount != nil, pageCount = source.pageCount ?? 1
        guard pageCount > 0, pageCount <= 100000, request.page < pageCount, paged || !request.includeText else { rejected("page selection"); return nil }
        source.select(request.page)
        guard let imageSize = logicalSize(source) else { rejected("logical dimensions"); return nil }
        let vector = !paged && !source.isBitmap
        let rasterScale = naturalScale(imageSize: imageSize, bounds: bounds, scale: scale, vector: vector)
        guard bounds == nil || rasterScale != nil else { rejected("raster bounds"); return nil }
        guard let image = raster(source, scale: rasterScale) else { rejected("raster creation"); return nil }
        if let bounds {
            guard CGFloat(image.width) <= bounds.width, CGFloat(image.height) <= bounds.height else { rejected("raster bounds"); return nil }
        } else if vector {
            guard image.width * image.height <= DocumentLimits.maximumVectorPixels else { rejected("raster bounds"); return nil }
        }
        guard let content = paged ? source.content(page: request.page, includeText: request.includeText) : ("", imageSize) else { rejected(request.includeText ? "PDF text" : "PDF geometry"); return nil }
        let metadata = DocumentPDFMetadata(text: content.text, pageCount: pageCount, pageSize: content.size, renderedSize: CGSize(width: image.width, height: image.height), imageSize: imageSize)
        guard metadata.isValid else { rejected("metadata"); return nil }
        return (metadata, image)
    }

    public static func receivedPage<Source: DocumentPageSource>(_ source: Source.Type, data: Data) -> (metadata: DocumentPDFMetadata, image: Source.Image)? {
        guard let source = Source(data: data), let pageCount = source.pageCount, let imageSize = logicalSize(source), let image = raster(source, scale: nil) else { return nil }
        let metadata = DocumentPDFMetadata(text: "", pageCount: pageCount, pageSize: imageSize, renderedSize: CGSize(width: image.width, height: image.height), imageSize: imageSize)
        return metadata.isValid ? (metadata, image) : nil
    }

    public static func naturalScale(imageSize: CGSize, bounds: CGSize?, scale: CGFloat, vector: Bool) -> CGFloat? {
        var result: CGFloat
        if let bounds {
            result = min(scale, bounds.width / imageSize.width, bounds.height / imageSize.height)
        } else if vector, imageSize.width * imageSize.height * 4 > CGFloat(DocumentLimits.maximumVectorPixels) {
            result = min(2, (CGFloat(DocumentLimits.maximumVectorPixels) / (imageSize.width * imageSize.height)).squareRoot())
        } else {
            return nil
        }
        let limit = bounds.map { (width: $0.width, height: $0.height, pixels: $0.width * $0.height) } ?? (width: 8192, height: 8192, pixels: CGFloat(DocumentLimits.maximumVectorPixels))
        for _ in 0 ..< 64 {
            let width = (imageSize.width * result).rounded(.up), height = (imageSize.height * result).rounded(.up)
            if width <= limit.width, height <= limit.height, width * height <= limit.pixels { return result }
            result *= 0.99
        }
        return nil
    }

    private static func logicalSize<Source: DocumentPageSource>(_ source: Source) -> CGSize? {
        let size = source.size
        guard size.width.isFinite, size.height.isFinite, size.width >= 1, size.height >= 1, size.width <= 8192, size.height <= 8192 else { return nil }
        return size
    }

    private static func raster<Source: DocumentPageSource>(_ source: Source, scale: CGFloat?) -> Source.Image? {
        guard let image = source.image(scale: scale), (1...8192).contains(image.width), DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4) else { return nil }
        return image
    }
}
