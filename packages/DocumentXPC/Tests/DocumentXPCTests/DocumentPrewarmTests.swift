import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC

private final class PrewarmService: FakeDocumentService {
    var warmed: (() -> Void)?
    var preparation: ((Bool) -> Void)?
    var calls = 0, pingCount = 0, proxyCount = 0
    var warmthHeld: (() -> Void)?
    var warmthReleased: (() -> Void)?
    var warmthReply: (() -> Void)?

    @objc func retainWarmth(reply: @escaping () -> Void) { XCTAssertFalse(Thread.isMainThread); warmthReply = reply; warmthHeld?() }
    @objc func releaseWarmth() { XCTAssertFalse(Thread.isMainThread); warmthReply?(); warmthReply = nil; warmthReleased?() }
    @objc func prewarm(_ recognition: Bool, reply: @escaping (Bool) -> Void) { XCTAssertFalse(Thread.isMainThread); calls += 1; preparation = reply; warmed?() }
    override func ping(reply: @escaping (Bool) -> Void) { pingCount += 1; reply(sandboxed) }
}

final class DocumentPrewarmTests: XCTestCase {
    private func client(_ service: PrewarmService) throws -> DocumentClient {
        let client = try makeTestClient(service: service, onProxy: { service.proxyCount += 1 })
        client.backoff = 0.01
        return client
    }

    func testPrewarmCoalescesReusesProxyInitializesProfileAndHandlesTimeoutAndTeardown() throws {
        var lookups = 0
        DocumentReceivedPDFWire.testDisplayColorSpace = { XCTAssertFalse(Thread.isMainThread); lookups += 1; return CGColorSpace(name: CGColorSpace.sRGB)! }
        defer { DocumentReceivedPDFWire.testDisplayColorSpace = nil }
        let service = PrewarmService()
        let started = expectation(description: "warmup started")
        service.warmed = { started.fulfill() }
        let client = try client(service)
        client.prewarm()
        let ready = expectation(description: "warmup complete")
        client.prewarm { XCTAssertFalse(Thread.isMainThread); XCTAssertTrue($0); ready.fulfill() }
        wait(for: [started], timeout: 1)
        XCTAssertEqual(service.calls, 1)
        service.preparation?(true)
        wait(for: [ready], timeout: 1)
        XCTAssertEqual(lookups, 1)
        XCTAssertTrue(awaitCallback("reuse warm connection", timeout: 1) { client.prewarm(completion: $0) })
        XCTAssertEqual(service.calls, 1)
        for _ in 0 ..< 2 {
            let _: DocumentPDFPage? = awaitCallback(timeout: 1) { client.renderReceivedPDFPreview(data: Data("%PDF-test".utf8), completion: $0) }
        }
        XCTAssertEqual(service.proxyCount, 1)

        let timeoutSvc = PrewarmService()
        let timeoutClient = try self.client(timeoutSvc)
        timeoutClient.warmupTimeout = 0.02
        XCTAssertFalse(awaitCallback(timeout: 1) { timeoutClient.prewarm(completion: $0) })
        timeoutSvc.warmed = { timeoutSvc.preparation?(true) }
        XCTAssertTrue(awaitCallback(timeout: 1) { timeoutClient.prewarm(completion: $0) })
        XCTAssertEqual(timeoutSvc.calls, 2)

        let teardownSvc = PrewarmService()
        var owner: DocumentClient? = try self.client(teardownSvc)
        let preparing = expectation(description: "preparing")
        teardownSvc.warmed = { preparing.fulfill() }
        let unavailable = expectation(description: "owner released")
        owner?.prewarm { XCTAssertFalse($0); XCTAssertFalse(Thread.isMainThread); unavailable.fulfill() }
        wait(for: [preparing], timeout: 1)
        owner = nil
        wait(for: [unavailable], timeout: 0.2)
    }

    func testChatLeaseRetriesRecoversOnCrashStopsAfterCancelAndHoldsOneTransaction() throws {
        let retrySvc = PrewarmService()
        let retryClient = try client(retrySvc)
        retryClient.keepaliveInterval = 0.01
        let attempted = expectation(description: "retry failed preparation")
        attempted.expectedFulfillmentCount = 2
        retrySvc.warmed = { retrySvc.preparation?(retrySvc.calls > 1); attempted.fulfill() }
        let retryLease = retryClient.keepWarm()
        wait(for: [attempted], timeout: 0.4)
        retryLease.cancel()

        let recoverSvc = PrewarmService()
        var recoverClient: DocumentClient? = try client(recoverSvc)
        recoverClient?.warmRetryInterval = 0.01
        weak var weakClient = recoverClient
        let firstWarm = expectation(description: "first warmup")
        recoverSvc.warmed = { recoverSvc.preparation?(true); firstWarm.fulfill() }
        let lease = recoverClient!.keepWarm()
        wait(for: [firstWarm], timeout: 1)
        let recovered = expectation(description: "warmup after idle crash")
        recoverSvc.warmed = { recoverSvc.preparation?(true); recovered.fulfill() }
        recoverSvc.connection?.invalidate()
        wait(for: [recovered], timeout: 1)
        XCTAssertEqual(recoverSvc.calls, 2)
        lease.cancel()
        let _: Bool = awaitCallback(timeout: 1) { done in recoverClient?.prewarm(completion: done) }
        let restarted = expectation(description: "closed chat does not reconnect")
        restarted.isInverted = true
        recoverSvc.warmed = { restarted.fulfill() }
        recoverSvc.connection?.invalidate()
        wait(for: [restarted], timeout: 0.05)
        recoverClient = nil
        XCTAssertNil(weakClient)

        let txSvc = PrewarmService()
        let txClient = try client(txSvc)
        txClient.keepaliveInterval = 0.02
        let ready = expectation(description: "warmed and warmth held")
        var didHold = false, didWarm = false
        let checkReady = { if didHold && didWarm { ready.fulfill() } }
        txSvc.warmthHeld = { didHold = true; checkReady() }
        txSvc.warmed = { txSvc.preparation?(true); didWarm = true; checkReady() }
        let first = txClient.keepWarm(), second = txClient.keepWarm()
        wait(for: [ready], timeout: 1)
        let pingsAfterReady = txSvc.pingCount
        Thread.sleep(forTimeInterval: 0.12)
        XCTAssertEqual(txSvc.pingCount, pingsAfterReady)
        first.cancel()
        let _: Bool = awaitCallback(timeout: 1) { txClient.prewarm(completion: $0) }
        XCTAssertNotNil(txSvc.warmthReply)
        let released = expectation(description: "last chat permits idle termination")
        txSvc.warmthReleased = { released.fulfill() }
        second.cancel()
        wait(for: [released], timeout: 0.3)
        XCTAssertNil(txSvc.warmthReply)
        withExtendedLifetime((retryClient, txClient)) {}
    }
}
