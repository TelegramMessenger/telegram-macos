import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
import BoundedMemory

private final class ReuseService: FakeDocumentService {
    var surfaces: [IOSurface] = [], progressModes: [Bool] = []
    var cancellation: (() -> Void)?, onRecognition: (() -> Void)?, reply: ((Data?) -> Void)?
    var delayReply = false

    override func cancel(_ request: Int64) { cancellation?() }
    override func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) {
        surfaces.append(surface); progressModes.append(reportProgress)
        if reportProgress { (connection?.exportedObject as? DocumentProgressXPC)?.progress(request, fraction: 0.5) }
        if delayReply { self.reply = reply } else { reply(DocumentWire.encode([DocumentRecognition]())) }
        onRecognition?()
    }
}

final class DocumentSurfaceReuseTests: XCTestCase {
    func testSurfaceReuseProgressSubscriptionAndCancellation() throws {
        let service = ReuseService()
        let client = try makeTestClient(service: service, requiresBoard: true)
        for width in [71, 71, 73] {
            let image = try makeTestImage(width: width, height: 41) { $0.clear(CGRect(x: 0, y: 0, width: width, height: 41)) }
            XCTAssertEqual(awaitCallback { client.recognize(image: image, mode: .qr, completion: $0) }?.count, 0)
            let surface = try XCTUnwrap(service.surfaces.last)
            XCTAssertEqual(SurfaceBytes.copy(surface, offset: 0, count: surface.allocationSize), Data(count: surface.allocationSize))
            XCTAssertTrue(SurfaceBytes.write(Data(repeating: 0xa5, count: surface.allocationSize), to: surface, at: 0))
        }
        XCTAssertTrue(service.surfaces[0] === service.surfaces[1])
        XCTAssertFalse(service.surfaces[1] === service.surfaces[2])
        XCTAssertEqual(service.progressModes, [false, false, false])

        let updated = expectation(description: "subscribed progress"), done = expectation(description: "recognition reply")
        client.recognize(image: try makeTestImage(width: 71, height: 41), mode: .text, progress: { XCTAssertEqual($0, 0.5); updated.fulfill() }) { XCTAssertEqual($0?.count, 0); done.fulfill() }
        wait(for: [updated, done], timeout: 2)
        XCTAssertEqual(service.progressModes.last, true)

        service.delayReply = true
        let submitted = expectation(description: "submitted"), cancelled = expectation(description: "cancelled")
        let late = expectation(description: "no cancelled reply"); late.isInverted = true
        service.onRecognition = { submitted.fulfill() }
        service.cancellation = { cancelled.fulfill() }
        let request = client.recognize(image: try makeTestImage(width: 71, height: 41), mode: .text, progress: { _ in }) { _ in late.fulfill() }
        wait(for: [submitted], timeout: 2)
        request.cancel(); wait(for: [cancelled], timeout: 2)
        service.reply?(DocumentWire.encode([DocumentRecognition]()))
        wait(for: [late], timeout: 0.05)
    }
}
