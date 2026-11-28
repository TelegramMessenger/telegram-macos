import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC

private final class ReuseService: NSObject, DocumentServiceXPC {
    var surfaces: [IOSurface] = []
    var progressModes: [Bool] = []
    var cancellation: (() -> Void)?
    var onRecognition: (() -> Void)?
    weak var connection: NSXPCConnection?
    var delayReply = false
    var reply: ((Data?) -> Void)?
    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func attachBoard(_ board: IOSurface) {}
    func cancel(_ request: Int64) { cancellation?() }
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) { reply(nil) }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) {
        surfaces.append(surface)
        progressModes.append(reportProgress)
        if reportProgress { (connection?.exportedObject as? DocumentProgressXPC)?.progress(request, fraction: 0.5) }
        if delayReply { self.reply = reply }
        else { reply(DocumentWire.encode([DocumentRecognition]())) }
        onRecognition?()
    }
    final class Connection: NSXPCConnection {
        let service: ReuseService
        init(_ service: ReuseService) { self.service = service; super.init(); service.connection = self }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }
}

final class DocumentSurfaceReuseTests: XCTestCase {
    func testSuccessfulRecognitionReusesOnlyCompatibleStorageAndOverwritesPixels() throws {
        guard DocumentLimits.makeBoard() != nil else { throw XCTSkip("IOSurface is unavailable") }
        let service = ReuseService()
        let client = DocumentClient { ReuseService.Connection(service) }
        for width in [71, 71, 73] {
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: 41, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.clear(CGRect(x: 0, y: 0, width: width, height: 41))
            let done = expectation(description: "recognition")
            client.recognize(image: try XCTUnwrap(context.makeImage()), mode: .qr) { result in
                XCTAssertEqual(result?.count, 0)
                done.fulfill()
            }
            wait(for: [done], timeout: 2)
            let surface = try XCTUnwrap(service.surfaces.last)
            XCTAssertEqual(Data(bytes: surface.baseAddress, count: surface.allocationSize), Data(count: surface.allocationSize))
            memset(surface.baseAddress, 0xa5, surface.allocationSize)
        }
        XCTAssertTrue(service.surfaces[0] === service.surfaces[1])
        XCTAssertFalse(service.surfaces[1] === service.surfaces[2])
        XCTAssertEqual(service.progressModes, [false, false, false])
    }

    func testProgressIsRequestedOnlyForSubscribedRecognition() throws {
        guard DocumentLimits.makeBoard() != nil else { throw XCTSkip("IOSurface is unavailable") }
        let service = ReuseService()
        let client = DocumentClient { ReuseService.Connection(service) }
        let context = try XCTUnwrap(CGContext(data: nil, width: 71, height: 41, bitsPerComponent: 8, bytesPerRow: 284, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let updated = expectation(description: "subscribed progress")
        let done = expectation(description: "recognition reply")
        client.recognize(image: image, mode: .text, progress: { fraction in
            XCTAssertEqual(fraction, 0.5)
            updated.fulfill()
        }) { result in
            XCTAssertEqual(result?.count, 0)
            done.fulfill()
        }
        wait(for: [updated, done], timeout: 2)
        XCTAssertEqual(service.progressModes, [true])
    }

    func testSubscribedRecognitionStillCancelsAndSuppressesLateReply() throws {
        guard DocumentLimits.makeBoard() != nil else { throw XCTSkip("IOSurface is unavailable") }
        let service = ReuseService()
        service.delayReply = true
        let client = DocumentClient { ReuseService.Connection(service) }
        let context = try XCTUnwrap(CGContext(data: nil, width: 71, height: 41, bitsPerComponent: 8, bytesPerRow: 284, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let submitted = expectation(description: "submitted recognition")
        let cancelled = expectation(description: "cancelled recognition")
        let late = expectation(description: "no cancelled reply")
        late.isInverted = true
        service.onRecognition = { submitted.fulfill() }
        service.cancellation = { cancelled.fulfill() }
        let request = client.recognize(image: try XCTUnwrap(context.makeImage()), mode: .text, progress: { _ in }) { _ in late.fulfill() }
        wait(for: [submitted], timeout: 2)
        request.cancel()
        wait(for: [cancelled], timeout: 2)
        service.reply?(DocumentWire.encode([DocumentRecognition]()))
        wait(for: [late], timeout: 0.05)
        XCTAssertEqual(service.progressModes, [true])
    }
}
