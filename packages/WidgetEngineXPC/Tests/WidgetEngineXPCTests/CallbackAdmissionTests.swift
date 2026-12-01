import XCTest
import QuartzCore
import WidgetSandboxProtocol
import WidgetSandboxNova
@testable import WidgetSandbox

final class CallbackAdmissionTests: XCTestCase {
    private final class Channel: SandboxRemoteChannel {
        var sink: SandboxRemoteSink?
        var calls: [String] = []
        var answers: [(Int, SandboxRemoteOutcome)] = []
        var closed = false
        func attach(_ sink: SandboxRemoteSink) { self.sink = sink }
        func prewarm(features: Set<String>) { calls.append("prewarm") }
        func start(html: String, config: SandboxConfig) { calls.append("start") }
        func event(_ json: String) { calls.append("event") }
        func activationEvent(_ json: String, gesture: Int) { calls.append("activation:\(gesture)") }
        func frame(_ time: Double) { calls.append("frame") }
        func viewport(innerWidth: Double, innerHeight: Double, dpr: Double) { calls.append("viewport") }
        func resize(_ entriesJson: String) { calls.append("resize") }
        func theme(_ theme: String, params: [String: String]) { calls.append("theme") }
        func contentSafeArea(_ area: WidgetContentSafeArea) { calls.append("safeArea") }
        func setData(_ data: WidgetData) { calls.append("data") }
        func setVisible(_ visible: Bool) { calls.append("visible:\(visible)") }
        func pressBegan() { calls.append("press") }
        func pressEnded() { calls.append("release") }
        func stop(reason: String) { calls.append("stop:\(reason)") }
        func answer(request id: Int, outcome: SandboxRemoteOutcome) { answers.append((id, outcome)) }
        func morph(html: String, completion: @escaping (Bool) -> Void) { completion(true) }
        func evaluateTrusted(_ code: String, completion: @escaping (String?) -> Void) { completion("{\"ok\":true}") }
        func collectGarbage() {}
        func close() { closed = true }
    }


    private final class Probe: SandboxEngineDelegate {
        var logs = 0
        var deaths = 0
        func engine(_ engine: SandboxEngine, ops json: String) {}
        func engine(_ engine: SandboxEngine, query json: String) -> (json: String, binary: Data?) { ("{}", nil) }
        func engine(_ engine: SandboxEngine, listen json: String) {}
        func engine(_ engine: SandboxEngine, preventDefault json: String) {}
        func engineRequestsFrame(_ engine: SandboxEngine) {}
        func engine(_ engine: SandboxEngine, log level: String, text: String) { logs += 1 }
        func engine(_ engine: SandboxEngine, diag kind: String, detail: String) {}
        func engine(_ engine: SandboxEngine, bridge method: String, argsJson: String) {}
        func engineLoaded(_ engine: SandboxEngine) {}
        func engine(_ engine: SandboxEngine, stats: SandboxStats) {}
        func engine(_ engine: SandboxEngine, died reason: String) { deaths += 1 }
    }

    func testEveryAsynchronousCallbackUsesTheSharedAdmissionBeforeDispatch() {
        let callbacks: [(String, (SandboxRemoteSink) -> Void)] = [
            ("taskStarted", { $0.remoteTaskStarted() }),
            ("taskCompleted", { $0.remoteTaskCompleted() }),
            ("ops", { $0.remoteOps("[]", canvas: [:]) }),
            ("binary", { $0.remoteBinaryOps(BinaryOpsPayload(words: [], strings: []), canvas: [:]) }),
            ("listen", { $0.remoteListen("[]") }),
            ("preventDefault", { $0.remotePreventDefault("[]") }),
            ("anim", { $0.remoteAnim("[]") }),
            ("frame", { $0.remoteRequestsFrame() }),
            ("log", { $0.remoteLog(level: "log", text: "x") }),
            ("diag", { $0.remoteDiag(kind: "test", detail: "x") }),
            ("bridge", { $0.remoteBridge(method: "rejected", argsJson: "[]") }),
            ("copy", { $0.remoteCopyText("x") }),
            ("request", { $0.remoteRequest(id: 1, data: "x", wallet: false) }),
            ("wallet", { $0.remoteWallet(id: 1, payload: Data()) }),
            ("storage", { $0.remoteStorage("[]") }),
            ("anchor", { $0.remoteResizeAnchor("invalid") }),
            ("publicData", { $0.remoteWatchesPublicData(true) }),
            ("loaded", { $0.remoteLoaded() }),
            ("stats", { $0.remoteStats(SandboxStats()) }),
            ("died", { $0.remoteDied("test death") }),
            ("disconnect", { $0.remoteDisconnected() })
        ]
        for (name, callback) in callbacks {
            let channel = Channel()
            let engine = SandboxEngine(remote: channel, features: [])
            let probe = Probe()
            engine.delegate = probe
            _ = engine.queue.sync { true }
            let entered = DispatchSemaphore(value: 0)
            let unblock = DispatchSemaphore(value: 0)
            engine.queue.async { entered.signal(); unblock.wait() }
            entered.wait()
            let before = RemoteCallbackBudget.usage
            for _ in 0 ..< 10000 { callback(channel.sink!) }
            let during = RemoteCallbackBudget.usage
            XCTAssertGreaterThan(during.count, before.count, name)
            XCTAssertLessThanOrEqual(during.count - before.count, 1024, name)
            XCTAssertLessThanOrEqual(during.bytes - before.bytes, 64 << 20, name)
            unblock.signal()
            _ = engine.queue.sync { true }
            XCTAssertEqual(probe.deaths, 1, name)
            XCTAssertTrue(channel.closed, name)
        }
    }

    private final class RendererProbe: Renderer {
        let view = PlatformView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
        var onMessage: ((String) -> Void)?
        var onDiag: ((String, String) -> Void)?
        var ready = true
        var renderAcknowledgements = 0
        func load() { if ready { onMessage?("{\"type\":\"ready\"}") } }
        func send(_ json: String) {
            if json.contains("\"qid\":-1") { renderAcknowledgements += 1 }
        }
        func setTheme(_ theme: String) {}
        func evaluate(_ script: String, completion: @escaping (String?) -> Void) { completion(nil) }
        func destroy() {}
    }

    func testDrainingLoadedCallbacksKeepOneUnansweredRenderAcknowledgement() throws {
        QuickJSBackend.useNovaEverywhere()
        let channel = Channel()
        SandboxEngine.remoteChannelFactory = { _, _ in channel }
        defer { SandboxEngine.remoteChannelFactory = nil }
        let renderer = RendererProbe()
        let host = try WidgetHost(html: "<p>x</p>", rendererFactory: { _, _, _ in renderer })
        defer { host.destroy() }
        let engine = try XCTUnwrap(Mirror(reflecting: host).children.first { $0.label == "engine" }?.value as? SandboxEngine)
        _ = engine.queue.sync { true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        let before = RemoteCallbackBudget.usage
        channel.sink?.remoteLoaded()
        _ = engine.queue.sync { true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        let loadedMs = host.diagnostics.loadedMs
        for _ in 0 ..< 64 {
            for _ in 0 ..< 64 { channel.sink?.remoteLoaded() }
            _ = engine.queue.sync { true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            XCTAssertEqual(RemoteCallbackBudget.usage.count, before.count)
        }
        XCTAssertFalse(channel.closed)
        XCTAssertTrue(host.diagnostics.loaded)
        XCTAssertEqual(host.diagnostics.loadedMs, loadedMs)
        XCTAssertEqual(renderer.renderAcknowledgements, 1)
        let outstanding = try XCTUnwrap(Mirror(reflecting: host).children.first { $0.label == "renderAcksInFlight" }?.value as? [Int])
        XCTAssertEqual(outstanding.count, 1)
    }

    func testCoalescedLoadStillAcknowledgesContentArrivingAfterTheFirstQuery() throws {
        QuickJSBackend.useNovaEverywhere()
        for operationsBeforeAnswer in [false, true] {
            let channel = Channel()
            SandboxEngine.remoteChannelFactory = { _, _ in channel }
            defer { SandboxEngine.remoteChannelFactory = nil }
            let renderer = RendererProbe()
            let host = try WidgetHost(html: "<p>x</p>", rendererFactory: { _, _, _ in renderer })
            defer { host.destroy() }
            let engine = try XCTUnwrap(Mirror(reflecting: host).children.first { $0.label == "engine" }?.value as? SandboxEngine)
            let drain = {
                _ = engine.queue.sync { true }
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            drain()
            renderer.onMessage?("{\"type\":\"size\",\"height\":100}")
            channel.sink?.remoteLoaded()
            drain()
            XCTAssertEqual(renderer.renderAcknowledgements, 1)
            let sendOps = {
                channel.sink?.remoteOps(#"[{"op":"el","id":2,"tag":"html","attrs":{},"adopt":"html"},{"op":"el","id":3,"tag":"body","attrs":{},"adopt":"body"},{"op":"el","id":4,"tag":"div","attrs":{}},{"op":"ins","parent":3,"id":4,"before":null}]"#, canvas: [:])
                drain()
                XCTAssertNil(host.diagnostics.dead)
                XCTAssertEqual(Mirror(reflecting: host).children.first { $0.label == "opsSent" }?.value as? Int, 1, String(describing: host.diagnostics.diags))
            }
            if operationsBeforeAnswer { sendOps() }
            renderer.onMessage?("{\"type\":\"result\",\"qid\":-1,\"result\":{}}")
            drain()
            if !operationsBeforeAnswer { sendOps() }
            XCTAssertEqual(renderer.renderAcknowledgements, 2)
            XCTAssertNil(host.diagnostics.firstContentMs)
            renderer.onMessage?("{\"type\":\"result\",\"qid\":-1,\"result\":{}}")
            drain()
            XCTAssertNotNil(host.diagnostics.firstContentMs)
            channel.sink?.remoteLoaded()
            drain()
            XCTAssertEqual(renderer.renderAcknowledgements, 2)
            XCTAssertTrue(host.diagnostics.rendered)
        }
    }

    func testDrainingHostBoundsOversizedGraphemeLogsAndDiagnosticsByBytes() throws {
        QuickJSBackend.useNovaEverywhere()
        let channel = Channel()
        SandboxEngine.remoteChannelFactory = { _, _ in channel }
        defer { SandboxEngine.remoteChannelFactory = nil }
        let host = try WidgetHost(html: "<p>x</p>", rendererFactory: { _, _, _ in RendererProbe() })
        defer { host.destroy() }
        let engine = try XCTUnwrap(Mirror(reflecting: host).children.first { $0.label == "engine" }?.value as? SandboxEngine)
        _ = engine.queue.sync { true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        let before = RemoteCallbackBudget.usage
        for index in 0 ..< 8 {
            autoreleasepool {
                let cluster = "\(index)" + String(repeating: "\u{301}", count: 1 << 20)
                channel.sink?.remoteLog(level: "log", text: cluster)
                channel.sink?.remoteDiag(kind: cluster, detail: cluster)
                _ = engine.queue.sync { true }
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            XCTAssertEqual(RemoteCallbackBudget.usage.count, before.count)
        }
        let state = host.diagnostics
        XCTAssertFalse(channel.closed)
        XCTAssertEqual(state.logs.count, 8)
        XCTAssertTrue(state.logs.allSatisfy { $0.text.utf8.count <= 4000 })
        XCTAssertTrue(state.diags.keys.allSatisfy { $0.utf8.count <= 64 })
        XCTAssertTrue(state.diags.values.flatMap(\.details).allSatisfy { $0.utf8.count <= 4000 })
        XCTAssertLessThanOrEqual(state.logs.reduce(0) { $0 + $1.text.utf8.count }, 32000)
    }

    func testHostRetainedLogAndDiagnosticBytesHaveAggregateCaps() throws {
        QuickJSBackend.useNovaEverywhere()
        let channel = Channel()
        SandboxEngine.remoteChannelFactory = { _, _ in channel }
        defer { SandboxEngine.remoteChannelFactory = nil }
        let host = try WidgetHost(html: "<p>x</p>", rendererFactory: { _, _, _ in RendererProbe() })
        defer { host.destroy() }
        let engine = try XCTUnwrap(Mirror(reflecting: host).children.first { $0.label == "engine" }?.value as? SandboxEngine)
        let payload = String(repeating: "x", count: 3990)
        for index in 0 ..< 5000 {
            host.engine(engine, log: "log", text: payload + String(index))
        }
        for index in 0 ..< 300 {
            host.engine(engine, diag: "kind-\(index % 6)", detail: payload + String(index))
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
            if index % 90 == 89 { RunLoop.main.run(until: Date().addingTimeInterval(1.01)) }
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        let state = host.diagnostics
        XCTAssertGreaterThan(state.logs.count, 1000)
        XCTAssertLessThanOrEqual(state.logs.reduce(0) { $0 + $1.level.utf8.count + $1.text.utf8.count }, 4 << 20)
        XCTAssertEqual(state.diags.values.reduce(0) { $0 + $1.count }, 300)
        XCTAssertLessThanOrEqual(state.diags.reduce(0) { $0 + $1.key.utf8.count + $1.value.details.reduce(0) { $0 + $1.utf8.count } }, 1 << 20)
    }

    func testByteTruncationPreservesUnicodeAndBoundsUncaughtErrors() throws {
        QuickJSBackend.useNovaEverywhere()
        let channel = Channel()
        SandboxEngine.remoteChannelFactory = { _, _ in channel }
        defer { SandboxEngine.remoteChannelFactory = nil }
        let host = try WidgetHost(html: "<p>x</p>", rendererFactory: { _, _, _ in RendererProbe() })
        defer { host.destroy() }
        let engine = try XCTUnwrap(Mirror(reflecting: host).children.first { $0.label == "engine" }?.value as? SandboxEngine)
        let ordinary = "hello 👩🏽‍💻 العربية e\u{301}"
        channel.sink?.remoteLog(level: "info", text: ordinary)
        for width in 1 ... 4 {
            channel.sink?.remoteLog(level: "warn", text: String(repeating: "x", count: 4000 - width) + "😀tail")
        }
        channel.sink?.remoteLog(level: "error", text: "Uncaught x" + String(repeating: "\u{301}", count: 10000))
        _ = engine.queue.sync { true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let state = host.diagnostics
        XCTAssertEqual(state.logs.first?.text, ordinary)
        XCTAssertEqual(state.logs.first?.level, "info")
        for width in 1 ... 4 {
            XCTAssertEqual(state.logs[width].text, String(repeating: "x", count: 4000 - width) + (width == 4 ? "😀" : ""))
        }
        XCTAssertTrue(state.lastError?.hasPrefix("Uncaught ") == true)
        XCTAssertLessThanOrEqual(try XCTUnwrap(state.lastError).utf8.count, 4000)
    }

    func testCallbacksStayAdmittedWhileHostValidationAndDeliveryAreStalled() throws {
        QuickJSBackend.useNovaEverywhere()
        let callbacks: [(SandboxRemoteSink) -> Void] = [
            { $0.remoteListen("[]") },
            { $0.remotePreventDefault("[]") },
            { $0.remoteAnim("[]") },
            { $0.remoteLog(level: "log", text: "queued") },
            { $0.remoteDiag(kind: "test", detail: "queued") },
            { $0.remoteRequestsFrame() },
            { $0.remoteStats(SandboxStats()) }
        ]
        for callback in callbacks {
            let channel = Channel()
            SandboxEngine.remoteChannelFactory = { _, _ in channel }
            defer { SandboxEngine.remoteChannelFactory = nil }
            let host = try WidgetHost(html: "<p>x</p>", rendererFactory: { _, _, _ in RendererProbe() })
            let engine = try XCTUnwrap(Mirror(reflecting: host).children.first { $0.label == "engine" }?.value as? SandboxEngine)
            _ = engine.queue.sync { true }
            let before = RemoteCallbackBudget.usage
            for _ in 0 ..< 1100 {
                callback(channel.sink!)
                _ = engine.queue.sync { true }
            }
            let during = RemoteCallbackBudget.usage
            XCTAssertGreaterThan(during.count, before.count)
            XCTAssertLessThanOrEqual(during.count - before.count, 1024)
            XCTAssertTrue(channel.closed)
            let deadline = Date().addingTimeInterval(3)
            while RemoteCallbackBudget.usage.count > before.count, Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.001))
            }
            host.destroy()
            XCTAssertEqual(RemoteCallbackBudget.usage.count, before.count)
        }
    }

    func testCallbacksStayAdmittedUntilTheRendererIsReady() throws {
        QuickJSBackend.useNovaEverywhere()
        let channel = Channel()
        SandboxEngine.remoteChannelFactory = { _, _ in channel }
        defer { SandboxEngine.remoteChannelFactory = nil }
        let renderer = RendererProbe()
        renderer.ready = false
        let host = try WidgetHost(html: "<p>x</p>", rendererFactory: { _, _, _ in renderer })
        let engine = try XCTUnwrap(Mirror(reflecting: host).children.first { $0.label == "engine" }?.value as? SandboxEngine)
        _ = engine.queue.sync { true }
        let before = RemoteCallbackBudget.usage
        for _ in 0 ..< 16 { channel.sink?.remoteListen("[]") }
        _ = engine.queue.sync { true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(RemoteCallbackBudget.usage.count - before.count, 16)
        renderer.onMessage?("{\"type\":\"ready\"}")
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        host.destroy()
        XCTAssertEqual(RemoteCallbackBudget.usage.count, before.count)
    }

    func testNativeWatchdogCoversTimerCallbacksAndNotTheirWaitingTime() {
        let expired = expectation(description: "timer native operation expired")
        let watchdog = WidgetNativeWatchdog(timeout: 0.03) { expired.fulfill() }
        let thread = JSThread(name: "watchdog.timer.test")
        thread.operationWatchdog = { watchdog.begin() }
        let entered = expectation(description: "timer entered")
        let unblock = DispatchSemaphore(value: 0)
        let timer = thread.after(0.15) { entered.fulfill(); unblock.wait() }
        wait(for: [entered, expired], timeout: 1)
        unblock.signal()
        _ = thread.sync { true }
        timer.cancel()
        thread.stop()
    }

    func testRateIsBoundedEvenWhenCallbacksAreImmediatelyReleased() {
        Thread.sleep(forTimeInterval: 1.1)
        let budget = RemoteCallbackBudget()
        let now = CACurrentMediaTime()
        for _ in 0 ..< RemoteCallbackBudget.maximumRate {
            XCTAssertTrue(budget.take(256, now: now).allowed)
            budget.give(256)
        }
        XCTAssertTrue(budget.take(256, now: now).firstFailure)
        XCTAssertFalse(budget.take(256, now: now + 2).allowed)
    }

    func testOversizedRejectedQueriesStillConsumeTheSharedBudget() {
        let channel = Channel()
        let engine = SandboxEngine(remote: channel, features: [])
        let probe = Probe()
        engine.delegate = probe
        let value = String(repeating: "x", count: (1 << 20) + 1)
        for _ in 0 ..< 10000 { _ = channel.sink?.remoteQuery(value) }
        _ = engine.queue.sync { true }
        XCTAssertEqual(probe.deaths, 1)
    }

    func testNativeWatchdogRunsWhenAnEngineThreadCannotProgress() {
        let expired = expectation(description: "native operation expired")
        let watchdog = WidgetNativeWatchdog(timeout: 0.02) { expired.fulfill() }
        let thread = JSThread(name: "watchdog.test")
        thread.operationWatchdog = { watchdog.begin() }
        let unblock = DispatchSemaphore(value: 0)
        thread.async { unblock.wait() }
        wait(for: [expired], timeout: 2)
        unblock.signal()
        _ = thread.sync { true }
        thread.stop()
    }

    func testFloodBeforeDispatchHasBoundedRetainedCallbacksAndOneDeath() {
        let channel = Channel()
        let engine = SandboxEngine(remote: channel, features: [])
        let probe = Probe()
        engine.delegate = probe
        _ = engine.queue.sync { true }
        let entered = DispatchSemaphore(value: 0)
        let unblock = DispatchSemaphore(value: 0)
        engine.queue.async { entered.signal(); unblock.wait() }
        entered.wait()
        for _ in 0 ..< 10000 { channel.sink?.remoteLog(level: "log", text: "flood") }
        unblock.signal()
        _ = engine.queue.sync { true }
        XCTAssertLessThanOrEqual(probe.logs, 1024)
        XCTAssertEqual(probe.deaths, 1)
        XCTAssertTrue(channel.closed)
    }
}
