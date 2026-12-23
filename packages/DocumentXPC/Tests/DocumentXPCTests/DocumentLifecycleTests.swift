import XCTest
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

private final class ScriptedDocumentService: FakeDocumentService {
    enum Behavior { case success, malformed, culprit, lost, startupFailure, delayed, silent }
    let lock = NSLock()
    var behavior: Behavior
    var calls = 0
    var pdfModes: [Bool] = []
    init(_ behavior: Behavior) { self.behavior = behavior }
    var callCount: Int { lock.lock(); defer { lock.unlock() }; return calls }

    override func ping(reply: @escaping (Bool) -> Void) { reply(behavior != .startupFailure) }

    override func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) {
        lock.lock()
        calls += 1
        pdfModes.append(includeText)
        let current = behavior
        if current == .culprit { behavior = .success }
        lock.unlock()
        if current == .culprit { markCulpritAndInvalidate() }
        else if current == .delayed { DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { reply(nil, nil) } }
        else { reply(current == .malformed ? Data() : nil, nil) }
    }

    override func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) {
        lock.lock()
        calls += 1
        let current = behavior
        if current == .culprit || current == .lost { behavior = .success }
        lock.unlock()
        switch current {
        case .malformed: reply(Data([1, 2, 3]))
        case .culprit: markCulpritAndInvalidate()
        case .lost: connection?.invalidate()
        case .silent: break
        case .delayed:
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) {
                reply(format == DocumentTextFormat.inlineMarkdown.rawValue
                    ? DocumentWire.encode(DocumentInlineMarkdown(text: "ok", entities: [], wantsPage: false))
                    : DocumentWire.encode(DocumentAttributedText(text: "ok", runs: [])))
            }
        default: reply(DocumentWire.encode(DocumentAttributedText(text: "ok", runs: [])))
        }
    }
}

final class DocumentLifecycleTests: XCTestCase {
    private func client(_ behavior: ScriptedDocumentService.Behavior) throws -> (DocumentClient, ScriptedDocumentService) {
        let service = ScriptedDocumentService(behavior)
        let client = try makeTestClient(service: service)
        client.backoff = 0.001
        client.startupTimeout = 0.1
        client.responseTimeout = 0.2
        return (client, service)
    }

    private func text(_ client: DocumentClient, _ input: String, _ format: DocumentTextFormat = .rtf) -> DocumentAttributedText? {
        awaitCallback { client.importSanitizedText(data: Data(input.utf8), format: format, completion: $0) }
    }

    private func pdf(_ client: DocumentClient, _ input: String, page: Int = 0, includeText: Bool = true) -> DocumentPDFPage? {
        awaitCallback { client.renderPDFNatural(data: Data(input.utf8), page: page, includeText: includeText, completion: $0) }
    }

    func testAssistantHistoryWaitsForAdmissionAndCancelledWaiterNeverParses() throws {
        let (client, service) = try client(.delayed)
        let all = expectation(description: "64 formatted")
        all.expectedFulfillmentCount = 64
        for id in 0 ..< 64 { client.importInlineMarkdown(data: Data("reply \(id)".utf8)) { XCTAssertEqual($0?.text, "ok"); all.fulfill() } }
        wait(for: [all], timeout: 5)
        XCTAssertEqual(service.callCount, 64)
        XCTAssertEqual(client.admittedRequestCount, 0)

        let (capped, cappedSvc) = try self.client(.delayed)
        let active = expectation(description: "active requests")
        active.expectedFulfillmentCount = DocumentLimits.maximumQueued
        for id in 0 ..< DocumentLimits.maximumQueued { capped.importInlineMarkdown(data: Data("active \(id)".utf8)) { XCTAssertEqual($0?.text, "ok"); active.fulfill() } }
        capped.importInlineMarkdown(data: Data("cancelled waiter".utf8)) { _ in XCTFail("cancelled waiter delivered") }.cancel()
        wait(for: [active], timeout: 5)
        XCTAssertEqual(cappedSvc.callCount, DocumentLimits.maximumQueued)
        XCTAssertEqual(capped.admittedRequestCount, 0)
    }

    func testNaturalPDFModesQueueingCrashAttributionAndPageRejection() throws {
        let (okClient, okSvc) = try client(.success)
        _ = pdf(okClient, "PDF", includeText: true)
        _ = pdf(okClient, "PDF", includeText: false)
        XCTAssertEqual(okSvc.pdfModes, [true, false])

        let (culpritClient, culpritSvc) = try client(.culprit)
        XCTAssertNil(pdf(culpritClient, "crashing PDF", page: 1))
        XCTAssertNil(pdf(culpritClient, "crashing PDF", page: 0))
        XCTAssertEqual(culpritSvc.callCount, 1)
        _ = pdf(culpritClient, "healthy PDF", page: 0)
        XCTAssertEqual(culpritSvc.callCount, 2)

        let (queuedClient, queuedSvc) = try client(.delayed)
        let done = expectation(description: "queued PDFs")
        done.expectedFulfillmentCount = 3
        for index in 0 ..< 3 { queuedClient.renderPDFNatural(data: Data("small PDF \(index)".utf8)) { _ in done.fulfill() } }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(queuedSvc.callCount, 3)
        XCTAssertEqual(queuedClient.admittedRequestCount, 0)

        let (pageClient, pageSvc) = try client(.malformed)
        XCTAssertNil(pdf(pageClient, "single-page PDF", page: 1))
        pageSvc.behavior = .success
        _ = pdf(pageClient, "single-page PDF", page: 0)
        XCTAssertEqual(pageSvc.callCount, 2)
    }

    func testPoisoningCulpritRecoveryUnattributedLossAndFormatFallback() throws {
        let (dupClient, dupSvc) = try client(.malformed)
        let both = expectation(description: "both rejected")
        both.expectedFulfillmentCount = 2
        for _ in 0 ..< 2 { dupClient.importSanitizedText(data: Data("same".utf8), format: .rtf) { XCTAssertNil($0); both.fulfill() } }
        wait(for: [both], timeout: 2)
        XCTAssertEqual(dupSvc.callCount, 1)

        let (culpritClient, culpritSvc) = try client(.culprit)
        XCTAssertNil(text(culpritClient, "poison"))
        let done = expectation(description: "terminal and recovered")
        done.expectedFulfillmentCount = 2
        culpritClient.importSanitizedText(data: Data("poison".utf8), format: .rtf) { XCTAssertNil($0); done.fulfill() }
        culpritClient.importSanitizedText(data: Data("healthy".utf8), format: .rtf) { XCTAssertNotNil($0); done.fulfill() }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(culpritSvc.callCount, 2)
        XCTAssertEqual(culpritClient.admittedRequestCount, 0)

        let (lostClient, lostSvc) = try client(.lost)
        XCTAssertNil(text(lostClient, "same"))
        XCTAssertNotNil(text(lostClient, "same"))
        XCTAssertEqual(lostSvc.callCount, 2)

        let (fallbackClient, fallbackSvc) = try client(.malformed)
        XCTAssertNil(text(fallbackClient, "same bytes", .rtfd))
        fallbackSvc.behavior = .success
        XCTAssertNotNil(text(fallbackClient, "same bytes", .rtf))
        XCTAssertEqual(fallbackSvc.callCount, 2)
    }

    func testStartupFailureTimeoutCancellationAndAdmissionBounds() throws {
        let (startClient, startSvc) = try client(.startupFailure)
        let failed = expectation(description: "startup failure")
        let start = Date()
        startClient.importSanitizedText(data: Data("same".utf8), format: .rtf) { XCTAssertFalse(Thread.isMainThread); XCTAssertNil($0); failed.fulfill() }
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.02)
        wait(for: [failed], timeout: 2)
        startSvc.behavior = .success
        XCTAssertNotNil(text(startClient, "same"))
        XCTAssertEqual(startSvc.callCount, 1)

        let (cancelQueued, cancelQueuedSvc) = try client(.delayed)
        let first = expectation(description: "first")
        cancelQueued.importSanitizedText(data: Data("first".utf8), format: .rtf) { XCTAssertNotNil($0); first.fulfill() }
        cancelQueued.importSanitizedText(data: Data("cancelled".utf8), format: .rtf) { _ in XCTFail("cancelled callback") }.cancel()
        wait(for: [first], timeout: 2)
        XCTAssertEqual(cancelQueuedSvc.callCount, 1)

        let (timedClient, timedSvc) = try client(.delayed)
        timedClient.responseTimeout = 0.01
        XCTAssertNil(text(timedClient, "slow"))
        timedSvc.behavior = .success
        XCTAssertNotNil(text(timedClient, "healthy"))
        awaitCallback("late old reply drained", timeout: 1) { done in DispatchQueue.global().asyncAfter(deadline: .now() + 0.08, execute: done) }
        XCTAssertEqual(timedSvc.callCount, 2)
        XCTAssertEqual(timedClient.admittedRequestCount, 0)

        let (activeClient, activeSvc) = try client(.delayed)
        let cancellation = activeClient.importSanitizedText(data: Data("cancelled".utf8), format: .rtf) { _ in XCTFail("cancelled active callback") }
        let ok: DocumentAttributedText? = awaitCallback { done in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) {
                cancellation.cancel()
                activeClient.importSanitizedText(data: Data("healthy".utf8), format: .rtf, completion: done)
            }
        }
        XCTAssertNotNil(ok)
        XCTAssertEqual(activeSvc.callCount, 2)
        XCTAssertEqual(activeClient.admittedRequestCount, 0)

        let (bounded, boundedSvc) = try client(.delayed)
        let all = expectation(description: "all admissions resolved")
        all.expectedFulfillmentCount = 40
        for index in 0 ..< 40 { bounded.importSanitizedText(data: Data("work \(index)".utf8), format: .rtf) { _ in all.fulfill() } }
        XCTAssertLessThanOrEqual(bounded.admittedRequestCount, DocumentLimits.maximumQueued)
        wait(for: [all], timeout: 3)
        XCTAssertLessThanOrEqual(boundedSvc.callCount, DocumentLimits.maximumQueued)
        XCTAssertEqual(bounded.admittedRequestCount, 0)
    }

    func testCrashMarkerCorruptJournalAndDeinitFailure() throws {
        let marker = DocumentMarker(DocumentLimits.makeBoard()!)!
        marker.value = 1
        let previous = DocumentCrashMarker.enter(marker)
        awaitCallback("framework thread marked", timeout: 1) { done in
            DispatchQueue.global().async { DocumentCrashMarker.markCurrentAsCulprit(); done() }
        }
        previous()
        XCTAssertEqual(marker.value, DocumentLimits.boardSlotCulprit)

        var policy = DocumentFailurePolicy()
        for value in 0 ... DocumentFailurePolicy.maximumEntries {
            var key = Data(repeating: 0, count: 32)
            for i in 0 ..< 8 { key[i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
            policy.record(key)
        }
        XCTAssertFalse(policy.contains(Data(repeating: 255, count: 32)))
        let path = try makeTempPoisonFile(prefix: "corrupt-poison")
        try Data([2, 3, 4]).write(to: path)
        XCTAssertFalse(DocumentFailurePolicy(file: path).contains(Data(repeating: 255, count: 32)))

        let completed = expectation(description: "queued inline markdown completed on deinit")
        var delivered: DocumentInlineMarkdown?
        var cancellations: [DocumentCancellation] = []
        do {
            let client = DocumentClient(makeConnection: { nil })
            for _ in 0 ..< DocumentLimits.maximumQueued { cancellations.append(client.importSanitizedText(data: Data("hi".utf8), format: .rtf) { _ in }) }
            cancellations.append(client.importInlineMarkdown(data: Data("**bold**".utf8)) { delivered = $0; completed.fulfill() })
        }
        wait(for: [completed], timeout: 1.5)
        XCTAssertNil(delivered)
        withExtendedLifetime(cancellations) {}
    }

    func testMacHTMLImportStillUsesAppKit() throws {
        let data = Data("<p>Hello 😀 Привет</p>".utf8)
        let original = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
        try XCTSkipIf(original == nil, "Original AppKit HTML importer unavailable in execution sandbox")
        let value = try XCTUnwrap(DocumentParser.importText(data: data, format: .html))
        XCTAssertTrue(value.text.contains("😀 Привет"))
        XCTAssertTrue(value.runs.contains { $0.fontName != nil || $0.fontSize != nil })

        let image = "<p>Keep</p><img src=\"data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==\">"
        let clean = try XCTUnwrap(DocumentParser.importText(data: Data(image.utf8), format: .sanitizedHTML))
        XCTAssertTrue(clean.isSanitized)
        XCTAssertTrue(clean.text.contains("Keep"))
        XCTAssertTrue(clean.runs.allSatisfy { $0.attachment == nil })
        XCTAssertFalse(clean.text.contains("\u{fffc}"))
    }
}
