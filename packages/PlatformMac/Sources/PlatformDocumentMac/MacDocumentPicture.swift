import AppKit
import MacPixels
import PDFKit
import PlatformServices

public final class MacDocumentPicture {
    private let data: Data
    private let source: NSImage

    private init(data: Data, source: NSImage) { (self.data, self.source) = (data, source) }

    public convenience init?(data: Data) {
        guard let source = NSImage(data: data) else { return nil }
        self.init(data: data, source: source)
    }

    public convenience init(image: CGImage, size: CGSize) {
        self.init(data: Data(), source: NSImage(cgImage: image, size: size))
    }

    public convenience init?(image: PlatformImage, size: CGSize) {
        guard let cgImage = image.cgImage else { return nil }
        self.init(image: cgImage, size: size)
    }

    public static func isBitmap(_ data: Data) -> Bool { NSBitmapImageRep(data: data) != nil }

    public var size: CGSize { source.size }
    public var isBitmap: Bool { source.representations.first is NSBitmapImageRep }
    public var pageCount: Int? { pages?.pageCount }
    private var pages: NSPDFImageRep? { source.representations.first as? NSPDFImageRep }

    public func select(page: Int) {
        guard let pages, pages.currentPage != page else { return }
        pages.currentPage = page
        source.size = pages.size
    }

    public func fitted(to size: CGSize) -> MacDocumentPicture? {
        guard let representation = source.bestRepresentation(for: CGRect(origin: .zero, size: size), context: nil, hints: nil) else { return nil }
        let resized = NSImage(size: size)
        resized.addRepresentation(representation)
        return MacDocumentPicture(data: data, source: resized)
    }

    public func raster(scale: CGFloat? = nil) -> (image: PlatformImage, width: Int, height: Int)? {
        var rect = CGRect(origin: .zero, size: source.size)
        let image = scale.map { source.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: AffineTransform(scale: $0)]) }
            ?? source.cgImage(forProposedRect: nil, context: nil, hints: nil)
        return image.map { (PlatformImage($0), $0.width, $0.height) }
    }

    public func contents(ofPage page: Int, includeText: Bool) -> (text: String, pageCount: Int, size: CGSize)? {
        if includeText {
            guard let document = PDFDocument(data: data), let contents = document.page(at: page) else { return nil }
            return (contents.string ?? "", document.pageCount, contents.bounds(for: .mediaBox).size)
        }
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider), let contents = document.page(at: page + 1) else { return nil }
        return ("", document.numberOfPages, contents.getBoxRect(.mediaBox).size)
    }
}
