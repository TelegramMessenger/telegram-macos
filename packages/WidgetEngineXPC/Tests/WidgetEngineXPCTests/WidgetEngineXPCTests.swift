import XCTest
import WidgetSandbox
import WidgetSandboxProtocol
import WidgetSandboxNova
@testable import WidgetEngineXPC
@testable import WidgetEngineServer

final class WidgetEngineXPCTests: XCTestCase {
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
    private var service: WidgetEngineService!
    private var recovery: WidgetEngineRecovery!

    override class func setUp() {
        super.setUp()
        QuickJSBackend.useNovaEverywhere()
    }

    override func setUp() {
        service = WidgetEngineService(resources: .shared)
        service.requiresSandbox = false
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        let recovery = WidgetEngineRecovery()
        self.recovery = recovery
        SandboxEngine.remoteChannelFactory = { WidgetEngineXPCChannel(endpoint: endpoint, features: $0, backend: $1, recovery: recovery) }
    }

    override func tearDown() {
        SandboxEngine.remoteChannelFactory = nil
        listener.invalidate()
    }

    private func pump(_ seconds: TimeInterval = 5, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
    }

    func testWidgetRunsThroughRealXPCWithQueriesInOrder() throws {
        let probe = Probe()
        var options = WidgetHost.Options()
        options.features = ["binaryOps", "canvasWords", "webAnimations", "morphUpdates"]
        let html = "<div id='d'>a</div><canvas id='c' width='10' height='10'></canvas><script>var d=document.getElementById('d');d.style.height='50px';d.textContent='h:'+d.offsetHeight;var c=document.getElementById('c').getContext('2d');c.fillStyle='#f00';c.fillRect(0,0,5,5);console.log('logged');</script>"
        let host = try WidgetHost(html: html, options: options, rendererFactory: { _, _, _ in probe })
        defer { host.destroy() }
        pump { host.diagnostics.loaded && host.diagnostics.rendered && probe.log.contains("h:20") }
        XCTAssertTrue(host.diagnostics.loaded)
        XCTAssertNil(host.diagnostics.dead)
        XCTAssertTrue(probe.log.contains("h:20"), probe.log)
        XCTAssertTrue(probe.log.contains("fillRect"), "canvas words crossed the boundary")
        XCTAssertGreaterThan(probe.queries, 0)
        XCTAssertTrue(host.diagnostics.logs.contains { $0.1 == "logged" })
    }

    func testQuickJSBackendsFailClosedThroughXPC() throws {
        XCTAssertFalse(QuickJSBackend.isNativeAvailable)
        XCTAssertFalse(QuickJSBackend.isBoxedAvailable)
        XCTAssertEqual(QuickJSBackend.default, .nova)
        XCTAssertEqual(QuickJSBackend.validatorDefault, .nova)
        for backend in [QuickJSBackend.native, .boxed] {
            let probe = Probe()
            var options = WidgetHost.Options()
            options.engine = backend
            let host = try WidgetHost(html: "<p id='value'></p><script>document.getElementById('value').textContent = 6 * 7</script>", options: options, rendererFactory: { _, _, _ in probe })
            defer { host.destroy() }
            pump { host.diagnostics.dead != nil }
            let dead = try XCTUnwrap(host.diagnostics.dead, backend.rawValue)
            XCTAssertTrue(dead.contains("not part of this build"), dead)
            XCTAssertFalse(probe.log.contains("42"), probe.log)
        }
    }

    func testNovaRunsThroughXPC() throws {
        XCTAssertTrue(QuickJSBackend.isNovaAvailable)
        let probe = Probe()
        var options = WidgetHost.Options()
        options.engine = .nova
        options.features = ["binaryOps", "canvasWords", "webAnimations", "morphUpdates"]
        let html = "<p id='value'></p><div id='d'>a</div><canvas id='c' width='10' height='10'></canvas><script>document.getElementById('value').textContent = [3,1,10,2].sort().join() + ':' + 6 * 7;var d=document.getElementById('d');d.style.height='50px';d.textContent='h:'+d.offsetHeight;var c=document.getElementById('c').getContext('2d');c.fillStyle='#f00';c.fillRect(0,0,5,5);</script>"
        let host = try WidgetHost(html: html, options: options, rendererFactory: { _, _, _ in probe })
        defer { host.destroy() }
        pump { host.diagnostics.loaded && probe.log.contains("1,10,2,3:42") && probe.log.contains("h:20") }
        XCTAssertTrue(host.diagnostics.loaded)
        XCTAssertNil(host.diagnostics.dead)
        XCTAssertTrue(probe.log.contains("1,10,2,3:42"), probe.log)
        XCTAssertTrue(probe.log.contains("h:20"), probe.log)
        XCTAssertTrue(probe.log.contains("fillRect"), "canvas words crossed the boundary")
        let engine = try XCTUnwrap(host.diagnostics.diags["engine"]?.details.first)
        XCTAssertTrue(engine.lowercased().contains("nova"), engine)
    }

    func testNovaStopsAnEndlessLoopThroughXPC() throws {
        let probe = Probe()
        var options = WidgetHost.Options()
        options.engine = .nova
        let host = try WidgetHost(html: "<p>x</p><script>for(;;){try{}catch(e){}}</script>", options: options, rendererFactory: { _, _, _ in probe })
        defer { host.destroy() }
        pump(10) { host.diagnostics.dead != nil }
        let dead = try XCTUnwrap(host.diagnostics.dead)
        XCTAssertTrue(dead.contains("CPU"), dead)
    }

    func testAServiceThatRunsOnlyNovaRefusesQuickJSAndRunsNova() throws {
        service.requiredBackend = .nova
        let probe = Probe()
        var native = WidgetHost.Options()
        native.engine = .native
        let refused = try WidgetHost(html: "<p>x</p>", options: native, rendererFactory: { _, _, _ in probe })
        defer { refused.destroy() }
        pump { refused.diagnostics.dead != nil }
        XCTAssertEqual(refused.diagnostics.dead, "the widget engine service runs only nova")
        var nova = WidgetHost.Options()
        nova.engine = .nova
        let host = try WidgetHost(html: "<p id='p'></p><script>document.getElementById('p').textContent = atob('bm92YQ==');</script>", options: nova, rendererFactory: { _, _, _ in Probe() })
        defer { host.destroy() }
        pump { host.diagnostics.loaded }
        XCTAssertTrue(host.diagnostics.loaded)
        XCTAssertNil(host.diagnostics.dead)
    }

    func testUnsandboxedServiceRefusesToRun() throws {
        service.requiresSandbox = true
        let probe = Probe()
        let host = try WidgetHost(html: "<p>x</p>", options: WidgetHost.Options(), rendererFactory: { _, _, _ in probe })
        defer { host.destroy() }
        pump { host.diagnostics.dead != nil }
        XCTAssertEqual(host.diagnostics.dead, "the widget engine service is not sandboxed")
    }

    func testCrashedContentIsQuarantinedBeforeAnotherStart() {
        let recovery = WidgetEngineRecovery()
        for pid: Int32 in [101, 102] {
            let session = WidgetEngineRecoverySession(scope: "culprit", recovery: recovery)
            session.opened(processIdentifier: pid)
            XCTAssertTrue(session.start("crashing content"))
            session.taskStarted()
            session.failed()
        }
        let next = WidgetEngineRecoverySession(scope: "culprit", recovery: recovery)
        XCTAssertFalse(next.start("crashing content"))
        XCTAssertTrue(next.start("healthy content"))
    }

    func testClosedConnectionKillsTheWidget() throws {
        let probe = Probe()
        let host = try WidgetHost(html: "<p id='p'>x</p><script>setInterval(function(){document.getElementById('p').textContent=Date.now();},20);</script>", options: WidgetHost.Options(), rendererFactory: { _, _, _ in probe })
        defer { host.destroy() }
        pump { host.diagnostics.loaded }
        listener.invalidate()
        service.invalidateAll()
        pump { host.diagnostics.dead != nil }
        XCTAssertEqual(host.diagnostics.dead, "the widget engine process ended")
    }

    func testHealthySessionsCanReopenAfterAnotherSessionFails() throws {
        let html = "<p>healthy \(UUID().uuidString)</p>"
        let distinct = "<p>different \(UUID().uuidString)</p>"
        for _ in 0 ..< 3 {
            var hosts: [WidgetHost] = []
            for content in [html, html, distinct] {
                hosts.append(try WidgetHost(html: content, rendererFactory: { _, _, _ in Probe() }))
            }
            defer { hosts.forEach { $0.destroy() } }
            pump { hosts.allSatisfy { $0.diagnostics.loaded || $0.diagnostics.dead != nil } }
            XCTAssertTrue(hosts.allSatisfy { $0.diagnostics.loaded && $0.diagnostics.dead == nil })
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            let culprit = try WidgetHost(html: "<p>culprit \(UUID().uuidString)</p>", rendererFactory: { _, _, _ in Probe() })
            defer { culprit.destroy() }
            pump { culprit.diagnostics.loaded }
            service.invalidateAll()
            pump { hosts.allSatisfy { $0.diagnostics.dead != nil } }
        }
    }

    func testAServiceThatNeverAnswersOpenFailsInsteadOfHanging() throws {
        final class Silent: NSObject, NSXPCListenerDelegate {
            func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool { true }
        }
        let silent = Silent()
        let mute = NSXPCListener.anonymous()
        mute.delegate = silent
        mute.resume()
        defer { mute.invalidate() }
        let endpoint = mute.endpoint
        let recovery: WidgetEngineRecovery = self.recovery
        SandboxEngine.remoteChannelFactory = { WidgetEngineXPCChannel(endpoint: endpoint, features: $0, backend: $1, recovery: recovery) }
        let probe = Probe()
        let host = try WidgetHost(html: "<p>x</p>", options: WidgetHost.Options(), rendererFactory: { _, _, _ in probe })
        defer { host.destroy() }
        pump(WidgetEngineXPCInterface.openTimeout + 5) { host.diagnostics.dead != nil }
        XCTAssertEqual(host.diagnostics.dead, "the widget engine process ended")
    }

    private static let features: Set<String> = ["binaryOps", "canvasWords", "webAnimations", "morphUpdates"]

    private func bootedHost(_ html: String, pools: Bool = false) throws -> (WidgetHost, Probe) {
        let probe = Probe()
        var options = WidgetHost.Options()
        options.features = Self.features
        options.pools = pools
        let host = try WidgetHost(html: html, options: options, rendererFactory: { _, _, _ in probe })
        pump { host.diagnostics.loaded && host.diagnostics.rendered }
        return (host, probe)
    }

    func testPrewarmedPoolEngineBootsThroughXPC() throws {
        EnginePool.shared.features = Self.features
        EnginePool.shared.prewarm(1)
        pump(1) { false }
        let (host, probe) = try bootedHost("<p id='p'>pooled</p>", pools: true)
        defer {
            host.destroy()
            EnginePool.shared.targetSize = 0
            EnginePool.shared.drain()
        }
        XCTAssertTrue(host.diagnostics.prewarmed.contains("engine"), host.diagnostics.prewarmed)
        XCTAssertTrue(probe.log.contains("pooled"))
        XCTAssertNil(host.diagnostics.dead)
    }

    func testMorphGoesThroughXPC() throws {
        let (host, probe) = try bootedHost("<p id='p'>before</p>")
        defer { host.destroy() }
        var applied: Bool?
        host.morph(html: "<p id='p'>after-morph</p>") { applied = $0 }
        pump { applied != nil && probe.log.contains("after-morph") }
        XCTAssertEqual(applied, true)
        XCTAssertTrue(probe.log.contains("after-morph"))
    }

    func testTrustedEvaluationGoesThroughXPC() throws {
        let (host, _) = try bootedHost("<p id='p'>agent</p>")
        defer { host.destroy() }
        var answer: String??
        host.evaluateInWidget("return document.getElementById('p').textContent + ':' + (1 + 2);") { answer = .some($0) }
        pump { answer != nil }
        XCTAssertEqual(answer??.contains("agent:3"), true, "\(String(describing: answer))")
    }

    func testTapOpensALinkOnceThroughXPC() throws {
        let (host, probe) = try bootedHost("<a id='a' href='https://example.com/x'>x</a><script>document.getElementById('a').addEventListener('click',function(){TelegramWidget.openLink('https://example.com/again');});setTimeout(function(){TelegramWidget.openLink('https://example.com/timer');},50);</script>")
        defer { host.destroy() }
        var links: [String] = []
        host.onAction = { action in
            switch action {
            case .openLink(let url), .openTelegramLink(let url): links.append(url.absoluteString)
            default: break
            }
        }
        pump(0.5) { false }
        XCTAssertEqual(links, [], "no link without a tap")
        let click: [String: Any] = ["type": "event", "trusted": true, "ev": ["type": "click", "targetId": 5, "clientX": 5, "clientY": 5, "button": 0, "buttons": 0, "detail": 1]]
        probe.onMessage?(String(decoding: try JSONSerialization.data(withJSONObject: click), as: UTF8.self))
        pump { !links.isEmpty }
        pump(0.5) { false }
        XCTAssertEqual(links.count, 1, "\(links)")
        XCTAssertEqual(host.diagnostics.diags["activation-blocked"]?.count ?? 0 > 0, true)
    }

    func testPointerListenersReachTheRendererAndTheirHandlersRunThroughXPCWhileKeyListenersStayOutOfTheProfile() throws {
        let (host, probe) = try bootedHost("<p id='p'>idle</p><script>var p=document.getElementById('p');document.addEventListener('pointerdown',function(e){p.textContent='down:'+e.isTrusted;});document.addEventListener('keydown',function(e){p.textContent='key:'+e.key;});</script>")
        defer { host.destroy() }
        pump { probe.log.contains("\"listen\"") }
        let listened = probe.log.components(separatedBy: "{\"type\":\"listen\"").dropFirst().last ?? ""
        XCTAssertTrue(listened.contains("pointerdown"), probe.log)
        XCTAssertFalse(listened.prefix(while: { $0 != "}" }).contains("keydown"), "widget profile 1 has no keyboard: the renderer is never asked for key events")
        let down: [String: Any] = ["type": "event", "trusted": true, "ev": ["type": "pointerdown", "targetId": 5, "clientX": 5, "clientY": 5, "button": 0, "buttons": 1, "pointerId": 1, "pointerType": "mouse", "isPrimary": true]]
        probe.onMessage?(String(decoding: try JSONSerialization.data(withJSONObject: down), as: UTF8.self))
        pump { probe.log.contains("down:") }
        XCTAssertTrue(probe.log.contains("down:true"), probe.log)
    }

    func testWalletRequestAndSigningResultCrossXPC() throws {
        let probe = Probe()
        var options = WidgetHost.Options()
        options.context = WidgetContext(canQuery: true, wallet: true)
        let html = """
        <p id='p'>idle</p><script>
        document.addEventListener('click', function() {
            TelegramWidget.request('get-wallet', { wallet: true }).then(function() {
                return TelegramWidget.wallet.signData({ type: 'text', text: 'I agree' }, 'sign');
            }).catch(function(error) {
                console.log('wallet-result:' + error.code);
            });
        });
        </script>
        """
        let host = try WidgetHost(html: html, options: options, rendererFactory: { _, _, _ in probe })
        defer { host.destroy() }
        var request: WidgetRequest?
        var signing: WalletCall?
        host.onRequest = { value, complete in
            request = value
            complete(.success(WidgetRequestAnswer(result: "wallet")))
        }
        host.onWallet = { value, complete in
            signing = value
            complete(.failure(.rejected))
        }
        pump { host.diagnostics.loaded && host.diagnostics.rendered }
        let click: [String: Any] = ["type": "event", "trusted": true, "ev": ["type": "click", "targetId": 5, "clientX": 5, "clientY": 5, "button": 0, "buttons": 0, "detail": 1]]
        probe.onMessage?(String(decoding: try JSONSerialization.data(withJSONObject: click), as: UTF8.self))
        pump { host.diagnostics.logs.contains { $0.text == "wallet-result:REJECTED" } }
        XCTAssertEqual(request, WidgetRequest(data: "get-wallet", wallet: true))
        XCTAssertEqual(signing, .signData(SignDataPayload(type: .text, text: "I agree"), data: "sign"))
        XCTAssertTrue(host.diagnostics.logs.contains { $0.text == "wallet-result:REJECTED" })
    }

    func testPriorityIsHeldOnlyWhileAStartedWidgetIsVisible() {
        var sent: [WidgetEnginePriority.Change] = []
        let priority = WidgetEnginePriority { sent.append($0) }
        priority.visible(true)
        XCTAssertEqual(sent, [])
        priority.started(visible: true)
        priority.visible(true)
        XCTAssertEqual(sent, [.hold])
        priority.visible(false)
        priority.visible(false)
        XCTAssertEqual(sent, [.hold, .release])
        priority.visible(true)
        priority.stopped()
        priority.stopped()
        priority.visible(true)
        XCTAssertEqual(sent, [.hold, .release, .hold, .release])

        sent = []
        let hidden = WidgetEnginePriority { sent.append($0) }
        hidden.started(visible: false)
        XCTAssertEqual(sent, [])
        hidden.visible(true)
        XCTAssertEqual(sent, [.hold])
        hidden.closed()
        hidden.visible(false)
        hidden.visible(true)
        XCTAssertEqual(sent, [.hold])
    }

    func testSessionAnswersEveryHeldPriorityOnReleaseReplacementAndClose() {
        let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
        defer { connection.invalidate() }
        let session = WidgetEngineSession(connection: connection, sandboxed: true, resources: .shared, requiredBackend: nil)
        var answered: [Int] = []
        session.holdPriority { answered.append(1) }
        XCTAssertTrue(session.holdsPriority)
        session.holdPriority { answered.append(2) }
        XCTAssertEqual(answered, [1])
        session.releasePriority()
        XCTAssertEqual(answered, [1, 2])
        XCTAssertFalse(session.holdsPriority)
        session.releasePriority()
        session.holdPriority { answered.append(3) }
        session.close()
        XCTAssertEqual(answered, [1, 2, 3])
        XCTAssertFalse(session.holdsPriority)
    }

    func testServiceHoldsPriorityWhileItsWidgetIsVisibleThroughXPC() {
        let engine = SandboxEngine.make()
        engine.start(html: "<p>x</p>", config: SandboxConfig(innerWidth: 300, innerHeight: 100, devicePixelRatio: 2, theme: "light"))
        pump { service.sessionsHoldingPriority == 1 }
        XCTAssertEqual(service.sessionsHoldingPriority, 1)
        engine.setVisible(false)
        pump { service.sessionsHoldingPriority == 0 }
        XCTAssertEqual(service.sessionsHoldingPriority, 0)
        engine.setVisible(true)
        pump { service.sessionsHoldingPriority == 1 }
        XCTAssertEqual(service.sessionsHoldingPriority, 1)
        engine.terminate()
        pump { service.sessionsHoldingPriority == 0 }
        XCTAssertEqual(service.sessionsHoldingPriority, 0)
    }

    func testAHiddenWidgetDoesNotHoldPriority() throws {
        let probe = Probe()
        var options = WidgetHost.Options()
        options.visible = false
        let host = try WidgetHost(html: "<p>x</p>", options: options, rendererFactory: { _, _, _ in probe })
        defer { host.destroy() }
        pump { host.diagnostics.loaded }
        XCTAssertTrue(host.diagnostics.loaded)
        XCTAssertEqual(service.sessionsHoldingPriority, 0)
    }

    func testStartConfigRejectsInvalidGeometryBeforeNativeConstruction() {
        var config = SandboxConfig(innerWidth: 300, innerHeight: 100, devicePixelRatio: 2, theme: "light")
        config.innerWidth = -1
        let bytes = try? NSKeyedArchiver.archivedData(withRootObject: SandboxConfigWire(config), requiringSecureCoding: true)
        XCTAssertNil(bytes.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: SandboxConfigWire.self, from: $0) })
    }

    func testSilentOperationsHaveAWholeRequestDeadline() {
        final class Silent: NSObject, NSXPCListenerDelegate, WidgetEngineServiceXPC {
            func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
                connection.exportedInterface = WidgetEngineXPCInterface.service()
                connection.exportedObject = self
                connection.resume()
                return true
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
            func morph(_ html: String, reply: @escaping (Bool) -> Void) {}
            func evaluate(_ code: String, reply: @escaping (String?) -> Void) {}
            func collectGarbage() {}
            func holdPriority(_ reply: @escaping () -> Void) { reply() }
            func releasePriority() {}
            func ping(_ reply: @escaping (Int32) -> Void) { reply(ProcessInfo.processInfo.processIdentifier) }
        }
        let server = Silent()
        let listener = NSXPCListener.anonymous()
        listener.delegate = server
        listener.resume()
        defer { listener.invalidate() }
        let channel = WidgetEngineXPCChannel(endpoint: listener.endpoint, features: [])
        var morphed: Bool?
        var evaluated = false
        channel.morph(html: "<p>x</p>") { morphed = $0 }
        channel.evaluateTrusted("return 1") { _ in evaluated = true }
        pump(6) { morphed != nil && evaluated }
        XCTAssertEqual(morphed, false)
        XCTAssertTrue(evaluated)
        channel.close()
    }

    func testWireHelpers() {
        XCTAssertEqual(WidgetEngineXPCInterface.decode(features: WidgetEngineXPCInterface.encode(features: ["b", "a"])), ["a", "b"])
        XCTAssertEqual(WidgetEngineXPCInterface.decode(doubles: WidgetEngineXPCInterface.encode(doubles: [1, 2.5]), max: 4), [1, 2.5])
        XCTAssertNil(WidgetEngineXPCInterface.decode(doubles: Data([1, 2, 3]), max: 4))
        XCTAssertNil(WidgetEngineXPCInterface.decode(doubles: Data(count: 80), max: 4))
        XCTAssertEqual(WidgetEngineXPCInterface.strings(["a": "b"] as NSDictionary), ["a": "b"])
        XCTAssertNil(WidgetEngineXPCInterface.strings(["a": 1] as NSDictionary))
    }
}

final class WidgetReplyWireTests: XCTestCase {
    func testReplyRoundTripFromSliceAndMalformedInput() {
        let value = WidgetValidatorReply(text: "é🙂", nodes: 24, stopped: "limit", cpuMs: 1.25,
                                         diagnostics: [["test", "details"]])
        let bytes = WidgetValidatorXPCInterface.encode(value)
        let framed = (Data([1, 2, 3]) + bytes).dropFirst(3)
        XCTAssertEqual(WidgetValidatorXPCInterface.decode(WidgetValidatorReply.self, from: framed, max: bytes.count), value)
        for end in 0..<bytes.count {
            XCTAssertNil(WidgetValidatorXPCInterface.decode(WidgetValidatorReply.self, from: bytes.prefix(end), max: bytes.count))
        }
        XCTAssertNil(WidgetValidatorXPCInterface.decode(WidgetValidatorReply.self, from: bytes + Data([0]), max: bytes.count + 1))
        for index in bytes.indices {
            var mutation = bytes
            mutation[index] ^= 0xff
            if let reply = WidgetValidatorXPCInterface.decode(WidgetValidatorReply.self, from: mutation, max: bytes.count) {
                XCTAssertEqual(WidgetValidatorXPCInterface.encode(reply), mutation)
            }
        }
    }

    func testStatsRefuseNonFiniteInput() {
        XCTAssertNil(WidgetEngineXPCInterface.decode(doubles: WidgetEngineXPCInterface.encode(doubles: [.infinity]), max: 1))
        let bytes = (Data([0]) + WidgetEngineXPCInterface.encode(doubles: [2.5])).dropFirst()
        XCTAssertEqual(WidgetEngineXPCInterface.decode(doubles: bytes, max: 1), [2.5])
    }
}
