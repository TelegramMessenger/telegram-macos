import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

private final class MappedRecognitionService: FakeDocumentService {
    var calls = 0, delay = false
    var receive: ((NSData, Int32, Int32, Int32, Int32, Bool, Bool) -> Void)?
    var result: Data? = DocumentWire.encode([DocumentRecognition]())
    var pending: ((Data?) -> Void)?
    var cancelled: (() -> Void)?

    override func cancel(_ request: Int64) { cancelled?() }
    override func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { XCTFail("Staged through IOSurface"); reply(nil) }
    @objc func recognizePixels(_ pixels: NSData, offset: Int32, request: Int64, width: Int32, height: Int32, bytesPerRow: Int32, bgra: Bool, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) {
        XCTAssertFalse(Thread.isMainThread); calls += 1
        receive?(pixels, offset, width, height, bytesPerRow, bgra, reportProgress)
        if delay { pending = reply } else { reply(result) }
    }
}

final class DocumentMappedRecognitionTests: XCTestCase {
    private func specimen(width: Int = 6000, height: Int = 3375, bgra: Bool = false) throws -> CGImage {
        try makeTestImage(width: width, height: height, bgra: bgra) { $0.setFillColor(CGColor(gray: 0.7, alpha: 0.5)); $0.fill(CGRect(x: 0, y: 0, width: width, height: height)) }
    }

    func testSixKSnapshotTransportRetryCancellationAndAttributedCrash() throws {
        for bgra in [false, true] {
            let service = MappedRecognitionService()
            let client = try makeTestClient(service: service)
            let image = try specimen(bgra: bgra)
            let expected = try XCTUnwrap(image.dataProvider?.data) as Data
            service.receive = { pixels, offset, width, height, row, order, progress in
                XCTAssertEqual(Int(bitPattern: pixels.bytes) % Int(getpagesize()), 0)
                XCTAssertEqual(Data(bytes: pixels.bytes.advanced(by: Int(offset)), count: expected.count), expected)
                XCTAssertEqual([width, height, row], [6000, 3375, 24000])
                XCTAssertEqual(order, bgra); XCTAssertTrue(progress)
            }
            let values: [DocumentRecognition]? = awaitCallback(timeout: 3) { done in
                client.recognize(image: image, mode: .textAndQR, progress: { _ in }) { XCTAssertFalse(Thread.isMainThread); done($0) }
            }
            XCTAssertEqual(values?.count, 0); XCTAssertEqual(service.calls, 1)
        }

        let retrySvc = MappedRecognitionService()
        let retryClient = try makeTestClient(service: retrySvc)
        let small = try specimen(width: 128, height: 128)
        for reply in [nil, DocumentWire.encode([DocumentRecognition]()), Data(), DocumentWire.encode([DocumentRecognition]())] {
            retrySvc.result = reply
            let _: [DocumentRecognition]? = awaitCallback { retryClient.recognize(image: small, mode: .qr, completion: $0) }
        }
        XCTAssertEqual(retrySvc.calls, 3); XCTAssertEqual(retryClient.admittedRequestCount, 0)

        let cancelSvc = MappedRecognitionService(); cancelSvc.delay = true
        let cancelClient = try makeTestClient(service: cancelSvc)
        let sent = expectation(description: "sent"), cancelled = expectation(description: "cancelled")
        let suppressed = expectation(description: "suppressed"); suppressed.isInverted = true
        cancelSvc.receive = { _, _, _, _, _, _, _ in sent.fulfill() }
        cancelSvc.cancelled = { cancelled.fulfill() }
        let req = cancelClient.recognize(image: small, mode: .qr) { _ in suppressed.fulfill() }
        wait(for: [sent], timeout: 2)
        req.cancel(); wait(for: [cancelled], timeout: 2)
        cancelSvc.pending?(DocumentWire.encode([DocumentRecognition]()))
        wait(for: [suppressed], timeout: 0.05)
        XCTAssertEqual(cancelClient.admittedRequestCount, 0)

        #if DEBUG
        let file = try makeTempPoisonFile(prefix: "mapped-vision")
        var crashCalls = 0
        for _ in 0 ..< 2 {
            let service = MappedRecognitionService(); service.delay = true
            let client = try makeTestClient(service: service, poisonFile: file)
            service.receive = { _, _, _, _, _, _, _ in crashCalls += 1; service.culprit = true; service.connection?.interruptionHandler?() }
            XCTAssertNil(awaitCallback { client.recognize(image: small, mode: .qr, completion: $0) })
        }
        XCTAssertEqual(crashCalls, 1)
        #endif
    }

    func testMappedRecognitionLayoutValidationAndDescriptorRebuild() throws {
        let source = try specimen(width: 128, height: 128)
        let pixels = try XCTUnwrap(DocumentRecognitionPixels.snapshot(source))
        for (space, info, row) in [
            (CGColorSpace(name: CGColorSpace.displayP3)!, CGImageAlphaInfo.premultipliedLast.rawValue, 512),
            (CGColorSpaceCreateDeviceRGB(), CGImageAlphaInfo.noneSkipLast.rawValue, 512),
            (CGColorSpaceCreateDeviceRGB(), CGImageAlphaInfo.premultipliedLast.rawValue, 576)
        ] {
            let c = try XCTUnwrap(CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: row, space: space, bitmapInfo: info))
            XCTAssertNil(DocumentRecognitionPixels.snapshot(try XCTUnwrap(c.makeImage())))
        }
        XCTAssertTrue(DocumentRecognitionPixels.valid(pixels.data, offset: pixels.offset, width: 128, height: 128, bytesPerRow: 512))
        for (width, height, row) in [(0, 128, 512), (128, -1, 512), (8193, 1, 32772), (128, 128, 576), (128, 127, 512), (Int.max, 1, Int.max)] {
            XCTAssertFalse(DocumentRecognitionPixels.valid(pixels.data, offset: pixels.offset, width: width, height: height, bytesPerRow: row))
        }
        for bgra in [false, true] {
            let src = try specimen(width: 128, height: 128, bgra: bgra)
            let snap = try XCTUnwrap(DocumentRecognitionPixels.snapshot(src))
            let rebuilt = try XCTUnwrap(DocumentSurfaceImage.make(pixels: snap.data, offset: snap.offset, width: src.width, height: src.height, bytesPerRow: src.bytesPerRow, bgra: bgra))
            XCTAssertEqual(rebuilt.bitmapInfo, src.bitmapInfo)
            XCTAssertEqual(rebuilt.colorSpace, src.colorSpace)
            XCTAssertEqual(try XCTUnwrap(rebuilt.dataProvider?.data) as Data, try XCTUnwrap(src.dataProvider?.data) as Data)
        }
    }
}
