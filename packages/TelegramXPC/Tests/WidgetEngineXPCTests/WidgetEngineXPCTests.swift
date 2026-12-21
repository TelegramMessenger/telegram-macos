import XCTest
import WidgetSandbox
import WidgetSandboxProtocol
import WidgetSandboxNova
@testable import WidgetEngineXPC
@testable import WidgetEngineServer

final class WidgetEngineXPCTests: XCTestCase {
    private static let features: Set<String> = ["binaryOps", "canvasWords", "webAnimations", "morphUpdates"]
    private var listener: NSXPCListener!
    private var service: WidgetEngineService!
    private var recovery: WidgetEngineRecovery!

    override class func setUp() { super.setUp(); QuickJSBackend.useNovaEverywhere() }

    override func setUp() {
        service = WidgetEngineService(resources: .shared)
        service.requiresSandbox = false
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint, recovery = WidgetEngineRecovery()
        self.recovery = recovery
        SandboxEngine.remoteChannelFactory = { WidgetEngineXPCChannel(endpoint: endpoint, features: $0, backend: $1, recovery: recovery) }
    }

    override func tearDown() { SandboxEngine.remoteChannelFactory = nil; listener.invalidate() }

    private func bootedHost(_ html: String, pools: Bool = false, options mutate: ((inout WidgetHost.Options) -> Void)? = nil) throws -> (WidgetHost, TestRendererProbe) {
        let probe = TestRendererProbe()
        var options = WidgetHost.Options()
        options.features = Self.features
        options.pools = pools
        mutate?(&options)
        let host = try WidgetHost(html: html, options: options, rendererFactory: { _, _, _ in probe })
        pumpMain { host.diagnostics.loaded && host.diagnostics.rendered }
        return (host, probe)
    }

    private func sendEvent(_ probe: TestRendererProbe, _ ev: [String: Any]) throws {
        let msg: [String: Any] = ["type": "event", "trusted": true, "ev": ev]
        probe.onMessage?(String(decoding: try JSONSerialization.data(withJSONObject: msg), as: UTF8.self))
    }

    func testNovaRunsThroughXPCWithQueriesCanvasAndBackendsFailClosed() throws {
        XCTAssertTrue(QuickJSBackend.isNovaAvailable)
        XCTAssertFalse(QuickJSBackend.isNativeAvailable || QuickJSBackend.isBoxedAvailable)
        XCTAssertEqual(QuickJSBackend.default, .nova)
        XCTAssertEqual(QuickJSBackend.validatorDefault, .nova)

        let html = "<p id='value'></p><div id='d'>a</div><canvas id='c' width='10' height='10'></canvas><script>document.getElementById('value').textContent=[3,1,10,2].sort().join()+':'+6*7;var d=document.getElementById('d');d.style.height='50px';d.textContent='h:'+d.offsetHeight;var c=document.getElementById('c').getContext('2d');c.fillStyle='#f00';c.fillRect(0,0,5,5);console.log('logged');</script>"
        let (host, probe) = try bootedHost(html) { $0.engine = .nova }
        defer { host.destroy() }
        pumpMain { probe.log.contains("1,10,2,3:42") && probe.log.contains("h:20") }
        XCTAssertTrue(host.diagnostics.loaded); XCTAssertNil(host.diagnostics.dead)
        XCTAssertTrue(probe.log.contains("1,10,2,3:42") && probe.log.contains("h:20") && probe.log.contains("fillRect"))
        XCTAssertGreaterThan(probe.queries, 0)
        XCTAssertTrue(host.diagnostics.logs.contains { $0.1 == "logged" })
        XCTAssertTrue(try XCTUnwrap(host.diagnostics.diags["engine"]?.details.first).lowercased().contains("nova"))

        for backend in [QuickJSBackend.native, .boxed] {
            let p = TestRendererProbe()
            var opts = WidgetHost.Options(); opts.engine = backend
            let h = try WidgetHost(html: "<p id='v'></p><script>document.getElementById('v').textContent=6*7</script>", options: opts, rendererFactory: { _, _, _ in p })
            defer { h.destroy() }
            pumpMain { h.diagnostics.dead != nil }
            XCTAssertTrue(try XCTUnwrap(h.diagnostics.dead).contains("not part of this build"))
            XCTAssertFalse(p.log.contains("42"))
        }
    }

    func testNovaCPUEnforcementRequiredBackendAndSandboxRefusal() throws {
        var opts = WidgetHost.Options(); opts.engine = .nova
        let loopHost = try WidgetHost(html: "<p>x</p><script>for(;;){try{}catch(e){}}</script>", options: opts, rendererFactory: { _, _, _ in TestRendererProbe() })
        defer { loopHost.destroy() }
        pumpMain(10) { loopHost.diagnostics.dead != nil }
        XCTAssertTrue(try XCTUnwrap(loopHost.diagnostics.dead).contains("CPU"))

        service.requiredBackend = .nova
        var nativeOpts = WidgetHost.Options(); nativeOpts.engine = .native
        let refused = try WidgetHost(html: "<p>x</p>", options: nativeOpts, rendererFactory: { _, _, _ in TestRendererProbe() })
        defer { refused.destroy() }
        pumpMain { refused.diagnostics.dead != nil }
        XCTAssertEqual(refused.diagnostics.dead, "the widget engine service runs only nova")

        let allowed = try WidgetHost(html: "<p id='p'></p><script>document.getElementById('p').textContent=atob('bm92YQ==');</script>", options: opts, rendererFactory: { _, _, _ in TestRendererProbe() })
        defer { allowed.destroy() }
        pumpMain { allowed.diagnostics.loaded }
        XCTAssertTrue(allowed.diagnostics.loaded); XCTAssertNil(allowed.diagnostics.dead)

        service.requiresSandbox = true
        let unsandboxed = try WidgetHost(html: "<p>x</p>", options: WidgetHost.Options(), rendererFactory: { _, _, _ in TestRendererProbe() })
        defer { unsandboxed.destroy() }
        pumpMain { unsandboxed.diagnostics.dead != nil }
        XCTAssertEqual(unsandboxed.diagnostics.dead, "the widget engine service is not sandboxed")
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

    func testConnectionLossHealthyReopenAndSilentOpenTimeout() throws {
        let html = "<p>healthy \(UUID().uuidString)</p>", distinct = "<p>different \(UUID().uuidString)</p>"
        for _ in 0 ..< 3 {
            let hosts = try [html, html, distinct].map { try WidgetHost(html: $0, rendererFactory: { _, _, _ in TestRendererProbe() }) }
            defer { hosts.forEach { $0.destroy() } }
            pumpMain { hosts.allSatisfy { $0.diagnostics.loaded || $0.diagnostics.dead != nil } }
            XCTAssertTrue(hosts.allSatisfy { $0.diagnostics.loaded && $0.diagnostics.dead == nil })
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            let culprit = try WidgetHost(html: "<p>culprit \(UUID().uuidString)</p>", rendererFactory: { _, _, _ in TestRendererProbe() })
            defer { culprit.destroy() }
            pumpMain { culprit.diagnostics.loaded }
            service.invalidateAll()
            pumpMain { hosts.allSatisfy { $0.diagnostics.dead != nil } }
        }

        let killed = try WidgetHost(html: "<p id='p'>x</p><script>setInterval(function(){document.getElementById('p').textContent=Date.now();},20);</script>", rendererFactory: { _, _, _ in TestRendererProbe() })
        defer { killed.destroy() }
        pumpMain { killed.diagnostics.loaded }
        listener.invalidate(); service.invalidateAll()
        pumpMain { killed.diagnostics.dead != nil }
        XCTAssertEqual(killed.diagnostics.dead, "the widget engine process ended")

        final class Silent: NSObject, NSXPCListenerDelegate {
            func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool { true }
        }
        let silent = Silent(), mute = NSXPCListener.anonymous()
        mute.delegate = silent; mute.resume(); defer { mute.invalidate() }
        let endpoint = mute.endpoint, rec = self.recovery!
        SandboxEngine.remoteChannelFactory = { WidgetEngineXPCChannel(endpoint: endpoint, features: $0, backend: $1, recovery: rec) }
        let hung = try WidgetHost(html: "<p>x</p>", rendererFactory: { _, _, _ in TestRendererProbe() })
        defer { hung.destroy() }
        pumpMain(WidgetEngineXPCInterface.openTimeout + 5) { hung.diagnostics.dead != nil }
        XCTAssertEqual(hung.diagnostics.dead, "the widget engine process ended")
    }

    func testPrewarmedPoolMorphEvaluateAndPointerInputThroughXPC() throws {
        EnginePool.shared.features = Self.features
        EnginePool.shared.prewarm(1)
        pumpMain(1) { false }
        let (pooled, pooledProbe) = try bootedHost("<p id='p'>pooled</p>", pools: true)
        defer { pooled.destroy(); EnginePool.shared.targetSize = 0; EnginePool.shared.drain() }
        XCTAssertTrue(pooled.diagnostics.prewarmed.contains("engine") && pooledProbe.log.contains("pooled") && pooled.diagnostics.dead == nil)

        var applied: Bool?
        pooled.morph(html: "<p id='p'>after-morph</p>") { applied = $0 }
        pumpMain { applied != nil && pooledProbe.log.contains("after-morph") }
        XCTAssertEqual(applied, true)

        var answer: String??
        pooled.evaluateInWidget("return document.getElementById('p').textContent + ':' + (1 + 2);") { answer = .some($0) }
        pumpMain { answer != nil }
        XCTAssertEqual(answer??.contains("after-morph:3"), true)

        let (linkHost, linkProbe) = try bootedHost("<a id='a' href='https://example.com/x'>x</a><script>document.getElementById('a').addEventListener('click',function(){TelegramWidget.openLink('https://example.com/again');});setTimeout(function(){TelegramWidget.openLink('https://example.com/timer');},50);</script>")
        defer { linkHost.destroy() }
        var links: [String] = []
        linkHost.onAction = { if case .openLink(let u) = $0 { links.append(u.absoluteString) } else if case .openTelegramLink(let u) = $0 { links.append(u.absoluteString) } }
        pumpMain(0.5) { false }; XCTAssertEqual(links, [])
        try sendEvent(linkProbe, ["type": "click", "targetId": 5, "clientX": 5, "clientY": 5, "button": 0, "buttons": 0, "detail": 1])
        pumpMain { !links.isEmpty }; pumpMain(0.5) { false }
        XCTAssertEqual(links.count, 1)
        XCTAssertGreaterThan(linkHost.diagnostics.diags["activation-blocked"]?.count ?? 0, 0)

        let (ptrHost, ptrProbe) = try bootedHost("<p id='p'>idle</p><script>var p=document.getElementById('p');document.addEventListener('pointerdown',function(e){p.textContent='down:'+e.isTrusted;});document.addEventListener('keydown',function(e){p.textContent='key:'+e.key;});</script>")
        defer { ptrHost.destroy() }
        pumpMain { ptrProbe.log.contains("\"listen\"") }
        let listened = ptrProbe.log.components(separatedBy: "{\"type\":\"listen\"").dropFirst().last ?? ""
        XCTAssertTrue(listened.contains("pointerdown"))
        XCTAssertFalse(listened.prefix(while: { $0 != "}" }).contains("keydown"))
        try sendEvent(ptrProbe, ["type": "pointerdown", "targetId": 5, "clientX": 5, "clientY": 5, "button": 0, "buttons": 1, "pointerId": 1, "pointerType": "mouse", "isPrimary": true])
        pumpMain { ptrProbe.log.contains("down:") }
        XCTAssertTrue(ptrProbe.log.contains("down:true"))
    }

    func testWalletRequestAndSigningResultCrossXPC() throws {
        let html = "<p id='p'>idle</p><script>document.addEventListener('click',function(){TelegramWidget.request('get-wallet',{wallet:true}).then(function(){return TelegramWidget.wallet.signData({type:'text',text:'I agree'},'sign');}).catch(function(e){console.log('wallet-result:'+e.code);});});</script>"
        let (host, probe) = try bootedHost(html) { $0.context = WidgetContext(canQuery: true, wallet: true) }
        defer { host.destroy() }
        var request: WidgetRequest?, signing: WalletCall?
        host.onRequest = { request = $0; $1(.success(WidgetRequestAnswer(result: "wallet"))) }
        host.onWallet = { signing = $0; $1(.failure(.rejected)) }
        try sendEvent(probe, ["type": "click", "targetId": 5, "clientX": 5, "clientY": 5, "button": 0, "buttons": 0, "detail": 1])
        pumpMain { host.diagnostics.logs.contains { $0.text == "wallet-result:REJECTED" } }
        XCTAssertEqual(request, WidgetRequest(data: "get-wallet", wallet: true))
        XCTAssertEqual(signing, .signData(SignDataPayload(type: .text, text: "I agree"), data: "sign"))
    }

    func testPriorityStateMachineSessionAndVisibilityThroughXPC() throws {
        var sent: [WidgetEnginePriority.Change] = []
        let priority = WidgetEnginePriority { sent.append($0) }
        priority.visible(true); XCTAssertEqual(sent, [])
        priority.started(visible: true); priority.visible(true); XCTAssertEqual(sent, [.hold])
        priority.visible(false); priority.visible(false); XCTAssertEqual(sent, [.hold, .release])
        priority.visible(true); priority.stopped(); priority.stopped(); priority.visible(true)
        XCTAssertEqual(sent, [.hold, .release, .hold, .release])
        sent = []
        let hiddenP = WidgetEnginePriority { sent.append($0) }
        hiddenP.started(visible: false); XCTAssertEqual(sent, [])
        hiddenP.visible(true); hiddenP.closed(); hiddenP.visible(false); hiddenP.visible(true)
        XCTAssertEqual(sent, [.hold])

        let conn = NSXPCConnection(listenerEndpoint: listener.endpoint); defer { conn.invalidate() }
        let session = WidgetEngineSession(connection: conn, sandboxed: true, resources: .shared, requiredBackend: nil)
        var answered: [Int] = []
        session.holdPriority { answered.append(1) }; XCTAssertTrue(session.holdsPriority)
        session.holdPriority { answered.append(2) }; XCTAssertEqual(answered, [1])
        session.releasePriority(); XCTAssertEqual(answered, [1, 2]); XCTAssertFalse(session.holdsPriority)
        session.releasePriority(); session.holdPriority { answered.append(3) }; session.close()
        XCTAssertEqual(answered, [1, 2, 3]); XCTAssertFalse(session.holdsPriority)

        let engine = SandboxEngine.make()
        engine.start(html: "<p>x</p>", config: SandboxConfig(innerWidth: 300, innerHeight: 100, devicePixelRatio: 2, theme: "light"))
        pumpMain { self.service.sessionsHoldingPriority == 1 }; XCTAssertEqual(service.sessionsHoldingPriority, 1)
        engine.setVisible(false); pumpMain { self.service.sessionsHoldingPriority == 0 }; XCTAssertEqual(service.sessionsHoldingPriority, 0)
        engine.setVisible(true); pumpMain { self.service.sessionsHoldingPriority == 1 }; XCTAssertEqual(service.sessionsHoldingPriority, 1)
        engine.terminate(); pumpMain { self.service.sessionsHoldingPriority == 0 }; XCTAssertEqual(service.sessionsHoldingPriority, 0)

        var opts = WidgetHost.Options(); opts.visible = false
        let hidden = try WidgetHost(html: "<p>x</p>", options: opts, rendererFactory: { _, _, _ in TestRendererProbe() })
        defer { hidden.destroy() }
        pumpMain { hidden.diagnostics.loaded }
        XCTAssertTrue(hidden.diagnostics.loaded); XCTAssertEqual(service.sessionsHoldingPriority, 0)
    }

    func testSilentOperationsHaveAWholeRequestDeadline() {
        let server = StubWidgetEngineService()
        server.answersPings = true
        server.answersOperations = false
        let listener = NSXPCListener.anonymous()
        listener.delegate = server
        listener.resume()
        defer { listener.invalidate() }
        let channel = WidgetEngineXPCChannel(endpoint: listener.endpoint, features: [])
        var morphed: Bool?, evaluated = false
        channel.morph(html: "<p>x</p>") { morphed = $0 }
        channel.evaluateTrusted("return 1") { _ in evaluated = true }
        pumpMain(6) { morphed != nil && evaluated }
        XCTAssertEqual(morphed, false)
        XCTAssertTrue(evaluated)
        channel.close()
    }

    func testStartConfigWireHelpersReplyFuzzingAndRemoteValidator() {
        var config = SandboxConfig(innerWidth: 300, innerHeight: 100, devicePixelRatio: 2, theme: "light")
        config.innerWidth = -1
        let archived = try? NSKeyedArchiver.archivedData(withRootObject: SandboxConfigWire(config), requiringSecureCoding: true)
        XCTAssertNil(archived.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: SandboxConfigWire.self, from: $0) })

        XCTAssertEqual(WidgetEngineXPCInterface.decode(features: WidgetEngineXPCInterface.encode(features: ["b", "a"])), ["a", "b"])
        XCTAssertEqual(WidgetEngineXPCInterface.decode(doubles: WidgetEngineXPCInterface.encode(doubles: [1, 2.5]), max: 4), [1, 2.5])
        XCTAssertNil(WidgetEngineXPCInterface.decode(doubles: Data([1, 2, 3]), max: 4))
        XCTAssertNil(WidgetEngineXPCInterface.decode(doubles: Data(count: 80), max: 4))
        XCTAssertNil(WidgetEngineXPCInterface.decode(doubles: WidgetEngineXPCInterface.encode(doubles: [.infinity]), max: 1))
        XCTAssertEqual(WidgetEngineXPCInterface.decode(doubles: (Data([0]) + WidgetEngineXPCInterface.encode(doubles: [2.5])).dropFirst(), max: 1), [2.5])
        XCTAssertEqual(WidgetEngineXPCInterface.strings(["a": "b"] as NSDictionary), ["a": "b"])
        XCTAssertNil(WidgetEngineXPCInterface.strings(["a": 1] as NSDictionary))

        let value = WidgetValidatorReply(text: "é🙂", nodes: 24, stopped: "limit", cpuMs: 1.25, diagnostics: [["test", "details"]])
        let bytes = WidgetValidatorXPCInterface.encode(value)
        XCTAssertEqual(WidgetValidatorXPCInterface.decode(WidgetValidatorReply.self, from: (Data([1, 2, 3]) + bytes).dropFirst(3), max: bytes.count), value)
        for end in 0 ..< bytes.count { XCTAssertNil(WidgetValidatorXPCInterface.decode(WidgetValidatorReply.self, from: bytes.prefix(end), max: bytes.count)) }
        XCTAssertNil(WidgetValidatorXPCInterface.decode(WidgetValidatorReply.self, from: bytes + Data([0]), max: bytes.count + 1))
        for i in bytes.indices {
            var mutation = bytes; mutation[i] ^= 0xff
            if let reply = WidgetValidatorXPCInterface.decode(WidgetValidatorReply.self, from: mutation, max: bytes.count) {
                XCTAssertEqual(WidgetValidatorXPCInterface.encode(reply), mutation)
            }
        }

        final class Delegate: NSObject, NSXPCListenerDelegate {
            func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
                c.exportedInterface = WidgetValidatorXPCInterface.service()
                c.exportedObject = WidgetValidatorSession(sandboxed: true, resources: .shared, requiredBackend: nil)
                c.resume(); return true
            }
        }
        let delegate = Delegate(), vListener = NSXPCListener.anonymous()
        vListener.delegate = delegate; vListener.resume(); defer { vListener.invalidate() }
        var diagnostics: [(String, String)] = []
        let validator = RemoteWidgetValidator(endpoint: vListener.endpoint, theme: "light", shared: false) { diagnostics.append(($0, $1)) }
        let done = expectation(description: "markLoaded")
        validator.perform {
            let before = validator.roundTrips
            validator.markLoaded(); XCTAssertEqual(validator.roundTrips, before)
            _ = validator.validateQuery("[]"); XCTAssertEqual(validator.roundTrips, before + 1)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertTrue(diagnostics.isEmpty)
        withExtendedLifetime(delegate) {}

        let answer = RemoteWidgetValidator.Answer(), payload = Data([1, 2, 3])
        XCTAssertTrue(answer.resolve(data: payload))
        XCTAssertFalse(answer.fail(error: NSError(domain: NSCocoaErrorDomain, code: NSXPCConnectionInterrupted)))
        XCTAssertFalse(answer.resolve(data: Data([4])))
        let ok = answer.result()
        XCTAssertEqual(ok.data, payload); XCTAssertNil(ok.failure); XCTAssertFalse(ok.lost)
        let failed = RemoteWidgetValidator.Answer()
        XCTAssertTrue(failed.fail(error: NSError(domain: NSCocoaErrorDomain, code: NSXPCConnectionInterrupted)))
        XCTAssertFalse(failed.resolve(data: payload))
        let bad = failed.result()
        XCTAssertNil(bad.data); XCTAssertNotNil(bad.failure); XCTAssertTrue(bad.lost)
    }
}
