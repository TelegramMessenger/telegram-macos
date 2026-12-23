import XCTest
import Foundation
import IOSurface
@testable import DocumentXPC

private final class StartupLedgerService: FakeDocumentService {
    var dispatched: (() -> Void)?
    var handshake: (((Bool) -> Void) -> Void)?

    override func ping(reply: @escaping (Bool) -> Void) { if let handshake { handshake(reply) } else { reply(true) } }
    override func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { dispatched?(); reply(DocumentWire.encode(DocumentAttributedText(text: "ok", runs: []))) }
    override func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) { dispatched?(); reply(nil) }
    override func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { dispatched?(); reply(DocumentWire.encode([DocumentRecognition]())) }
}

final class DocumentStartupLedgerTests: XCTestCase {
    func testHelperLaunchOverlapsLockedPoisonLedgerAndInitializesDuringHandshake() throws {
        #if DEBUG
        let lockedFile = try makeTempPoisonFile(prefix: "startup-ledger")
        _ = DocumentFailurePolicy(file: lockedFile)
        try withExclusiveSQLiteLock(file: lockedFile, mode: "EXCLUSIVE") { _ in
            let service = StartupLedgerService()
            let resumed = expectation(description: "resumed"), dispatched = expectation(description: "dispatched"), done = expectation(description: "done")
            service.dispatched = { dispatched.fulfill() }
            let client = try makeTestClient(service: service, poisonFile: lockedFile, onResume: { XCTAssertFalse(Thread.isMainThread); resumed.fulfill() })
            client.renderReceivedPDFPreview(data: Data("%PDF-1.7\n".utf8)) { _ in XCTAssertFalse(Thread.isMainThread); done.fulfill() }
            wait(for: [resumed], timeout: 0.05)
            wait(for: [dispatched, done], timeout: 3)
            XCTAssertEqual(client.admittedRequestCount, 0)
        }

        let journalFile = try makeTempPoisonFile(prefix: "startup-journal")
        let handshakeSvc = StartupLedgerService()
        let handshake = expectation(description: "sandbox pending")
        handshakeSvc.handshake = { _ in handshake.fulfill() }
        let client = try makeTestClient(service: handshakeSvc, poisonFile: journalFile)
        let request = client.renderReceivedPDFPreview(data: Data("%PDF-1.7\n".utf8)) { _ in XCTFail("unconfirmed helper dispatched") }
        defer { request.cancel() }
        wait(for: [handshake], timeout: 1)
        awaitCallback("journal initialized", timeout: 1) { done in
            DispatchQueue.global().async {
                let path = journalFile.appendingPathExtension("sqlite3").path
                let deadline = Date().addingTimeInterval(0.15)
                while !FileManager.default.fileExists(atPath: path) && Date() < deadline { Thread.sleep(forTimeInterval: 0.001) }
                XCTAssertTrue(FileManager.default.fileExists(atPath: path))
                done()
            }
        }
        #else
        throw XCTSkip("Board-free startup instrumentation requires debug build")
        #endif
    }
}
