import XCTest
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

private final class ScriptedDocumentService {
    enum Behavior { case success, malformed, culprit, lost, startupFailure, delayed, silent }
    final class Session: NSObject, DocumentServiceXPC {
        unowned let owner: ScriptedDocumentService
        weak var connection: NSXPCConnection?
        var board: IOSurface?
        init(_ owner: ScriptedDocumentService) { self.owner = owner }
        func ping(reply: @escaping (Bool) -> Void) { reply(owner.behavior != .startupFailure) }
        func attachBoard(_ board: IOSurface) { self.board = board }
        func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
        func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) {
            owner.lock.lock()
            owner.calls += 1
            owner.pdfModes.append(includeText)
            let behavior = owner.behavior
            if behavior == .culprit { owner.behavior = .success }
            owner.lock.unlock()
            if behavior == .culprit {
                owner.culprit = true
                if let board { DocumentLimits.boardAddress(board)?.pointee = DocumentLimits.boardSlotCulprit }
                connection?.invalidate()
            } else if behavior == .delayed {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { reply(nil, nil) }
            } else {
                reply(behavior == .malformed ? Data() : nil, nil)
            }
        }
        func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
        func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) { reply(nil) }
        func cancel(_ request: Int64) {}
        func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) {
            owner.lock.lock()
            owner.calls += 1
            let behavior = owner.behavior
            if behavior == .culprit || behavior == .lost { owner.behavior = .success }
            owner.lock.unlock()
            switch behavior {
            case .malformed: reply(Data([1, 2, 3]))
            case .culprit:
                owner.culprit = true
                if let board { DocumentLimits.boardAddress(board)?.pointee = DocumentLimits.boardSlotCulprit }
                connection?.invalidate()
            case .lost: connection?.invalidate()
            case .silent: break
            case .delayed:
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) {
                    if format == DocumentTextFormat.inlineMarkdown.rawValue {
                        reply(DocumentWire.encode(DocumentInlineMarkdown(text: "ok", entities: [], wantsPage: false)))
                    } else {
                        reply(DocumentWire.encode(DocumentAttributedText(text: "ok", runs: [])))
                    }
                }
            default: reply(DocumentWire.encode(DocumentAttributedText(text: "ok", runs: [])))
            }
        }
    }
    final class Connection: NSXPCConnection {
        var session: Session!
        override init() { super.init() }
        convenience init(_ service: ScriptedDocumentService) {
            self.init()
            session = Session(service)
            session.connection = self
        }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { session! }
    }
    let lock = NSLock()
    var behavior: Behavior
    var calls = 0
    var pdfModes: [Bool] = []
    var culprit = false
    init(_ behavior: Behavior) { self.behavior = behavior }
    var callCount: Int { lock.lock(); defer { lock.unlock() }; return calls }
    func connection() -> NSXPCConnection { culprit = false; return Connection(self) }
}

final class DocumentLifecycleTests: XCTestCase {
    func testAssistantHistoryWaitsForProductionAdmissionCapacity() throws {
        let (client, service) = try client(.delayed)
        let done = expectation(description: "all history replies formatted")
        done.expectedFulfillmentCount = 64
        for id in 0..<64 {
            client.importInlineMarkdown(data: Data("reply \(id)".utf8)) { value in
                XCTAssertEqual(value?.text, "ok")
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(service.callCount, 64)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

    func testCancelledAdmissionWaiterNeverReachesParser() throws {
        let (client, service) = try client(.delayed)
        let done = expectation(description: "active requests")
        done.expectedFulfillmentCount = DocumentLimits.maximumQueued
        for id in 0..<DocumentLimits.maximumQueued {
            client.importInlineMarkdown(data: Data("active \(id)".utf8)) { value in
                XCTAssertEqual(value?.text, "ok")
                done.fulfill()
            }
        }
        let cancelled = client.importInlineMarkdown(data: Data("cancelled waiter".utf8)) { _ in XCTFail("cancelled waiter delivered") }
        cancelled.cancel()
        wait(for: [done], timeout: 5)
        XCTAssertEqual(service.callCount, DocumentLimits.maximumQueued)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

    func testNaturalPDFPreservesDefaultTextAndCanRequestImageOnly() throws {
        let (client, service) = try client(.success)
        let full = expectation(description: "default PDF request")
        client.renderPDFNatural(data: Data("PDF".utf8)) { _ in full.fulfill() }
        wait(for: [full], timeout: 2)
        let image = expectation(description: "image-only PDF request")
        client.renderPDFNatural(data: Data("PDF".utf8), includeText: false) { _ in image.fulfill() }
        wait(for: [image], timeout: 2)
        XCTAssertEqual(service.pdfModes, [true, false])
    }

    func testPDFRejectionIdentitySeparatesImageOnlyAndTextRequests() {
        let data = Data("PDF".utf8)
        let original = DocumentClient.pdfDigest(data: data, page: 0, width: 300, height: 200)
        XCTAssertEqual(original, DocumentClient.pdfDigest(data: data, page: 0, width: 300, height: 200, includeText: true))
        XCTAssertNotEqual(original, DocumentClient.pdfDigest(data: data, page: 0, width: 300, height: 200, includeText: false))
    }

    private func client(_ behavior: ScriptedDocumentService.Behavior) throws -> (DocumentClient, ScriptedDocumentService) {
        #if !DEBUG
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface allocation unavailable")
        #endif
        let service = ScriptedDocumentService(behavior)
        let client = DocumentClient { service.connection() }
        #if DEBUG
        client.requiresBoard = false
        client.testCulpritMarker = { service.culprit }
        #endif
        client.backoff = 0.001
        client.startupTimeout = 0.1
        client.responseTimeout = 0.2
        return (client, service)
    }

    func testMalformedReplyPoisonsQueuedDuplicateBeforeNextDispatch() throws {
        let (client, service) = try client(.malformed)
        let done = expectation(description: "both rejected")
        done.expectedFulfillmentCount = 2
        for _ in 0 ..< 2 { client.importText(data: Data("same".utf8), format: .rtf) { XCTAssertNil($0); done.fulfill() } }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(service.callCount, 1)
    }

    func testCulpritIsTerminalAndHealthyRequestRecovers() throws {
        let (client, service) = try client(.culprit)
        let failed = expectation(description: "culprit placeholder")
        client.importText(data: Data("poison".utf8), format: .rtf) { XCTAssertNil($0); failed.fulfill() }
        wait(for: [failed], timeout: 2)
        let done = expectation(description: "terminal and recovered")
        done.expectedFulfillmentCount = 2
        client.importText(data: Data("poison".utf8), format: .rtf) { XCTAssertNil($0); done.fulfill() }
        client.importText(data: Data("healthy".utf8), format: .rtf) { XCTAssertNotNil($0); done.fulfill() }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(service.callCount, 2)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

    func testAttributedPDFCrashRemainsTerminalForOtherPages() throws {
        let (client, service) = try client(.culprit)
        let failed = expectation(description: "PDF culprit")
        client.renderPDFNatural(data: Data("crashing PDF".utf8), page: 1) { XCTAssertNil($0); failed.fulfill() }
        wait(for: [failed], timeout: 2)
        let duplicate = expectation(description: "same PDF suppressed")
        client.renderPDFNatural(data: Data("crashing PDF".utf8), page: 0) { XCTAssertNil($0); duplicate.fulfill() }
        wait(for: [duplicate], timeout: 2)
        XCTAssertEqual(service.callCount, 1)
        let healthy = expectation(description: "healthy PDF admitted")
        client.renderPDFNatural(data: Data("healthy PDF".utf8), page: 0) { _ in healthy.fulfill() }
        wait(for: [healthy], timeout: 2)
        XCTAssertEqual(service.callCount, 2)
    }

    func testSmallNaturalPDFRequestsQueueWithoutWorstCaseSurfaceRejection() throws {
        let (client, service) = try client(.delayed)
        let done = expectation(description: "queued PDF requests complete")
        done.expectedFulfillmentCount = 3
        for index in 0 ..< 3 {
            client.renderPDFNatural(data: Data("small PDF \(index)".utf8)) { _ in done.fulfill() }
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(service.callCount, 3)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

    func testRejectedPDFPageDoesNotSuppressValidPage() throws {
        let (client, service) = try client(.malformed)
        let rejected = expectation(description: "out of range PDF page")
        client.renderPDFNatural(data: Data("single-page PDF".utf8), page: 1) { XCTAssertNil($0); rejected.fulfill() }
        wait(for: [rejected], timeout: 2)
        service.behavior = .success
        let valid = expectation(description: "valid page reaches parser")
        client.renderPDFNatural(data: Data("single-page PDF".utf8), page: 0) { _ in valid.fulfill() }
        wait(for: [valid], timeout: 2)
        XCTAssertEqual(service.callCount, 2)
    }

    func testUnattributedLossCompletesOnceAndAllowsLaterRequest() throws {
        let (client, service) = try client(.lost)
        let failed = expectation(description: "unattributed placeholder")
        client.importText(data: Data("same".utf8), format: .rtf) { XCTAssertNil($0); failed.fulfill() }
        wait(for: [failed], timeout: 2)
        XCTAssertEqual(service.callCount, 1)
        let done = expectation(description: "later retry")
        client.importText(data: Data("same".utf8), format: .rtf) { XCTAssertNotNil($0); done.fulfill() }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(service.callCount, 2)
    }

    func testStartupFailureDoesNotPoisonAndMainSubmissionDoesNotWait() throws {
        let (client, service) = try client(.startupFailure)
        let failed = expectation(description: "startup failure")
        let start = Date()
        client.importText(data: Data("same".utf8), format: .rtf) { XCTAssertFalse(Thread.isMainThread); XCTAssertNil($0); failed.fulfill() }
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.02)
        wait(for: [failed], timeout: 2)
        service.behavior = .success
        let done = expectation(description: "healthy connection")
        client.importText(data: Data("same".utf8), format: .rtf) { XCTAssertNotNil($0); done.fulfill() }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(service.callCount, 1)
    }

    func testCancelledQueuedRequestDoesNotCallParserOrCompletion() throws {
        let (client, service) = try client(.delayed)
        let first = expectation(description: "first")
        client.importText(data: Data("first".utf8), format: .rtf) { XCTAssertNotNil($0); first.fulfill() }
        let cancellation = client.importText(data: Data("cancelled".utf8), format: .rtf) { _ in XCTFail("cancelled callback") }
        cancellation.cancel()
        wait(for: [first], timeout: 2)
        XCTAssertEqual(service.callCount, 1)
    }


    func testRichTextFormatFallbackDoesNotInheritOtherParsersRejection() throws {
        let (client, service) = try client(.malformed)
        let rejected = expectation(description: "rtfd rejected")
        client.importText(data: Data("same bytes".utf8), format: .rtfd) { XCTAssertNil($0); rejected.fulfill() }
        wait(for: [rejected], timeout: 2)
        service.behavior = .success
        let fallback = expectation(description: "rtf remains usable")
        client.importText(data: Data("same bytes".utf8), format: .rtf) { XCTAssertNotNil($0); fallback.fulfill() }
        wait(for: [fallback], timeout: 2)
        XCTAssertEqual(service.callCount, 2)
    }

    func testTimedOutReplyCannotCompleteNextGeneration() throws {
        let (client, service) = try client(.delayed)
        client.responseTimeout = 0.01
        let failed = expectation(description: "timed out once")
        client.importText(data: Data("slow".utf8), format: .rtf) { XCTAssertNil($0); failed.fulfill() }
        wait(for: [failed], timeout: 2)
        service.behavior = .success
        let recovered = expectation(description: "new generation succeeds")
        client.importText(data: Data("healthy".utf8), format: .rtf) { XCTAssertNotNil($0); recovered.fulfill() }
        wait(for: [recovered], timeout: 2)
        let late = expectation(description: "late old reply drained")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.08) { late.fulfill() }
        wait(for: [late], timeout: 1)
        XCTAssertEqual(service.callCount, 2)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

    func testCancelActiveLeavesQueuedHealthyRequestUsable() throws {
        let (client, service) = try client(.delayed)
        let cancellation = client.importText(data: Data("cancelled".utf8), format: .rtf) { _ in XCTFail("cancelled active callback") }
        let done = expectation(description: "healthy after cancellation")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) {
            cancellation.cancel()
            client.importText(data: Data("healthy".utf8), format: .rtf) { XCTAssertNotNil($0); done.fulfill() }
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(service.callCount, 2)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

    func testAdmissionBoundsAndReleasesRejectedAndCompletedWork() throws {
        let (client, service) = try client(.delayed)
        let done = expectation(description: "all admissions resolved")
        done.expectedFulfillmentCount = 40
        for index in 0 ..< 40 {
            client.importText(data: Data("work \(index)".utf8), format: .rtf) { _ in done.fulfill() }
        }
        XCTAssertLessThanOrEqual(client.admittedRequestCount, DocumentLimits.maximumQueued)
        wait(for: [done], timeout: 3)
        XCTAssertLessThanOrEqual(service.callCount, DocumentLimits.maximumQueued)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

    func testGlobalCrashMarkerAttributesFrameworkWorkerThread() {
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 1)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        let previous = DocumentCrashMarker.enter(marker)
        let marked = expectation(description: "framework thread marked")
        DispatchQueue.global().async { DocumentCrashMarker.markCurrentAsCulprit(); marked.fulfill() }
        wait(for: [marked], timeout: 1)
        DocumentCrashMarker.leave(previous)
        XCTAssertEqual(marker.pointee, DocumentLimits.boardSlotCulprit)
    }

    func testFullOrCorruptPoisonJournalNeverDisablesHealthyContent() throws {
        var policy = DocumentFailurePolicy()
        for value in 0 ... DocumentFailurePolicy.maximumEntries {
            var key = Data(repeating: 0, count: 32)
            withUnsafeBytes(of: value) { key.replaceSubrange(0 ..< $0.count, with: $0) }
            policy.record(key)
        }
        XCTAssertFalse(policy.contains(Data(repeating: 255, count: 32)))
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        try Data([2, 3, 4]).write(to: path)
        XCTAssertFalse(DocumentFailurePolicy(file: path).contains(Data(repeating: 255, count: 32)))
    }

    func testHTMLUsesOriginalExplicitUTF8Import() throws {
        let data = Data("<p>Hello 😀 Привет</p>".utf8)
        let original = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
        try XCTSkipIf(original == nil, "Original AppKit HTML importer unavailable in execution sandbox")
        let value = try XCTUnwrap(DocumentParser.importText(data: data, format: .html))
        XCTAssertTrue(value.text.contains("😀 Привет"))
    }
}
