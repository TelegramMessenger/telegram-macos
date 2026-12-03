import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

private final class MappedRecognitionService: NSObject, DocumentServiceXPC {
    final class Connection: NSXPCConnection {
        let service: MappedRecognitionService
        init(_ service: MappedRecognitionService) { self.service = service; super.init() }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }
    var calls = 0
    var receive: ((NSData, Int32, Int32, Int32, Int32, Bool, Bool) -> Void)?
    var result: Data? = DocumentWire.encode([DocumentRecognition]())
    var pending: ((Data?) -> Void)?
    var delay = false
    var cancelled: (() -> Void)?
    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func attachBoard(_ board: IOSurface) {}
    func cancel(_ request: Int64) { cancelled?() }
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) { reply(nil) }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { XCTFail("Compatible pixels were staged through IOSurface"); reply(nil) }
    @objc func recognizePixels(_ pixels: NSData, offset: Int32, request: Int64, width: Int32, height: Int32, bytesPerRow: Int32, bgra: Bool, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) {
        XCTAssertFalse(Thread.isMainThread)
        calls += 1
        receive?(pixels, offset, width, height, bytesPerRow, bgra, reportProgress)
        if delay { pending = reply } else { reply(result) }
    }
}

final class DocumentMappedRecognitionTests: XCTestCase {
    private func image(width: Int = 6000, height: Int = 3375, bgra: Bool = false) throws -> CGImage {
        let info = bgra ? CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info))
        context.setFillColor(CGColor(gray: 0.7, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    private func client(_ service: MappedRecognitionService) -> DocumentClient {
        let client = DocumentClient { MappedRecognitionService.Connection(service) }
        #if DEBUG
        client.requiresBoard = false
        #endif
        return client
    }

    func testSixKRecognitionTransportsSnapshotWithoutPixelStaging() throws {
        for bgra in [false, true] {
            let service = MappedRecognitionService()
            let client = client(service)
            let image = try image(bgra: bgra)
            let expected = try XCTUnwrap(image.dataProvider?.data) as Data
            service.receive = { pixels, offset, width, height, row, order, progress in
                XCTAssertEqual(Int(bitPattern: pixels.bytes) % Int(getpagesize()), 0)
                XCTAssertEqual(Data(bytes: pixels.bytes.advanced(by: Int(offset)), count: expected.count), expected)
                XCTAssertEqual(width, 6000)
                XCTAssertEqual(height, 3375)
                XCTAssertEqual(row, 24000)
                XCTAssertEqual(order, bgra)
                XCTAssertTrue(progress)
            }
            let completed = expectation(description: "received recognition")
            client.recognize(image: image, mode: .textAndQR, progress: { _ in }) { values in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(values?.count, 0)
                completed.fulfill()
            }
            wait(for: [completed], timeout: 3)
            XCTAssertEqual(service.calls, 1)
        }
    }

    func testMappedRecognitionTransientFailureRetriesAndMalformedReplyIsTerminal() throws {
        let service = MappedRecognitionService()
        let client = client(service)
        let image = try image(width: 128, height: 128)
        for reply in [nil, DocumentWire.encode([DocumentRecognition]()), Data(), DocumentWire.encode([DocumentRecognition]())] {
            service.result = reply
            let completed = expectation(description: "recognition reply")
            client.recognize(image: image, mode: .qr) { _ in completed.fulfill() }
            wait(for: [completed], timeout: 2)
        }
        XCTAssertEqual(service.calls, 3)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

    func testMappedRecognitionCancellationSuppressesLateReplyAndReleasesAdmission() throws {
        let service = MappedRecognitionService()
        service.delay = true
        let client = client(service)
        let sent = expectation(description: "sent")
        let cancelled = expectation(description: "cancelled")
        let completion = expectation(description: "suppressed")
        completion.isInverted = true
        service.receive = { _, _, _, _, _, _, _ in sent.fulfill() }
        service.cancelled = { cancelled.fulfill() }
        let request = client.recognize(image: try image(width: 128, height: 128), mode: .qr) { _ in completion.fulfill() }
        wait(for: [sent], timeout: 2)
        request.cancel()
        wait(for: [cancelled], timeout: 2)
        service.pending?(DocumentWire.encode([DocumentRecognition]()))
        wait(for: [completion], timeout: 0.05)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

    func testMappedRecognitionAttributedCrashRemainsTerminalAcrossRestart() throws {
        #if DEBUG
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("mapped-vision-\(UUID().uuidString)").appendingPathComponent("poison")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let image = try image(width: 128, height: 128)
        var calls = 0
        for _ in 0 ..< 2 {
            let service = MappedRecognitionService()
            service.delay = true
            let connection = MappedRecognitionService.Connection(service)
            let client = DocumentClient(poisonFile: file) { connection }
            client.requiresBoard = false
            client.testCulpritMarker = { true }
            service.receive = { _, _, _, _, _, _, _ in
                calls += 1
                connection.interruptionHandler?()
            }
            let completed = expectation(description: "placeholder")
            client.recognize(image: image, mode: .qr) { result in XCTAssertNil(result); completed.fulfill() }
            wait(for: [completed], timeout: 2)
        }
        XCTAssertEqual(calls, 1)
        #endif
    }

    func testMappedRecognitionRequiresExactNativeLayoutAndKeepsConversionFallbacks() throws {
        let source = try image(width: 128, height: 128)
        XCTAssertNotNil(DocumentRecognitionPixels.snapshot(source))
        for (space, info, row) in [
            (CGColorSpace(name: CGColorSpace.displayP3)!, CGImageAlphaInfo.premultipliedLast.rawValue, 512),
            (CGColorSpaceCreateDeviceRGB(), CGImageAlphaInfo.noneSkipLast.rawValue, 512),
            (CGColorSpaceCreateDeviceRGB(), CGImageAlphaInfo.premultipliedLast.rawValue, 576)
        ] {
            let context = try XCTUnwrap(CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: row, space: space, bitmapInfo: info))
            XCTAssertNil(DocumentRecognitionPixels.snapshot(try XCTUnwrap(context.makeImage())))
        }
        let pixels = try XCTUnwrap(DocumentRecognitionPixels.snapshot(source))
        XCTAssertTrue(DocumentRecognitionPixels.valid(pixels.data, offset: pixels.offset, width: 128, height: 128, bytesPerRow: 512))
        for (width, height, row) in [(0, 128, 512), (128, -1, 512), (8193, 1, 32772), (128, 128, 576), (128, 127, 512), (Int.max, 1, Int.max)] {
            XCTAssertFalse(DocumentRecognitionPixels.valid(pixels.data, offset: pixels.offset, width: width, height: height, bytesPerRow: row))
        }
    }

    func testMappedRecognitionRebuildPreservesNativePixelsAndDescriptor() throws {
        for bgra in [false, true] {
            let source = try image(width: 128, height: 128, bgra: bgra)
            let pixels = try XCTUnwrap(DocumentRecognitionPixels.snapshot(source))
            let rebuilt = try XCTUnwrap(DocumentSurfaceImage.make(owner: pixels.data, bytes: pixels.data.bytes.advanced(by: pixels.offset), width: source.width, height: source.height, bytesPerRow: source.bytesPerRow, allocationSize: pixels.count, bgra: bgra))
            XCTAssertEqual(rebuilt.bitmapInfo, source.bitmapInfo)
            XCTAssertEqual(rebuilt.colorSpace, source.colorSpace)
            XCTAssertEqual(try XCTUnwrap(rebuilt.dataProvider?.data) as Data, try XCTUnwrap(source.dataProvider?.data) as Data)
        }
    }
}
