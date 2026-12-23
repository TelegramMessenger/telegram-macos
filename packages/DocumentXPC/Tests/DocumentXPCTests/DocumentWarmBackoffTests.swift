import XCTest
import Foundation
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

private final class LoopService: FakeDocumentService {
    let lock = NSLock()
    var crashOnPrewarm = false
    var prewarms = 0, invalidations = 0, bufferRequests = 0, renders = 0

    func update(_ body: (LoopService) -> Void) { lock.lock(); body(self); lock.unlock() }
    func read<T>(_ body: (LoopService) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(self) }

    @objc func retainWarmth(reply: @escaping () -> Void) {}
    @objc func releaseWarmth() {}
    @objc func prewarm(_ recognition: Bool, reply: @escaping (Bool) -> Void) {
        let (crash, conn) = read { s -> (Bool, NSXPCConnection?) in s.prewarms += 1; return (s.crashOnPrewarm, s.connection) }
        if crash { DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) { conn?.interruptionHandler?() } }
        else { reply(true) }
    }
    override func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) {
        update { $0.renders += 1 }
        reply(DocumentWire.encode(DocumentAttributedText(text: "ok", runs: [])))
    }
    override func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        update { $0.renders += 1 }
        reply(nil)
    }
    @objc func prepareReceivedPDFBuffers(reply: @escaping ([IOSurface]?) -> Void) { update { $0.bufferRequests += 1 }; reply(nil) }
    @objc func releaseReceivedPDFBuffers() {}
    @objc func renderReceivedPDFBuffer(_ data: Data, request: Int64, reply: @escaping (Data?, Int32, NSData?) -> Void) {
        update { $0.renders += 1 }
        reply(nil, -1, nil)
    }
}

private final class Launches {
    private let lock = NSLock()
    private let start = ProcessInfo.processInfo.systemUptime
    private var times: [TimeInterval] = []
    func record() { lock.lock(); times.append(ProcessInfo.processInfo.systemUptime - start); lock.unlock() }
    var values: [TimeInterval] { lock.lock(); defer { lock.unlock() }; return times }
}

final class DocumentWarmBackoffTests: XCTestCase {
    private func makeLoopClient(_ service: LoopService, launches: Launches = Launches(), budget: DocumentLossBudget? = nil, recognition: LoopService? = nil, recognitionLaunches: Launches? = nil) throws -> DocumentClient {
        try makeTestClient(
            service: service, lossBudget: budget, recognition: recognition,
            onLaunch: { launches.record() }, onRecognitionLaunch: { recognitionLaunches?.record() },
            onInvalidate: { service.update { $0.invalidations += 1 } }
        )
    }

    private func spin(_ seconds: TimeInterval) { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }

    func testSandboxRefusalWithChatLeaseDoesNotRelaunch() throws {
        let service = LoopService()
        service.sandboxed = false
        let launches = Launches()
        let client = try makeLoopClient(service, launches: launches)
        var log: [String] = []
        let logLock = NSLock()
        client.lifecycleLog = { line in logLock.lock(); log.append(line); logLock.unlock() }
        let lease = client.keepWarm()
        spin(4)
        lease.cancel()
        spin(0.1)
        XCTAssertEqual(launches.values.count, 1)
        XCTAssertFalse(client.lossBudget.allowsWarmth)
        logLock.lock()
        XCTAssertTrue(log.contains { $0.contains("sandbox refused") })
        XCTAssertTrue(log.contains { $0.contains("reason=sandbox refusal") && $0.contains("phase=starting") })
        logLock.unlock()
        withExtendedLifetime(client) {}
    }

    func testPrewarmCrashBacksOffOpensBreakerAndRespectsDefaultInterval() throws {
        let fast = LoopService()
        fast.crashOnPrewarm = true
        let fastLaunches = Launches()
        let fastClient = try makeLoopClient(fast, launches: fastLaunches)
        fastClient.warmRetryInterval = 0.1
        fastClient.maximumWarmRetryInterval = 60
        fastClient.backoff = 0
        let fastLease = fastClient.keepWarm()
        spin(4.5)
        let fastTimes = fastLaunches.values
        fastLease.cancel()
        spin(0.1)
        XCTAssertEqual(fastTimes.count, DocumentLossBudget.maximumWarmupFailures)
        XCTAssertFalse(fastClient.lossBudget.allowsWarmth)
        let gaps = zip(fastTimes.dropFirst(), fastTimes).map { $0 - $1 }
        for (later, earlier) in zip(gaps.dropFirst(), gaps) { XCTAssertGreaterThan(later, earlier * 1.5) }

        let slow = LoopService()
        slow.crashOnPrewarm = true
        let slowLaunches = Launches()
        let slowClient = try makeLoopClient(slow, launches: slowLaunches)
        let slowLease = slowClient.keepWarm()
        spin(3.6)
        slowLease.cancel()
        spin(0.1)
        let slowTimes = slowLaunches.values
        XCTAssertEqual(slowTimes.count, 3)
        XCTAssertGreaterThan(slowTimes[1], 0.9)
        XCTAssertGreaterThan(slowTimes[2] - slowTimes[1], 1.9)
        withExtendedLifetime((fastClient, slowClient)) {}
    }

    func testBreakerIsSharedAcrossLanesAndRequestsBypassWarmBackoff() throws {
        let budget = DocumentLossBudget()
        let first = LoopService(), second = LoopService()
        first.crashOnPrewarm = true; second.crashOnPrewarm = true
        let firstLaunches = Launches(), secondLaunches = Launches()
        let a = try makeLoopClient(first, launches: firstLaunches, budget: budget)
        let b = try makeLoopClient(second, launches: secondLaunches, budget: budget)
        for client in [a, b] { client.warmRetryInterval = 0.05 }
        let leases = [a.keepWarm(), b.keepWarm()]
        spin(2.5)
        let total = firstLaunches.values.count + secondLaunches.values.count
        XCTAssertGreaterThanOrEqual(total, DocumentLossBudget.maximumWarmupFailures)
        XCTAssertLessThanOrEqual(total, DocumentLossBudget.maximumWarmupFailures + 1)
        XCTAssertFalse(budget.allowsWarmth)
        spin(1)
        XCTAssertEqual(firstLaunches.values.count + secondLaunches.values.count, total)
        first.update { $0.crashOnPrewarm = false }
        let value: DocumentAttributedText? = awaitCallback { a.importSanitizedText(data: Data("{\\rtf1 x}".utf8), format: .rtf, completion: $0) }
        XCTAssertNotNil(value)
        XCTAssertEqual(first.read { $0.renders }, 1)
        leases.forEach { $0.cancel() }
        spin(0.1)

        let delayed = LoopService()
        delayed.crashOnPrewarm = true
        let delayedLaunches = Launches()
        let client = try makeLoopClient(delayed, launches: delayedLaunches)
        client.warmRetryInterval = 30
        client.backoff = 0
        let lease = client.keepWarm()
        spin(0.3)
        XCTAssertEqual(delayedLaunches.values.count, 1)
        delayed.update { $0.crashOnPrewarm = false }
        let start = ProcessInfo.processInfo.systemUptime
        let _: DocumentAttributedText? = awaitCallback { client.importSanitizedText(data: Data("{\\rtf1 x}".utf8), format: .rtf, completion: $0) }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 1)
        XCTAssertEqual(delayedLaunches.values.count, 2)
        lease.cancel()
        spin(0.05)
        withExtendedLifetime((a, b, client)) {}
    }

    func testIdleCloseMemoryPressureAndLazyLanesRespectActiveLeases() throws {
        let idleService = LoopService()
        let idleLaunches = Launches()
        let idle = try makeLoopClient(idleService, launches: idleLaunches)
        idle.idleTimeout = 0.2
        let lines = NSLock()
        var log: [String] = []
        idle.lifecycleLog = { lines.lock(); log.append($0); lines.unlock() }
        let lease = idle.keepWarm()
        spin(0.5)
        XCTAssertTrue(idle.isConnected)
        idle.trimForMemoryPressure()
        XCTAssertTrue(idle.isConnected)
        lease.cancel()
        spin(0.4)
        XCTAssertFalse(idle.isConnected)
        XCTAssertEqual(idleService.read { $0.invalidations }, 1)
        lines.lock()
        XCTAssertTrue(log.contains { $0.contains("idle close") })
        XCTAssertFalse(log.contains { $0.contains("lost") })
        lines.unlock()
        let reconnected: DocumentAttributedText? = awaitCallback { idle.importSanitizedText(data: Data("{\\rtf1 x}".utf8), format: .rtf, completion: $0) }
        XCTAssertNotNil(reconnected)
        XCTAssertEqual(idleLaunches.values.count, 2)
        idle.trimForMemoryPressure()
        XCTAssertFalse(idle.isConnected)

        let service = LoopService(), recognition = LoopService()
        let launches = Launches(), recognitionLaunches = Launches()
        let lazy = try makeLoopClient(service, launches: launches, recognition: recognition, recognitionLaunches: recognitionLaunches)
        lazy.lazyRecognition = true
        lazy.lazyPDFBuffers = true
        XCTAssertTrue(awaitCallback { lazy.prewarm(completion: $0) })
        let warmLease = lazy.keepWarm()
        spin(0.2)
        XCTAssertEqual(launches.values.count, 1)
        XCTAssertEqual(recognitionLaunches.values.count, 0)
        XCTAssertEqual(service.read { $0.bufferRequests }, 0)
        for _ in 0 ..< 2 {
            let _: DocumentPDFPage? = awaitCallback { lazy.renderReceivedPDFPreview(data: Data("%PDF-1.4 test".utf8), completion: $0) }
        }
        XCTAssertEqual(service.read { $0.bufferRequests }, 1)
        XCTAssertEqual(service.read { $0.renders }, 2)
        XCTAssertTrue(awaitCallback { lazy.prewarmRecognition(completion: $0) })
        XCTAssertEqual(recognitionLaunches.values.count, 1)
        XCTAssertEqual(recognition.read { $0.prewarms }, 1)
        warmLease.cancel()
        spin(0.05)

        let eager = LoopService()
        let eagerClient = try makeLoopClient(eager)
        XCTAssertTrue(awaitCallback { eagerClient.prewarm(completion: $0) })
        XCTAssertEqual(eager.read { $0.bufferRequests }, 1)
        withExtendedLifetime((idle, lazy, eagerClient)) {}
    }

    func testHelperExitsOnlyAfterItsLastConnectionClosesAndStaysWhenNotRequested() {
        let service = DocumentService(requiresSandbox: false)
        service.exitsWhenUnused = true
        service.unusedGrace = 0.05
        let terminated = expectation(description: "helper exits once unused")
        service.terminate = { terminated.fulfill() }
        let listener = NSXPCListener.anonymous()
        let first = FakeXPCConnection(NSObject()), second = FakeXPCConnection(NSObject())
        XCTAssertTrue(service.listener(listener, shouldAcceptNewConnection: first))
        XCTAssertTrue(service.listener(listener, shouldAcceptNewConnection: second))
        first.invalidationHandler?()
        let early = expectation(description: "still used")
        early.isInverted = true
        service.terminate = { early.fulfill() }
        wait(for: [early], timeout: 0.2)
        service.terminate = { terminated.fulfill() }
        second.invalidationHandler?()
        wait(for: [terminated], timeout: 1)

        let staying = DocumentService(requiresSandbox: false)
        staying.unusedGrace = 0.01
        let noExit = expectation(description: "no exit")
        noExit.isInverted = true
        staying.terminate = { noExit.fulfill() }
        let connection = FakeXPCConnection(NSObject())
        XCTAssertTrue(staying.listener(NSXPCListener.anonymous(), shouldAcceptNewConnection: connection))
        connection.invalidationHandler?()
        wait(for: [noExit], timeout: 0.1)
    }
}
