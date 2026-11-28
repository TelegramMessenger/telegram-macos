import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

#if DEBUG
private final class ContactAdmissionService: NSObject, DocumentServiceXPC {
    final class Connection: NSXPCConnection {
        let service: ContactAdmissionService
        init(_ service: ContactAdmissionService) { self.service = service; super.init() }
        override func resume() {}
        override func invalidate() { service.session.invalidate(); invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }

    let session = DocumentSession(sandboxed: true)
    var received: (() -> Void)?
    var entered: (() -> Void)?
    var release: DispatchSemaphore?
    private let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)

    override init() {
        super.init()
        marker.initialize(to: 0)
        session.testMarker = marker
    }

    deinit { marker.deinitialize(count: 1); marker.deallocate() }

    func ping(reply: @escaping (Bool) -> Void) { session.ping(reply: reply) }
    func attachBoard(_ board: IOSurface) { session.attachBoard(board) }
    func cancel(_ request: Int64) { session.cancel(request) }
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { session.importText(data, request: request, format: format, reply: reply) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        session.recognize(request: request, reply: reply) { [self] in
            entered?()
            if let release { XCTAssertEqual(release.wait(timeout: .now() + 3), .success) }
            return DocumentNativeParser.parse(data: data, kind: kind, surface: surface)
        }
        received?()
    }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) {
        recognize(request: request, reply: reply)
    }
    func recognize(request: Int64, reply: @escaping (Data?) -> Void) {
        session.recognize(request: request, reply: reply) { [self] in
            entered?()
            if let release { XCTAssertEqual(release.wait(timeout: .now() + 3), .success) }
            let observation = DocumentRecognition(kind: .text, text: "recognized", topLeft: .zero, topRight: .zero, bottomLeft: .zero, bottomRight: .zero, boundingBox: .zero)
            return DocumentWire.encode([observation])
        }
        received?()
    }
}

final class DocumentContactAdmissionTests: XCTestCase {
    private let card = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nFN:Alice Example\r\nEMAIL:alice@example.org\r\nEND:VCARD\r\n".utf8)

    private func image() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(context.makeImage())
    }

    private func contend(contactFirst: Bool, cancelQueued: Bool = false, invalidateQueued: Bool = false, cancelActive: Bool = false) throws {
        let contact = ContactAdmissionService(), vision = ContactAdmissionService()
        let first = contactFirst ? contact : vision
        let second = contactFirst ? vision : contact
        let contactClient = DocumentClient { ContactAdmissionService.Connection(contact) }
        let visionClient = DocumentClient { ContactAdmissionService.Connection(vision) }
        contactClient.requiresBoard = false
        visionClient.requiresBoard = false
        visionClient.testRecognizeWithoutSurface = { _, reply in vision.recognize(request: 1, reply: reply) }
        let started = expectation(description: "first native operation holds process admission")
        let received = expectation(description: "second connection reaches the same process gate")
        let completed = expectation(description: "both clients resolve")
        completed.expectedFulfillmentCount = cancelQueued || cancelActive ? 1 : 2
        let cancelled = expectation(description: "cancelled callback suppressed")
        cancelled.isInverted = true
        let lock = NSLock()
        var secondEntered = false
        first.release = DispatchSemaphore(value: 0)
        first.entered = { started.fulfill() }
        second.received = { received.fulfill() }
        second.entered = { lock.lock(); secondEntered = true; lock.unlock() }
        func parseContact() -> DocumentCancellation {
            contactClient.parseContact(data: card) { result in
                if (cancelQueued && !contactFirst) || (cancelActive && contactFirst) { cancelled.fulfill(); return }
                if invalidateQueued && !contactFirst { XCTAssertNil(result) } else { XCTAssertEqual(result?.givenName, "Alice") }
                completed.fulfill()
            }
        }
        func recognize() throws -> DocumentCancellation {
            visionClient.recognize(image: try image(), mode: .text) { result in
                if (cancelQueued && contactFirst) || (cancelActive && !contactFirst) { cancelled.fulfill(); return }
                if invalidateQueued && contactFirst { XCTAssertNil(result) } else { XCTAssertEqual(result?.first?.text, "recognized") }
                completed.fulfill()
            }
        }
        let firstToken = try contactFirst ? parseContact() : recognize()
        defer { first.release?.signal() }
        wait(for: [started], timeout: 2)
        let secondToken = try contactFirst ? recognize() : parseContact()
        wait(for: [received], timeout: 2)
        if cancelQueued { secondToken.cancel(); second.session.cancel(1) }
        if invalidateQueued { second.session.invalidate() }
        if cancelActive { firstToken.cancel(); first.session.cancel(1) }
        lock.lock()
        XCTAssertFalse(secondEntered)
        lock.unlock()
        first.release?.signal()
        wait(for: [completed, cancelled], timeout: 2)
        lock.lock()
        XCTAssertEqual(secondEntered, !cancelQueued && !invalidateQueued)
        lock.unlock()
    }

    func testContactWaitsForRecognitionOnAnotherConnection() throws { try contend(contactFirst: false) }
    func testRecognitionWaitsForContactOnAnotherConnection() throws { try contend(contactFirst: true) }
    func testQueuedContactCancellationDoesNotParseOrDeliver() throws { try contend(contactFirst: false, cancelQueued: true) }
    func testQueuedRecognitionInvalidationDoesNotRunNativeWork() throws { try contend(contactFirst: true, invalidateQueued: true) }
    func testCancellingRecognitionDoesNotReleaseAdmissionBeforeNativeWorkEnds() throws { try contend(contactFirst: false, cancelActive: true) }

    func testProcessQueueIsBoundedAndPreservesOneRequestPerSession() {
        let sessions = (0..<17).map { _ in ContactAdmissionService() }
        let started = expectation(description: "process slot held")
        let completed = expectation(description: "sixteen admitted operations complete")
        completed.expectedFulfillmentCount = 16
        let release = DispatchSemaphore(value: 0)
        sessions[0].session.recognize(request: 1, reply: { value in
            XCTAssertEqual(value, Data([1]))
            completed.fulfill()
        }) {
            started.fulfill()
            XCTAssertEqual(release.wait(timeout: .now() + 3), .success)
            return Data([1])
        }
        defer { release.signal() }
        wait(for: [started], timeout: 1)
        for index in 1..<16 {
            sessions[index].session.recognize(request: 1, reply: { value in
                XCTAssertEqual(value, Data([1]))
                completed.fulfill()
            }, body: { Data([1]) })
        }
        let refused = expectation(description: "bounded queue and duplicate session refused")
        refused.expectedFulfillmentCount = 2
        for session in [sessions[1].session, sessions[16].session] {
            session.recognize(request: 2, reply: { value in
                XCTAssertNil(value)
                refused.fulfill()
            }, body: { XCTFail("refused work must not run"); return Data([1]) })
        }
        wait(for: [refused], timeout: 1)
        release.signal()
        wait(for: [completed], timeout: 2)
    }
}
#endif
