import XCTest
import WidgetSandbox
import WidgetSandboxProtocol
@testable import WidgetEngineXPC

final class WidgetEngineTeardownTests: XCTestCase {
    private final class Sink: SandboxRemoteSink {
        private let lock = NSLock()
        private var started = 0, completed = 0, gone = false
        var tasks: (started: Int, completed: Int) { lock.lock(); defer { lock.unlock() }; return (started, completed) }
        var disconnected: Bool { lock.lock(); defer { lock.unlock() }; return gone }
        func remoteTaskStarted() { lock.lock(); started += 1; lock.unlock() }
        func remoteTaskCompleted() { lock.lock(); completed += 1; lock.unlock() }
        func remoteOps(_ json: String, canvas: [Int: WidgetCanvasBatch]) {}; func remoteBinaryOps(_ payload: BinaryOpsPayload, canvas: [Int: WidgetCanvasBatch]) {}
        func remoteQuery(_ json: String) -> (json: String, binary: Data?) { ("{}", nil) }
        func remoteListen(_ json: String) {}; func remotePreventDefault(_ json: String) {}; func remoteAnim(_ json: String) {}
        func remoteRequestsFrame() {}; func remoteLog(level: String, text: String) {}; func remoteDiag(kind: String, detail: String) {}
        func remoteBridge(method: String, argsJson: String) {}; func remoteCopyText(_ text: String) {}; func remoteRequest(id: Int, data: String, wallet: Bool) {}
        func remoteWallet(id: Int, payload: Data) {}; func remoteStorage(_ commitJson: String) {}; func remoteResizeAnchor(_ edge: String) {}
        func remoteWatchesPublicData(_ on: Bool) {}; func remoteLoaded() {}; func remoteStats(_ stats: SandboxStats) {}
        func remoteDied(_ reason: String) { lock.lock(); gone = true; lock.unlock() }
        func remoteDisconnected() { lock.lock(); gone = true; lock.unlock() }
    }

    private struct Widget { let channel: WidgetEngineXPCChannel; let sink: Sink; let index: Int }
    private let backend = QuickJSBackend.nova
    private var helper: StubWidgetEngineService!, listener: NSXPCListener!, endpoint: NSXPCListenerEndpoint!, recovery: WidgetEngineRecovery!

    override func setUp() {
        helper = StubWidgetEngineService(); listener = NSXPCListener.anonymous(); listener.delegate = helper; listener.resume()
        endpoint = listener.endpoint; recovery = WidgetEngineRecovery()
    }

    override func tearDown() { listener.invalidate() }
    private var scope: String { "\(recovery.scope(for: endpoint))|\(backend.rawValue)" }

    private func run(_ html: String, completesTask: Bool) -> Widget {
        let channel = WidgetEngineXPCChannel(endpoint: endpoint, features: [], backend: backend, recovery: recovery)
        let sink = Sink(), index = helper.count
        channel.attach(sink); pumpMain { self.helper.count == index + 1 }; XCTAssertEqual(helper.count, index + 1)
        channel.start(html: html, config: SandboxConfig(innerWidth: 300, innerHeight: 100, devicePixelRatio: 2, theme: "light"))
        helper.client(index)?.taskStarted(); if completesTask { helper.client(index)?.taskCompleted() }
        pumpMain { sink.tasks == (1, completesTask ? 1 : 0) }; XCTAssertEqual(sink.tasks.started, 1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        return Widget(channel: channel, sink: sink, index: index)
    }

    private func engineDisconnects(_ w: Widget) { helper.crash(w.index); pumpMain { w.sink.disconnected }; XCTAssertTrue(w.sink.disconnected) }
    private func hostDestroyed(_ w: Widget) { w.channel.close(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    private func settle(failures: Int) { pumpMain { self.recovery.recordedFailures >= failures }; RunLoop.main.run(until: Date().addingTimeInterval(0.05)); XCTAssertEqual(recovery.recordedFailures, failures) }

    private func crashesAgainInAnotherHelper(_ html: String) {
        let s = WidgetEngineRecoverySession(scope: scope, recovery: recovery)
        s.opened(processIdentifier: 999_999); XCTAssertTrue(s.start(html)); s.taskStarted(); s.failed()
    }

    func testSoleWidgetTeardownOrdersAndRelaunchedHelperRecordCrash() {
        let c1 = run("culprit", completesTask: false); hostDestroyed(c1); helper.crash(c1.index); settle(failures: 1)
        crashesAgainInAnotherHelper("culprit"); XCTAssertTrue(recovery.contains("culprit", scope: scope))

        recovery = WidgetEngineRecovery()
        let c2 = run("culprit", completesTask: false); engineDisconnects(c2); hostDestroyed(c2); settle(failures: 1)
        crashesAgainInAnotherHelper("culprit"); XCTAssertTrue(recovery.contains("culprit", scope: scope))

        recovery = WidgetEngineRecovery(); helper.answersPings = true; helper.answeredProcessIdentifier = ProcessInfo.processInfo.processIdentifier + 1
        let c3 = run("culprit", completesTask: false); hostDestroyed(c3); settle(failures: 1)
        pumpMain { self.helper.isEnded(c3.index) }; XCTAssertTrue(helper.isEnded(c3.index))
        crashesAgainInAnotherHelper("culprit"); XCTAssertTrue(recovery.contains("culprit", scope: scope))
    }

    func testSharedHelperTeardownOrdersKeepCrashAmbiguous() {
        let c1 = run("culprit", completesTask: false), h1 = run("healthy", completesTask: true)
        hostDestroyed(c1); engineDisconnects(h1); helper.crash(c1.index); settle(failures: 1); crashesAgainInAnotherHelper("healthy")
        XCTAssertFalse(recovery.contains("healthy", scope: scope) || recovery.contains("culprit", scope: scope))

        recovery = WidgetEngineRecovery()
        let c2 = run("culprit", completesTask: false), h2 = run("healthy", completesTask: true)
        hostDestroyed(c2); hostDestroyed(h2); helper.crash(h2.index); helper.crash(c2.index); settle(failures: 1); crashesAgainInAnotherHelper("healthy")
        XCTAssertFalse(recovery.contains("healthy", scope: scope))

        recovery = WidgetEngineRecovery()
        let c3 = run("culprit", completesTask: false), h3 = run("healthy", completesTask: true)
        engineDisconnects(c3); hostDestroyed(c3); engineDisconnects(h3); settle(failures: 1); crashesAgainInAnotherHelper("healthy")
        XCTAssertFalse(recovery.contains("healthy", scope: scope) || recovery.contains("culprit", scope: scope))
    }

    func testLiveHelperReportedDeathOwnershipReleaseAndTimeoutCancellation() {
        helper.answersPings = true
        let stopped = run("stopped", completesTask: false)
        helper.client(stopped.index)?.died("the widget used too much CPU")
        pumpMain { stopped.sink.disconnected }; XCTAssertTrue(stopped.sink.disconnected)
        hostDestroyed(stopped); pumpMain { self.helper.isEnded(stopped.index) }
        XCTAssertTrue(helper.isEnded(stopped.index)); XCTAssertEqual(recovery.recordedFailures, 0)

        let departed = run("departed", completesTask: false), culprit = run("culprit", completesTask: false)
        hostDestroyed(departed); pumpMain { self.helper.isEnded(departed.index) }
        XCTAssertTrue(helper.isEnded(departed.index)); XCTAssertEqual(recovery.recordedFailures, 0)
        engineDisconnects(culprit); settle(failures: 1); crashesAgainInAnotherHelper("culprit")
        XCTAssertTrue(recovery.contains("culprit", scope: scope)); XCTAssertFalse(recovery.contains("departed", scope: scope))

        let ch = WidgetEngineXPCChannel(endpoint: listener.endpoint, features: [], backend: .default, recovery: recovery)
        ch.openTimeout = 0.08; ch.requestTimeout = 0.08; ch.closeTimeout = 0.08; ch.attach(Sink())
        let idx = helper.count
        ch.start(html: "<div>hi</div>", config: SandboxConfig(innerWidth: 100, innerHeight: 100, devicePixelRatio: 2, theme: "light"))
        let morphed = expectation(description: "morph"), evaluated = expectation(description: "evaluate")
        ch.morph(html: "<div>next</div>") { _ in morphed.fulfill() }; ch.evaluateTrusted("1+1") { _ in evaluated.fulfill() }
        wait(for: [morphed, evaluated], timeout: 2); ch.close()
        pumpMain { self.helper.count > idx && self.helper.isEnded(idx) }
        let settled = expectation(description: "past timeout")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.16) { settled.fulfill() }
        wait(for: [settled], timeout: 2); XCTAssertEqual(ch.timeoutWakeups, 0)
    }
}
