import XCTest
import PlatformServices
import WidgetEngineContract
import WidgetSandbox
import WidgetSandboxProtocol
@testable import WidgetEngineXPC

final class WidgetEngineTeardownTests: XCTestCase {
    private final class Sink: SandboxRemoteSink {
        private let lock = NSLock()
        private var started = 0, completed = 0, gone = false, died: String?
        var reason: String? { lock.withLock { died } }
        var tasks: (started: Int, completed: Int) { lock.lock(); defer { lock.unlock() }; return (started, completed) }
        var disconnected: Bool { lock.lock(); defer { lock.unlock() }; return gone }
        private var loaded = 0
        var loads: Int { lock.withLock { loaded } }
        func remoteTaskStarted() { lock.lock(); started += 1; lock.unlock() }
        func remoteTaskCompleted() { lock.lock(); completed += 1; lock.unlock() }
        func remoteOps(_ json: String, canvas: [Int: WidgetCanvasBatch]) {}; func remoteBinaryOps(_ payload: BinaryOpsPayload, canvas: [Int: WidgetCanvasBatch]) {}
        func remoteQuery(_ json: String) -> (json: String, binary: Data?) { ("{}", nil) }
        func remoteListen(_ json: String) {}; func remotePreventDefault(_ json: String) {}; func remoteAnim(_ json: String) {}
        func remoteRequestsFrame() {}; func remoteLog(level: String, text: String) {}; func remoteDiag(kind: String, detail: String) {}
        func remoteBridge(method: String, argsJson: String) {}; func remoteCopyText(_ text: String) {}; func remoteRequest(id: Int, data: String, wallet: Bool) {}
        func remoteWallet(id: Int, payload: Data) {}; func remoteStorage(_ commitJson: String) {}; func remoteResizeAnchor(_ edge: String) {}
        func remoteWatchesPublicData(_ on: Bool) {}; func remoteLoaded() { lock.withLock { loaded += 1 } }; func remoteStats(_ stats: SandboxStats) {}
        func remoteDied(_ reason: String) { lock.lock(); gone = true; died = reason; lock.unlock() }
        func remoteDisconnected() { lock.lock(); gone = true; lock.unlock() }
    }

    private struct Widget { let channel: WidgetEngineXPCChannel; let sink: Sink; let index: Int }
    private let backend = QuickJSBackend.nova
    private var helper: StubWidgetEngine!, recovery: WidgetEngineRecovery!

    override func setUp() { helper = StubWidgetEngine(); recovery = WidgetEngineRecovery() }
    override func tearDown() { SandboxEngine.remoteChannelFactory = nil }
    private var scope: String { backend.rawValue }

    private func run(_ html: String, completesTask: Bool) -> Widget {
        let sink = Sink(), index = helper.count
        let channel = WidgetEngineXPCChannel(channels: helper.rig.channels, features: [], backend: backend, recovery: recovery)
        channel.attach(sink); pumpMain { self.helper.count == index + 1 }; XCTAssertEqual(helper.count, index + 1)
        channel.start(html: html, config: SandboxConfig(innerWidth: 300, innerHeight: 100, devicePixelRatio: 2, theme: "light"))
        helper.send(.taskStarted, to: index); if completesTask { helper.send(.taskCompleted, to: index) }
        pumpMain { sink.tasks == (1, completesTask ? 1 : 0) }; XCTAssertEqual(sink.tasks.started, 1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        return Widget(channel: channel, sink: sink, index: index)
    }

    private func engineDisconnects(_ w: Widget) { helper.rig.crash(); pumpMain { w.sink.disconnected }; XCTAssertTrue(w.sink.disconnected) }
    private func hostDestroyed(_ w: Widget) { w.channel.close(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    private func settle(failures: Int) { pumpMain { self.recovery.recordedFailures >= failures }; RunLoop.main.run(until: Date().addingTimeInterval(0.05)); XCTAssertEqual(recovery.recordedFailures, failures) }

    private func crashesAgainInAnotherHelper(_ html: String) {
        let s = WidgetEngineRecoverySession(scope: scope, recovery: recovery)
        s.opened(generation: 999_999); XCTAssertTrue(s.start(html)); s.taskStarted(); s.failed()
    }

    func testMessagesOverTheirLimitsAreNotSentAndKeepTheWidget() {
        let stub = StubWidgetEngine()
        stub.answersPings = true
        let channel = WidgetEngineXPCChannel(channels: stub.rig.channels, features: [], backend: .nova, recovery: WidgetEngineRecovery())
        let sink = Sink()
        channel.attach(sink)
        let large = String(repeating: "x", count: (1 << 20) + 1)
        channel.event(large)
        channel.frame(.nan)
        channel.stop(reason: String(repeating: "x", count: 4097))
        channel.event("{}")
        pumpMain { stub.inputs.count == 2 }
        guard stub.inputs.count == 2, case .open = stub.inputs[0], case .message(.event("{}")) = stub.inputs[1] else { return XCTFail("\(stub.inputs.count)") }
        XCTAssertNil(sink.reason)
        channel.start(html: String(repeating: large, count: 4), config: SandboxConfig(innerWidth: 300, innerHeight: 100, devicePixelRatio: 2, theme: "light"))
        pumpMain { sink.reason != nil }
        XCTAssertEqual(sink.reason, "invalid widget start options")
    }

    func testCallsOverTheirLimitsAreNotSent() {
        let stub = StubWidgetEngine()
        let channel = WidgetEngineXPCChannel(channels: stub.rig.channels, features: [], backend: .nova, recovery: WidgetEngineRecovery())
        channel.attach(Sink())
        var answers: [String?] = []
        channel.evaluateTrusted(String(repeating: "x", count: (1 << 20) + 1)) { answers.append($0) }
        XCTAssertEqual(answers, [nil])
        pumpMain(0.5) { stub.inputs.count > 1 }
        XCTAssertEqual(stub.inputs.count, 1)
    }

    func testSoleWidgetTeardownOrdersRecordTheCrash() {
        let c1 = run("culprit", completesTask: false); hostDestroyed(c1); helper.rig.crash(); settle(failures: 1)
        crashesAgainInAnotherHelper("culprit"); XCTAssertTrue(recovery.contains("culprit", scope: scope))

        recovery = WidgetEngineRecovery()
        let c2 = run("culprit", completesTask: false); engineDisconnects(c2); hostDestroyed(c2); settle(failures: 1)
        crashesAgainInAnotherHelper("culprit"); XCTAssertTrue(recovery.contains("culprit", scope: scope))
    }

    func testSharedHelperTeardownOrdersKeepCrashAmbiguous() {
        let c1 = run("culprit", completesTask: false), h1 = run("healthy", completesTask: true)
        hostDestroyed(c1); engineDisconnects(h1); helper.rig.crash(); settle(failures: 1); crashesAgainInAnotherHelper("healthy")
        XCTAssertFalse(recovery.contains("healthy", scope: scope) || recovery.contains("culprit", scope: scope))

        recovery = WidgetEngineRecovery()
        let c2 = run("culprit", completesTask: false), h2 = run("healthy", completesTask: true)
        hostDestroyed(c2); hostDestroyed(h2); helper.rig.crash(); settle(failures: 1); crashesAgainInAnotherHelper("healthy")
        XCTAssertFalse(recovery.contains("healthy", scope: scope))

        recovery = WidgetEngineRecovery()
        let c3 = run("culprit", completesTask: false), h3 = run("healthy", completesTask: true)
        engineDisconnects(c3); hostDestroyed(c3); engineDisconnects(h3); settle(failures: 1); crashesAgainInAnotherHelper("healthy")
        XCTAssertFalse(recovery.contains("healthy", scope: scope) || recovery.contains("culprit", scope: scope))
    }

    func testLiveHelperReportedDeathOwnershipReleaseAndTimeoutCancellation() {
        helper.answersPings = true
        let stopped = run("stopped", completesTask: false)
        helper.send(.died("the widget used too much CPU"), to: stopped.index)
        pumpMain { stopped.sink.disconnected }; XCTAssertTrue(stopped.sink.disconnected)
        hostDestroyed(stopped); pumpMain { self.helper.isEnded(stopped.index) }
        XCTAssertTrue(helper.isEnded(stopped.index)); XCTAssertEqual(recovery.recordedFailures, 0)

        let departed = run("departed", completesTask: false), culprit = run("culprit", completesTask: false)
        hostDestroyed(departed); pumpMain { self.helper.isEnded(departed.index) }
        XCTAssertTrue(helper.isEnded(departed.index)); XCTAssertEqual(recovery.recordedFailures, 0)
        engineDisconnects(culprit); settle(failures: 1); crashesAgainInAnotherHelper("culprit")
        XCTAssertTrue(recovery.contains("culprit", scope: scope)); XCTAssertFalse(recovery.contains("departed", scope: scope))

        let idx = helper.count
        let ch = WidgetEngineXPCChannel(channels: helper.rig.channels, features: [], backend: .default, recovery: recovery)
        ch.openTimeout = 0.08; ch.requestTimeout = 0.08; ch.closeTimeout = 0.08; ch.attach(Sink())
        ch.start(html: "<div>hi</div>", config: SandboxConfig(innerWidth: 100, innerHeight: 100, devicePixelRatio: 2, theme: "light"))
        let morphed = expectation(description: "morph"), evaluated = expectation(description: "evaluate")
        ch.morph(html: "<div>next</div>") { _ in morphed.fulfill() }; ch.evaluateTrusted("1+1") { _ in evaluated.fulfill() }
        wait(for: [morphed, evaluated], timeout: 2); ch.close()
        pumpMain { self.helper.isEnded(idx) }; XCTAssertTrue(helper.isEnded(idx))
        let settled = expectation(description: "past timeout")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.16) { settled.fulfill() }
        wait(for: [settled], timeout: 2); XCTAssertEqual(ch.timeoutWakeups, 0)
    }

    func testSilentOperationsHaveAWholeRequestDeadline() {
        let server = StubWidgetEngine()
        server.answersPings = true
        server.answersOperations = false
        let channel = WidgetEngineXPCChannel(channels: server.rig.channels, features: [])
        channel.requestTimeout = 0.5
        var morphed: Bool?, evaluated = false
        channel.morph(html: "<p>x</p>") { morphed = $0 }
        channel.evaluateTrusted("return 1") { _ in evaluated = true }
        pumpMain(6) { morphed != nil && evaluated }
        XCTAssertEqual(morphed, false)
        XCTAssertTrue(evaluated)
        channel.close()
    }

    func testHostileEngineMessagesEndTheWidget() {
        let hostile: [(String, (IsolatedChannel) -> Void)] = [
            ("unknown kind", { $0.send(999) }),
            ("truncated event", { $0.send(WidgetEngineEvent.log("log", text: "x").encoded.kind, Data([1])) }),
            ("trailing bytes", { $0.send(WidgetEngineEvent.loaded.encoded.kind, Data([0])) }),
            ("unexpected surface", { $0.send(WidgetEngineEvent.loaded.encoded.kind, attachments: IsolatedAttachments(surfaces: [NSObject()])) }),
            ("query without a reply", { $0.send(WidgetEngineEvent.query, WidgetEngineWire.encode(text: "{}")) }),
            ("event as a call", { $0.call(WidgetEngineEvent.loaded.encoded.kind) { _ in } }),
            ("query without text", { $0.call(WidgetEngineEvent.query, WidgetEngineWire.encode(text: nil)) { _ in } }),
            ("oversized stats", { $0.send(WidgetEngineEvent.stats(Data(count: 520)).encoded.kind, WidgetEngineEvent.stats(Data(count: 520)).encoded.body) }),
        ]
        for (name, attack) in hostile {
            let sink = ended(by: { channel, message in
                guard let reply = message.reply else { return }
                reply(WidgetEngineWire.encode(text: nil))
                attack(channel)
            })
            XCTAssertNotNil(sink.reason, name)
            XCTAssertEqual(sink.loads, 0, name)
        }

        for answer in [Data(), Data([2]), WidgetEngineWire.encode(flag: true) + Data([0]), WidgetEngineWire.encode(text: String(repeating: "x", count: 5000))] {
            let sink = ended(by: { $1.reply?(answer) })
            XCTAssertLessThanOrEqual(sink.reason?.utf8.count ?? .max, 4096)
        }
    }

    private func ended(by answer: @escaping (IsolatedChannel, IsolatedChannel.Message) -> Void) -> Sink {
        let rig = WidgetEngineRig(answering: answer)
        let channel = WidgetEngineXPCChannel(channels: rig.channels, features: [], backend: backend, recovery: recovery)
        let sink = Sink()
        channel.openTimeout = 2
        channel.attach(sink)
        pumpMain { sink.disconnected }
        channel.close()
        return sink
    }
}
