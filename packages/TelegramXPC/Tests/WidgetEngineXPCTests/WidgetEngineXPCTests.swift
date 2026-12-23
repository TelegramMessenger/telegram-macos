import XCTest
import PlatformServices
import WidgetEngineContract
import WidgetRenderContract
import WidgetSandbox
import WidgetSandboxProtocol
import WidgetSandboxNova
@testable import WidgetEngineXPC
@testable import WidgetEngineServer

final class WidgetEngineXPCTests: XCTestCase {
    private static let features: Set<String> = ["binaryOps", "canvasWords", "webAnimations", "morphUpdates"]
    private var rig: WidgetEngineRig!
    private var service: WidgetEngineService!
    private var recovery: WidgetEngineRecovery!

    override class func setUp() { super.setUp(); QuickJSBackend.useNovaEverywhere() }

    override func setUp() {
        service = WidgetEngineService(resources: .shared)
        service.requiresSandbox = false
        rig = WidgetEngineRig(service)
        recovery = WidgetEngineRecovery()
        connect(rig)
    }

    override func tearDown() { SandboxEngine.remoteChannelFactory = nil }

    private func connect(_ rig: WidgetEngineRig, openTimeout: TimeInterval = WidgetEngineXPCChannel.openTimeout) {
        let channels = rig.channels, recovery = self.recovery!
        SandboxEngine.remoteChannelFactory = {
            let channel = WidgetEngineXPCChannel(channels: channels, features: $0, backend: $1, recovery: recovery)
            channel.openTimeout = openTimeout
            return channel
        }
    }

    private func connect(answering answer: @escaping (IsolatedChannel, IsolatedChannel.Message) -> Void) {
        connect(WidgetEngineRig { _, channel in
            IsolatedChannel.Handlers(onMessage: { [weak channel] message in channel.map { answer($0, message) } }, onEnd: {})
        }, openTimeout: 0.5)
    }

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
        for generation: UInt64 in [101, 102] {
            let session = WidgetEngineRecoverySession(scope: "culprit", recovery: recovery)
            session.opened(generation: generation)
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
            rig.crash()
            pumpMain { hosts.allSatisfy { $0.diagnostics.dead != nil } }
        }

        let killed = try WidgetHost(html: "<p id='p'>x</p><script>setInterval(function(){document.getElementById('p').textContent=Date.now();},20);</script>", rendererFactory: { _, _, _ in TestRendererProbe() })
        defer { killed.destroy() }
        pumpMain { killed.diagnostics.loaded }
        rig.crash()
        pumpMain { killed.diagnostics.dead != nil }
        XCTAssertEqual(killed.diagnostics.dead, "the widget engine process ended")

        connect(answering: { _, _ in })
        let hung = try WidgetHost(html: "<p>x</p>", rendererFactory: { _, _, _ in TestRendererProbe() })
        defer { hung.destroy() }
        pumpMain { hung.diagnostics.dead != nil }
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

        let engine = SandboxEngine.make()
        engine.start(html: "<p>x</p>", config: SandboxConfig(innerWidth: 300, innerHeight: 100, devicePixelRatio: 2, theme: "light"))
        pumpMain { self.rig.holdsPriority }; XCTAssertTrue(rig.holdsPriority)
        engine.setVisible(false); pumpMain { !self.rig.holdsPriority }; XCTAssertFalse(rig.holdsPriority)
        engine.setVisible(true); pumpMain { self.rig.holdsPriority }; XCTAssertTrue(rig.holdsPriority)
        engine.terminate(); pumpMain { !self.rig.holdsPriority }; XCTAssertFalse(rig.holdsPriority)

        var opts = WidgetHost.Options(); opts.visible = false
        let hidden = try WidgetHost(html: "<p>x</p>", options: opts, rendererFactory: { _, _, _ in TestRendererProbe() })
        defer { hidden.destroy() }
        pumpMain { hidden.diagnostics.loaded }
        XCTAssertTrue(hidden.diagnostics.loaded); XCTAssertFalse(rig.holdsPriority)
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

    func testStartConfigWireAndRemoteValidator() {
        func start(_ config: SandboxConfig) -> SandboxConfig? {
            guard case let .message(.start(_, read))? = WidgetEngineWire.input(WidgetEngineWire.encode(.start(html: "", config: WidgetEngineConfiguration(config)))) else { return nil }
            return SandboxConfig(read)
        }
        func text(_ config: SandboxConfig?) -> String {
            var text = ""
            dump(config, to: &text)
            return text.split(separator: "\n").sorted().joined(separator: "\n")
        }
        let plain = SandboxConfig(innerWidth: 300, innerHeight: 100, devicePixelRatio: 2, theme: "light")
        var full = SandboxConfig(innerWidth: 301, innerHeight: 101, devicePixelRatio: 3, theme: "dark")
        (full.memoryLimitBytes, full.maxTimers, full.visible, full.policy) = (1 << 20, 7, false, .compat)
        (full.cpuLimitMs, full.cpuQuotaMs, full.cpuQuotaWindowMs, full.cpuKillAfterMs, full.mainThreadQuotaMs) = (11, 12, 13, 14, 15)
        (full.features, full.themeParams, full.locale) = (["canvasWords"], ["key": "value"], "ru")
        full.contentSafeArea = WidgetContentSafeArea(top: 1, right: 2, bottom: 3, left: 4, cornerLeft: 5, cornerRight: 6)
        (full.storage, full.data) = (WidgetStorage(local: ["l": "1"], session: ["s": "2"]), WidgetData(chatData: "chat", publicData: "public"))
        full.context = WidgetContext(isCopy: true, canQuery: true, backgroundQuery: true, chatType: .supergroup,
                                     viewer: WidgetViewer(id: 9, firstName: "A", lastName: "B", username: "c", isPremium: true), preview: true, wallet: true, surface: .profile)
        for config in [plain, full] { XCTAssertEqual(text(start(config)), text(config)) }
        for damage in [{ $0.innerWidth = -1 }, { $0.devicePixelRatio = .nan }, { $0.maxTimers = -1 }] as [(inout SandboxConfig) -> Void] {
            var config = plain
            damage(&config)
            XCTAssertNil(start(config))
        }

        var diagnostics: [(String, String)] = []
        let validator = RemoteWidgetValidator(channels: rig.channels, theme: "light", shared: false) { diagnostics.append(($0, $1)) }
        let done = expectation(description: "markLoaded")
        validator.perform {
            let before = validator.roundTrips
            validator.markLoaded(); XCTAssertEqual(validator.roundTrips, before)
            _ = validator.validateQuery("[]"); XCTAssertEqual(validator.roundTrips, before + 1)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertTrue(diagnostics.isEmpty)
    }

    func testHostileEngineMessagesEndTheWidget() throws {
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
            connect { channel, message in
                guard let reply = message.reply else { return }
                reply(WidgetEngineWire.encode(text: nil))
                attack(channel)
            }
            let host = try WidgetHost(html: "<p>x</p>", rendererFactory: { _, _, _ in TestRendererProbe() })
            defer { host.destroy() }
            pumpMain { host.diagnostics.dead != nil }
            XCTAssertNotNil(host.diagnostics.dead, name)
            XCTAssertFalse(host.diagnostics.loaded, name)
        }

        for answer in [Data(), Data([2]), WidgetEngineWire.encode(flag: true) + Data([0]), WidgetEngineWire.encode(text: String(repeating: "x", count: 5000))] {
            connect { $1.reply?(answer) }
            let host = try WidgetHost(html: "<p>x</p>", rendererFactory: { _, _, _ in TestRendererProbe() })
            defer { host.destroy() }
            pumpMain { host.diagnostics.dead != nil }
            XCTAssertLessThanOrEqual(try XCTUnwrap(host.diagnostics.dead).utf8.count, 4096)
        }
    }

    func testTheServiceClosesASessionThatSendsUnreadableMessages() {
        let hostile: [(WidgetServiceRole, String, (IsolatedChannel) -> Void)] = [
            (.engine, "unknown kind", { $0.send(999) }),
            (.engine, "truncated start", { $0.send(WidgetEngineWire.input, Data([9, 0])) }),
            (.engine, "forged configuration", {
                var configuration = WidgetEngineConfiguration(width: 320, height: 200, scale: 2, theme: "light")
                configuration.memoryLimitBytes = 0
                $0.send(WidgetEngineWire.input, WidgetEngineWire.encode(.start(html: "<p>", config: configuration)))
            }),
            (.engine, "call without a reply", { $0.send(WidgetEngineWire.input, WidgetEngineWire.encode(.evaluate("1"))) }),
            (.engine, "start as a call", { $0.call(WidgetEngineWire.input, WidgetEngineWire.encode(.prewarm)) { _ in } }),
            (.engine, "ping with a payload", { $0.call(WidgetEngineWire.ping, Data([1])) { _ in } }),
            (.engine, "message as a call", { $0.call(999) { _ in } }),
            (.validator, "unknown kind", { $0.send(999) }),
            (.validator, "call without a reply", { $0.send(WidgetValidatorCall.call.rawValue) }),
            (.validator, "truncated open", { $0.call(WidgetValidatorCall.open.rawValue, Data([1])) { _ in } }),
        ]
        let bystander = rig.channels.open(.validator)
        for (role, name, attack) in hostile {
            var hasEnded = false
            let channel = rig.channels.open(role, onEnd: { DispatchQueue.main.async { hasEnded = true } })
            attack(channel)
            pumpMain { hasEnded }
            XCTAssertTrue(hasEnded, name)
        }
        XCTAssertNotNil(bystander.callAndWait(WidgetValidatorCall.open.rawValue, WidgetValidatorCall.encodeOpen(theme: "light", shared: false, icons: false), timeout: 5))
        XCTAssertEqual(rig.launches, 1)
    }
}
