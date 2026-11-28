import XCTest
import AppKit
import IOSurface
import SQLite3
@testable import DocumentXPC

private final class EmptyLedgerService: NSObject, DocumentServiceXPC {
    enum Behavior { case success, malformed, culprit }
    final class Connection: NSXPCConnection {
        let service: EmptyLedgerService
        init(_ service: EmptyLedgerService) {
            self.service = service
            super.init()
            service.connection = self
            service.culprit = false
        }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }

    weak var connection: NSXPCConnection?
    var board: IOSurface?
    var culprit = false
    var behavior = Behavior.success
    var calls = 0
    var dispatched: (() -> Void)?

    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func attachBoard(_ board: IOSurface) { self.board = board }
    func cancel(_ request: Int64) {}
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        complete(surface: surface, value: DocumentWire.encode(DocumentPassportResult(passport: nil)), reply: reply)
    }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) {
        complete(surface: surface, value: DocumentWire.encode([DocumentRecognition]()), reply: reply)
    }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) {
        complete(surface: nil, value: DocumentWire.encode(DocumentAttributedText(text: "ok", runs: [])), reply: reply)
    }
    private func complete(surface: IOSurface?, value: Data?, reply: @escaping (Data?) -> Void) {
        calls += 1
        dispatched?()
        switch behavior {
        case .success: reply(value)
        case .malformed: reply(Data([255]))
        case .culprit:
            if let surface { memset(surface.baseAddress, 0x5a, surface.bytesPerRow * surface.height) }
            culprit = true
            if let board { DocumentLimits.boardAddress(board)?.pointee = DocumentLimits.boardSlotCulprit }
            connection?.invalidate()
        }
    }
}

final class DocumentEmptyPoisonOptimizationTests: XCTestCase {
    private func file() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("document-empty-poison-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("poison.bin")
    }

    private func client(file: URL, service: EmptyLedgerService, hashed: @escaping (Int) -> Void) throws -> DocumentClient {
        #if !DEBUG
        throw XCTSkip("Digest instrumentation requires debug build")
        #else
        let client = DocumentClient(poisonFile: file) { EmptyLedgerService.Connection(service) }
        client.requiresBoard = false
        client.testCulpritMarker = { service.culprit }
        client.testDidHashBytes = hashed
        client.backoff = 0.001
        return client
        #endif
    }

    private func image(width: Int = 71, height: Int = 41) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    func testHealthyLargeDocumentDoesNotHashPayloadWithEmptyLedger() throws {
        let service = EmptyLedgerService()
        var hashed = 0
        let client = try client(file: file(), service: service) { hashed += $0 }
        let done = expectation(description: "healthy import")
        client.importText(data: Data(repeating: 65, count: 10 * 1024 * 1024), format: .rtfd) { XCTAssertNotNil($0); done.fulfill() }
        wait(for: [done], timeout: 3)
        XCTAssertEqual(service.calls, 1)
        XCTAssertEqual(hashed, 0)
    }

    func testHealthySixKImageDefersDigestAndAccountsForBoundedScratch() throws {
        guard DocumentLimits.makeSurface(width: 6000, height: 3375) != nil else { throw XCTSkip("IOSurface unavailable") }
        let service = EmptyLedgerService()
        var hashed = 0
        let client = try client(file: file(), service: service) { hashed += $0 }
        service.dispatched = { XCTAssertEqual(client.admittedRequestBytes, 6000 * 3375 * 4 + IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, 6000 * 4) * 64) }
        let done = expectation(description: "healthy six K recognition")
        client.recognize(image: try image(width: 6000, height: 3375), mode: .textAndQR) { XCTAssertNotNil($0); done.fulfill() }
        wait(for: [done], timeout: 3)
        XCTAssertEqual(service.calls, 1)
        XCTAssertEqual(hashed, 0)
        XCTAssertEqual(client.admittedRequestBytes, 0)
    }

    func testFirstRejectionHashesOnlyAfterDispatchAndSurvivesRestart() throws {
        let file = try file()
        let service = EmptyLedgerService()
        service.behavior = .malformed
        var hashed = 0
        let client = try client(file: file, service: service) { hashed += $0 }
        service.dispatched = { XCTAssertEqual(hashed, 0) }
        let input = Data("malformed payload".utf8)
        let failed = expectation(description: "first rejection")
        client.importText(data: input, format: .rtfd) { XCTAssertNil($0); failed.fulfill() }
        wait(for: [failed], timeout: 2)
        XCTAssertGreaterThan(hashed, 0)
        service.behavior = .success
        service.dispatched = nil
        let restarted = try self.client(file: file, service: service) { hashed += $0 }
        let blocked = expectation(description: "persisted rejection")
        restarted.importText(data: input, format: .rtfd) { XCTAssertNil($0); blocked.fulfill() }
        wait(for: [blocked], timeout: 2)
        XCTAssertEqual(service.calls, 1)
    }

    func testMutatedServicePixelsCannotChangeDeferredCrashIdentity() throws {
        guard DocumentLimits.makeSurface(width: 71, height: 41) != nil else { throw XCTSkip("IOSurface unavailable") }
        let file = try file()
        let service = EmptyLedgerService()
        service.behavior = .culprit
        var hashed = 0
        let client = try client(file: file, service: service) { hashed += $0 }
        service.dispatched = { XCTAssertEqual(hashed, 0) }
        let input = try image()
        let failed = expectation(description: "mutating parser crash")
        client.recognize(image: input, mode: .text) { XCTAssertNil($0); failed.fulfill() }
        wait(for: [failed], timeout: 2)
        XCTAssertGreaterThan(hashed, 0)
        service.behavior = .success
        service.dispatched = nil
        let restarted = try self.client(file: file, service: service) { hashed += $0 }
        let blocked = expectation(description: "original image remains terminal")
        restarted.recognize(image: input, mode: .qr) { XCTAssertNil($0); blocked.fulfill() }
        wait(for: [blocked], timeout: 2)
        XCTAssertEqual(service.calls, 1)
        let healthy = expectation(description: "different image recovers")
        restarted.recognize(image: try image(width: 72), mode: .qr) { XCTAssertNotNil($0); healthy.fulfill() }
        wait(for: [healthy], timeout: 2)
        XCTAssertEqual(service.calls, 2)
    }

    func testFirstMalformedImageReplyPersistsOriginalPixelsBeforeNextRequest() throws {
        guard DocumentLimits.makeSurface(width: 71, height: 41) != nil else { throw XCTSkip("IOSurface unavailable") }
        let file = try file()
        let service = EmptyLedgerService()
        service.behavior = .malformed
        var hashed = 0
        let client = try client(file: file, service: service) { hashed += $0 }
        service.dispatched = { XCTAssertEqual(hashed, 0) }
        let input = try image()
        let failed = expectation(description: "malformed pixels")
        client.recognize(image: input, mode: .text) { XCTAssertNil($0); failed.fulfill() }
        wait(for: [failed], timeout: 2)
        XCTAssertGreaterThan(hashed, 0)
        service.behavior = .success
        service.dispatched = nil
        let blocked = expectation(description: "next request remains terminal")
        client.recognize(image: input, mode: .qr) { XCTAssertNil($0); blocked.fulfill() }
        wait(for: [blocked], timeout: 2)
        let restarted = try self.client(file: file, service: service) { _ in }
        let persisted = expectation(description: "malformed pixels survive restart")
        restarted.recognize(image: input, mode: .textAndQR) { XCTAssertNil($0); persisted.fulfill() }
        wait(for: [persisted], timeout: 2)
        XCTAssertEqual(service.calls, 1)
    }

    func testPassportCrashIdentityIncludesOriginalPixelsAndModel() throws {
        guard DocumentLimits.makeSurface(width: 71, height: 41) != nil else { throw XCTSkip("IOSurface unavailable") }
        let file = try file()
        let service = EmptyLedgerService()
        service.behavior = .culprit
        var hashed = 0
        let client = try client(file: file, service: service) { hashed += $0 }
        service.dispatched = { XCTAssertEqual(hashed, 0) }
        let input = try image()
        let model = Data("model bytes".utf8)
        let failed = expectation(description: "passport parser crash")
        client.parseNative(data: model, kind: 2, image: input, validate: { _ in true }) { XCTAssertNil($0); failed.fulfill() }
        wait(for: [failed], timeout: 2)
        XCTAssertGreaterThan(hashed, model.count + 71 * 41 * 4)
        service.behavior = .success
        service.dispatched = nil
        let restarted = try self.client(file: file, service: service) { _ in }
        let blocked = expectation(description: "same passport is terminal")
        restarted.parseNative(data: model, kind: 2, image: input, validate: { _ in true }) { XCTAssertNil($0); blocked.fulfill() }
        wait(for: [blocked], timeout: 2)
        XCTAssertEqual(service.calls, 1)
        let changedModel = expectation(description: "different model is distinct")
        restarted.parseNative(data: Data("updated model".utf8), kind: 2, image: input, validate: { _ in true }) { XCTAssertNotNil($0); changedModel.fulfill() }
        wait(for: [changedModel], timeout: 2)
        let changedImage = expectation(description: "different image is distinct")
        restarted.parseNative(data: model, kind: 2, image: try image(width: 72), validate: { _ in true }) { XCTAssertNotNil($0); changedImage.fulfill() }
        wait(for: [changedImage], timeout: 2)
        XCTAssertEqual(service.calls, 3)
    }

    func testLiveClientEmptyLedgerOptimizationObservesAnotherClientsAttribution() throws {
        let file = try file()
        let firstService = EmptyLedgerService()
        let secondService = EmptyLedgerService()
        var firstHashed = 0
        var secondHashed = 0
        let first = try client(file: file, service: firstService) { firstHashed += $0 }
        let second = try client(file: file, service: secondService) { secondHashed += $0 }
        let warmed = expectation(description: "second client saw empty ledger")
        second.importText(data: Data("healthy".utf8), format: .rtf) { XCTAssertNotNil($0); warmed.fulfill() }
        wait(for: [warmed], timeout: 2)
        XCTAssertEqual(secondHashed, 0)
        let input = Data("crashing input".utf8)
        firstService.behavior = .culprit
        let failed = expectation(description: "first client attributes")
        first.importText(data: input, format: .rtf) { XCTAssertNil($0); failed.fulfill() }
        wait(for: [failed], timeout: 2)
        let blocked = expectation(description: "other live client reads ledger")
        second.importText(data: input, format: .html) { XCTAssertNil($0); blocked.fulfill() }
        wait(for: [blocked], timeout: 2)
        XCTAssertGreaterThan(secondHashed, 0)
        XCTAssertEqual(firstService.calls, 1)
        XCTAssertEqual(secondService.calls, 1)
    }

    func testLivePixelClientChecksAnotherClientsNewCrashBeforeDispatch() throws {
        guard DocumentLimits.makeSurface(width: 71, height: 41) != nil else { throw XCTSkip("IOSurface unavailable") }
        let file = try file()
        let firstService = EmptyLedgerService()
        let secondService = EmptyLedgerService()
        var secondHashed = 0
        let first = try client(file: file, service: firstService) { _ in }
        let second = try client(file: file, service: secondService) { secondHashed += $0 }
        let input = try image()
        let warmed = expectation(description: "pixel client observes empty ledger")
        second.recognize(image: input, mode: .text) { XCTAssertNotNil($0); warmed.fulfill() }
        wait(for: [warmed], timeout: 2)
        XCTAssertEqual(secondHashed, 0)
        firstService.behavior = .culprit
        let failed = expectation(description: "other helper attributes image")
        first.recognize(image: input, mode: .textAndQR) { XCTAssertNil($0); failed.fulfill() }
        wait(for: [failed], timeout: 2)
        let blocked = expectation(description: "live client rejects persisted image")
        second.recognize(image: input, mode: .qr) { XCTAssertNil($0); blocked.fulfill() }
        wait(for: [blocked], timeout: 2)
        XCTAssertGreaterThan(secondHashed, 0)
        XCTAssertEqual(firstService.calls, 1)
        XCTAssertEqual(secondService.calls, 1)
    }

    func testScratchReservationFailureRefusesBeforeParserAndDoesNotPoison() throws {
        #if DEBUG
        guard DocumentLimits.makeSurface(width: 71, height: 41) != nil else { throw XCTSkip("IOSurface unavailable") }
        let service = EmptyLedgerService()
        let client = try client(file: file(), service: service) { _ in }
        var attempted = false
        client.testMakePixelDigestContext = { _ in attempted = true; return nil }
        let input = try image()
        let refused = expectation(description: "scratch reservation fails before dispatch")
        client.recognize(image: input, mode: .text) { XCTAssertNil($0); refused.fulfill() }
        wait(for: [refused], timeout: 2)
        XCTAssertTrue(attempted)
        XCTAssertEqual(service.calls, 0)
        XCTAssertEqual(client.admittedRequestBytes, 0)
        client.testMakePixelDigestContext = nil
        let recovered = expectation(description: "unparsed image can recover")
        client.recognize(image: input, mode: .text) { XCTAssertNotNil($0); recovered.fulfill() }
        wait(for: [recovered], timeout: 2)
        XCTAssertEqual(service.calls, 1)
        #else
        throw XCTSkip("Allocator injection requires debug build")
        #endif
    }

    func testUnavailableLedgerCannotBeMistakenForEmpty() throws {
        let obstruction = try file()
        try Data([1]).write(to: obstruction)
        let service = EmptyLedgerService()
        var hashed = 0
        let client = try client(file: obstruction.appendingPathComponent("poison.bin"), service: service) { hashed += $0 }
        let allowed = expectation(description: "unavailable ledger allows unknown input but still identifies it")
        client.importText(data: Data("healthy".utf8), format: .rtf) { XCTAssertNotNil($0); allowed.fulfill() }
        wait(for: [allowed], timeout: 2)
        XCTAssertEqual(service.calls, 1)
        XCTAssertGreaterThan(hashed, 0)
        try FileManager.default.removeItem(at: obstruction)
        hashed = 0
        let recovered = expectation(description: "empty recovered ledger admits")
        client.importText(data: Data("healthy".utf8), format: .rtf) { XCTAssertNotNil($0); recovered.fulfill() }
        wait(for: [recovered], timeout: 2)
        XCTAssertEqual(service.calls, 2)
        XCTAssertEqual(hashed, 0)
    }

    func testFailedAttributionWriteDisablesEmptyLedgerOptimization() throws {
        let file = try file()
        _ = DocumentFailurePolicy(file: file)
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.appendingPathExtension("sqlite3").path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_exec(database, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        let service = EmptyLedgerService()
        service.behavior = .culprit
        var hashed = 0
        let client = try client(file: file, service: service) { hashed += $0 }
        let input = Data("pending poison".utf8)
        let failed = expectation(description: "attributed while write is locked")
        client.importText(data: input, format: .rtf) { XCTAssertNil($0); failed.fulfill() }
        wait(for: [failed], timeout: 3)
        XCTAssertEqual(service.calls, 1)
        service.behavior = .success
        hashed = 0
        let blocked = expectation(description: "volatile poison is terminal")
        client.importText(data: input, format: .html) { XCTAssertNil($0); blocked.fulfill() }
        wait(for: [blocked], timeout: 3)
        XCTAssertEqual(service.calls, 1)
        XCTAssertGreaterThan(hashed, 0)
        XCTAssertEqual(sqlite3_exec(database, "ROLLBACK", nil, nil, nil), SQLITE_OK)
        let persisted = expectation(description: "retry flushes volatile attribution")
        client.importText(data: input, format: .rtf) { XCTAssertNil($0); persisted.fulfill() }
        wait(for: [persisted], timeout: 2)
        let restarted = try self.client(file: file, service: service) { _ in }
        let restartBlocked = expectation(description: "attribution survives restart")
        restarted.importText(data: input, format: .rtfd) { XCTAssertNil($0); restartBlocked.fulfill() }
        wait(for: [restartBlocked], timeout: 2)
        XCTAssertEqual(service.calls, 1)
    }
}
