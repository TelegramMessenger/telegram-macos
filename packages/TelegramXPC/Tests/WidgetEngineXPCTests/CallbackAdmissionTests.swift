import Foundation
import XCTest
import WidgetSandboxProtocol
import WidgetSandboxNova
@testable import WidgetSandbox

final class CallbackAdmissionTests: XCTestCase {
    private final class Channel: SandboxRemoteChannel {
        var sink: SandboxRemoteSink?, closed = false
        func attach(_ sink: SandboxRemoteSink) { self.sink = sink }
        func prewarm(features: Set<String>) {}; func start(html: String, config: SandboxConfig) {}; func event(_ json: String) {}
        func activationEvent(_ json: String, gesture: Int) {}; func frame(_ time: Double) {}; func viewport(innerWidth: Double, innerHeight: Double, dpr: Double) {}
        func resize(_ entriesJson: String) {}; func theme(_ theme: String, params: [String: String]) {}; func contentSafeArea(_ area: WidgetContentSafeArea) {}
        func setData(_ data: WidgetData) {}; func setVisible(_ visible: Bool) {}; func pressBegan() {}; func pressEnded() {}
        func stop(reason: String) {}; func answer(request id: Int, outcome: SandboxRemoteOutcome) {}; func collectGarbage() {}
        func morph(html: String, completion: @escaping (Bool) -> Void) { completion(true) }
        func evaluateTrusted(_ code: String, completion: @escaping (String?) -> Void) { completion("{\"ok\":true}") }
        func close() { closed = true }
    }

    private final class Probe: SandboxEngineDelegate {
        var logs = 0, deaths = 0
        func engine(_ engine: SandboxEngine, ops json: String) {}; func engine(_ engine: SandboxEngine, listen json: String) {}
        func engine(_ engine: SandboxEngine, query json: String) -> (json: String, binary: Data?) { ("{}", nil) }
        func engine(_ engine: SandboxEngine, preventDefault json: String) {}; func engineRequestsFrame(_ engine: SandboxEngine) {}
        func engine(_ engine: SandboxEngine, log level: String, text: String) { logs += 1 }
        func engine(_ engine: SandboxEngine, diag kind: String, detail: String) {}; func engine(_ engine: SandboxEngine, bridge method: String, argsJson: String) {}
        func engineLoaded(_ engine: SandboxEngine) {}; func engine(_ engine: SandboxEngine, stats: SandboxStats) {}
        func engine(_ engine: SandboxEngine, died reason: String) { deaths += 1 }
    }

    private func makeHost(ready: Bool = true) throws -> (WidgetHost, Channel, TestRendererProbe, SandboxEngine) {
        QuickJSBackend.useNovaEverywhere()
        let channel = Channel(), renderer = TestRendererProbe()
        renderer.ready = ready; renderer.answerQueries = false
        SandboxEngine.remoteChannelFactory = { _, _ in channel }
        defer { SandboxEngine.remoteChannelFactory = nil }
        let host = try WidgetHost(html: "<p>x</p>", rendererFactory: { _, _, _ in renderer })
        let engine = try XCTUnwrap(Mirror(reflecting: host).children.first { $0.label == "engine" }?.value as? SandboxEngine)
        return (host, channel, renderer, engine)
    }

    private func drain(_ engine: SandboxEngine, _ interval: TimeInterval = 0.02) {
        _ = engine.queue.sync { true }; RunLoop.main.run(until: Date().addingTimeInterval(interval))
    }

    func testEveryAsynchronousCallbackUsesTheSharedAdmissionBeforeDispatch() {
        let callbacks: [(String, (SandboxRemoteSink) -> Void)] = [
            ("taskStarted", { $0.remoteTaskStarted() }), ("taskCompleted", { $0.remoteTaskCompleted() }),
            ("ops", { $0.remoteOps("[]", canvas: [:]) }), ("binary", { $0.remoteBinaryOps(BinaryOpsPayload(words: [], strings: []), canvas: [:]) }),
            ("listen", { $0.remoteListen("[]") }), ("preventDefault", { $0.remotePreventDefault("[]") }),
            ("anim", { $0.remoteAnim("[]") }), ("frame", { $0.remoteRequestsFrame() }),
            ("log", { $0.remoteLog(level: "log", text: "x") }), ("diag", { $0.remoteDiag(kind: "test", detail: "x") }),
            ("bridge", { $0.remoteBridge(method: "rejected", argsJson: "[]") }), ("copy", { $0.remoteCopyText("x") }),
            ("request", { $0.remoteRequest(id: 1, data: "x", wallet: false) }), ("wallet", { $0.remoteWallet(id: 1, payload: Data()) }),
            ("storage", { $0.remoteStorage("[]") }), ("anchor", { $0.remoteResizeAnchor("invalid") }),
            ("publicData", { $0.remoteWatchesPublicData(true) }), ("loaded", { $0.remoteLoaded() }),
            ("stats", { $0.remoteStats(SandboxStats()) }), ("died", { $0.remoteDied("test death") }),
            ("disconnect", { $0.remoteDisconnected() }),
        ]
        for (name, callback) in callbacks {
            let channel = Channel(), engine = SandboxEngine(remote: channel, features: []), probe = Probe()
            engine.delegate = probe; _ = engine.queue.sync { true }
            let entered = DispatchSemaphore(value: 0), unblock = DispatchSemaphore(value: 0)
            engine.queue.async { entered.signal(); unblock.wait() }; entered.wait()
            let before = RemoteCallbackBudget.usage
            for _ in 0 ..< 10000 { callback(channel.sink!) }
            let during = RemoteCallbackBudget.usage
            XCTAssertGreaterThan(during.count, before.count, name)
            XCTAssertLessThanOrEqual(during.count - before.count, 1024, name)
            XCTAssertLessThanOrEqual(during.bytes - before.bytes, 64 << 20, name)
            unblock.signal(); _ = engine.queue.sync { true }
            XCTAssertEqual(probe.deaths, 1, name); XCTAssertTrue(channel.closed, name)
            if name == "log" { XCTAssertLessThanOrEqual(probe.logs, 1024) }
        }
    }

    func testDrainingLoadedCallbacksAndCoalescedFirstContentAcks() throws {
        let (host, channel, renderer, engine) = try makeHost(); defer { host.destroy() }
        drain(engine); let before = RemoteCallbackBudget.usage
        channel.sink?.remoteLoaded(); drain(engine)
        let loadedMs = host.diagnostics.loadedMs
        for _ in 0 ..< 64 {
            for _ in 0 ..< 64 { channel.sink?.remoteLoaded() }
            _ = engine.queue.sync { true }
            pumpMain(1) { RemoteCallbackBudget.usage.count == before.count }
            XCTAssertEqual(RemoteCallbackBudget.usage.count, before.count)
        }
        XCTAssertFalse(channel.closed); XCTAssertTrue(host.diagnostics.loaded); XCTAssertEqual(host.diagnostics.loadedMs, loadedMs)
        XCTAssertEqual(renderer.renderAcknowledgements, 1)
        XCTAssertEqual((Mirror(reflecting: host).children.first { $0.label == "renderAcksInFlight" }?.value as? [Int])?.count, 1)

        for operationsBeforeAnswer in [false, true] {
            let (h, ch, r, eng) = try makeHost(); defer { h.destroy() }
            drain(eng); r.onMessage?("{\"type\":\"size\",\"height\":100}"); ch.sink?.remoteLoaded(); drain(eng)
            XCTAssertEqual(r.renderAcknowledgements, 1)
            let sendOps = {
                ch.sink?.remoteOps(#"[{"op":"el","id":2,"tag":"html","attrs":{},"adopt":"html"},{"op":"el","id":3,"tag":"body","attrs":{},"adopt":"body"},{"op":"el","id":4,"tag":"div","attrs":{}},{"op":"ins","parent":3,"id":4,"before":null}]"#, canvas: [:])
                self.drain(eng); XCTAssertNil(h.diagnostics.dead)
                XCTAssertEqual(Mirror(reflecting: h).children.first { $0.label == "opsSent" }?.value as? Int, 1)
            }
            if operationsBeforeAnswer { sendOps() }
            r.onMessage?("{\"type\":\"result\",\"qid\":-1,\"result\":{}}"); drain(eng)
            if !operationsBeforeAnswer { sendOps() }
            XCTAssertEqual(r.renderAcknowledgements, 2); XCTAssertNil(h.diagnostics.firstContentMs)
            r.onMessage?("{\"type\":\"result\",\"qid\":-1,\"result\":{}}"); drain(eng); XCTAssertNotNil(h.diagnostics.firstContentMs)
            ch.sink?.remoteLoaded(); drain(eng); XCTAssertEqual(r.renderAcknowledgements, 2); XCTAssertTrue(h.diagnostics.rendered)
        }
    }

    func testHostBoundsGraphemeLogsDiagnosticsAggregateCapsAndUnicodeTruncation() throws {
        let (host, channel, _, engine) = try makeHost(); defer { host.destroy() }
        drain(engine); let before = RemoteCallbackBudget.usage
        for i in 0 ..< 8 {
            autoreleasepool {
                let cluster = "\(i)" + String(repeating: "\u{301}", count: 1 << 20)
                channel.sink?.remoteLog(level: "log", text: cluster)
                channel.sink?.remoteDiag(kind: cluster, detail: cluster)
                drain(engine)
            }
            XCTAssertEqual(RemoteCallbackBudget.usage.count, before.count)
        }
        let s1 = host.diagnostics
        XCTAssertFalse(channel.closed); XCTAssertEqual(s1.logs.count, 8)
        XCTAssertTrue(s1.logs.allSatisfy { $0.text.utf8.count <= 4000 } && s1.diags.keys.allSatisfy { $0.utf8.count <= 64 })
        XCTAssertTrue(s1.diags.values.flatMap(\.details).allSatisfy { $0.utf8.count <= 4000 })
        XCTAssertLessThanOrEqual(s1.logs.reduce(0) { $0 + $1.text.utf8.count }, 32000)

        let (cappedHost, _, _, cappedEng) = try makeHost(); defer { cappedHost.destroy() }
        let payload = String(repeating: "x", count: 3990)
        for i in 0 ..< 5000 { cappedHost.engine(cappedEng, log: "log", text: payload + String(i)) }
        for i in 0 ..< 300 {
            cappedHost.engine(cappedEng, diag: "kind-\(i % 6)", detail: payload + String(i))
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
            if i % 90 == 89 { RunLoop.main.run(until: Date().addingTimeInterval(1.01)) }
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        let s2 = cappedHost.diagnostics
        XCTAssertGreaterThan(s2.logs.count, 1000)
        XCTAssertLessThanOrEqual(s2.logs.reduce(0) { $0 + $1.level.utf8.count + $1.text.utf8.count }, 4 << 20)
        XCTAssertEqual(s2.diags.values.reduce(0) { $0 + $1.count }, 300)
        XCTAssertLessThanOrEqual(s2.diags.reduce(0) { $0 + $1.key.utf8.count + $1.value.details.reduce(0) { $0 + $1.utf8.count } }, 1 << 20)

        let (truncHost, truncCh, _, truncEng) = try makeHost(); defer { truncHost.destroy() }
        let ordinary = "hello 👩🏽‍💻 العربية e\u{301}"
        truncCh.sink?.remoteLog(level: "info", text: ordinary)
        for width in 1 ... 4 { truncCh.sink?.remoteLog(level: "warn", text: String(repeating: "x", count: 4000 - width) + "😀tail") }
        truncCh.sink?.remoteLog(level: "error", text: "Uncaught x" + String(repeating: "\u{301}", count: 10000))
        drain(truncEng, 0.05)
        let s3 = truncHost.diagnostics
        XCTAssertEqual(s3.logs.first?.text, ordinary); XCTAssertEqual(s3.logs.first?.level, "info")
        for w in 1 ... 4 { XCTAssertEqual(s3.logs[w].text, String(repeating: "x", count: 4000 - w) + (w == 4 ? "😀" : "")) }
        XCTAssertTrue(s3.lastError?.hasPrefix("Uncaught ") == true)
        XCTAssertLessThanOrEqual(try XCTUnwrap(s3.lastError).utf8.count, 4000)
    }

    func testCallbacksStayAdmittedWhileStalledOrBeforeRendererReady() throws {
        let callbacks: [(SandboxRemoteSink) -> Void] = [
            { $0.remoteListen("[]") }, { $0.remotePreventDefault("[]") }, { $0.remoteAnim("[]") },
            { $0.remoteLog(level: "log", text: "queued") }, { $0.remoteDiag(kind: "test", detail: "queued") },
            { $0.remoteRequestsFrame() }, { $0.remoteStats(SandboxStats()) },
        ]
        for callback in callbacks {
            let (host, channel, _, engine) = try makeHost(); _ = engine.queue.sync { true }
            let before = RemoteCallbackBudget.usage
            for _ in 0 ..< 1100 { callback(channel.sink!); _ = engine.queue.sync { true } }
            let during = RemoteCallbackBudget.usage
            XCTAssertGreaterThan(during.count, before.count); XCTAssertLessThanOrEqual(during.count - before.count, 1024); XCTAssertTrue(channel.closed)
            pumpMain(3) { RemoteCallbackBudget.usage.count <= before.count }
            host.destroy(); XCTAssertEqual(RemoteCallbackBudget.usage.count, before.count)
        }
        let (host, channel, renderer, engine) = try makeHost(ready: false); _ = engine.queue.sync { true }
        let before = RemoteCallbackBudget.usage
        for _ in 0 ..< 16 { channel.sink?.remoteListen("[]") }
        drain(engine, 0.05); XCTAssertEqual(RemoteCallbackBudget.usage.count - before.count, 16)
        renderer.onMessage?("{\"type\":\"ready\"}"); RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        host.destroy(); XCTAssertEqual(RemoteCallbackBudget.usage.count, before.count)
    }

    func testBudgetRateOversizedQueriesAndNativeWatchdog() {
        Thread.sleep(forTimeInterval: 1.1)
        let budget = RemoteCallbackBudget(), now = ProcessInfo.processInfo.systemUptime
        for _ in 0 ..< RemoteCallbackBudget.maximumRate { XCTAssertTrue(budget.take(256, now: now).allowed); budget.give(256) }
        XCTAssertTrue(budget.take(256, now: now).firstFailure); XCTAssertFalse(budget.take(256, now: now + 2).allowed)

        let channel = Channel(), engine = SandboxEngine(remote: channel, features: []), probe = Probe()
        engine.delegate = probe
        let oversized = String(repeating: "x", count: (1 << 20) + 1)
        for _ in 0 ..< 10000 { _ = channel.sink?.remoteQuery(oversized) }
        _ = engine.queue.sync { true }; XCTAssertEqual(probe.deaths, 1)

        let exp1 = expectation(description: "thread"), wd1 = WidgetNativeWatchdog(timeout: 0.02) { exp1.fulfill() }
        let t1 = JSThread(name: "watchdog.test"); t1.operationWatchdog = { wd1.begin() }
        let u1 = DispatchSemaphore(value: 0); t1.async { u1.wait() }
        wait(for: [exp1], timeout: 2); u1.signal(); _ = t1.sync { true }; t1.stop()

        let exp2 = expectation(description: "timer"), entered = expectation(description: "entered")
        let wd2 = WidgetNativeWatchdog(timeout: 0.03) { exp2.fulfill() }, t2 = JSThread(name: "watchdog.timer.test")
        t2.operationWatchdog = { wd2.begin() }
        let u2 = DispatchSemaphore(value: 0), timer = t2.after(0.15) { entered.fulfill(); u2.wait() }
        wait(for: [entered, exp2], timeout: 1); u2.signal(); _ = t2.sync { true }; timer.cancel(); t2.stop()
    }
}
