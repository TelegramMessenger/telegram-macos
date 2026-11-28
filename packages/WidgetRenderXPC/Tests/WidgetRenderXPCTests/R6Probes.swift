import AppKit
import IOSurface
import XCTest
import WidgetSandbox
import WidgetSandboxNova
@testable import WidgetRenderXPC
@testable import WidgetRenderServer

final class R6Probes: XCTestCase {
    private var serviceTrips: [CFTimeInterval] = []
    private var listener: NSXPCListener?
    private var service: WidgetRenderService?

    override func setUp() {
        serviceTrips = []
        MainTimeMeter.onServiceTrip = nil
    }

    override func tearDown() {
        MainTimeMeter.onServiceTrip = nil
        listener?.invalidate()
        RemoteWidgetRenderer.endpoint = nil
    }

    private func drain() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }

    func testR6FreshKeyEveryTwoSeconds() {
        var trips = 0
        MainTimeMeter.onServiceTrip = { trips += 1 }
        let base: CFTimeInterval = 20_000_000
        var meters: [MainTimeMeter] = []
        var spent = 0.0
        let seconds = 120.0
        var k = 0
        var t = 0.0
        while t < seconds {
            let meter = MainTimeMeter(label: "fresh", key: "fresh-\(k)")
            meters.append(meter)
            for i in 0..<29 {
                meter.record(0.00996, now: base + t + Double(i) * 0.069)
                spent += 0.00996
            }
            k += 1
            t += 2
            if k % 5 == 0 { drain() }
        }
        drain()
        let tripped = meters.filter { $0.tripped }.count
        XCTAssertEqual(tripped, meters.count, "a fresh widget spent 289 ms in its grace and kept running")
        print("R6-FRESH one fresh widget key every 2 s, 289 ms each inside its grace, one at a time: \(String(format: "%.0f", spent / seconds * 1000)) ms/s sustained for \(Int(seconds)) s, service trips \(trips), widget meters tripped \(tripped) of \(meters.count) (only after their grace)")
    }

    func testR6ThreeSteadyAt39() {
        var trips = 0
        MainTimeMeter.onServiceTrip = { trips += 1 }
        let base: CFTimeInterval = 21_000_000
        let meters = (0..<3).map { MainTimeMeter(label: "steady\($0)", key: "steady-\($0)") }
        var spent = 0.0
        for (w, m) in meters.enumerated() { m.record(0.0001, now: base + Double(w) * 0.001) }
        var t = 2.5
        while t < 62.5 {
            for (w, m) in meters.enumerated() {
                m.record(0.0039 - 0.00002, now: base + t + Double(w) * 0.003)
                spent += 0.0039
            }
            t += 0.1
        }
        drain()
        XCTAssertEqual(trips, 0, "three honest widgets under every limit tripped the breaker")
        print("R6-STEADY 3 widgets at 39 ms/s past grace: \(String(format: "%.0f", spent / 60 * 1000)) ms/s for 60 s, service trips \(trips), tripped \(meters.filter { $0.tripped }.count) of 3")
    }

    func testR6FiveSteadyAt30() {
        var trips = 0
        MainTimeMeter.onServiceTrip = { trips += 1 }
        let base: CFTimeInterval = 22_000_000
        let meters = (0..<4).map { MainTimeMeter(label: "s\($0)", key: "s4-\($0)") }
        var spent = 0.0
        for (w, m) in meters.enumerated() { m.record(0.0001, now: base + Double(w) * 0.001) }
        var t = 2.5
        while t < 62.5 {
            for (w, m) in meters.enumerated() {
                m.record(0.00299 - 0.00002, now: base + t + Double(w) * 0.003)
                spent += 0.00299
            }
            t += 0.1
        }
        drain()
        XCTAssertEqual(trips, 0)
        print("R6-STEADY4 4 widgets at 29.9 ms/s past grace: \(String(format: "%.0f", spent / 60 * 1000)) ms/s for 60 s, service trips \(trips), tripped \(meters.filter { $0.tripped }.count) of 4")
    }

    func testR6SameWidgetRestart() {
        let base: CFTimeInterval = 23_000_000
        let first = MainTimeMeter(label: "same", key: "same-1")
        first.record(0.01, now: base)
        XCTAssertTrue(first.inGrace(now: base + 0.5))
        var t = 2.1
        while !first.tripped && t < 6 {
            first.record(0.005, now: base + t)
            t += 0.1
        }
        let firstTripAt = t - 2.1
        var lines: [String] = ["R6-RESTART first meter tripped \(first.tripped) after \(String(format: "%.1f", firstTripAt)) s past grace at 50 ms/s"]
        var now = base + t + 0.5
        for round in 0..<3 {
            let restarted = MainTimeMeter(label: "same r\(round)", key: "same-1")
            restarted.record(0.25, now: now)
            let graced = restarted.inGrace(now: now + 0.01)
            let trippedByFirst = restarted.tripped
            let again = MainTimeMeter(label: "same q\(round)", key: "same-1")
            again.record(0.035, now: now + 1)
            again.record(0.035, now: now + 1.5)
            again.record(0.012, now: now + 1.95)
            lines.append("round \(round): restart graced \(graced), a 250 ms first block allowed then tripped \(trippedByFirst); a quiet restart at 39 ms/s+ tripped \(again.tripped) graced \(again.inGrace(now: now + 1.01))")
            now += 5
        }
        XCTAssertTrue(first.tripped)
        XCTAssertFalse(lines.joined().contains("restart graced true"), "a restarted widget got a new grace")
        let late = MainTimeMeter(label: "late", key: "same-1")
        late.record(0.001, now: now + 601)
        lines.append("restart 10 min after the last trip graced \(late.inGrace(now: now + 601.1))")
        drain()
        print(lines.joined(separator: "; "))
    }

    private static func makeSurface(_ w: Int, _ h: Int) -> IOSurface {
        return IOSurface(properties: [.width: w, .height: h, .bytesPerElement: 4, .bytesPerRow: w * 4, .pixelFormat: kCVPixelFormatType_32BGRA])!
    }

    private func startService() {
        let service = WidgetRenderService()
        service.requiresSandbox = false
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        RemoteWidgetRenderer.endpoint = listener.endpoint
        self.service = service
        self.listener = listener
    }

    func testR6SnapshotOfMaxSurface() throws {
        startService()
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1100, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "{}", width: 1024))
        renderer.view.frame = NSRect(x: 0, y: 0, width: 1024, height: 500)
        window.contentView?.addSubview(renderer.view)
        drain()
        for (w, h, width) in [(4096, 16384, 1024.0), (2048, 8192, 1024.0), (800, 1200, 400.0)] {
            let surface = R6Probes.makeSurface(w, h)
            surface.lock(options: [], seed: nil)
            memset(surface.baseAddress, 0x7f, surface.allocationSize)
            surface.unlock(options: [], seed: nil)
            let scale = min(4, max(1, Double(w) / width))
            renderer.receiver.surface(0, surface: surface)
            renderer.receiver.frame(Int(w), slot: 0, width: width, height: Double(h) / scale, top: 0, sizes: 0)
            let end = Date().addingTimeInterval(0.3)
            while Date() < end, renderer.shownSurface !== surface { drain() }
            let cpu0 = MainTimeMeter.threadCPUTime()
            let wall0 = CACurrentMediaTime()
            let image = renderer.snapshot()
            let wall = CACurrentMediaTime() - wall0
            let cpu = MainTimeMeter.threadCPUTime() - cpu0
            let cpu1 = MainTimeMeter.threadCPUTime()
            let wall1 = CACurrentMediaTime()
            let tile = image.flatMap { HTMLLikeCapture.capture($0) }
            let wall2 = CACurrentMediaTime() - wall1
            let cpu2 = MainTimeMeter.threadCPUTime() - cpu1
            if w * h > RemoteWidgetRenderer.maxSnapshotPixels {
                XCTAssertNil(image, "a \(w)x\(h) surface was copied on the main thread")
            }
            XCTAssertLessThan(cpu, 0.03)
            print("R6-SNAPSHOT \(w)x\(h) surface (\(w * h * 4 >> 20) MB) shown \(renderer.shownSurface === surface): snapshot() on main wall \(String(format: "%.1f", wall * 1000)) ms cpu \(String(format: "%.1f", cpu * 1000)) ms, cgImage \(String(format: "%.1f", wall2 * 1000)) ms cpu \(String(format: "%.1f", cpu2 * 1000)) ms, image \(image != nil) tile \(tile ?? 0)")
        }
        renderer.destroy()
    }

    func testR6LockContentionWallVsCPU() throws {
        startService()
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 400, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        var renderers: [RemoteWidgetRenderer] = []
        for _ in 0..<8 {
            let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "{}", width: 320))
            renderer.view.frame = NSRect(x: 0, y: 0, width: 320, height: 300)
            window.contentView?.addSubview(renderer.view)
            renderers.append(renderer)
        }
        drain()
        let pool = (0..<4).map { _ in R6Probes.makeSurface(2048, 4096) }
        let stop = Atomic()
        for (n, renderer) in renderers.enumerated() {
            let receiver = renderer.receiver
            Thread.detachNewThread {
                var i = n
                while !stop.value {
                    let s = (i & 7) == 0 ? R6Probes.makeSurface(2048, 2048) : pool[i & 3]
                    receiver.surface(0, surface: s)
                    receiver.frame(i, slot: 0, width: 320, height: 300, top: 0, sizes: 0)
                    var st = WidgetRenderState()
                    st.selectedText = String(repeating: "x", count: (i & 1) * 1000)
                    receiver.state(WidgetRenderXPCInterface.encode(st))
                    i += 1
                }
            }
        }
        var waitWorst: CFTimeInterval = 0
        var waitTotal: CFTimeInterval = 0
        var samples = 0
        let cpuStart = MainTimeMeter.threadCPUTime()
        let start = CACurrentMediaTime()
        let probeTimer = Timer(timeInterval: 0.002, repeats: true) { _ in
            for renderer in renderers {
                let w0 = CACurrentMediaTime()
                _ = renderer.receiver.budget.pending
                let w = CACurrentMediaTime() - w0
                waitWorst = max(waitWorst, w)
                waitTotal += w
                samples += 1
            }
        }
        RunLoop.main.add(probeTimer, forMode: .common)
        let load = Recheck4Probes.mainLoad(3)
        probeTimer.invalidate()
        let elapsed = CACurrentMediaTime() - start
        let cpu = MainTimeMeter.threadCPUTime() - cpuStart
        stop.value = true
        drain()
        let charged = renderers.compactMap { $0.mainMeter?.usage(over: 2, now: CACurrentMediaTime()).time }.reduce(0, +)
        print("R6-LOCK 8 receivers flooded surface/frame/state from 8 threads: main wall busy \(String(format: "%.0f", load.0)) ms/s, main cpu \(String(format: "%.0f", cpu / elapsed * 1000)) ms/s, worst gap \(String(format: "%.1f", load.1)) ms, budget-lock take on main worst \(String(format: "%.3f", waitWorst * 1000)) ms avg \(String(format: "%.4f", waitTotal / Double(max(1, samples)) * 1000)) ms, meters charged last 2 s \(String(format: "%.0f", charged * 1000)) ms, frames \(renderers.map { $0.framesShown }.reduce(0, +))")
        renderers.forEach { $0.destroy() }
    }

    func testR6UnmeteredCommitShare() throws {
        startService()
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 700, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        for count in [1, 4, 10] {
            var renderers: [RemoteWidgetRenderer] = []
            for i in 0..<count {
                let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "{}", width: 320))
                renderer.view.frame = NSRect(x: (i % 2) * 340, y: (i / 2) * 130, width: 320, height: 120)
                window.contentView?.addSubview(renderer.view)
                renderers.append(renderer)
            }
            drain()
            let pool = (0..<2).map { _ in R6Probes.makeSurface(640, 240) }
            let stop = Atomic()
            for renderer in renderers {
                let receiver = renderer.receiver
                Thread.detachNewThread {
                    var i = 0
                    var next = CACurrentMediaTime()
                    while !stop.value {
                        receiver.surface(0, surface: pool[i & 1])
                        receiver.frame(i, slot: 0, width: 320, height: 120, top: 0, sizes: 0)
                        i += 1
                        next += 1.0 / 125
                        let wait = next - CACurrentMediaTime()
                        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                    }
                }
            }
            _ = Recheck4Probes.mainLoad(1.0)
            let cpu0 = MainTimeMeter.threadCPUTime()
            let t0 = CACurrentMediaTime()
            let load = Recheck4Probes.mainLoad(2.0)
            let elapsed = CACurrentMediaTime() - t0
            let cpu = MainTimeMeter.threadCPUTime() - cpu0
            let now = CACurrentMediaTime()
            let charged = renderers.compactMap { $0.mainMeter?.usage(over: 2, now: now).time }.reduce(0, +)
            stop.value = true
            drain()
            print("R6-COMMIT \(count) widgets at 120 fps: main cpu \(String(format: "%.0f", cpu / elapsed * 1000)) ms/s, wall busy \(String(format: "%.0f", load.0)) ms/s, metered \(String(format: "%.0f", charged / 2 * 1000)) ms/s, frames \(renderers.map { $0.framesShown }.reduce(0, +)), died \(renderers.filter { $0.deathReason != nil }.count), tripped \(renderers.filter { $0.mainMeter?.tripped == true }.count)")
            renderers.forEach { $0.destroy(); $0.view.removeFromSuperview() }
            drain()
        }
    }

    func testR6CPUClockCost() {
        let n = 1_000_000
        let t0 = CACurrentMediaTime()
        var acc = 0.0
        for _ in 0..<n { acc += MainTimeMeter.threadCPUTime() }
        let per = (CACurrentMediaTime() - t0) / Double(n)
        print("R6-CLOCK threadCPUTime() \(String(format: "%.0f", per * 1e9)) ns per call (\(acc > 0))")
    }

    func testR6CorpusFirstTwoSeconds() throws {
        guard ProcessInfo.processInfo.environment["R6_CORPUS"] != nil else {
            throw XCTSkip("set R6_CORPUS=1")
        }
        QuickJSBackend.useNovaEverywhere()
        startService()
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 420, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.orderFrontRegardless()
        defer { window.close() }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../third-party/widget-sandbox/corpus").standardized
        let lab = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../tools/perflab/TwidgetLab/widgets").standardized
        var files: [URL] = []
        for base in [root, lab] {
            let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)
            while let url = walker?.nextObject() as? URL {
                if url.pathExtension == "html", !url.path.contains("/attacks/") {
                    files.append(url)
                }
            }
        }
        files.sort { $0.path < $1.path }
        let stride = Int(ProcessInfo.processInfo.environment["R6_STRIDE"] ?? "") ?? 1
        files = files.enumerated().filter { $0.offset % stride == 0 }.map { $0.element }
        var rows: [(String, CFTimeInterval, CFTimeInterval, CFTimeInterval, CFTimeInterval)] = []
        for file in files {
            guard let html = try? String(contentsOf: file, encoding: .utf8) else { continue }
            var options = WidgetHost.Options()
            options.maximumHeight = 600
            options.asyncValidation = true
            let cpu0 = MainTimeMeter.threadCPUTime()
            guard let host = try? WidgetHost(html: html, theme: WidgetTheme(), width: 400, options: options, rendererFactory: { _, theme, width in
                return RemoteWidgetRenderer(theme: theme, width: width)!
            }) else { continue }
            host.view.frame = NSRect(x: 0, y: 0, width: 400, height: 600)
            window.contentView?.addSubview(host.view)
            let initCPU = MainTimeMeter.threadCPUTime() - cpu0
            let opened = CACurrentMediaTime()
            var peakTwo: CFTimeInterval = 0
            var peakOne: CFTimeInterval = 0
            var atTwo: CFTimeInterval = 0
            while CACurrentMediaTime() - opened < 2.0 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                if let meter = host.mainMeter {
                    let now = CACurrentMediaTime()
                    peakTwo = max(peakTwo, meter.usage(over: 2, now: now).time)
                    peakOne = max(peakOne, meter.usage(over: 1, now: now).time)
                    atTwo = meter.usage(over: 2, now: now).time
                }
            }
            let totalCPU = MainTimeMeter.threadCPUTime() - cpu0
            _ = atTwo
            let name = file.path.replacingOccurrences(of: root.path + "/", with: "").replacingOccurrences(of: lab.path + "/", with: "lab/")
            rows.append((name, peakTwo, peakOne, initCPU, totalCPU))
            host.destroy()
            host.view.removeFromSuperview()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        func pct(_ values: [CFTimeInterval], _ p: Int) -> Double {
            let s = values.sorted()
            return s.isEmpty ? 0 : s[min(s.count - 1, s.count * p / 100)] * 1000
        }
        let two = rows.map { $0.1 }
        let one = rows.map { $0.2 }
        let total = rows.map { $0.4 }
        let inits = rows.map { $0.3 }
        print("R6-CORPUS \(rows.count) widgets, metered main CPU in the first 2 s (grace spend): median \(String(format: "%.1f", pct(two, 50))) p95 \(String(format: "%.1f", pct(two, 95))) p99 \(String(format: "%.1f", pct(two, 99))) max \(String(format: "%.1f", pct(two, 100))) ms; peak 1 s window p99 \(String(format: "%.1f", pct(one, 99))) max \(String(format: "%.1f", pct(one, 100))) ms; host init (unmetered) p99 \(String(format: "%.1f", pct(inits, 99))) max \(String(format: "%.1f", pct(inits, 100))) ms; all main CPU in the 2 s incl. test loop p99 \(String(format: "%.1f", pct(total, 99))) max \(String(format: "%.1f", pct(total, 100))) ms")
        for row in rows.sorted(by: { $0.1 > $1.1 }).prefix(6) {
            print("R6-CORPUS top \(row.0): grace \(String(format: "%.1f", row.1 * 1000)) ms, 1 s \(String(format: "%.1f", row.2 * 1000)) ms, init \(String(format: "%.1f", row.3 * 1000)) ms, all \(String(format: "%.1f", row.4 * 1000)) ms")
        }
    }
}

enum HTMLLikeCapture {
    static func capture(_ image: NSImage) -> Int? {
        guard let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return bitmap.bytesPerRow * bitmap.height
    }
}
