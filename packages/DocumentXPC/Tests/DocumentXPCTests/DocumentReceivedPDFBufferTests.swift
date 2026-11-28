import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentReceivedPDFBufferTests: XCTestCase {
    func testStageDiagnosticMeasuresThePreallocatedBufferRoute() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLabStages/main.swift"))
        XCTAssertTrue(source.contains("buffered_received_render_decode"))
        XCTAssertTrue(source.contains("DocumentParser.renderReceivedPDFBufferedPreviewParts(data: data, buffer:"))
    }

    func testBufferNegotiationUsesAnExplicitSecureSurfaceAllowlist() throws {
        let classes = DocumentLimits.interface().classes(for: #selector(DocumentServiceXPC.prepareReceivedPDFBuffers(reply:)), argumentIndex: 0, ofReply: true)
        let names = Set(classes.compactMap { ($0 as? AnyClass).map(NSStringFromClass) })
        XCTAssertEqual(names, Set([NSStringFromClass(NSArray.self), NSStringFromClass(IOSurface.self)]))
    }

    func testUnavailableBufferFallsBackToTheSameNativeRasterWithoutRerendering() throws {
        let data = try pdf(width: 400, height: 600, gray: 0.4)
        let expected = try XCTUnwrap(NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let result = try XCTUnwrap(DocumentParser.renderReceivedPDFBufferedPreviewParts(data: data, buffer: nil))
        let page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: result.metadata, pixels: XCTUnwrap(result.pixels)))
        XCTAssertEqual(page.image.dataProvider?.data as Data?, expected.dataProvider?.data as Data?)
        XCTAssertEqual(page.image.colorSpace, expected.colorSpace)
        XCTAssertEqual(page.image.bitmapInfo, expected.bitmapInfo)
    }

    func testServiceRejectsUnsandboxedAndInvalidatedBufferPreparation() {
        for invalidated in [false, true] {
            let session = DocumentSession(sandboxed: invalidated)
            if invalidated { session.invalidate() }
            let completed = expectation(description: "unavailable session refuses buffers")
            session.prepareReceivedPDFBuffers { buffers in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertNil(buffers)
                completed.fulfill()
            }
            wait(for: [completed], timeout: 1)
        }
    }

    func testServicePreservesRetainedImagesAndFallsBackWhenBothBuffersAreLeased() throws {
        #if DEBUG
        guard DocumentReceivedPDFWire.makeBuffer() != nil else { throw XCTSkip("IOSurface unavailable") }
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        let session = DocumentSession(sandboxed: true)
        session.testMarker = marker
        var buffers: [IOSurface] = []
        let ready = expectation(description: "buffers prepared")
        session.prepareReceivedPDFBuffers { buffers = $0 ?? []; ready.fulfill() }
        wait(for: [ready], timeout: 2)
        XCTAssertEqual(buffers.count, 2)
        var retained: [DocumentPDFPage] = []
        var expected: [Data] = []
        for index in 0 ..< 3 {
            let data = try pdf(width: index == 1 ? 600 : 400, height: index == 1 ? 400 : 600, gray: CGFloat(index + 1) / 4)
            let image = try XCTUnwrap(NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            expected.append(try XCTUnwrap(image.dataProvider?.data) as Data)
            let completed = expectation(description: "native buffered preview")
            session.renderReceivedPDFBuffer(data, request: Int64(index + 1)) { metadata, slot, pixels in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(slot, index < 2 ? Int32(index) : -1)
                if let metadata {
                    let page = pixels.flatMap { DocumentReceivedPDFWire.decode(metadata: metadata, pixels: $0) } ?? (slot >= 0 && Int(slot) < buffers.count ? DocumentReceivedPDFWire.decode(metadata: metadata, surface: buffers[Int(slot)]) : nil)
                    if let page { retained.append(page) } else { XCTFail("Missing native pixels") }
                } else { XCTFail("Missing native metadata") }
                session.acknowledgeReceivedPDFSurface(Int64(index + 1))
                completed.fulfill()
            }
            wait(for: [completed], timeout: 2)
            for (index, page) in retained.enumerated() {
                XCTAssertEqual(page.image.dataProvider?.data as Data?, expected[index])
            }
        }
        session.invalidate()
        for (index, page) in retained.enumerated() {
            XCTAssertEqual(page.image.dataProvider?.data as Data?, expected[index])
        }
        #else
        throw XCTSkip("Crash marker injection requires debug build")
        #endif
    }

    private func pdf(width: CGFloat, height: CGFloat, gray: CGFloat) throws -> Data {
        let data = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(gray: gray, alpha: 1))
        context.fill(bounds)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    func testServiceOffersPrewarmedBufferNegotiationAndRendering() {
        let session = DocumentSession(sandboxed: true)
        XCTAssertTrue(session.responds(to: #selector(DocumentServiceXPC.prepareReceivedPDFBuffers(reply:))))
        XCTAssertTrue(session.responds(to: #selector(DocumentServiceXPC.renderReceivedPDFBuffer(_:request:reply:))))
    }

    func testBufferPixelsDecodeWithNativeDimensionsAndRetainTheSurface() throws {
        guard let surface = IOSurface(properties: [.width: 2048, .height: 1024, .bytesPerElement: 4, .bytesPerRow: 8192]) else { throw XCTSkip("IOSurface unavailable") }
        for half in [false, true] {
            let row = 128 * (half ? 8 : 4)
            let info = CGImageAlphaInfo.premultipliedLast.rawValue | (half ? CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue : 0)
            let context = try XCTUnwrap(CGContext(data: nil, width: 128, height: 64, bitsPerComponent: half ? 16 : 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info))
            context.setFillColor(CGColor(srgbRed: 0.3, green: 0.6, blue: 0.9, alpha: 0.7))
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 40))
            let image = try XCTUnwrap(context.makeImage())
            let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 128, height: 64)), image: image))
            let framed = try XCTUnwrap(DocumentReceivedPDFWire.bufferMetadata(parts.metadata, pixelCount: parts.pixels.length, capacity: surface.allocationSize))
            memcpy(surface.baseAddress, parts.pixels.bytes, parts.pixels.length)
            try autoreleasepool {
                let page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: framed, surface: surface))
                XCTAssertEqual(page.image.width, 128)
                XCTAssertEqual(page.image.height, 64)
                XCTAssertEqual(page.image.bytesPerRow, row)
                XCTAssertEqual(page.image.bitmapInfo, image.bitmapInfo)
                XCTAssertEqual(page.image.dataProvider?.data as Data?, parts.pixels as Data)
                XCTAssertTrue(surface.isInUse)
                XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: framed.dropLast(), surface: surface))
            }
            XCTAssertFalse(surface.isInUse)
        }
    }
    func testPrewarmedBuffersAreBoundedAndReservedUntilAcknowledged() throws {
        let pool = DocumentReceivedPDFBufferPool([10, 20, 30])
        XCTAssertEqual(pool.buffers, [10, 20])
        XCTAssertEqual(try XCTUnwrap(pool.take(request: 1, available: { _ in true })).index, 0)
        XCTAssertEqual(try XCTUnwrap(pool.take(request: 2, available: { _ in true })).index, 1)
        XCTAssertNil(pool.take(request: 3, available: { _ in true }))
        pool.acknowledge(request: 99)
        XCTAssertNil(pool.take(request: 3, available: { _ in true }))
        pool.acknowledge(request: 1)
        XCTAssertEqual(try XCTUnwrap(pool.take(request: 3, available: { _ in true })).buffer, 10)
        XCTAssertNil(pool.take(request: 4, available: { _ in true }))
    }

    func testRetainedImagesPreventReuseAndStaleAcknowledgementsCannotReleaseNewRequests() throws {
        let pool = DocumentReceivedPDFBufferPool([10, 20])
        _ = try XCTUnwrap(pool.take(request: 1, available: { _ in true }))
        _ = try XCTUnwrap(pool.take(request: 2, available: { _ in true }))
        pool.acknowledge(request: 1)
        pool.acknowledge(request: 2)
        XCTAssertNil(pool.take(request: 3, available: { _ in false }))
        XCTAssertEqual(try XCTUnwrap(pool.take(request: 3, available: { $0 == 20 })).buffer, 20)
        pool.acknowledge(request: 2)
        XCTAssertNil(pool.take(request: 4, available: { $0 == 20 }))
        pool.acknowledge(request: 3)
        XCTAssertEqual(try XCTUnwrap(pool.take(request: 4, available: { $0 == 20 })).buffer, 20)
    }

    func testCancelledOrRejectedBufferReservationCanRecoverWithoutAnImageAcknowledgement() throws {
        let pool = DocumentReceivedPDFBufferPool([10])
        _ = try XCTUnwrap(pool.take(request: 1, available: { _ in true }))
        pool.abandon(request: 2)
        XCTAssertNil(pool.take(request: 2, available: { _ in true }))
        pool.abandon(request: 1)
        XCTAssertEqual(try XCTUnwrap(pool.take(request: 2, available: { _ in true })).buffer, 10)
        pool.abandon(request: 1)
        XCTAssertNil(pool.take(request: 3, available: { _ in true }))
    }

    func testBufferMetadataPreservesNativeFormatsAndRejectsInsufficientCapacity() throws {
        for half in [false, true] {
            let row = 128 * (half ? 8 : 4)
            let info = CGImageAlphaInfo.premultipliedLast.rawValue | (half ? CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue : 0)
            let context = try XCTUnwrap(CGContext(data: nil, width: 128, height: 64, bitsPerComponent: half ? 16 : 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info))
            let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 128, height: 64)), image: XCTUnwrap(context.makeImage())))
            let framed = try XCTUnwrap(DocumentReceivedPDFWire.bufferMetadata(parts.metadata, pixelCount: parts.pixels.length, capacity: DocumentReceivedPDFWire.bufferCapacity))
            XCTAssertEqual(framed.dropFirst(8), parts.metadata)
            XCTAssertNil(DocumentReceivedPDFWire.bufferMetadata(parts.metadata, pixelCount: parts.pixels.length, capacity: parts.pixels.length - 1))
            XCTAssertNil(DocumentReceivedPDFWire.bufferMetadata(parts.metadata, pixelCount: parts.pixels.length - 1, capacity: DocumentReceivedPDFWire.bufferCapacity))
            XCTAssertNil(DocumentReceivedPDFWire.bufferMetadata(parts.metadata.dropLast(), pixelCount: parts.pixels.length, capacity: DocumentReceivedPDFWire.bufferCapacity))
            XCTAssertNil(DocumentReceivedPDFWire.bufferMetadata(parts.metadata, pixelCount: parts.pixels.length, capacity: Int.max))
        }
    }
}
