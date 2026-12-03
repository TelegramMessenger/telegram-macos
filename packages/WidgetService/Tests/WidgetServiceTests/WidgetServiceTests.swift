import AppKit
import XCTest
import WidgetSandbox
import WidgetSandboxProtocol
import WidgetSandboxNova
@testable import WidgetEngineXPC
@testable import WidgetEngineServer
@testable import WidgetRenderXPC
@testable import WidgetRenderServer
@testable import WidgetServiceServer

final class WidgetServiceTests: XCTestCase {
    private final class Probe: Renderer {
        let view = PlatformView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
        var onMessage: ((String) -> Void)?
        var onDiag: ((String, String) -> Void)?
        var log = ""
        var queries = 0
        func load() { onMessage?("{\"type\":\"ready\"}") }
        func send(_ json: String) {
            log += json
            guard let message = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any], message["type"] as? String == "query", let id = message["qid"] as? Int else { return }
            queries += 1
            onMessage?("{\"type\":\"result\",\"qid\":\(id),\"result\":{\"x\":0,\"y\":0,\"width\":100,\"height\":20,\"offsetHeight\":20}}")
        }
        func setTheme(_ theme: String) {}
        func evaluate(_ script: String, completion: @escaping (String?) -> Void) { completion(nil) }
        func destroy() {}
    }

    private var listener: NSXPCListener!
    private var service: WidgetService!

    override class func setUp() {
        super.setUp()
        QuickJSBackend.useNovaEverywhere()
    }

    override func setUp() {
        let engines = WidgetEngineService(resources: .shared)
        engines.requiresSandbox = false
        engines.requiredBackend = .nova
        let renders = WidgetRenderService()
        renders.requiresSandbox = false
        service = WidgetService(engines: engines, renders: renders)
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        SandboxEngine.remoteChannelFactory = { WidgetEngineXPCChannel(endpoint: endpoint, features: $0, backend: $1) }
        WidgetValidators.factory = { theme, _, shared, onDiag in RemoteWidgetValidator(endpoint: endpoint, theme: theme, shared: shared, onDiag: onDiag) }
        RemoteWidgetRenderer.endpoint = endpoint
    }

    override func tearDown() {
        SandboxEngine.remoteChannelFactory = nil
        WidgetValidators.factory = nil
        RemoteWidgetRenderer.endpoint = nil
        service.invalidateAll()
        listener.invalidate()
    }

    private func pump(_ seconds: TimeInterval = 10, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
    }

    private let scripted = "<div id='d'>a</div><canvas id='c' width='10' height='10'></canvas><script>var d=document.getElementById('d');d.style.height='50px';d.textContent='h:'+d.offsetHeight;var c=document.getElementById('c').getContext('2d');c.fillStyle='#f00';c.fillRect(0,0,5,5);</script>"

    func testAWidgetRunsWithItsEngineAndValidatorInTheOneService() throws {
        let probe = Probe()
        var options = WidgetHost.Options()
        options.features = ["binaryOps", "canvasWords", "webAnimations"]
        options.asyncValidation = true
        let host = try WidgetHost(html: scripted, options: options, rendererFactory: { _, _, _ in probe })
        defer { host.destroy() }
        pump { host.diagnostics.loaded && host.diagnostics.rendered && probe.log.contains("h:20") }
        XCTAssertNil(host.diagnostics.dead)
        XCTAssertTrue(probe.log.contains("h:20"), probe.log)
        XCTAssertTrue(probe.log.contains("fillRect"), "canvas words crossed the boundary twice")
        let kinds = service.openSessions
        XCTAssertTrue(kinds.contains(.engine))
        XCTAssertTrue(kinds.contains(.validator))
    }

    func testLabFixtureRendersRepeatedlyWithProductionValidationOptions() throws {
        let html = "<p id='p'>before</p><script>document.getElementById('p').textContent = 'normal:' + (6 * 7);</script>"
        for _ in 0 ..< 8 {
            let probe = Probe()
            var options = WidgetHost.Options()
            options.asyncValidation = true
            let host = try WidgetHost(html: html, width: 320, options: options, rendererFactory: { _, _, _ in probe })
            pump { host.diagnostics.dead != nil || (host.diagnostics.loaded && host.diagnostics.rendered) }
            XCTAssertNil(host.diagnostics.dead, "\(host.diagnostics.diags)")
            XCTAssertTrue(host.diagnostics.loaded && host.diagnostics.rendered)
            XCTAssertTrue(probe.log.contains("normal:42"))
            host.destroy()
        }
    }

    func testTheRemoteValidatorAnswersAsTheInProcessOne() throws {
        let local = try TrustedValidator(theme: "light", onDiag: { _, _ in })
        var remoteDiagnostics: [String] = []
        let remote = RemoteWidgetValidator(endpoint: listener.endpoint, theme: "light", shared: false) { kind, _ in remoteDiagnostics.append(kind) }
        let batches = [
            "[{\"op\":\"create\",\"id\":2,\"tag\":\"div\"},{\"op\":\"append\",\"parent\":1,\"id\":2},{\"op\":\"style\",\"id\":2,\"name\":\"color\",\"value\":\"red\"},{\"op\":\"text\",\"id\":2,\"value\":\"hi\"}]",
            "[{\"op\":\"create\",\"id\":3,\"tag\":\"script\"},{\"op\":\"attr\",\"id\":2,\"name\":\"onclick\",\"value\":\"x()\"},{\"op\":\"style\",\"id\":2,\"name\":\"background\",\"value\":\"url(https://example.com/a.png)\"}]",
        ]
        var answers: [(String, String, Int, Int)] = []
        let done = expectation(description: "validated off the main thread")
        remote.perform {
            for batch in batches {
                let l = local.processOpsForRenderer(batch, canvas: [:], typed: false)
                let r = remote.processOpsForRenderer(batch, canvas: [:], typed: false)
                answers.append((Self.text(l), Self.text(r), local.nodeCount, remote.nodeCount))
            }
            XCTAssertEqual(local.validateListen("[\"click\",\"bogus\"]"), remote.validateListen("[\"click\",\"bogus\"]"))
            XCTAssertEqual(local.validateQuery("{\"q\":\"rect\",\"id\":2}"), remote.validateQuery("{\"q\":\"rect\",\"id\":2}"))
            XCTAssertEqual(local.setTheme("dark"), remote.setTheme("dark"))
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        for (l, r, ln, rn) in answers {
            XCTAssertEqual(l, r)
            XCTAssertEqual(ln, rn)
        }
        XCTAssertTrue(remote.isAlive)
        XCTAssertNil(remote.stopped)
    }

    private static func text(_ batch: TrustedValidator.RenderBatch) -> String {
        switch batch {
        case .empty: return "[]"
        case .json(let json): return json
        case .ops(let ops): return WidgetOp.json(ops)
        }
    }

    private final class SilentValidator: NSObject, NSXPCListenerDelegate, WidgetValidatorServiceXPC {
        var held: [Any] = []
        func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
            connection.exportedInterface = WidgetValidatorXPCInterface.service()
            connection.exportedObject = self
            connection.resume()
            return true
        }
        func validatorOpen(theme: String, shared: Bool, icons: Bool, reply: @escaping (String?) -> Void) { reply(nil) }
        func validatorSend(_ request: Data) {}
        func validatorCall(_ request: Data, reply: @escaping (Data) -> Void) { held.append(reply) }
    }

    func testOpsPilingUpBehindASlowValidatorStopTheWidget() throws {
        let silent = SilentValidator()
        let quiet = NSXPCListener.anonymous()
        quiet.delegate = silent
        quiet.resume()
        defer { quiet.invalidate() }
        WidgetValidators.factory = { theme, _, shared, onDiag in RemoteWidgetValidator(endpoint: quiet.endpoint, theme: theme, shared: shared, timeout: 10, onDiag: onDiag) }
        let probe = Probe()
        var options = WidgetHost.Options()
        options.asyncValidation = true
        let host = try WidgetHost(html: "<div>a</div>", options: options, rendererFactory: { _, _, _ in probe })
        defer { host.destroy() }
        let engine = try XCTUnwrap(Mirror(reflecting: host).children.first { $0.label == "engine" }?.value as? SandboxEngine)
        let batch = "[" + Array(repeating: "{\"op\":\"text\",\"id\":2,\"text\":\"" + String(repeating: "x", count: 1 << 16) + "\"}", count: 8).joined(separator: ",") + "]"
        let started = Date()
        for _ in 0..<(WidgetHost.maxPendingBatches + 8) {
            host.engine(engine, ops: batch, canvas: [:])
        }
        let pending = host.pendingValidation
        pump(3) { host.diagnostics.dead != nil }
        print("ENGINE-BACKLOG pending \(pending), dead \(host.diagnostics.dead ?? "no") after \(String(format: "%.2f", Date().timeIntervalSince(started))) s")
        XCTAssertLessThanOrEqual(pending.batches, WidgetHost.maxPendingBatches, "ops kept piling up behind the validator")
        XCTAssertEqual(host.diagnostics.dead, WidgetHost.backlogReason)
    }

    func testAValidatorThatNeverAnswersFailsClosedWithinItsDeadline() throws {
        let silent = SilentValidator()
        let quiet = NSXPCListener.anonymous()
        quiet.delegate = silent
        quiet.resume()
        defer { quiet.invalidate() }
        let remote = RemoteWidgetValidator(endpoint: quiet.endpoint, theme: "light", shared: false, timeout: 0.5) { _, _ in }
        var batch: TrustedValidator.RenderBatch?
        var elapsed: TimeInterval = 0
        let done = expectation(description: "the call came back")
        remote.perform {
            let started = Date()
            batch = remote.processOpsForRenderer("[{\"op\":\"create\",\"id\":2,\"tag\":\"div\"}]", canvas: [:], typed: true)
            elapsed = Date().timeIntervalSince(started)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertLessThan(elapsed, 2)
        if case .empty = batch {} else { XCTFail("a silent validator let ops through") }
        XCTAssertFalse(remote.isAlive)
        XCTAssertNotNil(remote.stopped, "the host stops the widget")
        let later = expectation(description: "dead validators answer at once")
        remote.perform {
            let started = Date()
            XCTAssertNil(remote.validateQuery("{\"q\":\"viewport\"}"))
            XCTAssertLessThan(Date().timeIntervalSince(started), 0.1)
            later.fulfill()
        }
        wait(for: [later], timeout: 2)
    }

    func testTheValidatorNeverBlocksTheMainThread() throws {
        let silent = SilentValidator()
        let quiet = NSXPCListener.anonymous()
        quiet.delegate = silent
        quiet.resume()
        defer { quiet.invalidate() }
        let remote = RemoteWidgetValidator(endpoint: quiet.endpoint, theme: "light", shared: false, timeout: 30) { _, _ in }
        let started = Date()
        XCTAssertEqual(remote.validateListen("[\"click\"]"), "[]")
        remote.setPolicy(.strict)
        remote.useNativeModel(true)
        remote.setNativeScrolling(false)
        remote.warmStylesheets(["a{color:red}"])
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.2)
        XCTAssertNotNil(remote.stopped, "a call on the main thread fails closed instead of waiting")
    }

    private final class Calls: NSObject, WidgetServiceClientXPC {
        func taskStarted() {}
        func taskCompleted() {}
        func ops(_ json: String, canvas: Data?) {}
        func binaryOps(words: Data, strings: Data, canvas: Data?) {}
        func query(_ json: String, reply: @escaping (String, Data?) -> Void) { reply("{}", nil) }
        func listen(_ json: String) {}
        func preventDefault(_ json: String) {}
        func anim(_ json: String) {}
        func requestsFrame() {}
        func log(_ level: String, text: String) {}
        func diag(_ kind: String, detail: String) {}
        func bridge(_ method: String, args: Data) {}
        func copyText(_ text: String) {}
        func request(_ id: Int, data: String, wallet: Bool) {}
        func wallet(_ id: Int, payload: Data) {}
        func storage(_ payload: Data) {}
        func resizeAnchor(_ edge: String) {}
        func watchesPublicData(_ on: Bool) {}
        func loaded() {}
        func stats(_ values: Data) {}
        func died(_ reason: String) {}
        func preparedMessage(_ payload: Data, sourceBytes: Int) {}
        func reset() {}
        func surface(_ slot: Int, surface: IOSurface) {}
        func frame(_ number: Int, slot: Int, width: Double, height: Double, top: Double, sizes: Int) {}
        func state(_ data: Data) {}
        func surfaces(_ data: Data) {}
        func menu(_ data: Data, reply: @escaping (Int) -> Void) { reply(-1) }
    }

    private func rawConnection() -> (NSXPCConnection, WidgetServiceXPC, () -> Bool) {
        let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
        connection.remoteObjectInterface = WidgetServiceXPCInterface.service()
        connection.exportedInterface = WidgetServiceXPCInterface.client()
        connection.exportedObject = Calls()
        var invalidated = false
        connection.invalidationHandler = { invalidated = true }
        connection.interruptionHandler = { invalidated = true }
        connection.resume()
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in } as! WidgetServiceXPC
        return (connection, proxy, { invalidated })
    }

    func testAConnectionKeepsTheRoleOfItsFirstMessage() throws {
        let (connection, proxy, invalidated) = rawConnection()
        defer { connection.invalidate() }
        proxy.setVisible(true)
        var engineOpened: String? = "pending"
        proxy.open(features: "", backend: QuickJSBackend.nova.rawValue) { engineOpened = $0 }
        pump { engineOpened != "pending" }
        XCTAssertNil(engineOpened, "the engine role opened")
        XCTAssertEqual(service.openSessions.compactMap { $0 }, [.engine], "setVisible before a role bound nothing")
        var renderOpened: String? = "pending"
        proxy.open(theme: "light", width: 320, scale: 2, settings: Data()) { renderOpened = $0 }
        pump { invalidated() }
        XCTAssertTrue(invalidated(), "a render call on an engine connection ends the connection")
        XCTAssertNotEqual(renderOpened, nil, "the render role never opened")
        XCTAssertFalse(service.renders.hasSessions)
    }

    func testAValidatorConnectionCannotDriveAnEngineOrARenderer() throws {
        let (connection, proxy, invalidated) = rawConnection()
        defer { connection.invalidate() }
        var opened: String? = "pending"
        proxy.validatorOpen(theme: "light", shared: false, icons: false) { opened = $0 }
        pump { opened != "pending" }
        XCTAssertNil(opened)
        proxy.start(html: "<p>x</p>", config: SandboxConfigWire(SandboxConfig(innerWidth: 300, innerHeight: 100, devicePixelRatio: 2, theme: "light")))
        pump { invalidated() }
        XCTAssertTrue(invalidated())
        XCTAssertEqual(service.engines.sessionsHoldingPriority, 0)
        XCTAssertFalse(service.openSessions.contains(.engine))
    }

    func testSetVisibleAloneBindsNoRole() throws {
        let (connection, proxy, invalidated) = rawConnection()
        defer { connection.invalidate() }
        proxy.setVisible(true)
        proxy.setVisible(false)
        var answered = false
        proxy.validatorOpen(theme: "light", shared: false, icons: false) { _ in answered = true }
        pump { answered }
        XCTAssertFalse(invalidated())
        XCTAssertEqual(service.openSessions.compactMap { $0 }, [.validator])
    }

    func testEveryPartRestartsAfterTheServiceDrops() throws {
        let probe = Probe()
        var options = WidgetHost.Options()
        options.asyncValidation = true
        let first = try WidgetHost(html: scripted, options: options, rendererFactory: { _, _, _ in probe })
        pump { first.diagnostics.loaded && first.diagnostics.rendered }
        XCTAssertNil(first.diagnostics.dead)
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 400, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.orderFrontRegardless()
        defer { window.close() }
        var renderer: RemoteWidgetRenderer?
        let drawn = try WidgetHost(html: "<p style='background:#00f;height:80px'>x</p>", theme: WidgetTheme(), width: 320, options: options, rendererFactory: { _, theme, width in
            let made = RemoteWidgetRenderer(theme: theme, width: width)!
            renderer = made
            return made
        })
        drawn.view.frame = NSRect(x: 0, y: 0, width: 320, height: 200)
        window.contentView?.addSubview(drawn.view)
        let remote = try XCTUnwrap(renderer)
        pump(20) { remote.framesShown > 0 }
        XCTAssertGreaterThan(remote.framesShown, 0, remote.deathReason ?? "")
        var rendererDied: String?
        remote.onDied = { rendererDied = $0 }
        service.invalidateAll()
        pump { first.diagnostics.dead != nil && rendererDied != nil }
        XCTAssertEqual(first.diagnostics.dead, RemoteWidgetValidator.serviceEnded, "the widget heard that its service went away, with the reason the bubble restarts on")
        XCTAssertNotNil(rendererDied, "the renderer heard that the service went away")
        first.destroy()
        drawn.destroy()
        let second = try WidgetHost(html: scripted, options: options, rendererFactory: { _, _, _ in Probe() })
        defer { second.destroy() }
        pump { second.diagnostics.loaded && second.diagnostics.rendered }
        XCTAssertNil(second.diagnostics.dead, "a new widget runs after the drop")
        XCTAssertTrue(second.diagnostics.loaded)
    }

    func testValidatorLatencyPerWidgetOpen() throws {
        let html = "<style>.a{color:red;padding:4px}.b{display:flex}</style><div class='a'>a</div><div class='b'><span>b</span><span>c</span></div><script>for(var i=0;i<30;i++){var e=document.createElement('div');e.textContent='row '+i;e.style.margin='2px';document.body.appendChild(e);}</script>"
        func open(remote: Bool) throws -> (ms: Double, calls: Int, roundTripMs: Double) {
            var made: RemoteWidgetValidator?
            WidgetValidators.factory = remote ? { theme, _, shared, onDiag in
                let validator = RemoteWidgetValidator(endpoint: self.listener.endpoint, theme: theme, shared: shared, onDiag: onDiag)
                made = validator
                return validator
            } : nil
            let probe = Probe()
            var options = WidgetHost.Options()
            options.asyncValidation = true
            options.sharedValidatorThread = true
            let started = CACurrentMediaTime()
            let host = try WidgetHost(html: html, options: options, rendererFactory: { _, _, _ in probe })
            pump { host.diagnostics.loaded && probe.log.contains("row 29") }
            XCTAssertTrue(probe.log.contains("row 29"))
            let ms = (CACurrentMediaTime() - started) * 1000
            XCTAssertNil(host.diagnostics.dead)
            host.destroy()
            return (ms, made?.roundTrips ?? 0, (made?.roundTripSeconds ?? 0) * 1000)
        }
        _ = try open(remote: false)
        _ = try open(remote: true)
        var local: [Double] = []
        var remote: [Double] = []
        var calls = 0
        var roundTrip: Double = 0
        for _ in 0..<5 {
            local.append(try open(remote: false).ms)
            let r = try open(remote: true)
            remote.append(r.ms)
            calls = r.calls
            roundTrip = r.roundTripMs
        }
        local.sort()
        remote.sort()
        let inProcess = try TrustedValidator(theme: "light", onDiag: { _, _ in })
        let outOfProcess = RemoteWidgetValidator(endpoint: listener.endpoint, theme: "light", shared: false) { _, _ in }
        let batch = "[{\"op\":\"create\",\"id\":2,\"tag\":\"div\"},{\"op\":\"append\",\"parent\":1,\"id\":2},{\"op\":\"style\",\"id\":2,\"name\":\"color\",\"value\":\"red\"}]"
        var perCall: (local: [Double], remote: [Double]) = ([], [])
        let measured = expectation(description: "per call")
        outOfProcess.perform {
            _ = outOfProcess.validateListen("[\"click\"]")
            _ = inProcess.validateListen("[\"click\"]")
            for _ in 0..<200 {
                var t = CACurrentMediaTime()
                _ = inProcess.validateListen("[\"click\"]")
                perCall.local.append((CACurrentMediaTime() - t) * 1e6)
                t = CACurrentMediaTime()
                _ = outOfProcess.validateListen("[\"click\"]")
                perCall.remote.append((CACurrentMediaTime() - t) * 1e6)
            }
            var t = CACurrentMediaTime()
            _ = inProcess.processOpsForRenderer(batch, canvas: [:], typed: true)
            perCall.local.append(-(CACurrentMediaTime() - t) * 1e6)
            t = CACurrentMediaTime()
            _ = outOfProcess.processOpsForRenderer(batch, canvas: [:], typed: true)
            perCall.remote.append(-(CACurrentMediaTime() - t) * 1e6)
            measured.fulfill()
        }
        wait(for: [measured], timeout: 30)
        let l = perCall.local.filter { $0 >= 0 }.sorted()
        let r = perCall.remote.filter { $0 >= 0 }.sorted()
        print("VALIDATOR-CALL listen median in-process \(l[l.count / 2]) us p95 \(l[l.count * 95 / 100]) us; through XPC \(r[r.count / 2]) us p95 \(r[r.count * 95 / 100]) us; first ops batch in-process \(-perCall.local.last!) us, through XPC \(-perCall.remote.last!) us")
        print("VALIDATOR-LATENCY open-to-last-row-at-renderer median in-process \(local[2]) ms, through the service \(remote[2]) ms; last remote open made \(calls) validator round trips taking \(roundTrip) ms in all")
    }
}
