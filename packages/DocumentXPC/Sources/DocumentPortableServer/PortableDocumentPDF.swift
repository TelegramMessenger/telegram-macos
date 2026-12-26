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
    private let reader: PDFDocument?
    #endif
    private let totalPages: Int
    private var selectedPage: Int = 0
    private(set) var size: CGSize

    var isBitmap: Bool { false }
    var pageCount: Int? { totalPages }

    init?(_ data: Data, isCancelled: @escaping () -> Bool) {
        #if os(Windows)
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes,
              let count = UInt32(exactly: data.count) else { return nil }
        let bytes = [UInt8](data)
        guard let opened = document_windows_pdf_open(bytes, count) else { return nil }
        let pages = Int(document_windows_pdf_page_count(opened))
        var width: Double = 0, height: Double = 0
        guard pages > 0, pages <= 100000, document_windows_pdf_page_size(opened, 0, &width, &height) != 0 else {
            document_windows_pdf_close(opened)
            return nil
        }
        handle = opened
        (self.data, self.isCancelled) = (data, isCancelled)
        totalPages = pages
        size = CGSize(width: width, height: height)
        #else
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes, let reader = PDFDocument(data, isCancelled: isCancelled, fonts: PortableFonts.fonts), let size = reader.size(ofPage: 0) else { return nil }
        (self.reader, totalPages, self.size) = (reader, reader.pageCount, size)
        #endif
    }

    deinit {
        #if os(Windows)
        document_windows_pdf_close(handle)
        #endif
    }

    static func prepare() {
        #if os(Windows)
        document_windows_pdf_prepare()
        #endif
    }

    static func answerReceived(_ data: Data, isCancelled: @escaping () -> Bool) -> Result<Data, IsolatedFailureCode> {
        let renderer = DocumentPictureRenderer { PortableDocumentPDF($0, isCancelled: isCancelled) }
        var previews = DocumentPreviewDispatcher(layout: DocumentLimits.surfaceLayout)
        previews.receivedPDF = { bytes, rejected in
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
        switch previews.reply(to: .receivedPDF, data: data, isCancelled: isCancelled) {
        case let .picture(metadata, surface): return .success(DocumentReply.picture(metadata, surface: surface).data)
        case .unavailable: return .failure(.unsupportedInput)
        case .internalError: return .failure(.internalError)
        case .cancelled: return .failure(.cancelled)
        case .bytes, .empty, .malformedInput: return .failure(.malformedInput)
        }
    }

    static func answerNatural(_ kind: DocumentRequestKind, data: Data, isCancelled: @escaping () -> Bool) -> Result<Data, IsolatedFailureCode> {
        let renderer = DocumentPictureRenderer { PortableDocumentPDF($0, isCancelled: isCancelled) }
        var previews = DocumentPreviewDispatcher(layout: DocumentLimits.surfaceLayout)
        previews.naturalPDF = { bytes, page, includeText in
            renderer.page(page, of: bytes, includeText: includeText).flatMap { rendered in
                DocumentNaturalFrame.encode(rendered.metadata).map { $0 + rendered.image }
            }
        }
        switch previews.reply(to: kind, data: data, isCancelled: isCancelled) {
        case let .bytes(reply): return .success(reply)
        case .cancelled: return .failure(.cancelled)
        default: return .failure(.malformedInput)
        }
    }

    func select(page: Int) {
        guard page >= 0, page < totalPages, page != selectedPage else { return }
        #if os(Windows)
        var width: Double = 0, height: Double = 0
        if document_windows_pdf_page_size(handle, Int32(page), &width, &height) != 0 {
            selectedPage = page
            size = CGSize(width: width, height: height)
        } else {
            selectedPage = page
            size = .zero
        }
        #else
        (selectedPage, size) = (page, reader?.size(ofPage: page) ?? .zero)
        #endif
    }

    func fitted(to _: CGSize) -> PortableDocumentPDF? { nil }

    func contents(ofPage page: Int, includeText: Bool) -> (text: String, pageCount: Int, size: CGSize)? {
        guard page >= 0, page < totalPages else { return nil }
        #if os(Windows)
        var width: Double = 0, height: Double = 0
        guard document_windows_pdf_page_size(handle, Int32(page), &width, &height) != 0 else { return nil }
        return (includeText ? text(ofPage: page) : "", totalPages, CGSize(width: width, height: height))
        #else
        return reader?.size(ofPage: page).map { (includeText ? text(ofPage: page) : "", totalPages, $0) }
        #endif
    }

    private func text(ofPage page: Int) -> String { reader?.text(ofPage: page) ?? "" }

    func raster(scale: CGFloat?) -> (image: Data, width: Int, height: Int)? {
        guard size.width.isFinite, size.height.isFinite, size.width >= 1, size.height >= 1 else { return nil }
        var factor = scale ?? 1
        guard factor.isFinite, factor > 0 else { return nil }
        let pixels = size.width * size.height * factor * factor
        if pixels > Self.mostPixels {
            factor *= (Self.mostPixels / pixels).squareRoot()
        }
        let width = max(1, Int((size.width * factor).rounded()))
        let height = max(1, Int((size.height * factor).rounded()))
        guard DocumentLimits.validPixels(width: width, height: height, bytesPerRow: width * 4),
              let outputBytes = UInt32(exactly: width * height * 4) else { return nil }
        #if os(Windows)
        var output = [UInt8](repeating: 0, count: Int(outputBytes))
        let rendered = document_windows_pdf_render_bgra(handle, Int32(selectedPage), Int32(width), Int32(height), &output, outputBytes)
        return rendered != 0 ? (Data(output), width, height) : nil
        #else
        return reader?.pixels(ofPage: selectedPage, width: width, height: height).map { (Data(PortableDocumentPicture.swapRedBlue($0)), width, height) }
        #endif
    }
}
