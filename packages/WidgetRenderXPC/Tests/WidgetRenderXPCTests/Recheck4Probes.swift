import AppKit
import IOSurface
import XCTest
import WidgetSandbox
import WidgetSandboxNova
@testable import WidgetRenderXPC
@testable import WidgetRenderServer

final class Recheck4Probes: XCTestCase {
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

    struct Sim {
        var tripped = false
        var tripAt: Double = -1
        var busy: Double = 0
        var worstGap: Double = 0
    }

    private func simulate(_ label: String, seconds: Double, blocks: (Double) -> [(start: Double, length: Double)]) -> Sim {
        let meter = MainTimeMeter(label: label)
        var sim = Sim()
        var tripped = false
        meter.onTrip = { tripped = true }
        let base: Double = 100_000
        let list = blocks(seconds)
        for b in list {
            meter.record(b.length, now: base + b.start + b.length)
            sim.busy += b.length
            sim.worstGap = max(sim.worstGap, b.length)
            if meter.tripped && sim.tripAt < 0 { sim.tripAt = b.start + b.length }
        }
        sim.tripped = meter.tripped
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        _ = tripped
        print("R4-SIM \(label): \(list.count) blocks over \(Int(seconds)) s, main \(String(format: "%.0f", sim.busy / seconds * 1000)) ms/s, longest contiguous \(String(format: "%.0f", sim.worstGap * 1000)) ms, tripped \(sim.tripped)\(sim.tripAt >= 0 ? " at \(String(format: "%.2f", sim.tripAt)) s" : "")")
        return sim
    }

    func testMeterScheduleShaping() {
        XCTAssertTrue(simulate("one 300 ms block every 2 s", seconds: 60) { s in
            stride(from: 0.0, to: s, by: 2.0).map { ($0 + 0.01, 0.3) }
        }.tripped)
        XCTAssertTrue(simulate("one 1000 ms block every 2 s", seconds: 60) { s in
            stride(from: 0.0, to: s, by: 2.0).map { ($0 + 0.01, 1.0) }
        }.tripped)
        XCTAssertTrue(simulate("200 ms blocks back to back", seconds: 60) { s in
            stride(from: 0.0, to: s, by: 0.2).map { ($0 + 0.001, 0.199) }
        }.tripped)
        XCTAssertTrue(simulate("150 ms block every 200 ms", seconds: 60) { s in
            stride(from: 0.0, to: s, by: 0.2).map { ($0 + 0.03, 0.15) }
        }.tripped)
        XCTAssertTrue(simulate("1 ms blocks filling every other 100 ms slot", seconds: 60) { s in
            var out: [(Double, Double)] = []
            var slot = 0.0
            while slot < s {
                var t = slot + 0.0005
                while t + 0.001 < slot + 0.0995 { out.append((t, 0.001)); t += 0.001 }
                slot += 0.2
            }
            return out
        }.tripped)
        XCTAssertTrue(simulate("1 ms blocks filling the first 500 ms of each second", seconds: 60) { s in
            var out: [(Double, Double)] = []
            var sec = 0.0
            while sec < s {
                var t = sec + 0.0005
                while t + 0.001 < sec + 0.4995 { out.append((t, 0.001)); t += 0.001 }
                sec += 1
            }
            return out
        }.tripped)
        XCTAssertTrue(simulate("1 ms blocks filling 6 slots of each second (control)", seconds: 60) { s in
            var out: [(Double, Double)] = []
            var sec = 0.0
            while sec < s {
                var t = sec + 0.0005
                while t + 0.001 < sec + 0.5995 { out.append((t, 0.001)); t += 0.001 }
                sec += 1
            }
            return out
        }.tripped)
        XCTAssertTrue(simulate("7 ms every 100 ms, uniform (control)", seconds: 10) { s in
            stride(from: 0.0, to: s, by: 0.1).map { ($0 + 0.01, 0.007) }
        }.tripped)
        let meters = (0..<10).map { MainTimeMeter(label: "g\($0)") }
        var globalTrips = 0
        for m in meters { m.onTrip = { globalTrips += 1 } }
        let base: Double = 200_000
        var t = 0.0
        while t < 10 {
            let slotStart = (t * 10).rounded(.down) / 10
            let active = Int((slotStart * 10).rounded()) % 2 == 0
            if active {
                for m in meters { m.record(0.009, now: base + t + 0.0001) }
            }
            t += 0.1
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        print("R4-SIM 10 widgets, each 9 ms in every other slot (45 ms/s each, 450 ms/s total): tripped \(meters.filter { $0.tripped }.count) of 10")
        XCTAssertEqual(meters.filter { $0.tripped }.count, 10)
        let quiet = MainTimeMeter(label: "quiet")
        for i in 0..<100 {
            quiet.record(0.002, now: 400_000 + Double(i) * 0.1)
        }
        XCTAssertFalse(quiet.tripped, "20 ms/s tripped")
        let opening = MainTimeMeter(label: "open")
        opening.record(0.15, now: 500_000.9)
        for i in 0..<60 {
            opening.record(0.002, now: 500_001 + Double(i) * 0.1)
        }
        XCTAssertFalse(opening.tripped, "a 150 ms first layout tripped")
        let late = MainTimeMeter(label: "late")
        late.record(0.001, now: 600_000)
        late.record(0.15, now: 600_003)
        XCTAssertTrue(late.tripped, "a 150 ms block after the open")
    }

    private func measureMain(_ seconds: TimeInterval) -> (busyMsPerSec: Double, worstMs: Double) {
        var slept: CFTimeInterval = 0
        var sleptAt: CFTimeInterval = 0
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.afterWaiting.rawValue, true, 0) { _, activity in
            if activity == .beforeWaiting { sleptAt = CACurrentMediaTime() } else if sleptAt > 0 { slept += CACurrentMediaTime() - sleptAt; sleptAt = 0 }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        var worst: CFTimeInterval = 0
        var last = CACurrentMediaTime()
        let timer = Timer(timeInterval: 0.001, repeats: true) { _ in
            let now = CACurrentMediaTime()
            worst = max(worst, now - last)
            last = now
        }
        RunLoop.main.add(timer, forMode: .common)
        let start = CACurrentMediaTime()
        while CACurrentMediaTime() - start < seconds {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        let elapsed = CACurrentMediaTime() - start
        timer.invalidate()
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
        return ((elapsed - slept) / elapsed * 1000, worst * 1000)
    }

    private static func makeSurface(_ w: Int, _ h: Int) -> IOSurface {
        return IOSurface(properties: [.width: w, .height: h, .bytesPerElement: 4, .bytesPerRow: w * 4, .pixelFormat: kCVPixelFormatType_32BGRA])!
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

    private func window() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 400, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.orderFrontRegardless()
        return window
    }

    enum Shape { case uniform, everyOtherSlot, firstHalfSecond }

    private func shapedAttack(_ label: String, shape: Shape, seconds: Double, pendingCap: Int, body: @escaping (Receiver, Int) -> Void) throws {
        let w = window()
        defer { w.orderOut(nil) }
        let (host, renderer) = try makeHost(window: w)
        defer { host.destroy() }
        _ = measureMain(1.0)
        let receiver = renderer.receiver
        let stop = Atomic()
        var sent = 0
        Thread.detachNewThread {
            var i = 0
            while !stop.value {
                let now = CACurrentMediaTime()
                let slot = Int((now / 0.1).rounded(.down))
                let within = now - Double(slot) * 0.1
                let active: Bool
                switch shape {
                case .uniform: active = true
                case .everyOtherSlot: active = slot % 2 == 0 && within < 0.085
                case .firstHalfSecond: active = slot % 10 < 5 && !(slot % 10 == 4 && within > 0.085)
                }
                if !active {
                    Thread.sleep(forTimeInterval: 0.002)
                    continue
                }
                if receiver.budget.pending.blocks >= pendingCap {
                    Thread.sleep(forTimeInterval: 0.0002)
                    continue
                }
                autoreleasepool { body(receiver, i) }
                i += 1
                sent = i
            }
        }
        let m = measureMain(seconds)
        stop.value = true
        _ = measureMain(0.3)
        let meter = host.mainMeter
        XCTAssertTrue(meter?.tripped == true || receiver.budget.isTripped || renderer.deathReason != nil || m.busyMsPerSec < 150, "\(label): \(Int(m.busyMsPerSec)) ms/s with no trip")
        XCTAssertLessThan(m.worstMs, 250, label)
        print("R4-LIVE \(label): sent \(sent) in \(Int(seconds)) s, main busy \(String(format: "%.0f", m.busyMsPerSec)) ms/s, worst gap \(String(format: "%.1f", m.worstMs)) ms, meter tripped \(meter?.tripped == true), host dead \(host.diagnostics.dead ?? "no"), renderer died \(renderer.deathReason ?? "no"), budget tripped \(receiver.budget.isTripped), frames \(renderer.framesShown)")
    }

    func testShapedSurfaceAndFrameFlood() throws {
        let surfaces = (0..<4).map { _ in Self.makeSurface(640, 600) }
        let ids = surfaces.map { IOSurfaceGetID($0) }
        let body: (Receiver, Int) -> Void = { receiver, i in
            let slot = i % 4
            if let fresh = IOSurfaceLookup(ids[slot]) {
                receiver.surface(slot, surface: unsafeBitCast(fresh, to: IOSurface.self))
            }
            receiver.frame(i, slot: slot, width: 320, height: 300, top: 0, sizes: 0)
        }
        try shapedAttack("surface+frame, uniform", shape: .uniform, seconds: 4, pendingCap: 900, body: body)
        try shapedAttack("surface+frame, every other slot", shape: .everyOtherSlot, seconds: 6, pendingCap: 900, body: body)
        try shapedAttack("surface+frame, first 500 ms of each second", shape: .firstHalfSecond, seconds: 6, pendingCap: 900, body: body)
    }

    func testShapedResetFlood() throws {
        let body: (Receiver, Int) -> Void = { receiver, _ in receiver.reset() }
        try shapedAttack("reset(), uniform", shape: .uniform, seconds: 4, pendingCap: 900, body: body)
        try shapedAttack("reset(), first 500 ms of each second", shape: .firstHalfSecond, seconds: 6, pendingCap: 900, body: body)
    }

    func testShapedEventMessages() throws {
        let ev = "{\"type\":\"event\",\"trusted\":false,\"ev\":{\"type\":\"input\",\"data\":\"" + String(repeating: "a", count: (1 << 20) - 100) + "\"}}"
        let body: (Receiver, Int) -> Void = { receiver, _ in receiver.message(ev) }
        try shapedAttack("1 MB input events, first 500 ms of each second", shape: .firstHalfSecond, seconds: 4, pendingCap: 8, body: body)
        let frame = "{\"type\":\"frame\",\"time\":1}"
        var n = 0
        let paced: (Receiver, Int) -> Void = { receiver, _ in
            n += 1
            receiver.message(frame)
            Thread.sleep(forTimeInterval: 0.0004)
        }
        try shapedAttack("frame messages ~1900/s, first 500 ms of each second", shape: .firstHalfSecond, seconds: 4, pendingCap: 900, body: paced)
    }

    func testOneShotBurstStall() throws {
        let w = window()
        defer { w.orderOut(nil) }
        let (host, renderer) = try makeHost(window: w)
        defer { host.destroy() }
        _ = measureMain(1.0)
        let receiver = renderer.receiver
        let surface = Self.makeSurface(640, 600)
        let id = IOSurfaceGetID(surface)
        for round in 0..<3 {
            for i in 0..<1000 {
                if let fresh = IOSurfaceLookup(id) {
                    receiver.surface(i % 4, surface: unsafeBitCast(fresh, to: IOSurface.self))
                }
            }
            let m = measureMain(2.0)
            XCTAssertLessThan(m.worstMs, 250)
            print("R4-BURST round \(round): 1000 surface() blocks queued at once -> worst gap \(String(format: "%.1f", m.worstMs)) ms, busy \(String(format: "%.0f", m.busyMsPerSec)) ms/s, tripped \(host.mainMeter?.tripped == true), budget tripped \(receiver.budget.isTripped)")
        }
    }

    func testTripPathCost() throws {
        let w = window()
        defer { w.orderOut(nil) }
        var results: [String] = []
        for round in 0..<5 {
            let (host, renderer) = try makeHost(window: w)
            _ = measureMain(MainTimeMeter.grace + 0.2)
            let meter = try XCTUnwrap(host.mainMeter)
            var died: CFTimeInterval = 0
            renderer.onDied = { _ in died = CACurrentMediaTime() }
            let t0 = CACurrentMediaTime()
            var worstTrip: CFTimeInterval = 0
            let now = CACurrentMediaTime()
            for i in 0..<20 {
                meter.record(0.009, now: now + Double(i) * 0.1)
            }
            let s = CACurrentMediaTime()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            worstTrip = CACurrentMediaTime() - s
            let m = measureMain(0.5)
            XCTAssertTrue(meter.tripped)
            XCTAssertGreaterThan(died, 0, "the renderer was not ended")
            XCTAssertLessThan(m.worstMs, 100)
            results.append("round \(round): tripped \(meter.tripped), died after \(died > 0 ? String(format: "%.1f", (died - t0) * 1000) : "-") ms, host dead \(host.diagnostics.dead ?? "no"), worst gap after \(String(format: "%.1f", m.worstMs)) ms")
            _ = worstTrip
            host.destroy()
            host.view.removeFromSuperview()
        }
        results.forEach { print("R4-TRIP \($0)") }
    }
}

final class R4ClientListener: NSObject, NSXPCListenerDelegate {
    let receiver: Receiver
    init(_ receiver: Receiver) { self.receiver = receiver }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        c.exportedInterface = WidgetRenderXPCInterface.client()
        c.exportedObject = receiver
        c.resume()
        return true
    }
}

extension Recheck4Probes {
    func testResetFloodOverRealXPC() throws {
        let w = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 400, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.alphaValue = 0.01
        w.orderFrontRegardless()
        defer { w.orderOut(nil) }
        var made: RemoteWidgetRenderer?
        var options = WidgetHost.Options()
        options.asyncValidation = true
        let host = try WidgetHost(html: "<div>a</div>", theme: WidgetTheme(), width: 320, options: options, rendererFactory: { _, theme, width in
            let r = RemoteWidgetRenderer(theme: theme, width: width)!
            made = r
            return r
        })
        defer { host.destroy() }
        host.view.frame = NSRect(x: 0, y: 0, width: 320, height: 300)
        w.contentView?.addSubview(host.view)
        let renderer = try XCTUnwrap(made)
        let delegate = R4ClientListener(renderer.receiver)
        let l = NSXPCListener.anonymous()
        l.delegate = delegate
        l.resume()
        defer { l.invalidate() }
        let c = NSXPCConnection(listenerEndpoint: l.endpoint)
        c.remoteObjectInterface = WidgetRenderXPCInterface.client()
        c.resume()
        defer { c.invalidate() }
        let proxy = c.remoteObjectProxy as! WidgetRenderClientXPC
        let stop = Atomic()
        var sent = 0
        for (label, rate) in [("paced 50_000.0", 50_000.0)] {
            stop.value = false
            Thread.detachNewThread {
                var next = CACurrentMediaTime()
                while !stop.value {
                    autoreleasepool { for _ in 0..<64 { proxy.reset() } }
                    sent += 64
                    next += 64 / rate
                    let wait = next - CACurrentMediaTime()
                    if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                }
            }
            let m = Self.mainLoad(4)
            stop.value = true
            _ = Self.mainLoad(0.5)
            XCTAssertTrue(host.mainMeter?.tripped == true || renderer.receiver.budget.isTripped || m.0 < 150, "reset flood held \(Int(m.0)) ms/s")
            print("R4-XPC reset() flood over NSXPC, \(label): ~\(sent / 4) msgs/s, main busy \(String(format: "%.0f", m.0)) ms/s, worst gap \(String(format: "%.1f", m.1)) ms, meter tripped \(host.mainMeter?.tripped == true), budget tripped \(renderer.receiver.budget.isTripped), died \(renderer.deathReason ?? "no"), meter 1 s window \(String(format: "%.1f", (host.mainMeter?.usage(over: 1, now: CACurrentMediaTime()).time ?? 0) * 1000)) ms")
            sent = 0
        }
    }

    static func mainLoad(_ seconds: TimeInterval) -> (Double, Double) {
        var slept: CFTimeInterval = 0
        var sleptAt: CFTimeInterval = 0
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.afterWaiting.rawValue, true, 0) { _, activity in
            if activity == .beforeWaiting { sleptAt = CACurrentMediaTime() } else if sleptAt > 0 { slept += CACurrentMediaTime() - sleptAt; sleptAt = 0 }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        var worst: CFTimeInterval = 0
        var last = CACurrentMediaTime()
        let timer = Timer(timeInterval: 0.001, repeats: true) { _ in
            let now = CACurrentMediaTime()
            worst = max(worst, now - last)
            last = now
        }
        RunLoop.main.add(timer, forMode: .common)
        let start = CACurrentMediaTime()
        while CACurrentMediaTime() - start < seconds {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        let elapsed = CACurrentMediaTime() - start
        timer.invalidate()
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
        return ((elapsed - slept) / elapsed * 1000, worst * 1000)
    }
}

extension Recheck4Probes {
    func testTenWidgetsRotatingSlots() {
        let meters = (0..<10).map { MainTimeMeter(label: "rot\($0)") }
        let base: Double = 300_000
        var busy = 0.0
        var t = 0.0
        while t < 30 {
            let slot = Int((t * 10).rounded())
            let owner = meters[slot % 10]
            var u = t + 0.0005
            while u + 0.001 < t + 0.0995 { owner.record(0.001, now: base + u + 0.001); busy += 0.001; u += 0.001 }
            t += 0.1
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        print("R4-SIM 10 widgets, each owning 1 slot in 10 and filling it with 1 ms blocks: main \(String(format: "%.0f", busy / 30 * 1000)) ms/s for 30 s, tripped \(meters.filter { $0.tripped }.count) of 10")
        XCTAssertGreaterThan(meters.filter { $0.tripped }.count, 0)
    }
}
