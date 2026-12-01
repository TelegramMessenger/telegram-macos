import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

private final class LoopService: NSObject, DocumentServiceXPC {
    final class Connection: NSXPCConnection {
        let service: LoopService
        init(_ service: LoopService) {
            self.service = service
            super.init()
            service.lock.lock()
            service.connection = self
            service.lock.unlock()
        }
        override func resume() {}
        override func invalidate() {
            service.lock.lock()
            service.invalidations += 1
            service.lock.unlock()
            invalidationHandler?()
        }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { return service }
    }

    let lock = NSLock()
    weak var connection: NSXPCConnection?
    var sandboxed = true
    var crashOnPrewarm = false
    var prewarms = 0
    var invalidations = 0
    var bufferRequests = 0
    var bufferReleases = 0
    var renders = 0
    var offersBuffers = false

    @objc func retainWarmth(reply: @escaping () -> Void) {}
    @objc func releaseWarmth() {}
    @objc func prewarm(_ recognition: Bool, reply: @escaping (Bool) -> Void) {
        lock.lock()
        prewarms += 1
        let crash = crashOnPrewarm
        let connection = self.connection
        lock.unlock()
        if crash {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) { connection?.interruptionHandler?() }
        } else {
            reply(true)
        }
    }
    func ping(reply: @escaping (Bool) -> Void) { reply(sandboxed) }
    func attachBoard(_ board: IOSurface) {}
    func cancel(_ request: Int64) {}
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) {
        lock.lock()
        renders += 1
        lock.unlock()
        reply(DocumentWire.encode(DocumentAttributedText(text: "ok", runs: [])))
    }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        lock.lock()
        renders += 1
        lock.unlock()
        reply(nil)
    }
    @objc func prepareReceivedPDFBuffers(reply: @escaping ([IOSurface]?) -> Void) {
        lock.lock()
        bufferRequests += 1
        lock.unlock()
        reply(nil)
    }
    @objc func releaseReceivedPDFBuffers() {
        lock.lock()
        bufferReleases += 1
        lock.unlock()
    }
    @objc func renderReceivedPDFBuffer(_ data: Data, request: Int64, reply: @escaping (Data?, Int32, NSData?) -> Void) {
        lock.lock()
        renders += 1
        lock.unlock()
        reply(nil, -1, nil)
    }

    func snapshot<T>(_ read: (LoopService) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return read(self)
    }
}

private final class Launches {
    private let lock = NSLock()
    private let start = ProcessInfo.processInfo.systemUptime
    private var times: [TimeInterval] = []

    func record() {
        lock.lock()
        times.append(ProcessInfo.processInfo.systemUptime - start)
        lock.unlock()
    }

    var values: [TimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return times
    }
}

final class DocumentWarmBackoffTests: XCTestCase {
    private func makeClient(_ service: LoopService, launches: Launches, budget: DocumentLossBudget = DocumentLossBudget(), recognition: LoopService? = nil, recognitionLaunches: Launches? = nil) -> DocumentClient {
        let client = DocumentClient(lossBudget: budget, recognitionConnection: recognition.map { recognition in
            { recognitionLaunches?.record(); return LoopService.Connection(recognition) }
        }) {
            launches.record()
            return LoopService.Connection(service)
        }
        #if DEBUG
        client.requiresBoard = false
        #endif
        return client
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
    }

    private func format(_ values: [TimeInterval]) -> String {
        values.map { String(format: "%.2f", $0) }.joined(separator: ",")
    }

    func testSandboxRefusalWithChatLeaseDoesNotRelaunch() throws {
        #if !DEBUG
        try XCTSkipIf(true, "requires DEBUG board override")
        #endif
        let service = LoopService()
        service.sandboxed = false
        let launches = Launches()
        let lines = Launches()
        let client = makeClient(service, launches: launches)
        var log: [String] = []
        let logLock = NSLock()
        client.lifecycleLog = { line in logLock.lock(); log.append(line); logLock.unlock(); lines.record() }
        let lease = client.keepWarm()
        spin(4)
        lease.cancel()
        spin(0.1)
        print("sandbox refusal with a chat lease: launches in 4s=\(launches.values.count) at [\(format(launches.values))]")
        XCTAssertEqual(launches.values.count, 1)
        XCTAssertFalse(client.lossBudget.allowsWarmth)
        logLock.lock()
        XCTAssertTrue(log.contains { $0.contains("sandbox refused") })
        XCTAssertTrue(log.contains { $0.contains("reason=sandbox refusal") && $0.contains("phase=starting") })
        logLock.unlock()
        withExtendedLifetime(client) {}
    }

    func testPrewarmCrashWithChatLeaseBacksOffAndOpensBreaker() throws {
        #if !DEBUG
        try XCTSkipIf(true, "requires DEBUG board override")
        #endif
        let service = LoopService()
        service.crashOnPrewarm = true
        let launches = Launches()
        let client = makeClient(service, launches: launches)
        client.warmRetryInterval = 0.1
        client.maximumWarmRetryInterval = 60
        client.backoff = 0
        let lease = client.keepWarm()
        spin(4.5)
        let times = launches.values
        lease.cancel()
        spin(0.1)
        print("prewarm crash with a chat lease, base 0.1s: launches in 4.5s=\(times.count) at [\(format(times))] prewarms=\(service.snapshot { $0.prewarms })")
        XCTAssertEqual(times.count, DocumentLossBudget.maximumWarmupFailures)
        XCTAssertFalse(client.lossBudget.allowsWarmth)
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }
        for (later, earlier) in zip(gaps.dropFirst(), gaps) {
            XCTAssertGreaterThan(later, earlier * 1.5)
        }
        withExtendedLifetime(client) {}
    }

    func testPrewarmCrashUsesDefaultOneSecondBackoff() throws {
        #if !DEBUG
        try XCTSkipIf(true, "requires DEBUG board override")
        #endif
        let service = LoopService()
        service.crashOnPrewarm = true
        let launches = Launches()
        let client = makeClient(service, launches: launches)
        let lease = client.keepWarm()
        spin(3.6)
        lease.cancel()
        spin(0.1)
        let times = launches.values
        print("prewarm crash with a chat lease, defaults: launches in 3.6s=\(times.count) at [\(format(times))]")
        XCTAssertEqual(times.count, 3)
        XCTAssertGreaterThan(times[1], 0.9)
        XCTAssertGreaterThan(times[2] - times[1], 1.9)
        withExtendedLifetime(client) {}
    }

    func testBreakerIsSharedAcrossLanesAndStillServesRequests() throws {
        #if !DEBUG
        try XCTSkipIf(true, "requires DEBUG board override")
        #endif
        let budget = DocumentLossBudget()
        let first = LoopService(), second = LoopService()
        first.crashOnPrewarm = true
        second.crashOnPrewarm = true
        let firstLaunches = Launches(), secondLaunches = Launches()
        let a = makeClient(first, launches: firstLaunches, budget: budget)
        let b = makeClient(second, launches: secondLaunches, budget: budget)
        for client in [a, b] { client.warmRetryInterval = 0.05 }
        let leases = [a.keepWarm(), b.keepWarm()]
        spin(2.5)
        let total = firstLaunches.values.count + secondLaunches.values.count
        XCTAssertGreaterThanOrEqual(total, DocumentLossBudget.maximumWarmupFailures)
        XCTAssertLessThanOrEqual(total, DocumentLossBudget.maximumWarmupFailures + 1)
        XCTAssertFalse(budget.allowsWarmth)
        spin(1)
        XCTAssertEqual(firstLaunches.values.count + secondLaunches.values.count, total)
        first.lock.lock()
        first.crashOnPrewarm = false
        first.lock.unlock()
        let done = expectation(description: "request after breaker")
        a.importText(data: Data("{\\rtf1 x}".utf8), format: .rtf) { value in
            XCTAssertNotNil(value)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(first.snapshot { $0.renders }, 1)
        leases.forEach { $0.cancel() }
        spin(0.1)
        withExtendedLifetime((a, b)) {}
    }

    func testRequestDuringLongWarmBackoffConnectsPromptly() throws {
        #if !DEBUG
        try XCTSkipIf(true, "requires DEBUG board override")
        #endif
        let service = LoopService()
        service.crashOnPrewarm = true
        let launches = Launches()
        let client = makeClient(service, launches: launches)
        client.warmRetryInterval = 30
        client.backoff = 0
        let lease = client.keepWarm()
        spin(0.3)
        XCTAssertEqual(launches.values.count, 1)
        service.lock.lock()
        service.crashOnPrewarm = false
        service.lock.unlock()
        let start = ProcessInfo.processInfo.systemUptime
        let done = expectation(description: "request is not held by the warm backoff")
        client.importText(data: Data("{\\rtf1 x}".utf8), format: .rtf) { _ in done.fulfill() }
        wait(for: [done], timeout: 2)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 1)
        XCTAssertEqual(launches.values.count, 2)
        lease.cancel()
        spin(0.05)
        withExtendedLifetime(client) {}
    }

    func testIdleClientClosesItsConnectionButNotWhileLeased() throws {
        #if !DEBUG
        try XCTSkipIf(true, "requires DEBUG board override")
        #endif
        let service = LoopService()
        let launches = Launches()
        let client = makeClient(service, launches: launches)
        client.idleTimeout = 0.2
        let lines = NSLock()
        var log: [String] = []
        client.lifecycleLog = { lines.lock(); log.append($0); lines.unlock() }
        let lease = client.keepWarm()
        spin(0.5)
        XCTAssertTrue(client.isConnected)
        lease.cancel()
        spin(0.1)
        XCTAssertTrue(client.isConnected)
        spin(0.3)
        XCTAssertFalse(client.isConnected)
        XCTAssertEqual(service.snapshot { $0.invalidations }, 1)
        lines.lock()
        XCTAssertTrue(log.contains { $0.contains("idle close") })
        XCTAssertFalse(log.contains { $0.contains("lost") })
        lines.unlock()
        let done = expectation(description: "reconnects on demand")
        client.importText(data: Data("{\\rtf1 x}".utf8), format: .rtf) { value in XCTAssertNotNil(value); done.fulfill() }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(launches.values.count, 2)
        withExtendedLifetime(client) {}
    }

    func testLazyRecognitionLaneStartsOnlyOnFirstRecognitionUse() throws {
        #if !DEBUG
        try XCTSkipIf(true, "requires DEBUG board override")
        #endif
        let service = LoopService(), recognition = LoopService()
        let launches = Launches(), recognitionLaunches = Launches()
        let client = makeClient(service, launches: launches, recognition: recognition, recognitionLaunches: recognitionLaunches)
        client.lazyRecognition = true
        let warm = expectation(description: "pdf lane warm")
        client.prewarm { XCTAssertTrue($0); warm.fulfill() }
        wait(for: [warm], timeout: 2)
        let lease = client.keepWarm()
        spin(0.2)
        XCTAssertEqual(launches.values.count, 1)
        XCTAssertEqual(recognitionLaunches.values.count, 0)
        let ready = expectation(description: "recognition warm")
        client.prewarmRecognition { XCTAssertTrue($0); ready.fulfill() }
        wait(for: [ready], timeout: 2)
        XCTAssertEqual(recognitionLaunches.values.count, 1)
        XCTAssertEqual(recognition.snapshot { $0.prewarms }, 1)
        lease.cancel()
        spin(0.05)
        withExtendedLifetime(client) {}
    }

    func testLazyPDFBuffersWaitForTheFirstReceivedPDF() throws {
        #if !DEBUG
        try XCTSkipIf(true, "requires DEBUG board override")
        #endif
        let service = LoopService()
        let launches = Launches()
        let client = makeClient(service, launches: launches)
        client.lazyPDFBuffers = true
        let warm = expectation(description: "warm")
        client.prewarm { XCTAssertTrue($0); warm.fulfill() }
        wait(for: [warm], timeout: 2)
        XCTAssertEqual(service.snapshot { $0.bufferRequests }, 0)
        for _ in 0 ..< 2 {
            let done = expectation(description: "preview")
            client.renderReceivedPDFPreview(data: Data("%PDF-1.4 test".utf8)) { _ in done.fulfill() }
            wait(for: [done], timeout: 2)
        }
        XCTAssertEqual(service.snapshot { $0.bufferRequests }, 1)
        XCTAssertEqual(service.snapshot { $0.renders }, 2)
        withExtendedLifetime(client) {}
    }

    func testEagerClientStillPreparesBuffersDuringWarmup() throws {
        #if !DEBUG
        try XCTSkipIf(true, "requires DEBUG board override")
        #endif
        let service = LoopService()
        let client = makeClient(service, launches: Launches())
        let warm = expectation(description: "warm")
        client.prewarm { XCTAssertTrue($0); warm.fulfill() }
        wait(for: [warm], timeout: 2)
        XCTAssertEqual(service.snapshot { $0.bufferRequests }, 1)
        withExtendedLifetime(client) {}
    }

    func testMemoryPressureClosesAnIdleLane() throws {
        #if !DEBUG
        try XCTSkipIf(true, "requires DEBUG board override")
        #endif
        let service = LoopService()
        let client = makeClient(service, launches: Launches())
        let warm = expectation(description: "warm")
        client.prewarm { _ in warm.fulfill() }
        wait(for: [warm], timeout: 2)
        XCTAssertTrue(client.isConnected)
        client.trimForMemoryPressure()
        XCTAssertFalse(client.isConnected)
        let leased = makeClient(LoopService(), launches: Launches())
        let lease = leased.keepWarm()
        spin(0.2)
        leased.trimForMemoryPressure()
        XCTAssertTrue(leased.isConnected)
        lease.cancel()
        spin(0.05)
        withExtendedLifetime((client, leased)) {}
    }

    func testHelperExitsOnlyAfterItsLastConnectionCloses() {
        let service = DocumentService(requiresSandbox: false)
        service.exitsWhenUnused = true
        service.unusedGrace = 0.05
        let terminated = expectation(description: "helper exits once unused")
        service.terminate = { terminated.fulfill() }
        let listener = NSXPCListener.anonymous()
        final class Inert: NSXPCConnection {
            override func resume() {}
            override func invalidate() {}
        }
        let first = Inert(), second = Inert()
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
    }

    func testHelperStaysWhenExitIsNotRequested() {
        let service = DocumentService(requiresSandbox: false)
        service.unusedGrace = 0.01
        let terminated = expectation(description: "no exit")
        terminated.isInverted = true
        service.terminate = { terminated.fulfill() }
        final class Inert: NSXPCConnection {
            override func resume() {}
            override func invalidate() {}
        }
        let connection = Inert()
        XCTAssertTrue(service.listener(NSXPCListener.anonymous(), shouldAcceptNewConnection: connection))
        connection.invalidationHandler?()
        wait(for: [terminated], timeout: 0.1)
    }
}
