import XCTest
import AppKit
import IOSurface
import SQLite3
@testable import DocumentXPC

private final class StartupLedgerService: NSObject, DocumentServiceXPC {
    final class Connection: NSXPCConnection {
        let service: StartupLedgerService
        init(_ service: StartupLedgerService) { self.service = service; super.init() }
        override func resume() { service.resumed?() }
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }

    var resumed: (() -> Void)?
    var dispatched: (() -> Void)?
    var handshake: (((Bool) -> Void) -> Void)?
    func ping(reply: @escaping (Bool) -> Void) {
        if let handshake { handshake(reply) } else { reply(true) }
    }
    func attachBoard(_ board: IOSurface) {}
    func cancel(_ request: Int64) {}
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { dispatched?(); reply(DocumentWire.encode(DocumentAttributedText(text: "ok", runs: []))) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) { dispatched?(); reply(nil) }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { dispatched?(); reply(DocumentWire.encode([DocumentRecognition]())) }
}

final class DocumentStartupLedgerTests: XCTestCase {
    private func lockedLedger() throws -> (URL, OpaquePointer) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("startup-ledger-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("poison")
        _ = DocumentFailurePolicy(file: file)
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.appendingPathExtension("sqlite3").path, &database), SQLITE_OK)
        let opened = try XCTUnwrap(database)
        XCTAssertEqual(sqlite3_exec(opened, "BEGIN EXCLUSIVE", nil, nil, nil), SQLITE_OK)
        return (file, opened)
    }

    func testHelperLaunchOverlapsLockedPoisonLedgerAndAllowsUnknownInput() throws {
        #if DEBUG
        let (file, database) = try lockedLedger()
        defer { sqlite3_exec(database, "ROLLBACK", nil, nil, nil); sqlite3_close(database) }
        let service = StartupLedgerService()
        let resumed = expectation(description: "helper launches before poison storage unlocks")
        let dispatched = expectation(description: "busy ledger lookup gives up and allows the input")
        service.resumed = { XCTAssertFalse(Thread.isMainThread); resumed.fulfill() }
        service.dispatched = { dispatched.fulfill() }
        let client = DocumentClient(poisonFile: file) { StartupLedgerService.Connection(service) }
        client.requiresBoard = false
        let done = expectation(description: "request completes off main")
        client.renderReceivedPDFPreview(data: Data("%PDF-1.7\n".utf8)) { _ in
            XCTAssertFalse(Thread.isMainThread)
            done.fulfill()
        }
        wait(for: [resumed], timeout: 0.05)
        wait(for: [dispatched, done], timeout: 3)
        XCTAssertEqual(client.admittedRequestCount, 0)
        #else
        throw XCTSkip("Board-free startup instrumentation requires debug build")
        #endif
    }

    func testReceivedPDFLoadsPoisonLedgerWhileSandboxHandshakeIsPending() throws {
        #if DEBUG
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("startup-journal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("poison")
        let service = StartupLedgerService()
        let handshake = expectation(description: "sandbox confirmation pending")
        service.handshake = { _ in handshake.fulfill() }
        let client = DocumentClient(poisonFile: file) { StartupLedgerService.Connection(service) }
        client.requiresBoard = false
        let request = client.renderReceivedPDFPreview(data: Data("%PDF-1.7\n".utf8)) { _ in XCTFail("unconfirmed helper dispatched") }
        defer { request.cancel() }
        wait(for: [handshake], timeout: 1)
        let initialized = expectation(description: "journal initializes before sandbox confirmation")
        DispatchQueue.global().async {
            let deadline = Date().addingTimeInterval(0.15)
            while !FileManager.default.fileExists(atPath: file.appendingPathExtension("sqlite3").path) && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.001)
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.appendingPathExtension("sqlite3").path))
            initialized.fulfill()
        }
        wait(for: [initialized], timeout: 1)
        #else
        throw XCTSkip("Board-free startup instrumentation requires debug build")
        #endif
    }
}
