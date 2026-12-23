import XCTest
import Foundation
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

#if DEBUG
private final class ContactAdmissionService: FakeDocumentService {
    let session = DocumentSession(sandboxed: true)
    var received: (() -> Void)?, entered: (() -> Void)?
    var release: DispatchSemaphore?
    private let marker = DocumentMarker(DocumentLimits.makeBoard()!)!

    override init() { super.init(); marker.value = 0; session.testMarker = marker }
    override func ping(reply: @escaping (Bool) -> Void) { session.ping(reply: reply) }
    override func attachBoard(_ board: IOSurface) { session.attachBoard(board) }
    override func cancel(_ request: Int64) { session.cancel(request) }
    override func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { session.importText(data, request: request, format: format, reply: reply) }
    override func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        session.recognize(request: request, reply: reply) { [self] in
            entered?()
            if let release { XCTAssertEqual(release.wait(timeout: .now() + 3), .success) }
            return DocumentNativeParser.parse(data: data, kind: kind, surface: surface)
        }
        received?()
    }
    override func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { recognize(request: request, reply: reply) }
    func recognize(request: Int64, reply: @escaping (Data?) -> Void) {
        session.recognize(request: request, reply: reply) { [self] in
            entered?()
            if let release { XCTAssertEqual(release.wait(timeout: .now() + 3), .success) }
            return DocumentWire.encode([DocumentRecognition(kind: .text, text: "recognized", topLeft: .zero, topRight: .zero, bottomLeft: .zero, bottomRight: .zero, boundingBox: .zero)])
        }
        received?()
    }
}

final class DocumentContactAdmissionTests: XCTestCase {
    private let card = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nFN:Alice Example\r\nEMAIL:alice@example.org\r\nEND:VCARD\r\n".utf8)

    private func contend(contactFirst: Bool, cancelQueued: Bool = false, invalidateQueued: Bool = false, cancelActive: Bool = false) throws {
        let contact = ContactAdmissionService(), vision = ContactAdmissionService()
        let first = contactFirst ? contact : vision, second = contactFirst ? vision : contact
        let contactClient = try makeTestClient(service: contact, onInvalidate: { contact.session.invalidate() })
        let visionClient = try makeTestClient(service: vision, onInvalidate: { vision.session.invalidate() })
        visionClient.testRecognizeWithoutSurface = { _, reply in vision.recognize(request: 1, reply: reply) }
        let started = expectation(description: "first holds gate"), received = expectation(description: "second reaches gate")
        let completed = expectation(description: "both resolve"); completed.expectedFulfillmentCount = cancelQueued || cancelActive ? 1 : 2
        let cancelled = expectation(description: "cancelled suppressed"); cancelled.isInverted = true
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
            visionClient.recognize(image: try makeTestImage(width: 4, height: 4), mode: .text) { result in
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
        lock.lock(); XCTAssertFalse(secondEntered); lock.unlock()
        first.release?.signal()
        wait(for: [completed, cancelled], timeout: 2)
        lock.lock(); XCTAssertEqual(secondEntered, !cancelQueued && !invalidateQueued); lock.unlock()
    }

    func testContactAndRecognitionContentionCancellationAndProcessQueueBounds() throws {
        try contend(contactFirst: false)
        try contend(contactFirst: true)
        try contend(contactFirst: false, cancelQueued: true)
        try contend(contactFirst: true, invalidateQueued: true)
        try contend(contactFirst: false, cancelActive: true)

        let sessions = (0 ..< 17).map { _ in ContactAdmissionService() }
        let started = expectation(description: "slot held")
        let completed = expectation(description: "16 complete"); completed.expectedFulfillmentCount = 16
        let release = DispatchSemaphore(value: 0)
        sessions[0].session.recognize(request: 1, reply: { XCTAssertEqual($0, Data([1])); completed.fulfill() }) {
            started.fulfill(); XCTAssertEqual(release.wait(timeout: .now() + 3), .success); return Data([1])
        }
        defer { release.signal() }
        wait(for: [started], timeout: 1)
        for index in 1 ..< 16 { sessions[index].session.recognize(request: 1, reply: { XCTAssertEqual($0, Data([1])); completed.fulfill() }, body: { Data([1]) }) }
        let refused = expectation(description: "queue and duplicate refused"); refused.expectedFulfillmentCount = 2
        for session in [sessions[1].session, sessions[16].session] {
            session.recognize(request: 2, reply: { XCTAssertNil($0); refused.fulfill() }, body: { XCTFail(); return Data([1]) })
        }
        wait(for: [refused], timeout: 1)
        release.signal()
        wait(for: [completed], timeout: 2)
    }
}
#endif
