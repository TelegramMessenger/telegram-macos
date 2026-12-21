import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer
import BoundedMemory

final class DocumentReceivedPDFBufferTests: XCTestCase {
    private func grayPDF(width: CGFloat, height: CGFloat, gray: CGFloat) throws -> Data {
        try makeTestPDF(width: width, height: height) { context in
            context.setFillColor(CGColor(gray: gray, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    func testBufferAllowlistFallbackAndSessionPreparationBounds() throws {
        let classes = DocumentLimits.interface().classes(for: #selector(DocumentServiceXPC.prepareReceivedPDFBuffers(reply:)), argumentIndex: 0, ofReply: true)
        XCTAssertEqual(Set(classes.compactMap { ($0 as? AnyClass).map(NSStringFromClass) }), Set([NSStringFromClass(NSArray.self), NSStringFromClass(IOSurface.self)]))
        let session = DocumentSession(sandboxed: true)
        XCTAssertTrue(session.responds(to: #selector(DocumentServiceXPC.prepareReceivedPDFBuffers(reply:))))
        XCTAssertTrue(session.responds(to: #selector(DocumentServiceXPC.renderReceivedPDFBuffer(_:request:reply:))))

        let data = try grayPDF(width: 400, height: 600, gray: 0.4)
        let expected = try XCTUnwrap(NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let result = try XCTUnwrap(DocumentParser.renderReceivedPDFBufferedPreviewParts(data: data, buffer: nil))
        let page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: result.metadata, pixels: XCTUnwrap(result.pixels)))
        XCTAssertEqual(page.image.dataProvider?.data as Data?, expected.dataProvider?.data as Data?)
        XCTAssertEqual(page.image.colorSpace, expected.colorSpace)
        XCTAssertEqual(page.image.bitmapInfo, expected.bitmapInfo)

        for invalidated in [false, true] {
            let s = DocumentSession(sandboxed: invalidated)
            if invalidated { s.invalidate() }
            let buffers: [IOSurface]? = awaitCallback(timeout: 1) { done in s.prepareReceivedPDFBuffers { XCTAssertFalse(Thread.isMainThread); done($0) } }
            XCTAssertNil(buffers)
        }
    }

    func testServicePreservesRetainedImagesAndFallsBackWhenBothBuffersAreLeased() throws {
        #if DEBUG
        guard DocumentReceivedPDFWire.makeBuffer() != nil else { throw XCTSkip("IOSurface unavailable") }
        let session = try makeDebugSession()
        let buffers: [IOSurface] = awaitCallback { done in session.prepareReceivedPDFBuffers { done($0 ?? []) } }
        XCTAssertEqual(buffers.count, 2)
        var retained: [DocumentPDFPage] = [], expected: [Data] = []
        for index in 0 ..< 3 {
            let data = try grayPDF(width: index == 1 ? 600 : 400, height: index == 1 ? 400 : 600, gray: CGFloat(index + 1) / 4)
            expected.append(try XCTUnwrap(NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil)?.dataProvider?.data) as Data)
            awaitCallback("buffered preview") { done in
                session.renderReceivedPDFBuffer(data, request: Int64(index + 1)) { metadata, slot, pixels in
                    XCTAssertFalse(Thread.isMainThread)
                    XCTAssertEqual(slot, index < 2 ? Int32(index) : -1)
                    if let metadata, let page = pixels.flatMap({ DocumentReceivedPDFWire.decode(metadata: metadata, pixels: $0) }) ?? (slot >= 0 && Int(slot) < buffers.count ? DocumentReceivedPDFWire.decode(metadata: metadata, surface: buffers[Int(slot)]) : nil) {
                        retained.append(page)
                    } else { XCTFail("Missing native pixels") }
                    session.acknowledgeReceivedPDFSurface(Int64(index + 1))
                    done()
                }
            }
            for (i, page) in retained.enumerated() { XCTAssertEqual(page.image.dataProvider?.data as Data?, expected[i]) }
        }
        session.invalidate()
        for (i, page) in retained.enumerated() { XCTAssertEqual(page.image.dataProvider?.data as Data?, expected[i]) }
        #else
        throw XCTSkip("Crash marker injection requires debug build")
        #endif
    }

    func testBufferPixelsMetadataValidationAndPoolBounds() throws {
        guard let surface = IOSurface(properties: [.width: 2048, .height: 1024, .bytesPerElement: 4, .bytesPerRow: 8192]) else { throw XCTSkip("IOSurface unavailable") }
        for half in [false, true] {
            let row = 128 * (half ? 8 : 4)
            let image = try makeTestImage(width: 128, height: 64, half: half, bytesPerRow: row) { context in
                context.setFillColor(CGColor(srgbRed: 0.3, green: 0.6, blue: 0.9, alpha: 0.7))
                context.fill(CGRect(x: 0, y: 0, width: 100, height: 40))
            }
            let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 128, height: 64)), image: image))
            let framed = try XCTUnwrap(DocumentReceivedPDFWire.bufferMetadata(parts.metadata, pixelCount: parts.pixels.length, capacity: surface.allocationSize))
            XCTAssertEqual(framed.dropFirst(8), parts.metadata)
            XCTAssertNil(DocumentReceivedPDFWire.bufferMetadata(parts.metadata, pixelCount: parts.pixels.length, capacity: parts.pixels.length - 1))
            XCTAssertNil(DocumentReceivedPDFWire.bufferMetadata(parts.metadata, pixelCount: parts.pixels.length - 1, capacity: DocumentReceivedPDFWire.bufferCapacity))
            XCTAssertNil(DocumentReceivedPDFWire.bufferMetadata(parts.metadata.dropLast(), pixelCount: parts.pixels.length, capacity: DocumentReceivedPDFWire.bufferCapacity))
            XCTAssertNil(DocumentReceivedPDFWire.bufferMetadata(parts.metadata, pixelCount: parts.pixels.length, capacity: Int.max))
            XCTAssertTrue(BMSurfaceWrite(surface as IOSurfaceRef, 0, parts.pixels as CFData, 0, parts.pixels.length))
            try autoreleasepool {
                let page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: framed, surface: surface))
                XCTAssertEqual([page.image.width, page.image.height, page.image.bytesPerRow], [128, 64, row])
                XCTAssertEqual(page.image.bitmapInfo, image.bitmapInfo)
                XCTAssertEqual(page.image.dataProvider?.data as Data?, parts.pixels as Data)
                XCTAssertTrue(surface.isInUse)
                XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: framed.dropLast(), surface: surface))
            }
            XCTAssertFalse(surface.isInUse)
        }

        let bounded = DocumentReceivedPDFBufferPool([10, 20, 30])
        XCTAssertEqual(bounded.buffers, [10, 20])
        XCTAssertEqual(bounded.take(request: 1, available: { _ in true })?.index, 0)
        XCTAssertEqual(bounded.take(request: 2, available: { _ in true })?.index, 1)
        XCTAssertNil(bounded.take(request: 3, available: { _ in true }))
        bounded.acknowledge(request: 99)
        XCTAssertNil(bounded.take(request: 3, available: { _ in true }))
        bounded.acknowledge(request: 1)
        XCTAssertEqual(bounded.take(request: 3, available: { _ in true })?.buffer, 10)
        XCTAssertNil(bounded.take(request: 4, available: { _ in true }))

        let retained = DocumentReceivedPDFBufferPool([10, 20])
        _ = retained.take(request: 1, available: { _ in true }); _ = retained.take(request: 2, available: { _ in true })
        retained.acknowledge(request: 1); retained.acknowledge(request: 2)
        XCTAssertNil(retained.take(request: 3, available: { _ in false }))
        XCTAssertEqual(retained.take(request: 3, available: { $0 == 20 })?.buffer, 20)
        retained.acknowledge(request: 2)
        XCTAssertNil(retained.take(request: 4, available: { $0 == 20 }))
        retained.acknowledge(request: 3)
        XCTAssertEqual(retained.take(request: 4, available: { $0 == 20 })?.buffer, 20)

        let abandoned = DocumentReceivedPDFBufferPool([10])
        _ = abandoned.take(request: 1, available: { _ in true })
        abandoned.abandon(request: 2)
        XCTAssertNil(abandoned.take(request: 2, available: { _ in true }))
        abandoned.abandon(request: 1)
        XCTAssertEqual(abandoned.take(request: 2, available: { _ in true })?.buffer, 10)
        abandoned.abandon(request: 1)
        XCTAssertNil(abandoned.take(request: 3, available: { _ in true }))
    }
}
