import XCTest
import IOSurface
@testable import CodeHighlightXPC

private final class ScriptedHighlightService: NSObject {
    enum Behavior {
        case success
        case malformed
        case crash
        case crashOnce
        case throttledCrash(TimeInterval)
        case crashSequence([TimeInterval])
        case dropOnce
        case timeoutOnce
        case silent
        case sandboxRefusal
        case startupSilent
        case delayed(TimeInterval)
    }

    final class Session: NSObject, CodeHighlightServiceXPC {
        weak var owner: ScriptedHighlightService?
        weak var connection: NSXPCConnection?
        var board: IOSurface?

        init(owner: ScriptedHighlightService, connection: NSXPCConnection? = nil) {
            self.owner = owner
            self.connection = connection
        }

        func ping(reply: @escaping (Bool) -> Void) {
            guard let owner = owner else { return }
            owner.lock.lock()
            let behavior = owner.behavior
            let unavailable = ProcessInfo.processInfo.systemUptime < owner.unavailableUntil
            owner.lock.unlock()
            if unavailable { return }
            switch behavior {
            case .sandboxRefusal: reply(false)
            case .startupSilent: break
            default: reply(true)
            }
        }

        func attachBoard(_ board: IOSurface) { self.board = board }

        func highlight(_ code: String, language: String, slot: Int32, reply: @escaping (Int32) -> Void) {
            guard let owner = owner else { return }
            owner.lock.lock()
            owner.calls.append((language, code))
            let behavior = owner.behavior
            switch behavior {
            case .crashOnce, .dropOnce, .timeoutOnce: owner.behavior = .success
            case let .throttledCrash(delay):
                owner.behavior = .success
                owner.unavailableUntil = ProcessInfo.processInfo.systemUptime + delay
            case let .crashSequence(delays):
                owner.behavior = delays.count > 1 ? .crashSequence(Array(delays.dropFirst())) : .success
                owner.unavailableUntil = ProcessInfo.processInfo.systemUptime + (delays.first ?? 0)
            default: break
            }
            owner.lock.unlock()
            switch behavior {
            case .success:
                reply(0)
            case .malformed:
                reply(Int32.max)
            case .crash, .crashOnce, .throttledCrash, .crashSequence:
                if let board = board { CodeHighlightLimits.boardAddress(board, slot: slot)?.pointee = CodeHighlightLimits.boardSlotCulprit }
                owner.lock.lock()
                owner.culprit = true
                owner.lock.unlock()
                connection?.invalidate()
            case .dropOnce:
                connection?.invalidate()
            case .silent, .timeoutOnce:
                if let board = board { CodeHighlightLimits.boardAddress(board, slot: slot)?.pointee = 1 }
            case let .delayed(delay):
                DispatchQueue.global().asyncAfter(deadline: .now() + delay) { reply(0) }
            case .sandboxRefusal, .startupSilent:
                reply(-1)
            }
        }
    }

    final class Connection: NSXPCConnection {
        var session: Session!

        override init() { super.init() }

        convenience init(owner: ScriptedHighlightService) {
            self.init()
            session = Session(owner: owner)
            session.connection = self
        }

        override func resume() {}

        override func invalidate() { invalidationHandler?() }

        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { session! }
    }

    let lock = NSLock()
    var behavior: Behavior
    private var unavailableUntil: TimeInterval = 0
    private var culprit = false
    private var connections: [NSXPCConnection] = []
    private var connectionTimes: [TimeInterval] = []
    private var calls: [(String, String)] = []

    init(_ behavior: Behavior) { self.behavior = behavior }

    var callCount: Int { lock.lock(); defer { lock.unlock() }; return calls.count }
    var connectionStarts: [TimeInterval] { lock.lock(); defer { lock.unlock() }; return connectionTimes }
    var requestCodes: [String] { lock.lock(); defer { lock.unlock() }; return calls.map { $0.1 } }

    var hasCulprit: Bool { lock.lock(); defer { lock.unlock() }; return culprit }

    func setBehavior(_ behavior: Behavior) { lock.lock(); self.behavior = behavior; lock.unlock() }

    func connection() -> NSXPCConnection {
        let connection = Connection(owner: self)
        lock.lock()
        culprit = false
        connections.append(connection)
        connectionTimes.append(ProcessInfo.processInfo.systemUptime)
        lock.unlock()
        return connection
    }

    func close() {
        lock.lock()
        let active = connections
        connections.removeAll()
        lock.unlock()
        active.forEach { $0.invalidate() }
    }
}

final class CodeHighlightClientTests: XCTestCase {
    private func fixture(_ behavior: ScriptedHighlightService.Behavior, poisonFile: URL? = nil, allowsMissingBoard: Bool = false, _ body: (CodeHighlightClient, ScriptedHighlightService) -> Void) throws {
        #if !DEBUG
        try XCTSkipIf(!allowsMissingBoard && CodeHighlightLimits.makeBoard() == nil, "IOSurface creation is unavailable in the execution sandbox")
        #endif
        let service = ScriptedHighlightService(behavior)
        let client = CodeHighlightClient(poisonFile: poisonFile) { service.connection() }
        #if DEBUG
        client.requiresBoard = false
        client.testCulpritMarker = { service.hasCulprit }
        #endif
        client.responseTimeout = 0.1
        client.startupTimeout = 0.5
        client.backoffBase = 0.001
        client.relaunchPatience = 0.2
        defer { service.close() }
        body(client, service)
    }

    private func highlight(_ client: CodeHighlightClient, code: String = "let value = 1", language: String = "swift", expectsValue: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let done = expectation(description: "highlight completes")
        client.highlight(code: code, language: language) { spans in
            XCTAssertEqual(spans != nil, expectsValue, file: file, line: line)
            done.fulfill()
        }
        wait(for: [done], timeout: 3)
        XCTAssertEqual(client.admittedRequestCount, 0, file: file, line: line)
    }

    func testIdleClientClosesItsConnectionAndReconnectsOnDemand() throws {
        try fixture(.success) { client, service in
            client.idleTimeout = 0.2
            let lock = NSLock()
            var lines: [String] = []
            client.lifecycleLog = { line in lock.lock(); lines.append(line); lock.unlock() }
            highlight(client, expectsValue: true)
            XCTAssertTrue(client.isConnected)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            XCTAssertTrue(client.isConnected)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))
            XCTAssertFalse(client.isConnected)
            lock.lock()
            XCTAssertTrue(lines.contains { $0.contains("idle close") })
            XCTAssertFalse(lines.contains { $0.contains("lost") })
            lock.unlock()
            highlight(client, code: "let other = 2", expectsValue: true)
            XCTAssertEqual(service.connectionStarts.count, 2)
        }
    }

    func testLossIsLoggedWithGenerationPhaseAndReason() throws {
        try fixture(.sandboxRefusal) { client, _ in
            let lock = NSLock()
            var lines: [String] = []
            client.lifecycleLog = { line in lock.lock(); lines.append(line); lock.unlock() }
            highlight(client, expectsValue: false)
            lock.lock()
            XCTAssertTrue(lines.contains { $0.contains("lost generation=") && $0.contains("phase=starting") && $0.contains("reason=sandbox refusal") })
            lock.unlock()
        }
    }

    func testMainThreadSubmissionReturnsBeforeServiceReply() throws {
        try fixture(.delayed(0.05)) { client, _ in
            XCTAssertTrue(Thread.isMainThread)
            let done = expectation(description: "background completion")
            let start = DispatchTime.now().uptimeNanoseconds
            client.highlight(code: "let value = 1", language: "swift") { spans in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertNotNil(spans)
                done.fulfill()
            }
            XCTAssertLessThan(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000, 20)
            wait(for: [done], timeout: 3)
        }
    }

    func testSuccessfulResultsAreCachedByLanguageAndText() throws {
        try fixture(.success) { client, service in
            highlight(client, expectsValue: true)
            highlight(client, expectsValue: true)
            XCTAssertEqual(service.callCount, 1)
            highlight(client, code: "let value = 2", expectsValue: true)
            highlight(client, language: "python", expectsValue: true)
            XCTAssertEqual(service.callCount, 3)
        }
    }

    func testConcurrentIdenticalRequestsShareOneInvocation() throws {
        try fixture(.delayed(0.05)) { client, service in
            let done = expectation(description: "coalesced callbacks")
            done.expectedFulfillmentCount = 20
            for _ in 0 ..< 20 {
                client.highlight(code: "let value = 1", language: "swift") { spans in
                    XCTAssertNotNil(spans)
                    done.fulfill()
                }
            }
            wait(for: [done], timeout: 3)
            XCTAssertEqual(service.callCount, 1)
        }
    }

    func testAdmissionBudgetBoundsCoalescedCallbacks() throws {
        try fixture(.delayed(0.1)) { client, service in
            client.responseTimeout = 1
            let done = expectation(description: "bounded coalescing")
            done.expectedFulfillmentCount = 200
            let lock = NSLock()
            var successes = 0
            for _ in 0 ..< 200 {
                client.highlight(code: "let value = 1", language: "swift") { spans in
                    lock.lock()
                    if spans != nil { successes += 1 }
                    lock.unlock()
                    done.fulfill()
                }
            }
            wait(for: [done], timeout: 3)
            XCTAssertEqual(successes, CodeHighlightLimits.maximumQueued)
            XCTAssertEqual(service.callCount, 1)
            XCTAssertEqual(client.admittedRequestCount, 0)
        }
    }

    func testMalformedServiceReplyIsTransientAndNotCached() throws {
        try fixture(.malformed) { client, service in
            highlight(client, expectsValue: false)
            highlight(client, expectsValue: false)
            XCTAssertEqual(service.callCount, 1)
            XCTAssertNil(client.cachedSpans(code: "let value = 1", language: "swift"))
            service.setBehavior(.success)
            settle(0.3)
            highlight(client, expectsValue: true)
            XCTAssertEqual(service.callCount, 2)
        }
    }

    func testDisconnectedActiveRequestIsAttributedAndNeverResent() throws {
        try fixture(.crash) { client, service in
            highlight(client, expectsValue: false)
            highlight(client, expectsValue: false)
            XCTAssertEqual(service.callCount, 1)
        }
    }

    func testUnsentRequestSurvivesActiveCrashAndReconnectBackoff() throws {
        try fixture(.crashOnce) { client, service in
            client.backoffBase = 0.05
            let failed = expectation(description: "active culprit completes plain")
            let succeeded = expectation(description: "unsent request succeeds after reconnect")
            failed.assertForOverFulfill = true
            succeeded.assertForOverFulfill = true
            client.highlight(code: "let culprit = 1", language: "swift") { spans in
                XCTAssertNil(spans)
                failed.fulfill()
            }
            client.highlight(code: "let queued = 2", language: "swift") { spans in
                XCTAssertNotNil(spans)
                succeeded.fulfill()
            }
            wait(for: [failed, succeeded], timeout: 3)
            XCTAssertEqual(service.requestCodes, ["let culprit = 1", "let queued = 2"])
            let starts = service.connectionStarts
            XCTAssertEqual(starts.count, 2)
            if starts.count == 2 { XCTAssertGreaterThanOrEqual(starts[1] - starts[0], 0.045) }
            XCTAssertEqual(client.admittedRequestCount, 0)
            highlight(client, code: "let culprit = 1", expectsValue: false)
            XCTAssertEqual(service.callCount, 2)
        }
    }

    func testSandboxHandshakeRefusalDrainsUnsentRequestsWithoutTokenizing() throws {
        try fixture(.sandboxRefusal) { client, service in
            highlight(client, expectsValue: false)
            XCTAssertEqual(service.connectionStarts.count, 1)
            XCTAssertEqual(service.callCount, 0)
        }
    }

    func testStartupTimeoutDrainsUnsentRequestsWithoutTokenizing() throws {
        try fixture(.startupSilent) { client, service in
            client.startupTimeout = 0.02
            highlight(client, expectsValue: false)
            XCTAssertGreaterThan(service.connectionStarts.count, 3)
            XCTAssertEqual(service.callCount, 0)
        }
    }

    func testTimeoutWithoutCulpritRetriesWithinRecoveryWindow() throws {
        try fixture(.silent) { client, service in
            highlight(client, expectsValue: false)
            highlight(client, expectsValue: false)
            XCTAssertGreaterThan(service.callCount, 1)
            service.setBehavior(.success)
            settle(0.3)
            highlight(client, expectsValue: true)
        }
    }

    func testLateReplyCannotCompleteTwiceOrPopulateCache() throws {
        try fixture(.delayed(0.25)) { client, service in
            let done = expectation(description: "deadline completes once")
            done.assertForOverFulfill = true
            client.highlight(code: "let value = 1", language: "swift") { spans in
                XCTAssertNil(spans)
                done.fulfill()
            }
            wait(for: [done], timeout: 3)
            settle(0.3)
            XCTAssertNil(client.cachedSpans(code: "let value = 1", language: "swift"))
            service.setBehavior(.success)
            highlight(client, expectsValue: true)
        }
    }

    func testRepeatedRefusalsDoNotDisableLanguage() throws {
        try fixture(.malformed) { client, service in
            for index in 0 ..< 4 {
                highlight(client, code: "let value = \(index)", expectsValue: false)
            }
            XCTAssertEqual(service.callCount, 4)
            service.setBehavior(.success)
            highlight(client, code: "let good = 1", expectsValue: true)
            XCTAssertEqual(service.callCount, 5)
        }
    }

    func testPoisonSurvivesClientRecreation() throws {
        let directory = testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("poison.bin")
        try fixture(.crash, poisonFile: file) { client, service in
            highlight(client, expectsValue: false)
            XCTAssertEqual(service.callCount, 1)
        }
        try fixture(.success, poisonFile: file) { client, service in
            highlight(client, expectsValue: false)
            XCTAssertEqual(service.callCount, 0)
        }
    }

    func testInvalidInputNeverContactsService() throws {
        try fixture(.success, allowsMissingBoard: true) { client, service in
            highlight(client, code: String(repeating: "x", count: 65537), expectsValue: false)
            highlight(client, language: "../../swift", expectsValue: false)
            XCTAssertEqual(service.callCount, 0)
        }
    }

    func testMissingCrashBoardFailsClosedWithoutInvokingTokenizer() throws {
        try fixture(.success, allowsMissingBoard: true) { client, service in
            #if DEBUG
            client.requiresBoard = true
            #endif
            client.makeBoard = { nil }
            highlight(client, expectsValue: false)
            XCTAssertEqual(service.callCount, 0)
        }
    }

    func testSuccessCacheRetainsMoreThan128SmallBlocks() throws {
        try fixture(.success) { client, service in
            for index in 0 ..< 130 {
                highlight(client, code: "let value = \(index)", expectsValue: true)
            }
            XCTAssertEqual(service.callCount, 130)
            highlight(client, code: "let value = 129", expectsValue: true)
            XCTAssertEqual(service.callCount, 130)
            highlight(client, code: "let value = 0", expectsValue: true)
            XCTAssertEqual(service.callCount, 130)
        }
    }
    private func settle(_ interval: TimeInterval) {
        let done = expectation(description: "settled")
        DispatchQueue.global().asyncAfter(deadline: .now() + interval) { done.fulfill() }
        wait(for: [done], timeout: interval + 1)
    }

    private func testDirectory() -> URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["CODE_HIGHLIGHT_TEST_SCRATCH"] ?? NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
    }

    func testRequestsSurviveTenSecondLaunchdRelaunchThrottle() throws {
        try fixture(.throttledCrash(10)) { client, service in
            client.startupTimeout = 3
            client.backoffBase = 0.25
            client.relaunchPatience = 15
            let failed = expectation(description: "culprit fails")
            let done = expectation(description: "queued request survives launchd throttle")
            let start = ProcessInfo.processInfo.systemUptime
            client.highlight(code: "let culprit = 1", language: "swift") { spans in
                XCTAssertNil(spans)
                failed.fulfill()
            }
            client.highlight(code: "let queued = 2", language: "swift") { spans in
                XCTAssertNotNil(spans)
                done.fulfill()
            }
            wait(for: [failed, done], timeout: 18)
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            XCTAssertGreaterThan(elapsed, 10)
            XCTAssertLessThan(elapsed, 16)
            XCTAssertEqual(service.requestCodes, ["let culprit = 1", "let queued = 2"])
            XCTAssertGreaterThan(service.connectionStarts.count, 3)
            XCTAssertEqual(client.admittedRequestCount, 0)
            print("launchd-throttle recovery seconds=\(elapsed)")
        }
    }

    func testConnectionDropWithoutMarkerRetriesSameText() throws {
        try fixture(.dropOnce) { client, service in
            highlight(client, expectsValue: true)
            XCTAssertEqual(service.callCount, 2)
        }
    }

    func testTimeoutWithoutMarkerRetriesSameTextAfterBackoff() throws {
        try fixture(.timeoutOnce) { client, service in
            highlight(client, expectsValue: true)
            XCTAssertEqual(service.callCount, 2)
        }
    }

    func testOnlyMarkedCrashesCountTowardLanguageCooldown() throws {
        try fixture(.crash) { client, service in
            for index in 0 ..< 4 {
                highlight(client, code: "let culprit = \(index)", expectsValue: false)
            }
            XCTAssertEqual(service.callCount, 3)
            service.setBehavior(.success)
            highlight(client, code: "value = 1", language: "python", expectsValue: true)
            XCTAssertEqual(service.callCount, 4)
        }
    }

    func testIdleHighlightResultsReleaseWithoutAnotherLookup() throws {
        try fixture(.success) { client, service in
            client.cacheLifetime = 0.1
            for index in 0 ..< 2 {
                highlight(client, code: "let value = \(index)", expectsValue: true)
                XCTAssertGreaterThan(client.cachedByteCount, 0)
                let deadline = Date(timeIntervalSinceNow: 2)
                while client.cachedByteCount > 0 && Date() < deadline {
                    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
                }
                XCTAssertEqual(client.cachedByteCount, 0)
            }
            XCTAssertEqual(service.callCount, 2)
        }
    }

    func testSuccessCacheEvictsLeastRecentlyUsedByBytes() throws {
        try fixture(.success) { client, service in
            client.cacheLimitBytes = 3 * 192
            for index in 0 ..< 3 { highlight(client, code: "let value = \(index)", expectsValue: true) }
            highlight(client, code: "let value = 0", expectsValue: true)
            highlight(client, code: "let value = 3", expectsValue: true)
            XCTAssertEqual(service.callCount, 4)
            XCTAssertNotNil(client.cachedSpans(code: "let value = 0", language: "swift"))
            XCTAssertNil(client.cachedSpans(code: "let value = 1", language: "swift"))
            highlight(client, code: "let value = 1", expectsValue: true)
            XCTAssertEqual(service.callCount, 5)
        }
    }

    func testEachMarkedCrashRenewsRelaunchPatienceForUnsentWork() throws {
        try fixture(.crashSequence([0.08, 0.08])) { client, service in
            client.startupTimeout = 0.02
            client.backoffBase = 0.005
            client.relaunchPatience = 0.18
            let failed = expectation(description: "both culprits fail")
            failed.expectedFulfillmentCount = 2
            let done = expectation(description: "unsent request survives both relaunches")
            for index in 0 ..< 2 {
                client.highlight(code: "let culprit = \(index)", language: "swift") { spans in
                    XCTAssertNil(spans)
                    failed.fulfill()
                }
            }
            client.highlight(code: "let good = 1", language: "swift") { spans in
                XCTAssertNotNil(spans)
                done.fulfill()
            }
            wait(for: [failed, done], timeout: 2)
            XCTAssertEqual(service.requestCodes, ["let culprit = 0", "let culprit = 1", "let good = 1"])
            XCTAssertEqual(client.admittedRequestCount, 0)
        }
    }

}
