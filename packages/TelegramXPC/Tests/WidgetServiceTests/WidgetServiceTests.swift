import Foundation
import PlatformServices
import WidgetEngineContract
import WidgetRenderContract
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
    private var rig: WidgetServiceTestRig!
    private let scripted = "<div id='d'>a</div><canvas id='c' width='10' height='10'></canvas><script>var d=document.getElementById('d');d.style.height='50px';d.textContent='h:'+d.offsetHeight;var c=document.getElementById('c').getContext('2d');c.fillStyle='#f00';c.fillRect(0,0,5,5);</script>"

    override func setUp() { rig = WidgetServiceTestRig() }
    override func tearDown() { rig.tearDown() }

    private static func text(_ batch: TrustedValidator.RenderBatch) -> String {
        switch batch { case .empty: return "[]"; case .json(let j): return j; case .ops(let o): return WidgetOp.json(o) }
    }

    func testEngineAndValidatorRunInOneServiceAndMatchInProcessValidator() throws {
        let probe = ServiceRendererProbe()
        var options = WidgetHost.Options(); options.features = ["binaryOps", "canvasWords", "webAnimations"]; options.asyncValidation = true
        let host = try WidgetHost(html: scripted, options: options, rendererFactory: { _, _, _ in probe })
        defer { host.destroy() }
        pumpWidgetMain { host.diagnostics.loaded && host.diagnostics.rendered && probe.log.contains("h:20") }
        XCTAssertNil(host.diagnostics.dead); XCTAssertTrue(probe.log.contains("h:20") && probe.log.contains("fillRect"))
        XCTAssertEqual(rig.channels.openCount, 2)
        XCTAssertEqual(rig.launches, 1)

        let local = try TrustedValidator(theme: "light", onDiag: { _, _ in })
        let remote = RemoteWidgetValidator(channels: rig.channels, theme: "light", shared: false) { _, _ in }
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
        let silent = StubValidatorService()
        WidgetValidators.factory = { theme, _, shared, onDiag in RemoteWidgetValidator(channels: silent.channels, theme: theme, shared: shared, timeout: 10, onDiag: onDiag) }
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

        let remote = RemoteWidgetValidator(channels: silent.channels, theme: "light", shared: false, timeout: 0.5) { _, _ in }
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

        let mainRemote = RemoteWidgetValidator(channels: silent.channels, theme: "light", shared: false, timeout: 30) { _, _ in }
        let t0 = Date()
        XCTAssertEqual(mainRemote.validateListen("[\"click\"]"), "[]")
        mainRemote.setPolicy(.strict); mainRemote.useNativeModel(true); mainRemote.setNativeScrolling(false); mainRemote.warmStylesheets(["a{color:red}"])
        XCTAssertLessThan(Date().timeIntervalSince(t0), 0.2); XCTAssertNotNil(mainRemote.stopped)
    }

    func testARoleIsFixedWhenItsChannelOpensAndAHostileChannelEndsAlone() {
        let render = WidgetRenderServiceChannel.self
        let survivor = RemoteWidgetValidator(channels: rig.channels, theme: "light", shared: false) { _, _ in }
        let open = WidgetEngineWire.encodeOpen(features: "", backend: QuickJSBackend.nova.rawValue)
        let hostile: [(String, (_ onEnd: @escaping () -> Void) -> IsolatedChannel)] = [
            ("unknown role", { self.rig.channels.open(9, onMessage: { _ in }, onEnd: $0) }),
            ("role with a payload", { self.rig.channels.open(WidgetServiceRole.engine.rawValue, Data([1]), onMessage: { _ in }, onEnd: $0) }),
            ("engine call on a renderer", { end in
                let channel = self.rig.channels.open(.renderer, onEnd: end)
                channel.call(WidgetEngineWire.input, open) { XCTAssertNil($0) }
                return channel
            }),
            ("engine call on a validator", { end in
                let channel = self.rig.channels.open(.validator, onEnd: end)
                channel.call(WidgetEngineWire.input, open) { XCTAssertNil($0) }
                return channel
            }),
            ("renderer open on an engine", { end in
                let channel = self.rig.channels.open(.engine, onEnd: end)
                render.init(channel).open(theme: "light", width: 320, scale: 2, settings: Data()) { XCTAssertNotNil($0) }
                return channel
            }),
        ]
        for (name, attack) in hostile {
            var hasEnded = false
            let channel = attack { DispatchQueue.main.async { hasEnded = true } }
            pumpWidgetMain { hasEnded }
            XCTAssertTrue(hasEnded, name)
            XCTAssertFalse(channel.isOpen, name)
        }
        let answered = expectation(description: "survivor")
        survivor.perform {
            XCTAssertEqual(survivor.validateListen("[\"click\"]"), "[\"click\"]")
            answered.fulfill()
        }
        wait(for: [answered], timeout: 10)
        XCTAssertTrue(survivor.isAlive)
        XCTAssertEqual(rig.launches, 1)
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
        rig.crash()
        pumpWidgetMain { first.diagnostics.dead != nil && rendererDied != nil }
        XCTAssertEqual(first.diagnostics.dead, RemoteWidgetValidator.serviceEnded); XCTAssertNotNil(rendererDied)
        first.destroy(); drawn.destroy()
        let second = try WidgetHost(html: scripted, options: options, rendererFactory: { _, _, _ in ServiceRendererProbe() })
        defer { second.destroy() }
        pumpWidgetMain { second.diagnostics.loaded && second.diagnostics.rendered }
        XCTAssertNil(second.diagnostics.dead); XCTAssertTrue(second.diagnostics.loaded)
        XCTAssertEqual(rig.launches, 2)
    }
}
