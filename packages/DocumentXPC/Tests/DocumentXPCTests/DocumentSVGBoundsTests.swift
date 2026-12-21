import XCTest
import AppKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentSVGBoundsTests: XCTestCase {
    private func svg(width: Int, height: Int) -> Data {
        Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(width)\" height=\"\(height)\"><rect width=\"10\" height=\"10\" fill=\"red\"/></svg>".utf8)
    }

    func testTinySVGWithLargeDeclaredSizeCapsNaturalRasterBeforeAllocating() throws {
        for side in [1024, 4096, 8192] {
            let input = svg(width: side, height: side)
            XCTAssertLessThan(input.count, 128)
            let reply = try XCTUnwrap(DocumentParser.renderNaturalReply(data: input, page: 0, includeText: false))
            let page = try XCTUnwrap(DocumentNaturalWire.decode(reply))
            XCTAssertEqual(page.imageSize, CGSize(width: side, height: side))
            XCTAssertEqual(page.image.width, page.image.height)
            XCTAssertLessThanOrEqual(page.image.width * page.image.height, DocumentLimits.maximumVectorPixels)
            XCTAssertLessThanOrEqual(reply.count, DocumentLimits.maximumVectorPixels * 4 + 4096)
        }
    }

    func testWideVectorKeepsAspectRatioUnderTheCap() throws {
        let (metadata, image) = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: svg(width: 8192, height: 4096), page: 0, includeText: false))
        XCTAssertEqual(metadata.imageSize, CGSize(width: 8192, height: 4096))
        XCTAssertLessThanOrEqual(image.width * image.height, DocumentLimits.maximumVectorPixels)
        XCTAssertEqual(Double(image.width) / Double(image.height), 2, accuracy: 0.01)
        XCTAssertNil(DocumentParser.naturalScale(imageSize: CGSize(width: 800, height: 100), bounds: nil, scale: 2, vector: true))
        XCTAssertNil(DocumentParser.naturalScale(imageSize: CGSize(width: 8192, height: 8192), bounds: nil, scale: 2, vector: false))
    }

    func testBoundedPreviewFitsLongestSideAndKeepsAspectRatio() throws {
        let bounds = CGSize(width: DocumentFilePreview.maximumImageSide, height: DocumentFilePreview.maximumImageSide)
        for (width, height, expected) in [(4096, 4096, CGSize(width: 2048, height: 2048)), (8192, 1024, CGSize(width: 2048, height: 256)), (800, 100, CGSize(width: 1600, height: 200)), (100, 50, CGSize(width: 200, height: 100))] {
            let reply = try XCTUnwrap(DocumentParser.renderBoundedReply(DocumentFaviconInput(data: svg(width: width, height: height), size: bounds, scale: 2, allowSVG: false)))
            let page = try XCTUnwrap(DocumentNaturalWire.decode(reply))
            XCTAssertEqual(CGSize(width: page.image.width, height: page.image.height), expected)
            XCTAssertEqual(page.imageSize, CGSize(width: width, height: height))
        }
        let thumbnail = try XCTUnwrap(DocumentNaturalWire.decode(XCTUnwrap(DocumentParser.renderBoundedReply(DocumentFaviconInput(data: svg(width: 300, height: 600), size: CGSize(width: 160, height: 160), scale: 2, allowSVG: false)))))
        XCTAssertEqual(CGSize(width: thumbnail.image.width, height: thumbnail.image.height), CGSize(width: 80, height: 160))
        XCTAssertNil(DocumentParser.renderBoundedReply(DocumentFaviconInput(data: svg(width: 100, height: 100), size: CGSize(width: 4096, height: 4096), scale: 1, allowSVG: false)))
    }

    func testSmallSVGNaturalRenderIsUnchanged() throws {
        let bytes = svg(width: 120, height: 80)
        let source = try XCTUnwrap(NSImage(data: bytes)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let (_, image) = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: bytes, page: 0, includeText: false))
        XCTAssertEqual(image.width, source.width)
        XCTAssertEqual(image.height, source.height)
    }

    func testQuickLookAndThumbnailPreviewsUseBoundedRoute() throws {
        #if DEBUG
        let poison = try makeTempPoisonFile(prefix: "svg-bounds")
        let url = poison.deletingLastPathComponent().appendingPathComponent("large.svg")
        try svg(width: 4096, height: 4096).write(to: url)
        let session = DocumentSession(sandboxed: true)
        let marker = DocumentMarker(DocumentLimits.makeBoard()!)!
        marker.value = 0
        session.testMarker = marker
        let client = DocumentClient(poisonFile: poison) { FakeXPCConnection(session) }
        client.requiresBoard = false
        let doc = awaitCallback("Quick Look document", timeout: 10) { done in
            DocumentFilePreview.prepareDocument(at: url, formatHint: "svg", client: client, pdf: { _ in XCTFail(); return nil }, completion: done)
        }
        XCTAssertEqual(doc?.ext, "png")
        let rep = doc.flatMap { NSBitmapImageRep(data: $0.data) }
        XCTAssertEqual(rep?.pixelsWide, 2048)
        XCTAssertEqual(rep?.pixelsHigh, 2048)
        let thumb: CGImage? = awaitCallback("staged thumbnail", timeout: 10) { done in
            DocumentFilePreview.prepare(at: url, formatHint: "svg", size: CGSize(width: 160, height: 160), client: client, raster: { _, _ in XCTFail(); return nil }, completion: done)
        }
        XCTAssertEqual(thumb?.width, 160)
        XCTAssertEqual(thumb?.height, 160)
        let rejected: CGImage? = awaitCallback("oversized thumbnail box", timeout: 10) { done in
            DocumentFilePreview.prepare(at: url, formatHint: "svg", size: CGSize(width: 4096, height: 4096), client: client, raster: { _, _ in XCTFail(); return nil }, completion: done)
        }
        XCTAssertNil(rejected)
        #endif
    }

    func testBoundedRouteSharesTerminalPoisonWithNaturalRendering() {
        let bytes = svg(width: 64, height: 64)
        let input = DocumentFaviconInput(data: bytes, size: CGSize(width: 2048, height: 2048), scale: 2, allowSVG: false)
        XCTAssertEqual(DocumentClient.nativeIdentityData(DocumentWire.encode(input)!, kind: DocumentNativeKind.boundedImage.rawValue), bytes)
    }
}
