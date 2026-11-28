import AppKit
import IOSurface
import XCTest
import WidgetSandbox
import WidgetSandboxNova
@testable import WidgetRenderXPC
@testable import WidgetRenderServer

final class Recheck5Probes: XCTestCase {
    private var listener: NSXPCListener!
    private var service: WidgetRenderService!

    override class func setUp() {
        super.setUp()
        QuickJSBackend.useNovaEverywhere()
    }

    override func setUpWithError() throws {
        service = WidgetRenderService()
        service.requiresSandbox = false
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        RemoteWidgetRenderer.endpoint = listener.endpoint
    }

    override func tearDownWithError() throws {
        listener.invalidate()
        RemoteWidgetRenderer.endpoint = nil
    }

    private static func makeSurface(_ w: Int, _ h: Int) -> IOSurface {
        return IOSurface(properties: [.width: w, .height: h, .bytesPerElement: 4, .bytesPerRow: w * 4, .pixelFormat: kCVPixelFormatType_32BGRA])!
    }

    private func window() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 400, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.orderFrontRegardless()
        return window
    }

    private func makeHost(window: NSWindow) throws -> (WidgetHost, RemoteWidgetRenderer) {
        var made: RemoteWidgetRenderer?
        var options = WidgetHost.Options()
        options.asyncValidation = true
        let host = try WidgetHost(html: "<div style='height:200px'>a</div>", theme: WidgetTheme(), width: 320, options: options, rendererFactory: { _, theme, width in
            let renderer = RemoteWidgetRenderer(theme: theme, width: width)!
            made = renderer
            return renderer
        })
        host.view.frame = NSRect(x: 0, y: 0, width: 320, height: 300)
        window.contentView?.addSubview(host.view)
        return (host, try XCTUnwrap(made))
    }

    private func stateFlood(_ receiver: Receiver, stop: Atomic, pendingCap: Int = 900) {
        let datas = (0..<2).map { i -> Data in
            var s = WidgetRenderState()
            s.selectedText = i == 0 ? "a" : "b"
            return WidgetRenderXPCInterface.encode(s)
        }
        Thread.detachNewThread {
            var i = 0
            while !stop.value {
                if receiver.budget.pending.blocks >= pendingCap {
                    Thread.sleep(forTimeInterval: 0.0001)
                    continue
                }
                receiver.state(datas[i & 1])
                i += 1
            }
        }
    }

    private func messageFlood(_ receiver: Receiver, stop: Atomic) {
        let ev = "{\"type\":\"event\",\"trusted\":false,\"ev\":{\"type\":\"keydown\",\"key\":\"a\"}}"
        Thread.detachNewThread {
            var next = CACurrentMediaTime()
            while !stop.value {
                receiver.message(ev)
                next += 1.0 / 1900
                let wait = next - CACurrentMediaTime()
                if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            }
        }
    }

    func testGraceSingleWidgetFlood() throws {
        let w = window()
        defer { w.orderOut(nil) }
        let (host, renderer) = try makeHost(window: w)
        defer { host.destroy() }
        let receiver = renderer.receiver
        let stop = Atomic()
        stateFlood(receiver, stop: stop)
        messageFlood(receiver, stop: stop)
        let m = Recheck4Probes.mainLoad(1.9)
        let meter = host.mainMeter
        let usage = meter?.usage(over: 2, now: CACurrentMediaTime()).time ?? -1
        let after = Recheck4Probes.mainLoad(1.5)
        stop.value = true
        _ = Recheck4Probes.mainLoad(0.3)
        let tripped = meter?.tripped == true || renderer.deathReason != nil || receiver.budget.isTripped
        XCTAssertTrue(tripped || (m.0 < 150 && after.0 < 150), "a flood from the open held \(Int(m.0)) then \(Int(after.0)) ms/s")
        XCTAssertLessThan(after.1, 250)
        print("R5-GRACE single widget, state()+message() flood from open: grace 1.9 s main \(String(format: "%.0f", m.0)) ms/s worst gap \(String(format: "%.1f", m.1)) ms, meter charged \(String(format: "%.1f", usage * 1000)) ms; after grace main \(String(format: "%.0f", after.0)) ms/s worst \(String(format: "%.1f", after.1)) ms, tripped \(meter?.tripped == true), renderer died \(renderer.deathReason ?? "no"), budget tripped \(receiver.budget.isTripped)")
    }

    func testGraceChainByRestart() throws {
        let w = window()
        defer { w.orderOut(nil) }
        var log: [String] = []
        var busy: [Double] = []
        var worst: Double = 0
        let start = CACurrentMediaTime()
        for round in 0..<4 {
            let (host, renderer) = try makeHost(window: w)
            let receiver = renderer.receiver
            let stop = Atomic()
            stateFlood(receiver, stop: stop)
            messageFlood(receiver, stop: stop)
            var spent: Double = 0
            var tripAt: Double = -1
            let opened = CACurrentMediaTime()
            while CACurrentMediaTime() - opened < 4 {
                let m = Recheck4Probes.mainLoad(0.1)
                busy.append(m.0)
                worst = max(worst, m.1)
                spent += 0.1
                if host.mainMeter?.tripped == true || renderer.deathReason != nil {
                    tripAt = CACurrentMediaTime() - opened
                    break
                }
            }
            stop.value = true
            log.append("round \(round): ended at \(String(format: "%.2f", tripAt)) s, died \(renderer.deathReason ?? "no")")
            host.destroy()
            host.view.removeFromSuperview()
        }
        let total = CACurrentMediaTime() - start
        let avg = busy.reduce(0, +) / Double(busy.count)
        log.forEach { print("R5-CHAIN \($0)") }
        XCTAssertLessThan(avg, 150, "chained opens held the main thread")
        print("R5-CHAIN 4 hosts back to back (open, flood, trip, reopen): \(String(format: "%.1f", total)) s, main avg \(String(format: "%.0f", avg)) ms/s, worst gap \(String(format: "%.1f", worst)) ms")
    }

    func testGlobalIgnoresGracedWidgets() {
        let base: CFTimeInterval = 900_000
        let steady = (0..<3).map { MainTimeMeter(label: "steady\($0)") }
        for (i, m) in steady.enumerated() { m.record(0.0001, now: base - 10 + Double(i) * 0.001) }
        let graced = MainTimeMeter(label: "graced")
        var t = 0.0
        var busy = 0.0
        graced.record(0.05, now: base)
        busy += 0.05
        while t < 1.9 {
            for m in steady { m.record(0.0039, now: base + t + 0.001) ; busy += 0.0039 }
            graced.record(0.05, now: base + t + 0.06)
            busy += 0.05
            t += 0.1
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        print("R5-GLOBAL 3 widgets at 39 ms/s past grace + 1 graced widget at 500 ms/s: total \(String(format: "%.0f", busy / 2 * 1000)) ms/s, tripped \(steady.filter { $0.tripped }.count + (graced.tripped ? 1 : 0)) of 4")
        let late = MainTimeMeter(label: "late-start")
        late.record(0.5, now: base + 100)
        late.record(0.5, now: base + 100.6)
        late.record(0.5, now: base + 101.2)
        late.record(0.4, now: base + 101.7)
        print("R5-GRACE single-block: 4 blocks 0.4-0.5 s each inside the first 2 s, tripped \(late.tripped)")
        XCTAssertTrue(late.tripped)
        XCTAssertGreaterThan(steady.filter { $0.tripped }.count + (graced.tripped ? 1 : 0), 0, "a graced widget at 500 ms/s went unnoticed")
    }

    func testWarmReceiverFlood() throws {
        let receiver = Receiver()
        let delegate = R4ClientListener(receiver)
        let l = NSXPCListener.anonymous()
        l.delegate = delegate
        l.resume()
        defer { l.invalidate() }
        let c = NSXPCConnection(listenerEndpoint: l.endpoint)
        c.remoteObjectInterface = WidgetRenderXPCInterface.client()
        c.resume()
        defer { c.invalidate() }
        let proxy = c.remoteObjectProxy as! WidgetRenderClientXPC
        let data = WidgetRenderXPCInterface.encode(WidgetRenderState())
        let surfaces = WidgetRenderXPCInterface.encode([WidgetRemoteSurface]())
        let stop = Atomic()
        var sent = 0
        Thread.detachNewThread {
            var next = CACurrentMediaTime()
            while !stop.value {
                autoreleasepool {
                    for _ in 0..<32 { proxy.state(data); proxy.surfaces(surfaces) }
                }
                sent += 64
                next += 64 / 60_000.0
                let wait = next - CACurrentMediaTime()
                if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            }
        }
        let m = Recheck4Probes.mainLoad(4)
        stop.value = true
        _ = Recheck4Probes.mainLoad(0.5)
        XCTAssertLessThan(m.0, 80, "the prewarm connection fed the main thread")
        print("R5-WARM owner-less Receiver (prewarm connection) state()+surfaces() flood over NSXPC: ~\(sent / 4) msgs/s, main busy \(String(format: "%.0f", m.0)) ms/s, worst gap \(String(format: "%.1f", m.1)) ms, budget tripped \(receiver.budget.isTripped)")
    }

    func testWarmReceiverStateDirect() throws {
        let receiver = Receiver()
        let stop = Atomic()
        stateFlood(receiver, stop: stop)
        let m = Recheck4Probes.mainLoad(3)
        stop.value = true
        _ = Recheck4Probes.mainLoad(0.3)
        XCTAssertLessThan(m.0, 80)
        print("R5-WARM owner-less Receiver state() flood (direct, pending<900): main busy \(String(format: "%.0f", m.0)) ms/s, worst gap \(String(format: "%.1f", m.1)) ms, budget tripped \(receiver.budget.isTripped)")
    }

    func testCoalescingOrder() throws {
        let w = window()
        defer { w.orderOut(nil) }
        let (host, renderer) = try makeHost(window: w)
        defer { host.destroy() }
        _ = Recheck4Probes.mainLoad(0.8)
        let receiver = renderer.receiver
        let a = Self.makeSurface(640, 600)
        let b = Self.makeSurface(640, 600)
        let c = Self.makeSurface(320, 100)
        func drain() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        drain()
        receiver.surface(0, surface: a)
        receiver.reset()
        receiver.frame(1, slot: 0, width: 320, height: 300, top: 0, sizes: 0)
        let shown0 = renderer.framesShown
        drain()
        print("R5-ORDER surface(0,A) reset frame(0): held \(renderer.heldSurfaces), frame shown \(renderer.framesShown - shown0), shown A \(renderer.shownSurface === a)")
        receiver.reset()
        receiver.surface(0, surface: b)
        receiver.frame(2, slot: 0, width: 320, height: 300, top: 0, sizes: 0)
        let shown1 = renderer.framesShown
        drain()
        print("R5-ORDER reset surface(0,B) frame(0): held \(renderer.heldSurfaces), frame shown \(renderer.framesShown - shown1), shown B \(renderer.shownSurface === b)")
        receiver.surface(1, surface: a)
        receiver.frame(3, slot: 1, width: 320, height: 300, top: 0, sizes: 0)
        receiver.surface(1, surface: c)
        let shown2 = renderer.framesShown
        drain()
        XCTAssertFalse(renderer.shownSurface === c && renderer.framesShown > shown2, "a frame meant for A was shown on C")
        print("R5-ORDER surface(1,A) frame(1) surface(1,C 320x100): frame shown \(renderer.framesShown - shown2), shown A \(renderer.shownSurface === a), shown C (frame meant for A) \(renderer.shownSurface === c), scale \(renderer.shownScale)")
        weak var weakD: IOSurface?
        autoreleasepool {
            var d: IOSurface? = Self.makeSurface(64, 64)
            weakD = d
            receiver.surface(2, surface: d!)
            receiver.surface(2, surface: b)
            d = nil
        }
        drain()
        print("R5-ORDER replaced pending surface released: \(weakD == nil)")
        XCTAssertNil(weakD)
    }

    func testFrameRate120() throws {
        let w = window()
        defer { w.orderOut(nil) }
        let (host, renderer) = try makeHost(window: w)
        defer { host.destroy() }
        _ = Recheck4Probes.mainLoad(0.8)
        let receiver = renderer.receiver
        let s = Self.makeSurface(640, 600)
        receiver.surface(0, surface: s)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        for hz in [60.0, 120.0] {
            let stop = Atomic()
            var sent = 0
            Thread.detachNewThread {
                var next = CACurrentMediaTime()
                var n = 0
                while !stop.value {
                    n += 1
                    receiver.frame(n, slot: 0, width: 320, height: 300, top: 0, sizes: 0)
                    sent = n
                    next += 1 / hz
                    let wait = next - CACurrentMediaTime()
                    if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                }
            }
            let before = renderer.framesShown
            let t0 = CACurrentMediaTime()
            _ = Recheck4Probes.mainLoad(3)
            let shown = renderer.framesShown - before
            let elapsed = CACurrentMediaTime() - t0
            stop.value = true
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertGreaterThan(Double(shown) / elapsed, hz * 0.9, "frames lost at \(Int(hz)) Hz")
            print("R5-FPS service at \(Int(hz)) Hz: sent \(sent), shown \(shown) in \(String(format: "%.2f", elapsed)) s = \(String(format: "%.1f", Double(shown) / elapsed)) fps")
        }
    }
}

final class ServiceBreakerTests: XCTestCase {
    private var trips = 0

    override func setUp() {
        trips = 0
        MainTimeMeter.onServiceTrip = { [weak self] in self?.trips += 1 }
    }

    override func tearDown() {
        MainTimeMeter.onServiceTrip = nil
    }

    private func drain() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    func testAKeyGetsOneGraceAndNoneAfterATrip() {
        let base: CFTimeInterval = 7_000_000
        let first = MainTimeMeter(label: "a", key: "msg-1")
        first.record(0.05, now: base)
        XCTAssertTrue(first.inGrace(now: base + 1))
        for i in 0..<20 {
            first.record(0.02, now: base + 0.1 + Double(i) * 0.05)
        }
        XCTAssertTrue(first.tripped, "an open spending 400 ms of main time kept its grace")
        let rebuilt = MainTimeMeter(label: "a again", key: "msg-1")
        rebuilt.record(0.001, now: base + 5)
        XCTAssertFalse(rebuilt.inGrace(now: base + 5.1), "a restart of a tripped widget got a fresh grace")
        let scrolled = MainTimeMeter(label: "b", key: "msg-2")
        scrolled.record(0.001, now: base + 10)
        let again = MainTimeMeter(label: "b again", key: "msg-2")
        again.record(0.001, now: base + 20)
        XCTAssertFalse(again.inGrace(now: base + 20.1), "a scroll rebuild got a second grace")
        drain()
    }

    func testChainedGracesEndInAServiceTrip() {
        let base: CFTimeInterval = 8_000_000
        var meters: [MainTimeMeter] = []
        var t = 0.0
        var spent = 0.0
        var tripAt = -1.0
        while t < 30 && trips == 0 {
            let meter = MainTimeMeter(label: "chain", key: "chain-\(Int(t * 10))")
            meters.append(meter)
            for i in 0..<10 {
                meter.record(0.025, now: base + t + Double(i) * 0.05)
                spent += 0.025
            }
            t += 0.5
            drain()
            if trips > 0 { tripAt = t }
        }
        print("BREAKER chained graces (250 ms per new widget every 0.5 s): service trip at \(tripAt) s, main spent \(String(format: "%.2f", spent)) s")
        XCTAssertEqual(trips, 1)
        XCTAssertLessThan(spent, MainTimeMeter.serviceWindow * MainTimeMeter.serviceLimit + 0.5)
    }

    func testStaggeredScrollRebuildEndsInAServiceTrip() {
        let base: CFTimeInterval = 9_000_000
        var meters: [MainTimeMeter] = []
        var spent = 0.0
        for round in 0..<10 where trips == 0 {
            for w in 0..<12 {
                let meter = MainTimeMeter(label: "scroll", key: "scroll-\(round)-\(w)")
                meters.append(meter)
                for i in 0..<3 {
                    meter.record(0.03, now: base + Double(round) * 2 + Double(w) * 0.15 + Double(i) * 0.04)
                    spent += 0.03
                }
            }
            drain()
        }
        print("BREAKER scroll rebuild of 12 staggered widgets: \(trips) service trip, main spent \(String(format: "%.2f", spent)) s")
        XCTAssertEqual(trips, 1)
        XCTAssertTrue(meters.allSatisfy { $0.tripped }, "the breaker left a widget running")
    }

    func testALegitimateChatStaysUnderTheBreaker() {
        let base: CFTimeInterval = 10_000_000
        var meters: [MainTimeMeter] = []
        for w in 0..<10 {
            let meter = MainTimeMeter(label: "chat", key: "chat-\(w)")
            meters.append(meter)
            meter.record(0.08, now: base + Double(w) * 0.3)
        }
        for i in 0..<200 {
            for (w, meter) in meters.enumerated() {
                meter.record(0.0008, now: base + 3 + Double(i) * 0.1 + Double(w) * 0.001)
            }
        }
        drain()
        XCTAssertEqual(trips, 0, "ten widgets opening and animating lightly tripped the breaker")
    }
}
