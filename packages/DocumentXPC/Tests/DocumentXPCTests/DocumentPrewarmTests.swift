import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC

private final class PrewarmService: NSObject, DocumentServiceXPC {
    final class Connection: NSXPCConnection {
        let service: PrewarmService
        init(_ service: PrewarmService) { self.service = service; super.init(); service.connection = self }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service.proxyCount += 1; return service }
    }
    weak var connection: NSXPCConnection?
    var warmed: (() -> Void)?
    var preparation: ((Bool) -> Void)?
    var calls = 0
    var proxyCount = 0
    var warmthHeld: (() -> Void)?
    var warmthReleased: (() -> Void)?
    var warmthReply: (() -> Void)?
    @objc func retainWarmth(reply: @escaping () -> Void) {
        XCTAssertFalse(Thread.isMainThread)
        warmthReply = reply
        warmthHeld?()
    }
    @objc func releaseWarmth() {
        XCTAssertFalse(Thread.isMainThread)
        warmthReply?()
        warmthReply = nil
        warmthReleased?()
    }
    var sandboxed = true
    @objc func prewarm(_ recognition: Bool, reply: @escaping (Bool) -> Void) {
        XCTAssertFalse(Thread.isMainThread)
        calls += 1
        preparation = reply
        warmed?()
    }
    func ping(reply: @escaping (Bool) -> Void) { reply(sandboxed) }
    func attachBoard(_ board: IOSurface) {}
    func cancel(_ request: Int64) {}
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) { reply(nil) }
}

final class DocumentPrewarmTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func client(_ service: PrewarmService) -> DocumentClient {
        let client = DocumentClient { PrewarmService.Connection(service) }
        #if DEBUG
        client.requiresBoard = false
        #endif
        client.backoff = 0.01
        return client
    }

    func testPrewarmInitializesHelperOnceOffMainBeforeAnyReceivedInput() {
        let service = PrewarmService()
        let ready = expectation(description: "helper prepares native PDF and Vision")
        service.warmed = { ready.fulfill() }
        let client = client(service)
        client.prewarm()
        client.prewarm()
        wait(for: [ready], timeout: 0.3)
        XCTAssertEqual(service.calls, 1)
        service.preparation?(true)
        withExtendedLifetime(client) {}
    }

    func testFailedPrewarmRetriesWhileChatLeaseIsHeld() {
        let service = PrewarmService()
        let client = client(service)
        client.keepaliveInterval = 0.01
        let attempted = expectation(description: "retry failed preparation")
        attempted.expectedFulfillmentCount = 2
        service.warmed = {
            service.preparation?(service.calls > 1)
            attempted.fulfill()
        }
        let lease = client.keepWarm()
        wait(for: [attempted], timeout: 0.4)
        lease.cancel()
        withExtendedLifetime(client) {}
    }

    func testWarmCompletionWaitsForHelperAndDoesNotRunOnMain() {
        let service = PrewarmService()
        let client = client(service)
        let started = expectation(description: "warmup started")
        service.warmed = { started.fulfill() }
        let ready = expectation(description: "warmup complete")
        client.prewarm { success in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertTrue(success)
            ready.fulfill()
        }
        wait(for: [started], timeout: 1)
        XCTAssertNotNil(service.preparation)
        service.preparation?(true)
        wait(for: [ready], timeout: 1)
        let reused = expectation(description: "reuse warm connection")
        client.prewarm { success in XCTAssertTrue(success); reused.fulfill() }
        wait(for: [reused], timeout: 1)
        XCTAssertEqual(service.calls, 1)
    }

    func testHeldChatLeaseRecoversWarmServiceAfterIdleCrash() {
        let service = PrewarmService()
        let client = client(service)
        client.warmRetryInterval = 0.01
        let ready = expectation(description: "first warmup")
        service.warmed = { service.preparation?(true); ready.fulfill() }
        let lease = client.keepWarm()
        wait(for: [ready], timeout: 1)
        let recovered = expectation(description: "warmup after idle crash")
        service.warmed = { service.preparation?(true); recovered.fulfill() }
        service.connection?.invalidate()
        wait(for: [recovered], timeout: 1)
        lease.cancel()
        XCTAssertEqual(service.calls, 2)
        withExtendedLifetime(client) {}
    }

    func testCancelledChatLeaseStopsRecoveryAndReleasesClient() {
        let service = PrewarmService()
        var client: DocumentClient? = client(service)
        client?.warmRetryInterval = 0.01
        weak var weakClient = client
        let ready = expectation(description: "first warmup")
        service.warmed = { service.preparation?(true); ready.fulfill() }
        let lease = client!.keepWarm()
        wait(for: [ready], timeout: 1)
        lease.cancel()
        let drained = expectation(description: "cancellation drained")
        client?.prewarm { _ in drained.fulfill() }
        wait(for: [drained], timeout: 1)
        let restarted = expectation(description: "closed chat does not reconnect")
        restarted.isInverted = true
        service.warmed = { restarted.fulfill() }
        service.connection?.invalidate()
        wait(for: [restarted], timeout: 0.05)
        client = nil
        XCTAssertNil(weakClient)
    }

    func testPrewarmFailureDoesNotPersistPoisonOrDeliverSuccess() {
        let service = PrewarmService()
        let client = client(service)
        client.warmupTimeout = 0.02
        let failed = expectation(description: "warmup timeout")
        client.prewarm { success in XCTAssertFalse(success); failed.fulfill() }
        wait(for: [failed], timeout: 1)
        let recovered = expectation(description: "next warmup succeeds")
        service.warmed = { service.preparation?(true) }
        client.prewarm { success in XCTAssertTrue(success); recovered.fulfill() }
        wait(for: [recovered], timeout: 1)
        XCTAssertEqual(service.calls, 2)
    }

    func testWarmRequestsReuseOneConnectionProxy() {
        let service = PrewarmService()
        let client = client(service)
        service.warmed = { service.preparation?(true) }
        let ready = expectation(description: "ready")
        client.prewarm { _ in ready.fulfill() }
        wait(for: [ready], timeout: 1)
        for _ in 0 ..< 2 {
            let done = expectation(description: "PDF reply")
            client.renderReceivedPDFPreview(data: Data("%PDF-test".utf8)) { _ in done.fulfill() }
            wait(for: [done], timeout: 1)
        }
        XCTAssertEqual(service.proxyCount, 1)
    }

    func testPrewarmInitializesTrustedDisplayProfileBeforeFirstPDFReply() {
        var lookups = 0
        DocumentReceivedPDFWire.testDisplayColorSpace = {
            XCTAssertFalse(Thread.isMainThread)
            lookups += 1
            return CGColorSpace(name: CGColorSpace.sRGB)!
        }
        defer { DocumentReceivedPDFWire.testDisplayColorSpace = nil }
        let service = PrewarmService()
        let client = client(service)
        service.warmed = { service.preparation?(true) }
        let ready = expectation(description: "profile ready")
        client.prewarm { success in XCTAssertTrue(success); ready.fulfill() }
        wait(for: [ready], timeout: 1)
        XCTAssertEqual(lookups, 1)
    }

    func testClientTeardownCompletesPendingPrewarmAsUnavailable() {
        let service = PrewarmService()
        var client: DocumentClient? = client(service)
        let started = expectation(description: "preparing")
        service.warmed = { started.fulfill() }
        let unavailable = expectation(description: "owner released")
        client?.prewarm { ready in
            XCTAssertFalse(ready)
            XCTAssertFalse(Thread.isMainThread)
            unavailable.fulfill()
        }
        wait(for: [started], timeout: 1)
        client = nil
        wait(for: [unavailable], timeout: 0.2)
    }

    func testVisibleChatsHoldOneServiceTransactionUntilLastLeaseCloses() {
        let service = PrewarmService()
        let client = client(service)
        service.warmed = { service.preparation?(true) }
        let held = expectation(description: "service retained while visible")
        service.warmthHeld = { held.fulfill() }
        let first = client.keepWarm()
        let second = client.keepWarm()
        wait(for: [held], timeout: 0.3)
        first.cancel()
        let ready = expectation(description: "first lease removed")
        client.prewarm { _ in ready.fulfill() }
        wait(for: [ready], timeout: 1)
        XCTAssertNotNil(service.warmthReply)
        let released = expectation(description: "last chat permits idle termination")
        service.warmthReleased = { released.fulfill() }
        second.cancel()
        wait(for: [released], timeout: 0.3)
        XCTAssertNil(service.warmthReply)
        withExtendedLifetime(client) {}
    }

    func testLaunchAndVisibleChatsPrewarmWithoutParsingOnMain() throws {
        let main = try String(contentsOf: root.appendingPathComponent("Telegram-Mac/app/main.swift"))
        XCTAssertTrue(main.contains("DispatchQueue.global(qos: .utility).asyncAfter"))
        XCTAssertTrue(main.contains("DocumentClient.shared.prewarm()"))
        let chat = try String(contentsOf: root.appendingPathComponent("packages/ChatUI/Sources/ChatUI/ChatController.swift"))
        XCTAssertTrue(chat.contains("DocumentClient.shared.keepWarm()"))
        XCTAssertGreaterThanOrEqual(chat.components(separatedBy: "documentWarmth?.cancel()").count - 1, 2)
    }

    func testServiceRetainsVisionRuntimeAndWarmsOnlySyntheticInput() throws {
        let service = try String(contentsOf: root.appendingPathComponent("packages/DocumentXPC/Sources/DocumentServer/DocumentService.swift"))
        XCTAssertTrue(service.contains("DocumentRecognitionRuntime"))
        XCTAssertTrue(service.contains("DocumentServiceWarmup"))
        XCTAssertTrue(service.contains("runtime: recognitionRuntime"))
    }

    func testSignedRecoveryExercisesWarmPathBeforeAndAfterCrash() throws {
        let host = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLab/main.swift"))
        let start = try XCTUnwrap(host.range(of: "func verifyRecovery("))
        let end = try XCTUnwrap(host.range(of: "@available(macOS 10.15, *)", range: start.upperBound..<host.endIndex))
        let recovery = String(host[start.lowerBound..<end.lowerBound])
        XCTAssertTrue(recovery.contains("client.keepWarm()"))
        XCTAssertEqual(recovery.components(separatedBy: "client.prewarm(completion:").count - 1, 2)
    }

    func testLabRequiresCompletedPrewarmAndReportsFirstUseSeparately() throws {
        let host = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLab/main.swift"))
        XCTAssertTrue(host.contains("client.prewarm(completion:"))
        XCTAssertTrue(host.contains("first_after_prewarm_isolated_ns"))
        XCTAssertTrue(host.contains("prewarm_verified"))
        let budget = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/budget.py"))
        XCTAssertTrue(budget.contains("first_after_prewarm"))
        XCTAssertTrue(budget.contains("prewarm_verified"))
    }
}
