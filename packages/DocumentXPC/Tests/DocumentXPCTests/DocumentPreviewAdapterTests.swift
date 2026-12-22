import AppKit
import DocumentMessages
import DocumentPreviewCore
import XCTest
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentPreviewAdapterTests: XCTestCase {
    private var providers: DocumentPreviewProviders<DocumentPixels, Data> {
        let native = DocumentPreviewProviders.native(runtime: nil)
        return DocumentPreviewProviders(page: { request, _ in native.render(request) }, vector: { native.render($0) })
    }

    func testPDFPagesThroughTheRequestCodec() throws {
        let pdf = try makeTestPDF(width: 24, height: 16, pages: 2)
        func reply(_ data: Data, page: Int = 1) throws -> Data {
            let request = try XCTUnwrap(DocumentPageRequest(data: data, page: page, includeText: false))
            return try XCTUnwrap(providers.reply(to: XCTUnwrap(DocumentPreviewRequest.page(request).encode())))
        }
        let decoded = try XCTUnwrap(DocumentNaturalWire.decode(reply(pdf)))
        XCTAssertEqual(decoded.pageCount, 2)
        XCTAssertGreaterThanOrEqual(decoded.image.width, 24)
        XCTAssertEqual(decoded.image.width * 2, decoded.image.height * 3)
        for count in [1, 8, pdf.count / 4] {
            let truncated = try reply(Data(pdf.prefix(count)))
            XCTAssertNil(DocumentNaturalWire.decode(truncated))
            XCTAssertNotNil(DocumentNaturalFrame.diagnostic(truncated))
        }
        XCTAssertEqual(DocumentNaturalFrame.diagnostic(try reply(pdf, page: 2)), "page selection")
    }

    func testSVGThroughTheRequestCodec() throws {
        func input(_ prefix: String = "") -> DocumentFaviconInput {
            let svg = prefix + "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"12\" height=\"8\"><rect width=\"12\" height=\"8\" fill=\"#f00\"/></svg>"
            return DocumentFaviconInput(data: Data(svg.utf8), size: CGSize(width: 12, height: 8), scale: 1, allowSVG: true)
        }
        let request = try XCTUnwrap(DocumentVectorRequest(kind: .favicon, input: input()))
        let reply = try XCTUnwrap(providers.reply(to: XCTUnwrap(DocumentPreviewRequest.vector(request).encode())))
        let preview = try XCTUnwrap(DocumentImageWire.decodePreview(reply))
        XCTAssertEqual(preview.size, CGSize(width: 12, height: 8))
        XCTAssertEqual(preview.width * 2, preview.height * 3)
        XCTAssertTrue(preview.data.contains { $0 != 0 })
        XCTAssertNotNil(DocumentVectorPreview.renderSVG(input(), with: DocumentImageRenderer()))
        XCTAssertEqual(DocumentVectorRequest.maximumBoundedSide, DocumentFilePreview.maximumImageSide)
        XCTAssertNil(DocumentVectorPreview.renderSVG(input("<!DOCTYPE svg [<!ENTITY a \"b\">]>"), with: DocumentImageRenderer()))
    }

    func testCancelledPreviewsReturnBothReceivedBuffers() throws {
        #if DEBUG
        guard DocumentReceivedPDFWire.makeBuffer() != nil else { throw XCTSkip("IOSurface unavailable") }
        let session = try makeDebugSession(), pdf = try makeTestPDF(width: 400, height: 600)
        let buffers: [IOSurface] = awaitCallback { done in session.prepareReceivedPDFBuffers { done($0 ?? []) } }
        XCTAssertEqual(buffers.count, 2)
        func render(_ request: Int64, cancel: Bool) -> Int32 {
            awaitCallback(timeout: 10) { done in
                session.renderReceivedPDFBuffer(pdf, request: request) { _, slot, _ in
                    if cancel { session.acknowledgeReceivedPDFSurface(request) }
                    done(slot)
                }
                if cancel { session.cancel(request) }
            }
        }
        for request in 1 ... 6 as ClosedRange<Int64> { _ = render(request, cancel: true) }
        XCTAssertEqual([render(7, cancel: false), render(8, cancel: false), render(9, cancel: false)], [0, 1, -1])
        #else
        throw XCTSkip("Crash marker injection requires debug build")
        #endif
    }
}
