import DocumentRecords
import Foundation

public protocol DocumentPicture {
    associatedtype Raster
    var size: CGSize { get }
    var isBitmap: Bool { get }
    var pageCount: Int? { get }
    func select(page: Int)
    func fitted(to size: CGSize) -> Self?
    func raster(scale: CGFloat?) -> (image: Raster, width: Int, height: Int)?
    func contents(ofPage page: Int, includeText: Bool) -> (text: String, pageCount: Int, size: CGSize)?
}

public struct DocumentPictureRenderer<Picture: DocumentPicture> {
    public typealias Page = (metadata: DocumentPDFMetadata, image: Picture.Raster)

    private let open: (Data) -> Picture?

    public init(open: @escaping (Data) -> Picture?) {
        self.open = open
    }

    public func receivedPDF(_ data: Data) -> Page? {
        guard Self.accepts(data), DocumentReceivedMedia.requiresPDFService(data, isLocal: false), let picture = open(data), let pageCount = picture.pageCount,
              Self.isDrawable(picture.size), let raster = Self.raster(of: picture) else { return nil }
        return Self.page(raster, text: "", pageCount: pageCount, pageSize: picture.size, imageSize: picture.size)
    }

    public func bounded(_ input: DocumentFaviconInput) -> Page? {
        guard input.isValid, DocumentFilePreviewPolicy.isValidImageBounds(width: Double(input.size.width), height: Double(input.size.height)) else { return nil }
        return page(0, of: input.data, includeText: false, bounds: input.size, scale: input.scale)
    }

    public func page(_ page: Int, of data: Data, includeText: Bool, bounds: CGSize? = nil, scale: CGFloat = 2) -> Page? {
        guard Self.accepts(data), page >= 0, let picture = open(data) else { return nil }
        let isPaged = picture.pageCount != nil, pageCount = picture.pageCount ?? 1
        guard pageCount > 0, pageCount <= 100000, page < pageCount, isPaged || !includeText else { return nil }
        if isPaged { picture.select(page: page) }
        let size = picture.size, isVector = !isPaged && !picture.isBitmap
        guard Self.isDrawable(size) else { return nil }
        let rasterScale = Self.scale(of: size, bounds: bounds, scale: scale, isVector: isVector)
        guard bounds == nil || rasterScale != nil, let raster = Self.raster(of: picture, scale: rasterScale) else { return nil }
        if let bounds {
            guard CGFloat(raster.width) <= bounds.width, CGFloat(raster.height) <= bounds.height else { return nil }
        } else if isVector {
            guard raster.width * raster.height <= DocumentLimits.maximumVectorPixels else { return nil }
        }
        var text = "", pageSize = size
        if isPaged {
            guard let contents = picture.contents(ofPage: page, includeText: includeText), includeText || contents.pageCount == pageCount else { return nil }
            (text, pageSize) = (contents.text, contents.size)
        }
        return Self.page(raster, text: text, pageCount: pageCount, pageSize: pageSize, imageSize: size)
    }

    public func icon(_ input: DocumentFaviconInput, fitting target: CGSize? = nil, bitmapOnly: Bool = false, vector: (DocumentFaviconInput) -> Picture?) -> (image: Picture.Raster, size: CGSize)? {
        guard input.isValid else { return nil }
        let native = open(input.data).flatMap { !bitmapOnly || $0.isBitmap ? $0 : nil }
        guard var picture = native ?? (input.allowSVG ? vector(input) : nil) else { return nil }
        if let target {
            guard Self.isDrawable(target), let fitted = picture.fitted(to: target) else { return nil }
            picture = fitted
        }
        let size = picture.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0, size.width <= 8192, size.height <= 8192 else { return nil }
        return picture.raster(scale: nil).map { ($0.image, size) }
    }

    public func attachment(_ data: Data, filename: String, isImageExtension: (String) -> Bool, isBitmap: (Data) -> Bool, pixels: (Picture.Raster) -> Data?) -> DocumentTextAttachment? {
        guard data.count <= DocumentTextAttachment.maximumBytes else { return nil }
        let original = DocumentTextAttachment(data: data, filename: filename)
        let pathExtension = NSString(string: filename.split { "/\\".contains($0) }.last.map(String.init) ?? "").pathExtension.lowercased()
        guard Self.imageExtensions.contains(pathExtension) || isImageExtension(pathExtension), !isBitmap(data), let picture = open(data), Self.isDrawable(picture.size),
              let raster = Self.raster(of: picture), raster.width * raster.height * 4 <= DocumentTextAttachment.maximumBytes - data.count, let bytes = pixels(raster.image) else { return original }
        return DocumentTextAttachment(data: data, filename: filename, preview: DocumentImagePreview(data: bytes, width: raster.width, height: raster.height, size: picture.size))
    }

    public static func scale(of size: CGSize, bounds: CGSize?, scale: CGFloat, isVector: Bool) -> CGFloat? {
        let maximumPixels = CGFloat(DocumentLimits.maximumVectorPixels)
        var result: CGFloat
        if let bounds {
            result = min(scale, bounds.width / size.width, bounds.height / size.height)
        } else if isVector, size.width * size.height * 4 > maximumPixels {
            result = min(2, (maximumPixels / (size.width * size.height)).squareRoot())
        } else {
            return nil
        }
        let limit = bounds.map { (width: $0.width, height: $0.height, pixels: $0.width * $0.height) } ?? (width: 8192, height: 8192, pixels: maximumPixels)
        for _ in 0 ..< 64 {
            let width = (size.width * result).rounded(.up), height = (size.height * result).rounded(.up)
            if width <= limit.width, height <= limit.height, width * height <= limit.pixels { return result }
            result *= 0.99
        }
        return nil
    }

    private static func accepts(_ data: Data) -> Bool {
        !data.isEmpty && data.count <= DocumentLimits.maximumInputBytes
    }

    private static func isDrawable(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width >= 1 && size.height >= 1 && size.width <= 8192 && size.height <= 8192
    }

    private static func raster(of picture: Picture, scale: CGFloat? = nil) -> (image: Picture.Raster, width: Int, height: Int)? {
        picture.raster(scale: scale).flatMap { DocumentLimits.validPixels(width: $0.width, height: $0.height, bytesPerRow: $0.width * 4) ? $0 : nil }
    }

    private static func page(_ raster: (image: Picture.Raster, width: Int, height: Int), text: String, pageCount: Int, pageSize: CGSize, imageSize: CGSize) -> Page? {
        let metadata = DocumentPDFMetadata(text: text, pageCount: pageCount, pageSize: pageSize, renderedSize: CGSize(width: Double(raster.width), height: Double(raster.height)), imageSize: imageSize)
        return metadata.isValid ? (metadata, raster.image) : nil
    }

    private static var imageExtensions: Set<String> {
        [
            "art", "avif", "bm", "bmp", "dwg", "dxf", "fif", "flo", "fpx", "g3",
            "gif", "heic", "heif", "icns", "ico", "ief", "iefs", "jfif", "jp2", "jpe",
            "jpeg", "jpg", "jps", "jut", "mcf", "nap", "naplps", "nif", "niff", "pbm",
            "pct", "pcx", "pgm", "pic", "pict", "pm", "png", "pnm", "ppm", "psd",
            "qif", "qti", "qtif", "ras", "rast", "rf", "rgb", "rp", "svf", "svg",
            "tif", "tiff", "turbot", "wbmp", "webp", "xbm", "xif", "xpm", "xwd",
        ]
    }
}
