import DocumentIcons
import DocumentImportCore
import DocumentMessages
import DocumentPDF
import DocumentRecords
import DocumentXPC
import Foundation
import PlatformServices
#if os(Windows)
import DocumentWindowsPDFNative
#endif

final class PortableDocumentPDF: DocumentPicture {
    private static let mostPixels = CGFloat(IsolatedMessage.maximumInlineBytes / 4 - 1 << 15)
    #if os(Windows)
    private let handle: OpaquePointer
    private lazy var reader = PDFDocument(data, isCancelled: isCancelled, fonts: PortableFonts.fonts)
    private let data: Data, isCancelled: () -> Bool
    #else
    private let reader: PDFDocument
    #endif
    private let totalPages: Int
    private var selectedPage = 0
    private(set) var size: CGSize

    var isBitmap: Bool { false }
    var pageCount: Int? { totalPages }

    init?(_ data: Data, isCancelled: @escaping () -> Bool) {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes else { return nil }
        #if os(Windows)
        guard let count = UInt32(exactly: data.count) else { return nil }
        let bytes = [UInt8](data)
        guard let opened = document_windows_pdf_open(bytes, count) else { return nil }
        let pages = Int(document_windows_pdf_page_count(opened))
        guard (1 ... 100000).contains(pages), let initialSize = Self.pageSize(of: 0, in: opened) else {
            document_windows_pdf_close(opened)
            return nil
        }
        (handle, self.data, self.isCancelled, totalPages, size) = (opened, data, isCancelled, pages, initialSize)
        #else
        guard let reader = PDFDocument(data, isCancelled: isCancelled, fonts: PortableFonts.fonts), let initialSize = reader.size(ofPage: 0) else { return nil }
        (self.reader, totalPages, size) = (reader, reader.pageCount, initialSize)
        #endif
    }

    #if os(Windows)
    deinit { document_windows_pdf_close(handle) }
    static func prepare() { document_windows_pdf_prepare() }
    private static func pageSize(of page: Int, in handle: OpaquePointer) -> CGSize? {
        var width: Double = 0, height: Double = 0
        guard document_windows_pdf_page_size(handle, Int32(page), &width, &height) != 0 else { return nil }
        return CGSize(width: width, height: height)
    }
    private func pageSize(of page: Int) -> CGSize? { Self.pageSize(of: page, in: handle) }
    private func text(ofPage page: Int) -> String { reader?.text(ofPage: page) ?? "" }
    private func renderBGRA(width: Int, height: Int) -> Data? {
        guard let outputBytes = UInt32(exactly: width * height * 4) else { return nil }
        var output = [UInt8](repeating: 0, count: Int(outputBytes))
        return document_windows_pdf_render_bgra(handle, Int32(selectedPage), Int32(width), Int32(height), &output, outputBytes) != 0 ? Data(output) : nil
    }
    #else
    static func prepare() {}
    private func pageSize(of page: Int) -> CGSize? { reader.size(ofPage: page) }
    private func text(ofPage page: Int) -> String { reader.text(ofPage: page) ?? "" }
    private func renderBGRA(width: Int, height: Int) -> Data? {
        reader.pixels(ofPage: selectedPage, width: width, height: height).map { Data(PortableDocumentPicture.swapRedBlue($0)) }
    }
    #endif

    static func received(_ bytes: Data, isCancelled: @escaping () -> Bool, rejected: () -> Void) -> (metadata: Data, surface: DocumentSurface, colorSpaces: Int)? {
        let renderer = DocumentPictureRenderer { PortableDocumentPDF($0, isCancelled: isCancelled) }
        guard let page = renderer.receivedPDF(bytes),
              let width = Int(exactly: page.metadata.renderedSize.width),
              let height = Int(exactly: page.metadata.renderedSize.height),
              let metadata = DocumentRasterFrame.encode(metadata: page.metadata, bits: 8, pixelBits: 32, info: 0x2002, color: 1, profile: Data()),
              let surface = DocumentSurface(width: width, height: height, bytesPerRow: width * 4, pixelFormat: DocumentSurface.bgraFormat, pixels: page.image) else {
            rejected()
            return nil
        }
        return (metadata, surface, DocumentReceivedPDFWire.colorSpaceCount)
    }

    static func natural(_ bytes: Data, page: Int, includeText: Bool, isCancelled: @escaping () -> Bool) -> Data? {
        DocumentPictureRenderer { PortableDocumentPDF($0, isCancelled: isCancelled) }.page(page, of: bytes, includeText: includeText).flatMap { rendered in
            DocumentNaturalFrame.encode(rendered.metadata).map { $0 + rendered.image }
        }
    }

    func select(page: Int) {
        guard page >= 0, page < totalPages, page != selectedPage else { return }
        (selectedPage, size) = (page, pageSize(of: page) ?? .zero)
    }

    func fitted(to _: CGSize) -> PortableDocumentPDF? { nil }

    func contents(ofPage page: Int, includeText: Bool) -> (text: String, pageCount: Int, size: CGSize)? {
        guard page >= 0, page < totalPages else { return nil }
        return pageSize(of: page).map { (includeText ? text(ofPage: page) : "", totalPages, $0) }
    }

    func raster(scale: CGFloat?) -> (image: Data, width: Int, height: Int)? {
        guard size.width.isFinite, size.height.isFinite, size.width >= 1, size.height >= 1 else { return nil }
        var factor = scale ?? 1
        guard factor.isFinite, factor > 0 else { return nil }
        let pixels = size.width * size.height * factor * factor
        if pixels > Self.mostPixels { factor *= (Self.mostPixels / pixels).squareRoot() }
        let width = max(1, Int((size.width * factor).rounded())), height = max(1, Int((size.height * factor).rounded()))
        guard DocumentLimits.validPixels(width: width, height: height, bytesPerRow: width * 4),
              let output = renderBGRA(width: width, height: height) else { return nil }
        return (output, width, height)
    }
}
