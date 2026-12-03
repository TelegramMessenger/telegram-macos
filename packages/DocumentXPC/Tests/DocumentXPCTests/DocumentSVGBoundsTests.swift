import XCTest
import AppKit
import Darwin
@testable import DocumentXPC
@testable import DocumentServer

private final class SVGBoundsConnection: NSXPCConnection {
    let session: DocumentSession

    init(_ session: DocumentSession) {
        self.session = session
        super.init()
    }

    override func resume() {}
    override func invalidate() { invalidationHandler?() }
    override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { session }
}

final class DocumentSVGBoundsTests: XCTestCase {
    private func svg(width: Int, height: Int) -> Data {
        Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(width)\" height=\"\(height)\"><rect width=\"10\" height=\"10\" fill=\"red\"/></svg>".utf8)
    }

    private func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    func testTinySVGWithLargeDeclaredSizeCapsNaturalRasterBeforeAllocating() throws {
        for side in [1024, 4096, 8192] {
            let input = svg(width: side, height: side)
            XCTAssertLessThan(input.count, 128)
            let before = footprint()
            let reply = try XCTUnwrap(DocumentParser.renderNaturalReply(data: input, page: 0, includeText: false))
            let page = try XCTUnwrap(DocumentNaturalWire.decode(reply))
            let growth = footprint() - before
            XCTAssertEqual(page.imageSize, CGSize(width: side, height: side))
            XCTAssertEqual(page.image.width, page.image.height)
            XCTAssertLessThanOrEqual(page.image.width * page.image.height, DocumentLimits.maximumVectorPixels)
            XCTAssertLessThanOrEqual(reply.count, DocumentLimits.maximumVectorPixels * 4 + 4096)
            print("svg \(side)x\(side) input=\(input.count) bytes natural=\(page.image.width)x\(page.image.height) reply=\(reply.count) bytes footprint +\(growth >> 20) MiB")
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
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("svg-bounds-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("large.svg")
        try svg(width: 4096, height: 4096).write(to: url)
        let session = DocumentSession(sandboxed: true)
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        session.testMarker = marker
        let client = DocumentClient(poisonFile: directory.appendingPathComponent("poison")) { SVGBoundsConnection(session) }
        client.requiresBoard = false
        let document = expectation(description: "Quick Look document")
        DocumentFilePreview.prepareDocument(at: url, formatHint: "svg", client: client) { result in
            XCTAssertEqual(result?.ext, "png")
            let rep = result.flatMap { NSBitmapImageRep(data: $0.data) }
            XCTAssertEqual(rep?.pixelsWide, 2048)
            XCTAssertEqual(rep?.pixelsHigh, 2048)
            print("svg 4096x4096 Quick Look PNG=\(result?.data.count ?? -1) bytes \(rep?.pixelsWide ?? 0)x\(rep?.pixelsHigh ?? 0)")
            document.fulfill()
        }
        wait(for: [document], timeout: 10)
        let thumbnail = expectation(description: "staged thumbnail")
        DocumentFilePreview.prepare(at: url, formatHint: "svg", size: CGSize(width: 160, height: 160), client: client) { image in
            XCTAssertEqual(image?.width, 160)
            XCTAssertEqual(image?.height, 160)
            thumbnail.fulfill()
        }
        wait(for: [thumbnail], timeout: 10)
        let rejected = expectation(description: "oversized thumbnail box")
        DocumentFilePreview.prepare(at: url, formatHint: "svg", size: CGSize(width: 4096, height: 4096), client: client) { image in
            XCTAssertNil(image)
            rejected.fulfill()
        }
        wait(for: [rejected], timeout: 10)
        #endif
    }

    func testBoundedRouteSharesTerminalPoisonWithNaturalRendering() {
        let bytes = svg(width: 64, height: 64)
        let input = DocumentFaviconInput(data: bytes, size: CGSize(width: 2048, height: 2048), scale: 2, allowSVG: false)
        let encoded = DocumentWire.encode(input)!
        XCTAssertEqual(DocumentClient.nativeIdentityData(encoded, kind: DocumentNativeKind.boundedImage.rawValue), bytes)
    }
}
