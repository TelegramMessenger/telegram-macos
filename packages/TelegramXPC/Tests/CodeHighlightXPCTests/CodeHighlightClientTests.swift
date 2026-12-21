import XCTest
import IOSurface
@testable import CodeHighlightXPC

private final class ScriptedHighlightService: NSObject {
    enum Behavior {
        case success, malformed, crash, crashOnce, crashSequence([TimeInterval]), dropOnce, timeoutOnce, silent, sandboxRefusal, startupSilent, delayed(TimeInterval)
    }

    final class Session: NSObject, CodeHighlightServiceXPC {
        weak var owner: ScriptedHighlightService?
        weak var connection: NSXPCConnection?
        var board: IOSurface?
        init(owner: ScriptedHighlightService, connection: NSXPCConnection) { self.owner = owner; self.connection = connection }
        func attachBoard(_ board: IOSurface) { self.board = board }

        func ping(reply: @escaping (Bool) -> Void) {
            guard let owner else { return }
            let (behavior, unavailable) = owner.sync { ($0.behavior, ProcessInfo.processInfo.systemUptime < $0.unavailableUntil) }
            if unavailable { return }
            switch behavior {
            case .sandboxRefusal: reply(false)
            case .startupSilent: break
            default: reply(true)
            }
        }

        func highlight(_ code: String, language: String, slot: Int32, reply: @escaping (Int32) -> Void) {
            guard let owner else { return }
            let behavior: Behavior = owner.sync {
                $0.calls.append((language, code))
                let current = $0.behavior
                switch current {
                case .crashOnce, .dropOnce, .timeoutOnce: $0.behavior = .success
                case let .crashSequence(delays):
                    $0.behavior = delays.count > 1 ? .crashSequence(Array(delays.dropFirst())) : .success
                    $0.unavailableUntil = ProcessInfo.processInfo.systemUptime + (delays.first ?? 0)
                default: break
                }
                return current
            }
            switch behavior {
            case .success: reply(0)
            case .malformed: reply(Int32.max)
            case .crash, .crashOnce, .crashSequence:
                if let board { CodeHighlightLimits.marker(board, slot: slot)?.value = CodeHighlightLimits.boardSlotCulprit }
                owner.sync { $0.culprit = true }; connection?.invalidate()
            case .dropOnce: connection?.invalidate()
            case .silent, .timeoutOnce: if let board { CodeHighlightLimits.marker(board, slot: slot)?.value = 1 }
            case let .delayed(delay): DispatchQueue.global().asyncAfter(deadline: .now() + delay) { reply(0) }
            case .sandboxRefusal, .startupSilent: reply(-1)
            }
        }
    }

    final class Connection: NSXPCConnection {
        var session: Session!
        override init() { super.init() }
        convenience init(owner: ScriptedHighlightService) { self.init(); session = Session(owner: owner, connection: self) }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { session! }
    }

    let lock = NSLock()
    var behavior: Behavior
    private var unavailableUntil: TimeInterval = 0
    private var culprit = false
    private var connections: [NSXPCConnection] = [], connectionTimes: [TimeInterval] = [], calls: [(String, String)] = []

    init(_ behavior: Behavior) { self.behavior = behavior }
    func sync<T>(_ body: (ScriptedHighlightService) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(self) }
    var callCount: Int { sync { $0.calls.count } }
    var connectionStarts: [TimeInterval] { sync { $0.connectionTimes } }
    var requestCodes: [String] { sync { $0.calls.map { $0.1 } } }
    var hasCulprit: Bool { sync { $0.culprit } }
    func setBehavior(_ behavior: Behavior) { sync { $0.behavior = behavior } }
    func close() { sync { let a = $0.connections; $0.connections.removeAll(); return a }.forEach { $0.invalidate() } }
    func connection() -> NSXPCConnection {
        let c = Connection(owner: self)
        sync { $0.culprit = false; $0.connections.append(c); $0.connectionTimes.append(ProcessInfo.processInfo.systemUptime) }
        return c
    }
}

final class CodeHighlightClientTests: XCTestCase {
    private func fixture(_ behavior: ScriptedHighlightService.Behavior, poisonFile: URL? = nil, allowsMissingBoard: Bool = false, _ body: (CodeHighlightClient, ScriptedHighlightService) -> Void) throws {
        #if !DEBUG
        try XCTSkipIf(!allowsMissingBoard && CodeHighlightLimits.makeBoard() == nil, "IOSurface unavailable")
        #endif
        let service = ScriptedHighlightService(behavior)
        let client = CodeHighlightClient(poisonFile: poisonFile) { service.connection() }
        #if DEBUG
        client.requiresBoard = false
        client.testCulpritMarker = { service.hasCulprit }
        #endif
        client.responseTimeout = 0.1; client.startupTimeout = 0.5; client.backoffBase = 0.001; client.relaunchPatience = 0.2
        defer { service.close() }
        body(client, service)
    }

    private func highlight(_ client: CodeHighlightClient, code: String = "let value = 1", language: String = "swift", expectsValue: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let done = expectation(description: "highlight")
        client.highlight(code: code, language: language) { XCTAssertEqual($0 != nil, expectsValue, file: file, line: line); done.fulfill() }
        wait(for: [done], timeout: 3)
        XCTAssertEqual(client.admittedRequestCount, 0, file: file, line: line)
    }

    private func settle(_ interval: TimeInterval) {
        let done = expectation(description: "settled")
        DispatchQueue.global().asyncAfter(deadline: .now() + interval) { done.fulfill() }
        wait(for: [done], timeout: interval + 1)
    }

    private func captureLog(_ client: CodeHighlightClient) -> () -> [String] {
        let lock = NSLock()
        var lines: [String] = []
        client.lifecycleLog = { line in lock.lock(); lines.append(line); lock.unlock() }
        return { lock.lock(); defer { lock.unlock() }; return lines }
    }

    func testIdleCloseStartupFailuresAndMainThreadSubmission() throws {
        try fixture(.success) { client, service in
            client.idleTimeout = 0.2
            let lines = captureLog(client)
            highlight(client, expectsValue: true); XCTAssertTrue(client.isConnected)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1)); XCTAssertTrue(client.isConnected)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3)); XCTAssertFalse(client.isConnected)
            XCTAssertTrue(lines().contains { $0.contains("idle close") })
            XCTAssertFalse(lines().contains { $0.contains("lost") })
            highlight(client, code: "let other = 2", expectsValue: true)
            XCTAssertEqual(service.connectionStarts.count, 2)
        }
        try fixture(.sandboxRefusal) { client, service in
            let lines = captureLog(client)
            highlight(client, expectsValue: false)
            XCTAssertTrue(lines().contains { $0.contains("lost generation=") && $0.contains("phase=starting") && $0.contains("reason=sandbox refusal") })
            XCTAssertEqual(service.connectionStarts.count, 1); XCTAssertEqual(service.callCount, 0)
        }
        try fixture(.startupSilent) { client, service in
            client.startupTimeout = 0.02
            highlight(client, expectsValue: false)
            XCTAssertGreaterThan(service.connectionStarts.count, 3); XCTAssertEqual(service.callCount, 0)
        }
        try fixture(.delayed(0.05)) { client, _ in
            XCTAssertTrue(Thread.isMainThread)
            let done = expectation(description: "bg"), start = DispatchTime.now().uptimeNanoseconds
            client.highlight(code: "let value = 1", language: "swift") { XCTAssertFalse(Thread.isMainThread); XCTAssertNotNil($0); done.fulfill() }
            XCTAssertLessThan(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000, 20)
            wait(for: [done], timeout: 3)
        }
    }

    func testCachingCoalescingAdmissionEvictionExpiryAndBypass() throws {
        try fixture(.success) { client, service in
            highlight(client, expectsValue: true); highlight(client, expectsValue: true); XCTAssertEqual(service.callCount, 1)
            highlight(client, code: "let value = 2", expectsValue: true); highlight(client, language: "python", expectsValue: true)
            XCTAssertEqual(service.callCount, 3)
            for i in 0 ..< 130 { highlight(client, code: "let k = \(i)", expectsValue: true) }
            XCTAssertEqual(service.callCount, 133)
            highlight(client, code: "let k = 129", expectsValue: true); highlight(client, code: "let k = 0", expectsValue: true)
            XCTAssertEqual(service.callCount, 133)
        }
        try fixture(.delayed(0.1)) { client, service in
            client.responseTimeout = 1
            let done = expectation(description: "coalesce"); done.expectedFulfillmentCount = 200
            let lock = NSLock(); var successes = 0
            for _ in 0 ..< 200 {
                client.highlight(code: "let value = 1", language: "swift") { lock.lock(); if $0 != nil { successes += 1 }; lock.unlock(); done.fulfill() }
            }
            wait(for: [done], timeout: 3)
            XCTAssertEqual(successes, CodeHighlightLimits.maximumQueued); XCTAssertEqual(service.callCount, 1); XCTAssertEqual(client.admittedRequestCount, 0)
        }
        try fixture(.success) { client, service in
            client.cacheLimitBytes = 3 * 192
            for i in 0 ..< 3 { highlight(client, code: "let value = \(i)", expectsValue: true) }
            highlight(client, code: "let value = 0", expectsValue: true); highlight(client, code: "let value = 3", expectsValue: true)
            XCTAssertEqual(service.callCount, 4)
            XCTAssertNotNil(client.cachedSpans(code: "let value = 0", language: "swift"))
            XCTAssertNil(client.cachedSpans(code: "let value = 1", language: "swift"))
            highlight(client, code: "let value = 1", expectsValue: true); XCTAssertEqual(service.callCount, 5)
        }
        try fixture(.success) { client, service in
            client.cacheLifetime = 0.25
            for i in 0 ..< 2 {
                highlight(client, code: "let value = \(i)", expectsValue: true); XCTAssertGreaterThan(client.cachedByteCount, 0)
                let deadline = Date(timeIntervalSinceNow: 2)
                while client.cachedByteCount > 0 && Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
                XCTAssertEqual(client.cachedByteCount, 0)
            }
            XCTAssertEqual(service.callCount, 2)
        }
        try fixture(.success) { client, service in
            highlight(client, code: "let cached = 1", expectsValue: true)
            service.setBehavior(.delayed(0.05))
            let queued = expectation(description: "queued"); queued.expectedFulfillmentCount = CodeHighlightLimits.maximumQueued
            for i in 0 ..< CodeHighlightLimits.maximumQueued { client.highlight(code: "let slow = \(i)", language: "swift") { _ in queued.fulfill() } }
            let cachedDone = expectation(description: "bypass"); var cachedResult: [CodeHighlightSpan]?
            client.highlight(code: "let cached = 1", language: "swift") { cachedResult = $0; cachedDone.fulfill() }
            wait(for: [cachedDone], timeout: 2); XCTAssertNotNil(cachedResult)
            service.setBehavior(.success); wait(for: [queued], timeout: 5)
        }
    }

    func testTransientErrorsRetriesLateRepliesAndInputValidation() throws {
        try fixture(.malformed) { client, service in
            highlight(client, expectsValue: false); highlight(client, expectsValue: false)
            XCTAssertEqual(service.callCount, 1); XCTAssertNil(client.cachedSpans(code: "let value = 1", language: "swift"))
            for i in 2 ..< 5 { highlight(client, code: "let value = \(i)", expectsValue: false) }
            service.setBehavior(.success); settle(0.3)
            highlight(client, expectsValue: true); highlight(client, code: "let good = 1", expectsValue: true)
            XCTAssertEqual(service.callCount, 6)
        }
        try fixture(.silent) { client, service in
            highlight(client, expectsValue: false); highlight(client, expectsValue: false)
            XCTAssertGreaterThan(service.callCount, 1)
            service.setBehavior(.success); settle(0.3); highlight(client, expectsValue: true)
        }
        for b in [ScriptedHighlightService.Behavior.dropOnce, .timeoutOnce] {
            try fixture(b) { client, service in highlight(client, expectsValue: true); XCTAssertEqual(service.callCount, 2) }
        }
        try fixture(.delayed(0.25)) { client, service in
            let done = expectation(description: "deadline"); done.assertForOverFulfill = true
            client.highlight(code: "let value = 1", language: "swift") { XCTAssertNil($0); done.fulfill() }
            wait(for: [done], timeout: 3); settle(0.3)
            XCTAssertNil(client.cachedSpans(code: "let value = 1", language: "swift"))
            service.setBehavior(.success); highlight(client, expectsValue: true)
        }
        try fixture(.success, allowsMissingBoard: true) { client, service in
            highlight(client, code: String(repeating: "x", count: 65537), expectsValue: false)
            highlight(client, language: "../../swift", expectsValue: false)
            XCTAssertEqual(service.callCount, 0)
        }
        try fixture(.success, allowsMissingBoard: true) { client, service in
            #if DEBUG
            client.requiresBoard = true
            #endif
            client.makeBoard = { nil }
            highlight(client, expectsValue: false); XCTAssertEqual(service.callCount, 0)
        }
    }

    func testMarkedCrashesCooldownPoisonPersistenceAndRelaunchPatience() throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CODE_HIGHLIGHT_TEST_SCRATCH"] ?? NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("poison.bin")
        try fixture(.crash, poisonFile: file) { client, service in
            highlight(client, expectsValue: false); highlight(client, expectsValue: false); XCTAssertEqual(service.callCount, 1)
        }
        try fixture(.success, poisonFile: file) { client, service in highlight(client, expectsValue: false); XCTAssertEqual(service.callCount, 0) }
        try fixture(.crash) { client, service in
            for i in 0 ..< 4 { highlight(client, code: "let culprit = \(i)", expectsValue: false) }
            XCTAssertEqual(service.callCount, 3)
            service.setBehavior(.success); highlight(client, code: "value = 1", language: "python", expectsValue: true)
            XCTAssertEqual(service.callCount, 4)
        }
        try fixture(.crashOnce) { client, service in
            client.backoffBase = 0.05
            let failed = expectation(description: "culprit"), succeeded = expectation(description: "queued")
            failed.assertForOverFulfill = true; succeeded.assertForOverFulfill = true
            client.highlight(code: "let culprit = 1", language: "swift") { XCTAssertNil($0); failed.fulfill() }
            client.highlight(code: "let queued = 2", language: "swift") { XCTAssertNotNil($0); succeeded.fulfill() }
            wait(for: [failed, succeeded], timeout: 3)
            XCTAssertEqual(service.requestCodes, ["let culprit = 1", "let queued = 2"])
            let starts = service.connectionStarts
            XCTAssertEqual(starts.count, 2)
            if starts.count == 2 { XCTAssertGreaterThanOrEqual(starts[1] - starts[0], 0.045) }
            XCTAssertEqual(client.admittedRequestCount, 0)
            highlight(client, code: "let culprit = 1", expectsValue: false); XCTAssertEqual(service.callCount, 2)
        }
        try fixture(.crashSequence([0.08, 0.08])) { client, service in
            client.startupTimeout = 0.02; client.backoffBase = 0.005; client.relaunchPatience = 0.18
            let failed = expectation(description: "culprits"); failed.expectedFulfillmentCount = 2
            let done = expectation(description: "unsent")
            for i in 0 ..< 2 { client.highlight(code: "let culprit = \(i)", language: "swift") { XCTAssertNil($0); failed.fulfill() } }
            client.highlight(code: "let good = 1", language: "swift") { XCTAssertNotNil($0); done.fulfill() }
            wait(for: [failed, done], timeout: 2)
            XCTAssertEqual(service.requestCodes, ["let culprit = 0", "let culprit = 1", "let good = 1"])
            XCTAssertGreaterThan(service.connectionStarts.count, 3)
            XCTAssertEqual(client.admittedRequestCount, 0)
        }
    }

    func testCacheKeyMatchesExpectedSHA256Hex() {
        for (code, lang, expected) in [
            ("let x = 1", "swift", "c5dd0823c73fafdf96cdaf8444bd4090f4682df3759dfb494d967eca7c78dad9"),
            ("", "", "6e340b9cffb37a989ca544e6bb780a2c78901d3fb33738768511a30617afa01d"),
            ("print(\"héllo 🚀\")", "python", "611c3ac3f353a26a395952343017013dac6754a002eb6025971cbc43a759e31c"),
        ] {
            XCTAssertEqual(CodeHighlightClient.key(code: code, language: lang), expected)
        }
    }
}
