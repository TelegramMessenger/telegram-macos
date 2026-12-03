import XCTest
import SQLite3
import IOSurface
@testable import DocumentXPC

private final class FatalTextService: NSObject, DocumentServiceXPC {
    final class Connection: NSXPCConnection {
        let service: FatalTextService
        init(service: FatalTextService) { self.service = service; super.init(); service.connection = self }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }

    weak var connection: NSXPCConnection?
    var board: IOSurface?
    var culprit = false
    var calls = 0
    var healthyReply: Data?
    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func attachBoard(_ board: IOSurface) { self.board = board }
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) { reply(nil) }
    func cancel(_ request: Int64) {}
    func importLockdownMarkdown(_ data: Data, request: Int64, arriving: Bool, imageWithAlt: String, image: String, reply: @escaping (Data?) -> Void) {
        importText(data, request: request, format: DocumentTextFormat.inlineMarkdown.rawValue, reply: reply)
    }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) {
        calls += 1
        if calls == 1 {
            culprit = true
            if let board { DocumentLimits.boardAddress(board)?.pointee = DocumentLimits.boardSlotCulprit }
            connection?.invalidate()
        } else {
            reply(healthyReply ?? DocumentWire.encode(DocumentAttributedText(text: "healthy", runs: [])))
        }
    }
}

final class DocumentPoisonRecoveryTests: XCTestCase {
    func testLockdownCrashIsTerminalAcrossPolicyAndStreamingChangesAndRestart() throws {
        let journal = try file()
        let service = FatalTextService()
        service.healthyReply = DocumentWire.encode(DocumentInlineMarkdown(text: "healthy", entities: [], wantsPage: false))
        func makeClient() -> DocumentClient {
            let client = DocumentClient(poisonFile: journal) { FatalTextService.Connection(service: service) }
            #if DEBUG
            client.requiresBoard = false
            client.testCulpritMarker = { service.culprit }
            #endif
            client.backoff = 0.001
            return client
        }
        #if !DEBUG
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface allocation unavailable")
        #endif
        let data = Data("[culprit](https://example.org)".utf8)
        let first = makeClient()
        let crashed = expectation(description: "lockdown placeholder")
        first.importInlineMarkdown(data: data, lockdown: .init(imageWithAlt: "{alt}", image: "{host}")) { XCTAssertNil($0); crashed.fulfill() }
        wait(for: [crashed], timeout: 2)
        let restarted = makeClient()
        let denied = expectation(description: "same source remains failed")
        denied.expectedFulfillmentCount = 3
        restarted.importInlineMarkdown(data: data, arriving: true, lockdown: .init(imageWithAlt: "different", image: "labels")) { XCTAssertNil($0); denied.fulfill() }
        restarted.importInlineMarkdown(data: data) { XCTAssertNil($0); denied.fulfill() }
        restarted.importSanitizedText(data: data, format: .rtf) { XCTAssertNil($0); denied.fulfill() }
        wait(for: [denied], timeout: 2)
        XCTAssertEqual(service.calls, 1)
        let healthy = expectation(description: "unrelated source recovers")
        restarted.importInlineMarkdown(data: Data("healthy".utf8), lockdown: .init(imageWithAlt: "{alt}", image: "{host}")) { XCTAssertEqual($0?.text, "healthy"); healthy.fulfill() }
        wait(for: [healthy], timeout: 2)
        XCTAssertEqual(service.calls, 2)
    }

    func testStrictFormatCannotAcceptAnAttachmentThroughGenericImport() throws {
        let service = FatalTextService()
        service.calls = 1
        service.healthyReply = DocumentWire.encode(DocumentAttributedText(text: "\u{fffc}", runs: [.init(location: 0, length: 1, attachment: .init(data: Data([1]), filename: "a"))]))
        let client = DocumentClient(poisonFile: try file()) { FatalTextService.Connection(service: service) }
        #if DEBUG
        client.requiresBoard = false
        #else
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface allocation unavailable")
        #endif
        let done = expectation(description: "reject unsafe strict reply")
        client.importText(data: Data("strict".utf8), format: .sanitizedRTF) { value in
            XCTAssertNil(value)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    @available(macOS 12.0, *)
    func testStrictCrashIsTerminalAcrossFormatsAndHealthyInputRecovers() throws {
        let journal = try file()
        let service = FatalTextService()
        func makeClient() -> DocumentClient {
            let client = DocumentClient(poisonFile: journal) { FatalTextService.Connection(service: service) }
            #if DEBUG
            client.requiresBoard = false
            client.testCulpritMarker = { service.culprit }
            #endif
            client.backoff = 0.001
            return client
        }
        #if !DEBUG
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface allocation unavailable")
        #endif
        let first = makeClient()
        let data = Data("strict fatal".utf8)
        let crashed = expectation(description: "placeholder")
        first.importSanitizedText(data: data, format: .rtf) { XCTAssertNil($0); crashed.fulfill() }
        wait(for: [crashed], timeout: 2)
        let restarted = makeClient()
        let denied = expectation(description: "terminal across formats")
        denied.expectedFulfillmentCount = 2
        restarted.importSanitizedText(data: data, format: .rtfd) { XCTAssertNil($0); denied.fulfill() }
        restarted.importMarkdown(data: data, sanitized: true) { XCTAssertNil($0); denied.fulfill() }
        wait(for: [denied], timeout: 2)
        XCTAssertEqual(service.calls, 1)
        let healthy = expectation(description: "recovery")
        restarted.importSanitizedText(data: Data("healthy".utf8), format: .rtf) {
            XCTAssertEqual($0?.text, "healthy")
            healthy.fulfill()
        }
        wait(for: [healthy], timeout: 2)
        XCTAssertEqual(service.calls, 2)
    }

    private func file() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("document-poison-recovery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("poison.bin")
    }

    @available(macOS 12.0, *)
    func testAttributedMarkdownCrashIsTerminalAndUnrelatedMarkdownRecovers() throws {
        let file = try file()
        let service = FatalTextService()
        service.healthyReply = DocumentWire.encode(DocumentMarkdownText(text: "healthy", runs: [.init(location: 0, length: 7, components: [.init(identity: 1, kind: 0)], inline: 0, link: nil, image: nil, alternate: nil)]))
        func client() -> DocumentClient {
            let client = DocumentClient(poisonFile: file) { FatalTextService.Connection(service: service) }
            #if DEBUG
            client.requiresBoard = false
            client.testCulpritMarker = { service.culprit }
            #else
            if DocumentLimits.makeBoard() == nil { return client }
            #endif
            client.backoff = 0.001
            return client
        }
        #if !DEBUG
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface allocation unavailable")
        #endif
        let first = client()
        let crashed = expectation(description: "markdown crash placeholder")
        let poison = Data("fatal Markdown".utf8)
        first.importMarkdown(data: poison) { XCTAssertNil($0); crashed.fulfill() }
        wait(for: [crashed], timeout: 2)
        let next = client()
        let denied = expectation(description: "markdown terminal across restart")
        next.importMarkdown(data: poison) { XCTAssertNil($0); denied.fulfill() }
        wait(for: [denied], timeout: 2)
        XCTAssertEqual(service.calls, 1)
        let recovered = expectation(description: "healthy Markdown")
        next.importMarkdown(data: Data("healthy".utf8)) { XCTAssertEqual($0?.text, "healthy"); recovered.fulfill() }
        wait(for: [recovered], timeout: 2)
        XCTAssertEqual(service.calls, 2)
    }

    func testInitializationLockAllowsUnknownUntilReopenAndPreservesStoredPoison() throws {
        let file = try file()
        let poisoned = Data(repeating: 12, count: 32)
        let healthy = Data(repeating: 13, count: 32)
        var initial = DocumentFailurePolicy(file: file)
        initial.record(poisoned)
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.appendingPathExtension("sqlite3").path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_exec(database, "BEGIN EXCLUSIVE", nil, nil, nil), SQLITE_OK)
        let policy = DocumentFailurePolicy(file: file)
        XCTAssertFalse(policy.contains(poisoned))
        XCTAssertFalse(policy.contains(healthy))
        XCTAssertEqual(sqlite3_exec(database, "ROLLBACK", nil, nil, nil), SQLITE_OK)
        XCTAssertTrue(policy.contains(poisoned))
        XCTAssertFalse(policy.contains(healthy))
        XCTAssertFalse(DocumentFailurePolicy(file: file).contains(healthy))
    }

    func testAttributionDuringInitializationFailurePersistsAfterReopen() throws {
        let file = try file()
        _ = DocumentFailurePolicy(file: file)
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.appendingPathExtension("sqlite3").path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_exec(database, "BEGIN EXCLUSIVE", nil, nil, nil), SQLITE_OK)
        var policy = DocumentFailurePolicy(file: file)
        let poisoned = Data(repeating: 14, count: 32)
        policy.record(poisoned)
        XCTAssertTrue(policy.contains(poisoned))
        XCTAssertEqual(sqlite3_exec(database, "ROLLBACK", nil, nil, nil), SQLITE_OK)
        XCTAssertTrue(policy.contains(poisoned))
        XCTAssertTrue(DocumentFailurePolicy(file: file).contains(poisoned))
    }

    func testFailedDirectoryCreationAllowsUnknownPayloadsAndRecovers() throws {
        let file = try file()
        try Data([1]).write(to: file)
        let poisonFile = file.appendingPathComponent("poison.bin")
        var policy = DocumentFailurePolicy(file: poisonFile)
        let healthy = Data(repeating: 15, count: 32)
        XCTAssertFalse(policy.contains(healthy))
        let culprit = Data(repeating: 16, count: 32)
        policy.record(culprit)
        XCTAssertTrue(policy.contains(culprit))
        try FileManager.default.removeItem(at: file)
        XCTAssertFalse(policy.contains(healthy))
    }

    func testAttributedTextCrashIsTerminalAcrossFormatsAndRestart() throws {
        #if !DEBUG
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface allocation unavailable")
        #endif
        let file = try file()
        let service = FatalTextService()
        func client() -> DocumentClient {
            let client = DocumentClient(poisonFile: file) { FatalTextService.Connection(service: service) }
            #if DEBUG
            client.requiresBoard = false
            client.testCulpritMarker = { service.culprit }
            #endif
            client.backoff = 0.001
            client.responseTimeout = 0.1
            return client
        }
        let first = client()
        let crashed = expectation(description: "RTFD crash")
        first.importText(data: Data("fatal rich text".utf8), format: .rtfd) { XCTAssertNil($0); crashed.fulfill() }
        wait(for: [crashed], timeout: 2)
        let restarted = client()
        let rejected = expectation(description: "all advertised formats remain terminal")
        rejected.expectedFulfillmentCount = 4
        for current in [first, restarted] {
            for format in [DocumentTextFormat.rtf, .html] {
                current.importText(data: Data("fatal rich text".utf8), format: format) { XCTAssertNil($0); rejected.fulfill() }
            }
        }
        wait(for: [rejected], timeout: 2)
        XCTAssertEqual(service.calls, 1)
        let healthy = expectation(description: "unrelated text recovers")
        restarted.importText(data: Data("healthy text".utf8), format: .rtf) { XCTAssertNotNil($0); healthy.fulfill() }
        wait(for: [healthy], timeout: 2)
        XCTAssertEqual(service.calls, 2)
    }
}
