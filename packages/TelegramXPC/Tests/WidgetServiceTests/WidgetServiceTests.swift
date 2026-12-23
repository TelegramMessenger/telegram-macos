import Foundation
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
    private final class Calls: NSObject, WidgetServiceClientXPC {
        func taskStarted() {}; func taskCompleted() {}; func ops(_ json: String, canvas: Data?) {}
        func binaryOps(words: Data, strings: Data, canvas: Data?) {}; func query(_ json: String, reply: @escaping (String, Data?) -> Void) { reply("{}", nil) }
        func listen(_ json: String) {}; func preventDefault(_ json: String) {}; func anim(_ json: String) {}; func requestsFrame() {}
        func log(_ level: String, text: String) {}; func diag(_ kind: String, detail: String) {}; func bridge(_ method: String, args: Data) {}
        func copyText(_ text: String) {}; func request(_ id: Int, data: String, wallet: Bool) {}; func wallet(_ id: Int, payload: Data) {}
        func storage(_ payload: Data) {}; func resizeAnchor(_ edge: String) {}; func watchesPublicData(_ on: Bool) {}
        func loaded() {}; func stats(_ values: Data) {}; func died(_ reason: String) {}; func preparedMessage(_ payload: Data, sourceBytes: Int) {}
        func reset() {}; func surface(_ slot: Int, surface: IOSurface) {}; func state(_ data: Data) {}; func surfaces(_ data: Data) {}
        func frame(_ number: Int, slot: Int, width: Double, height: Double, top: Double, sizes: Int) {}
        func menu(_ data: Data, reply: @escaping (Int) -> Void) { reply(-1) }
    }

    private var rig: WidgetServiceTestRig!
    private let scripted = "<div id='d'>a</div><canvas id='c' width='10' height='10'></canvas><script>var d=document.getElementById('d');d.style.height='50px';d.textContent='h:'+d.offsetHeight;var c=document.getElementById('c').getContext('2d');c.fillStyle='#f00';c.fillRect(0,0,5,5);</script>"

    override func setUp() { rig = WidgetServiceTestRig() }
    override func tearDown() { rig.tearDown() }

    private static func text(_ batch: TrustedValidator.RenderBatch) -> String {
        switch batch { case .empty: return "[]"; case .json(let j): return j; case .ops(let o): return WidgetOp.json(o) }
    }

    private func rawConnection() -> (NSXPCConnection, WidgetServiceXPC, () -> Bool) {
        let c = NSXPCConnection(listenerEndpoint: rig.endpoint)
        c.remoteObjectInterface = WidgetServiceXPCInterface.service()
        c.exportedInterface = WidgetServiceXPCInterface.client()
        c.exportedObject = Calls()
        var invalidated = false
        c.invalidationHandler = { invalidated = true }; c.interruptionHandler = { invalidated = true }
        c.resume()
        return (c, c.remoteObjectProxyWithErrorHandler { _ in } as! WidgetServiceXPC, { invalidated })
    }

    func testEngineAndValidatorRunInOneServiceAndMatchInProcessValidator() throws {
        let probe = ServiceRendererProbe()
        var options = WidgetHost.Options(); options.features = ["binaryOps", "canvasWords", "webAnimations"]; options.asyncValidation = true
        let host = try WidgetHost(html: scripted, options: options, rendererFactory: { _, _, _ in probe })
        defer { host.destroy() }
        pumpWidgetMain { host.diagnostics.loaded && host.diagnostics.rendered && probe.log.contains("h:20") }
        XCTAssertNil(host.diagnostics.dead); XCTAssertTrue(probe.log.contains("h:20") && probe.log.contains("fillRect"))
        XCTAssertTrue(rig.service.openSessions.contains(.engine) && rig.service.openSessions.contains(.validator))

        let local = try TrustedValidator(theme: "light", onDiag: { _, _ in })
        let remote = RemoteWidgetValidator(endpoint: rig.endpoint, theme: "light", shared: false) { _, _ in }
        let batches = [
            "[{\"op\":\"create\",\"id\":2,\"tag\":\"div\"},{\"op\":\"append\",\"parent\":1,\"id\":2},{\"op\":\"style\",\"id\":2,\"name\":\"color\",\"value\":\"red\"},{\"op\":\"text\",\"id\":2,\"value\":\"hi\"}]",
            "[{\"op\":\"create\",\"id\":3,\"tag\":\"script\"},{\"op\":\"attr\",\"id\":2,\"name\":\"onclick\",\"value\":\"x()\"},{\"op\":\"style\",\"id\":2,\"name\":\"background\",\"value\":\"url(https://example.com/a.png)\"}]",
        ]
        var answers: [(String, String, Int, Int)] = []
        let done = expectation(description: "validated")
        remote.perform {
            for b in batches {
                let l = local.processOpsForRenderer(b, canvas: [:], typed: false), r = remote.processOpsForRenderer(b, canvas: [:], typed: false)
                answers.append((Self.text(l), Self.text(r), local.nodeCount, remote.nodeCount))
            }
            XCTAssertEqual(local.validateListen("[\"click\",\"bogus\"]"), remote.validateListen("[\"click\",\"bogus\"]"))
            XCTAssertEqual(local.validateQuery("{\"q\":\"rect\",\"id\":2}"), remote.validateQuery("{\"q\":\"rect\",\"id\":2}"))
            XCTAssertEqual(local.setTheme("dark"), remote.setTheme("dark"))
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        for (l, r, ln, rn) in answers { XCTAssertEqual(l, r); XCTAssertEqual(ln, rn) }
        XCTAssertTrue(remote.isAlive && remote.stopped == nil)
    }

    func testSlowSilentAndMainThreadValidatorsFailClosed() throws {
        let silent = StubValidatorService(); defer { silent.invalidate() }
        WidgetValidators.factory = { theme, _, shared, onDiag in RemoteWidgetValidator(endpoint: silent.endpoint, theme: theme, shared: shared, timeout: 10, onDiag: onDiag) }
        var options = WidgetHost.Options(); options.asyncValidation = true
        let host = try WidgetHost(html: "<div>a</div>", options: options, rendererFactory: { _, _, _ in ServiceRendererProbe() })
        defer { host.destroy() }
        let engine = try XCTUnwrap(Mirror(reflecting: host).children.first { $0.label == "engine" }?.value as? SandboxEngine)
        let batch = "[" + Array(repeating: "{\"op\":\"text\",\"id\":2,\"text\":\"" + String(repeating: "x", count: 1 << 16) + "\"}", count: 8).joined(separator: ",") + "]"
        for _ in 0 ..< (WidgetHost.maxPendingBatches + 8) { host.engine(engine, ops: batch, canvas: [:]) }
        let pending = host.pendingValidation
        pumpWidgetMain(3) { host.diagnostics.dead != nil }
        XCTAssertLessThanOrEqual(pending.batches, WidgetHost.maxPendingBatches)
        XCTAssertEqual(host.diagnostics.dead, WidgetHost.backlogReason)

        let remote = RemoteWidgetValidator(endpoint: silent.endpoint, theme: "light", shared: false, timeout: 0.5) { _, _ in }
        var resultBatch: TrustedValidator.RenderBatch?, elapsed: TimeInterval = 0
        let done = expectation(description: "deadline")
        remote.perform {
            let started = Date()
            resultBatch = remote.processOpsForRenderer("[{\"op\":\"create\",\"id\":2,\"tag\":\"div\"}]", canvas: [:], typed: true)
            elapsed = Date().timeIntervalSince(started); done.fulfill()
        }
        wait(for: [done], timeout: 5); XCTAssertLessThan(elapsed, 2)
        if case .empty = resultBatch {} else { XCTFail("silent validator let ops through") }
        XCTAssertFalse(remote.isAlive); XCTAssertNotNil(remote.stopped)
        let later = expectation(description: "dead instant")
        remote.perform { let s = Date(); XCTAssertNil(remote.validateQuery("{\"q\":\"viewport\"}")); XCTAssertLessThan(Date().timeIntervalSince(s), 0.1); later.fulfill() }
        wait(for: [later], timeout: 2)

        let mainRemote = RemoteWidgetValidator(endpoint: silent.endpoint, theme: "light", shared: false, timeout: 30) { _, _ in }
        let t0 = Date()
        XCTAssertEqual(mainRemote.validateListen("[\"click\"]"), "[]")
        mainRemote.setPolicy(.strict); mainRemote.useNativeModel(true); mainRemote.setNativeScrolling(false); mainRemote.warmStylesheets(["a{color:red}"])
        XCTAssertLessThan(Date().timeIntervalSince(t0), 0.2); XCTAssertNotNil(mainRemote.stopped)
    }

    func testConnectionRoleIsolationAndSetVisibleUnbound() {
        let (c1, p1, inv1) = rawConnection(); defer { c1.invalidate() }
        p1.setVisible(true)
        var engineOpened: String? = "pending", renderOpened: String? = "pending"
        p1.open(features: "", backend: QuickJSBackend.nova.rawValue) { engineOpened = $0 }
        pumpWidgetMain { engineOpened != "pending" }
        XCTAssertNil(engineOpened); XCTAssertEqual(rig.service.openSessions.compactMap { $0 }, [.engine])
        p1.open(theme: "light", width: 320, scale: 2, settings: Data()) { renderOpened = $0 }
        pumpWidgetMain { inv1() }
        XCTAssertTrue(inv1()); XCTAssertNotEqual(renderOpened, nil); XCTAssertFalse(rig.service.renders.hasSessions)

        let (c2, p2, inv2) = rawConnection(); defer { c2.invalidate() }
        var vOpened: String? = "pending"
        p2.validatorOpen(theme: "light", shared: false, icons: false) { vOpened = $0 }
        pumpWidgetMain { vOpened != "pending" }; XCTAssertNil(vOpened)
        p2.start(html: "<p>x</p>", config: SandboxConfigWire(SandboxConfig(innerWidth: 300, innerHeight: 100, devicePixelRatio: 2, theme: "light")))
        pumpWidgetMain { inv2() }
        XCTAssertTrue(inv2()); XCTAssertEqual(rig.service.engines.sessionsHoldingPriority, 0); XCTAssertFalse(rig.service.openSessions.contains(.engine))

        let (c3, p3, inv3) = rawConnection(); defer { c3.invalidate() }
        p3.setVisible(true); p3.setVisible(false)
        var answered = false
        p3.validatorOpen(theme: "light", shared: false, icons: false) { _ in answered = true }
        pumpWidgetMain { answered }; XCTAssertFalse(inv3()); XCTAssertEqual(rig.service.openSessions.compactMap { $0 }, [.validator])
    }

    func testEveryPartRestartsAfterTheServiceDrops() throws {
        var options = WidgetHost.Options(); options.asyncValidation = true
        let first = try WidgetHost(html: scripted, options: options, rendererFactory: { _, _, _ in ServiceRendererProbe() })
        pumpWidgetMain { first.diagnostics.loaded && first.diagnostics.rendered }; XCTAssertNil(first.diagnostics.dead)
        let window = WidgetServiceTestRig.offscreenWindow(rect: NSRect(x: 100, y: 100, width: 400, height: 400)); defer { window.close() }
        var renderer: RemoteWidgetRenderer?
        let drawn = try WidgetHost(html: "<p style='background:#00f;height:80px'>x</p>", theme: WidgetTheme(), width: 320, options: options, rendererFactory: { _, theme, width in
            let made = RemoteWidgetRenderer(theme: theme, width: width)!; renderer = made; return made
        })
        drawn.view.frame = NSRect(x: 0, y: 0, width: 320, height: 200); window.contentView?.addSubview(drawn.view)
        let remote = try XCTUnwrap(renderer)
        pumpWidgetMain(20) { remote.framesShown > 0 }; XCTAssertGreaterThan(remote.framesShown, 0, remote.deathReason ?? "")
        var rendererDied: String?; remote.onDied = { rendererDied = $0 }
        rig.service.invalidateAll()
        pumpWidgetMain { first.diagnostics.dead != nil && rendererDied != nil }
        XCTAssertEqual(first.diagnostics.dead, RemoteWidgetValidator.serviceEnded); XCTAssertNotNil(rendererDied)
        first.destroy(); drawn.destroy()
        let second = try WidgetHost(html: scripted, options: options, rendererFactory: { _, _, _ in ServiceRendererProbe() })
        defer { second.destroy() }
        pumpWidgetMain { second.diagnostics.loaded && second.diagnostics.rendered }
        XCTAssertNil(second.diagnostics.dead); XCTAssertTrue(second.diagnostics.loaded)
    }
}
