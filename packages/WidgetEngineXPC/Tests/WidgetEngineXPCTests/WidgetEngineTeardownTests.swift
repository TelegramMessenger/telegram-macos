import XCTest
import WidgetSandbox
import WidgetSandboxProtocol
@testable import WidgetEngineXPC

final class WidgetEngineTeardownTests: XCTestCase {
    private final class Helper: NSObject, NSXPCListenerDelegate, WidgetEngineServiceXPC {
        private let lock = NSLock()
        private var accepted: [NSXPCConnection] = []
        private var ended: Set<ObjectIdentifier> = []
        private var heldPings: [(Int32) -> Void] = []
        var answersPings = false
        var answeredProcessIdentifier = ProcessInfo.processInfo.processIdentifier

        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return accepted.count
        }

        func isEnded(_ index: Int) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return ended.contains(ObjectIdentifier(accepted[index]))
        }

        func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
            connection.exportedInterface = WidgetEngineXPCInterface.service()
            connection.remoteObjectInterface = WidgetEngineXPCInterface.client()
            connection.exportedObject = self
            let key = ObjectIdentifier(connection)
            connection.invalidationHandler = { [weak self] in
                guard let self else { return }
                self.lock.lock()
                self.ended.insert(key)
                self.lock.unlock()
            }
            lock.lock()
            accepted.append(connection)
            lock.unlock()
            connection.resume()
            return true
        }

        private func connection(_ index: Int) -> NSXPCConnection {
            lock.lock()
            defer { lock.unlock() }
            return accepted[index]
        }

        func client(_ index: Int) -> WidgetEngineClientXPC? {
            return connection(index).remoteObjectProxy as? WidgetEngineClientXPC
        }

        func crash(_ index: Int) {
            connection(index).invalidate()
        }

        func ping(_ reply: @escaping (Int32) -> Void) {
            lock.lock()
            let answers = answersPings
            let answered = answeredProcessIdentifier
            if !answers { heldPings.append(reply) }
            lock.unlock()
            if answers { reply(answered) }
        }

        func open(features: String, backend: String, reply: @escaping (String?) -> Void) { reply(nil) }
        func prewarm() {}
        func start(html: String, config: SandboxConfigWire) {}
        func event(_ json: String) {}
        func activationEvent(_ json: String, gesture: Int) {}
        func frame(_ time: Double) {}
        func viewport(width: Double, height: Double, dpr: Double) {}
        func resize(_ json: String) {}
        func theme(_ theme: String, params: NSDictionary) {}
        func contentSafeArea(_ area: Data) {}
        func setData(chatData: String?, publicData: String?) {}
        func setVisible(_ visible: Bool) {}
        func press(began: Bool) {}
        func stop(_ reason: String) {}
        func answer(request id: Int, answered: Bool, result: String?, failure: String?) {}
        func morph(_ html: String, reply: @escaping (Bool) -> Void) { reply(false) }
        func evaluate(_ code: String, reply: @escaping (String?) -> Void) { reply(nil) }
        func collectGarbage() {}
        func holdPriority(_ reply: @escaping () -> Void) { reply() }
        func releasePriority() {}
    }

    private final class Sink: SandboxRemoteSink {
        private let lock = NSLock()
        private var started = 0
        private var completed = 0
        private var gone = false

        var tasks: (started: Int, completed: Int) {
            lock.lock()
            defer { lock.unlock() }
            return (started, completed)
        }

        var disconnected: Bool {
            lock.lock()
            defer { lock.unlock() }
            return gone
        }

        func remoteTaskStarted() { lock.lock(); started += 1; lock.unlock() }
        func remoteTaskCompleted() { lock.lock(); completed += 1; lock.unlock() }
        func remoteOps(_ json: String, canvas: [Int: WidgetCanvasBatch]) {}
        func remoteBinaryOps(_ payload: BinaryOpsPayload, canvas: [Int: WidgetCanvasBatch]) {}
        func remoteQuery(_ json: String) -> (json: String, binary: Data?) { ("{}", nil) }
        func remoteListen(_ json: String) {}
        func remotePreventDefault(_ json: String) {}
        func remoteAnim(_ json: String) {}
        func remoteRequestsFrame() {}
        func remoteLog(level: String, text: String) {}
        func remoteDiag(kind: String, detail: String) {}
        func remoteBridge(method: String, argsJson: String) {}
        func remoteCopyText(_ text: String) {}
        func remoteRequest(id: Int, data: String, wallet: Bool) {}
        func remoteWallet(id: Int, payload: Data) {}
        func remoteStorage(_ commitJson: String) {}
        func remoteResizeAnchor(_ edge: String) {}
        func remoteWatchesPublicData(_ on: Bool) {}
        func remoteLoaded() {}
        func remoteStats(_ stats: SandboxStats) {}
        func remoteDied(_ reason: String) { lock.lock(); gone = true; lock.unlock() }
        func remoteDisconnected() { lock.lock(); gone = true; lock.unlock() }
    }

    private struct Widget {
        let channel: WidgetEngineXPCChannel
        let sink: Sink
        let index: Int
    }

    private let backend = QuickJSBackend.nova
    private var helper: Helper!
    private var listener: NSXPCListener!
    private var endpoint: NSXPCListenerEndpoint!
    private var recovery: WidgetEngineRecovery!

    override func setUp() {
        helper = Helper()
        listener = NSXPCListener.anonymous()
        listener.delegate = helper
        listener.resume()
        endpoint = listener.endpoint
        recovery = WidgetEngineRecovery()
    }

    override func tearDown() {
        listener.invalidate()
    }

    private var scope: String {
        return "\(recovery.scope(for: endpoint))|\(backend.rawValue)"
    }

    private func pump(_ seconds: TimeInterval = 5, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
    }

    private func run(_ html: String, completesTask: Bool) -> Widget {
        let channel = WidgetEngineXPCChannel(endpoint: endpoint, features: [], backend: backend, recovery: recovery)
        let sink = Sink()
        let index = helper.count
        channel.attach(sink)
        pump { self.helper.count == index + 1 }
        XCTAssertEqual(helper.count, index + 1)
        channel.start(html: html, config: SandboxConfig(innerWidth: 300, innerHeight: 100, devicePixelRatio: 2, theme: "light"))
        helper.client(index)?.taskStarted()
        if completesTask { helper.client(index)?.taskCompleted() }
        pump { sink.tasks == (1, completesTask ? 1 : 0) }
        XCTAssertEqual(sink.tasks.started, 1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        return Widget(channel: channel, sink: sink, index: index)
    }

    private func engineDisconnects(_ widget: Widget) {
        helper.crash(widget.index)
        pump { widget.sink.disconnected }
        XCTAssertTrue(widget.sink.disconnected)
    }

    private func hostDestroyed(_ widget: Widget) {
        widget.channel.close()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    private func settle(failures: Int) {
        pump { self.recovery.recordedFailures >= failures }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(recovery.recordedFailures, failures)
    }

    private func crashesAgainInAnotherHelper(_ html: String) {
        let session = WidgetEngineRecoverySession(scope: scope, recovery: recovery)
        session.opened(processIdentifier: 999_999)
        XCTAssertTrue(session.start(html))
        session.taskStarted()
        session.failed()
    }

    func testRendererFirstTeardownStillRecordsTheSoleWidgetCrash() {
        let culprit = run("culprit", completesTask: false)
        hostDestroyed(culprit)
        helper.crash(culprit.index)
        settle(failures: 1)
        crashesAgainInAnotherHelper("culprit")
        XCTAssertTrue(recovery.contains("culprit", scope: scope))
    }

    func testEngineFirstTeardownRecordsTheSoleWidgetCrash() {
        let culprit = run("culprit", completesTask: false)
        engineDisconnects(culprit)
        hostDestroyed(culprit)
        settle(failures: 1)
        crashesAgainInAnotherHelper("culprit")
        XCTAssertTrue(recovery.contains("culprit", scope: scope))
    }

    func testRendererFirstTeardownKeepsTheCrashingWidgetAnOwnerOfTheSharedHelper() {
        let culprit = run("culprit", completesTask: false)
        let healthy = run("healthy", completesTask: true)
        hostDestroyed(culprit)
        engineDisconnects(healthy)
        helper.crash(culprit.index)
        settle(failures: 1)
        crashesAgainInAnotherHelper("healthy")
        XCTAssertFalse(recovery.contains("healthy", scope: scope))
        XCTAssertFalse(recovery.contains("culprit", scope: scope))
    }

    func testRendererFirstTeardownOfBothWidgetsKeepsTheSharedCrashAmbiguous() {
        let culprit = run("culprit", completesTask: false)
        let healthy = run("healthy", completesTask: true)
        hostDestroyed(culprit)
        hostDestroyed(healthy)
        helper.crash(healthy.index)
        helper.crash(culprit.index)
        settle(failures: 1)
        crashesAgainInAnotherHelper("healthy")
        XCTAssertFalse(recovery.contains("healthy", scope: scope))
    }

    func testEngineFirstTeardownKeepsTheSharedCrashAmbiguous() {
        let culprit = run("culprit", completesTask: false)
        let healthy = run("healthy", completesTask: true)
        engineDisconnects(culprit)
        hostDestroyed(culprit)
        engineDisconnects(healthy)
        settle(failures: 1)
        crashesAgainInAnotherHelper("healthy")
        XCTAssertFalse(recovery.contains("healthy", scope: scope))
        XCTAssertFalse(recovery.contains("culprit", scope: scope))
    }

    func testTeardownAnsweredByARelaunchedHelperRecordsTheCrash() {
        helper.answersPings = true
        helper.answeredProcessIdentifier = ProcessInfo.processInfo.processIdentifier + 1
        let culprit = run("culprit", completesTask: false)
        hostDestroyed(culprit)
        settle(failures: 1)
        pump { self.helper.isEnded(culprit.index) }
        XCTAssertTrue(helper.isEnded(culprit.index))
        crashesAgainInAnotherHelper("culprit")
        XCTAssertTrue(recovery.contains("culprit", scope: scope))
    }

    func testTeardownAfterAReportedDeathOfALiveHelperRecordsNoCrash() {
        helper.answersPings = true
        let stopped = run("stopped", completesTask: false)
        helper.client(stopped.index)?.died("the widget used too much CPU")
        pump { stopped.sink.disconnected }
        XCTAssertTrue(stopped.sink.disconnected)
        hostDestroyed(stopped)
        pump { self.helper.isEnded(stopped.index) }
        XCTAssertTrue(helper.isEnded(stopped.index))
        XCTAssertEqual(recovery.recordedFailures, 0)
    }

    func testTeardownOfALiveHelperReleasesOwnershipAndTheConnection() {
        helper.answersPings = true
        let departed = run("departed", completesTask: false)
        let culprit = run("culprit", completesTask: false)
        hostDestroyed(departed)
        pump { self.helper.isEnded(departed.index) }
        XCTAssertTrue(helper.isEnded(departed.index))
        XCTAssertEqual(recovery.recordedFailures, 0)
        engineDisconnects(culprit)
        settle(failures: 1)
        crashesAgainInAnotherHelper("culprit")
        XCTAssertTrue(recovery.contains("culprit", scope: scope))
        XCTAssertFalse(recovery.contains("departed", scope: scope))
    }
}
