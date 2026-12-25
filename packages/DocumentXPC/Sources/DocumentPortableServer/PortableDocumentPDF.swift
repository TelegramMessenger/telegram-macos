import DocumentImportCore
import DocumentMessages
import DocumentRecords
import DocumentXPC
import Foundation
import PlatformServices
#if os(Windows)
import DocumentWindowsPDFNative
#endif

final class PortableDocumentPDF: DocumentPicture {
    #if os(Windows)
    private static let mostPixels = CGFloat(IsolatedMessage.maximumInlineBytes / 4 - 1 << 15)
    static let isSupported = true
    private let handle: OpaquePointer
    private let totalPages: Int
    private var selectedPage: Int = 0
    private(set) var size: CGSize
    #else
    static let isSupported = false
    private(set) var size: CGSize = .zero
    #endif

    var isBitmap: Bool { false }

    var pageCount: Int? {
        #if os(Windows)
        return totalPages
        #else
        return nil
        #endif
    }

    init?(_ data: Data) {
        #if os(Windows)
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes,
              let count = UInt32(exactly: data.count),
              let opened = data.withUnsafeBytes({ buffer -> OpaquePointer? in
                  guard let base = buffer.bindMemory(to: UInt8.self).baseAddress else { return nil }
                  return document_windows_pdf_open(base, count)
              }) else { return nil }
        let pages = Int(document_windows_pdf_page_count(opened))
        var width: Double = 0, height: Double = 0
        guard pages > 0, pages <= 100000, document_windows_pdf_page_size(opened, 0, &width, &height) != 0 else {
            document_windows_pdf_close(opened)
            return nil
        }
        handle = opened
        totalPages = pages
        size = CGSize(width: width, height: height)
        #else
        return nil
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

    static func answerReceived(_ data: Data) -> Result<Data, IsolatedFailureCode> {
        guard isSupported else { return .failure(.unsupportedInput) }
        let renderer = DocumentPictureRenderer(open: PortableDocumentPDF.init)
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
        switch previews.reply(to: .receivedPDF, data: data) {
        case let .picture(metadata, surface): return .success(DocumentReply.picture(metadata, surface: surface).data)
        case .unavailable: return .failure(.unsupportedInput)
        case .internalError: return .failure(.internalError)
        case .bytes, .empty, .malformedInput, .cancelled: return .failure(.malformedInput)
        }
    }

    static func answerNatural(_ kind: DocumentRequestKind, data: Data) -> Result<Data, IsolatedFailureCode> {
        guard isSupported else { return .failure(.unsupportedInput) }
        let renderer = DocumentPictureRenderer(open: PortableDocumentPDF.init)
        var previews = DocumentPreviewDispatcher(layout: DocumentLimits.surfaceLayout)
        previews.naturalPDF = { bytes, page, includeText in
            renderer.page(page, of: bytes, includeText: includeText).flatMap { rendered in
                DocumentNaturalFrame.encode(rendered.metadata).map { $0 + rendered.image }
            }
        }
        guard case let .bytes(reply) = previews.reply(to: kind, data: data) else { return .failure(.malformedInput) }
        return .success(reply)
    }

    func select(page: Int) {
        #if os(Windows)
        guard page >= 0, page < totalPages, page != selectedPage else { return }
        var width: Double = 0, height: Double = 0
        if document_windows_pdf_page_size(handle, Int32(page), &width, &height) != 0 {
            selectedPage = page
            size = CGSize(width: width, height: height)
        } else {
            selectedPage = page
            size = .zero
        }
        #endif
    }

    func fitted(to _: CGSize) -> PortableDocumentPDF? { nil }

    func contents(ofPage page: Int, includeText _: Bool) -> (text: String, pageCount: Int, size: CGSize)? {
        #if os(Windows)
        guard page >= 0, page < totalPages else { return nil }
        var width: Double = 0, height: Double = 0
        guard document_windows_pdf_page_size(handle, Int32(page), &width, &height) != 0 else { return nil }
        return ("", totalPages, CGSize(width: width, height: height))
        #else
        return nil
        #endif
    }

    func raster(scale: CGFloat?) -> (image: Data, width: Int, height: Int)? {
        #if os(Windows)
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
        var output = Data(count: Int(outputBytes))
        let rendered = output.withUnsafeMutableBytes { buffer -> Int32 in
            guard let base = buffer.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return document_windows_pdf_render_bgra(handle, Int32(selectedPage), Int32(width), Int32(height), base, outputBytes)
        }
        return rendered != 0 ? (output, width, height) : nil
        #else
        return nil
        #endif
    }
}
