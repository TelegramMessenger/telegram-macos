import AppKit
import XCTest
import WidgetSandbox
import WidgetSandboxNova
@testable import WidgetRenderXPC
@testable import WidgetRenderServer

@objc protocol R3Sink {
    func send(_ json: String)
}

final class R3SinkObject: NSObject, R3Sink {
    var received = 0
    func send(_ json: String) { received += 1 }
}

final class R3ListenerDelegate: NSObject, NSXPCListenerDelegate {
    let object = R3SinkObject()
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        c.exportedInterface = NSXPCInterface(with: R3Sink.self)
        c.exportedObject = object
        c.resume()
        return true
    }
}

final class Round3Probes: XCTestCase {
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

    private func measure(_ seconds: TimeInterval) -> (busyMsPerSec: Double, worstMs: Double) {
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

    private static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    private static func fill(_ bytes: Int, prefix: String, unit: String, suffix: String) -> String {
        let n = (bytes - prefix.utf8.count - suffix.utf8.count - 4) / unit.utf8.count
        return prefix + String(repeating: unit, count: n) + "0" + suffix
    }

    @discardableResult
    private func flood(_ json: String, perSecond: Int, seconds: TimeInterval, label: String) -> (busy: Double, worst: Double, tripped: Bool) {
        let renderer = RemoteWidgetRenderer(theme: "light", width: 320)!
        defer { renderer.destroy() }
        var diags = 0
        renderer.onDiag = { _, _ in diags += 1 }
        renderer.onParsedMessage = { _, _ in }
        let receiver = renderer.receiver
        let stop = Atomic()
        let interval = 1.0 / Double(perSecond)
        Thread.detachNewThread {
            var next = CACurrentMediaTime()
            while !stop.value {
                autoreleasepool { receiver.message(json) }
                next += interval
                let wait = next - CACurrentMediaTime()
                if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            }
        }
        let m = measure(seconds)
        stop.value = true
        _ = measure(0.3)
        let tripped = receiver.budget.isTripped || renderer.deathReason != nil || renderer.mainMeter?.tripped == true
        print("R3 \(label): \(json.utf8.count) B x \(perSecond)/s cost \(RendererInbound.cost(of: json) >> 10) KB -> main busy \(String(format: "%.0f", m.busyMsPerSec)) ms/s, worst gap \(String(format: "%.1f", m.worstMs)) ms, tripped \(tripped), died \(renderer.deathReason ?? "no"), diags \(diags)")
        return (m.busyMsPerSec, m.worstMs, tripped)
    }

    private func assertBounded(_ result: (busy: Double, worst: Double, tripped: Bool), _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(result.tripped || result.busy < 150, "\(label): \(Int(result.busy)) ms/s of main and no trip", file: file, line: line)
        XCTAssertLessThan(result.worst, 250, label, file: file, line: line)
    }

    func testBaseline() {
        let m = measure(1.5)
        print("R3 baseline main busy \(String(format: "%.0f", m.busyMsPerSec)) ms/s worst \(String(format: "%.1f", m.worstMs)) ms")
    }

    func testTrustedEventNoPressReencodedOnMain() {
        let json = Self.fill(Receiver.maxEventBytes, prefix: "{\"type\":\"event\",\"trusted\":true,\"ev\":{\"type\":\"mouseup\",\"a\":[", unit: "[],", suffix: "]}}")
        let message = RendererInbound(json: json)!
        let t0 = CACurrentMediaTime()
        for _ in 0..<20 { _ = message.untrusted }
        let each = (CACurrentMediaTime() - t0) / 20 * 1000
        print("R3 untrusted() one 64 KB [] event: \(String(format: "%.2f", each)) ms")
        XCTAssertLessThan(each, 0.5, "untrusted re-encodes the message on main")
        assertBounded(flood(json, perSecond: 100, seconds: 2, label: "trusted mouseup, no press, [] x21k"), "100/s")
        assertBounded(flood(json, perSecond: 400, seconds: 2, label: "trusted mouseup, no press, [] x21k"), "400/s")
    }

    func testTrustedEventNoPressDictShape() {
        let json = Self.fill(Receiver.maxEventBytes, prefix: "{\"type\":\"event\",\"trusted\":true,\"ev\":{\"type\":\"mouseup\",\"a\":[", unit: "{},", suffix: "]}}")
        assertBounded(flood(json, perSecond: 400, seconds: 2, label: "trusted mouseup, no press, {} x21k"), "{} 400/s")
    }

    func testUntrustedEventsFreeOnly() {
        let json = Self.fill(Receiver.maxEventBytes, prefix: "{\"type\":\"event\",\"trusted\":false,\"ev\":{\"type\":\"pointermove\",\"a\":[", unit: "[],", suffix: "]}}")
        assertBounded(flood(json, perSecond: 500, seconds: 2, label: "untrusted pointermove [] x21k"), "untrusted 500/s")
    }

    func testResultsAtTheCostCap() {
        var bytes = 1 << 20
        var json = ""
        while true {
            let next = Self.fill(bytes, prefix: "{\"type\":\"result\",\"qid\":77,\"result\":[", unit: "[],", suffix: "]}")
            if RendererInbound.cost(of: next) > MainBudget.maxBytes { break }
            json = next
            bytes += 64 << 10
        }
        assertBounded(flood(json, perSecond: max(1, (32 << 20) / json.utf8.count), seconds: 3, label: "unmatched result [] at cost cap"), "results at cap")
        let s = "{\"type\":\"result\",\"qid\":77,\"result\":\"" + String(repeating: "/", count: (4 << 20) - 64) + "\"}"
        assertBounded(flood(s, perSecond: 7, seconds: 2, label: "unmatched result 4 MB of /"), "4 MB of /")
    }

    func testDiagFlood() {
        let renderer = RemoteWidgetRenderer(theme: "light", width: 320)!
        defer { renderer.destroy() }
        var diags = 0
        renderer.onDiag = { _, _ in diags += 1 }
        let receiver = renderer.receiver
        let stop = Atomic()
        let detail = String(repeating: "x", count: 4096)
        Thread.detachNewThread {
            while !stop.value { autoreleasepool { receiver.diag("k", detail: detail) } }
        }
        let m = measure(2)
        stop.value = true
        _ = measure(0.3)
        print("R3 diag flood: main busy \(String(format: "%.0f", m.busyMsPerSec)) ms/s worst \(String(format: "%.1f", m.worstMs)) ms, delivered \(diags) in 2 s, tripped \(receiver.budget.isTripped)")
        XCTAssertLessThanOrEqual(diags, Receiver.maxDiagsPerSecond * 3 + Receiver.maxPendingDiags)
        XCTAssertTrue(receiver.budget.isTripped || m.busyMsPerSec < 150)
    }

    func testParsedSizeVersusEstimate() {
        let shapes: [(String, String)] = [
            ("slashes string", "{\"type\":\"result\",\"qid\":1,\"result\":\"" + String(repeating: "/", count: 1 << 20) + "\"}"),
            ("non-ascii+ascii string", "{\"type\":\"result\",\"qid\":1,\"result\":\"\u{00e9}" + String(repeating: "a", count: 1 << 20) + "\"}"),
            ("u-escaped controls", "{\"type\":\"result\",\"qid\":1,\"result\":\"" + String(repeating: "\\u0001", count: (1 << 20) / 6) + "\"}"),
            ("empty arrays", Self.fill(1 << 20, prefix: "{\"type\":\"result\",\"qid\":1,\"result\":[", unit: "[],", suffix: "]}")),
            ("doubles", Self.fill(1 << 20, prefix: "{\"type\":\"result\",\"qid\":1,\"result\":[", unit: "1.1,", suffix: "]}")),
            ("12-char keys", "{\"type\":\"result\",\"qid\":1,\"result\":{" + (0..<(1 << 20) / 20).map { String(format: "\"k%011d\":0", $0) }.joined(separator: ",") + "}}"),
        ]
        for (name, json) in shapes {
            var held: [RendererInbound] = []
            let before = Self.footprint()
            for _ in 0..<8 { autoreleasepool { held.append(RendererInbound(json: json)!) } }
            let grown = Self.footprint() - before
            let estimate = RendererInbound.cost(of: json) * 8
            print("R3 parsed \(name): \(json.utf8.count >> 10) KB x8, real +\(grown >> 20) MB (incl. json+encoded), estimate \(estimate >> 20) MB, ratio \(String(format: "%.2f", Double(grown) / Double(estimate)))")
            held.removeAll()
        }
    }

    func testValidatorSizedOpsAreSentOffMain() throws {
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        defer { renderer.destroy() }
        let clean = "[{\"op\":\"t\",\"v\":\"" + String(repeating: "x", count: (32 << 20) - 64) + "\"}]"
        let json = "{\"type\":\"ops\",\"ops\":" + clean + "}"
        var total: CFTimeInterval = 0
        for _ in 0..<5 {
            let t0 = CACurrentMediaTime()
            renderer.send(json)
            total += CACurrentMediaTime() - t0
        }
        print("R3 32 MB ops send from main: \(String(format: "%.2f", total / 5 * 1000)) ms each")
        XCTAssertLessThan(total / 5, 0.002, "a 32 MB send runs on the main thread")
        _ = measure(1)
    }

    func testADoubleClickMustFollowAClick() throws {
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        defer { renderer.destroy() }
        func ev(_ type: String) -> RendererInbound {
            return RendererInbound(json: "{\"type\":\"event\",\"trusted\":true,\"ev\":{\"type\":\"\(type)\",\"detail\":2}}")!
        }
        renderer.input(WidgetRemoteInput(kind: .down, x: 1, y: 1))
        let now = CACurrentMediaTime()
        XCTAssertEqual(renderer.admit(ev("pointerdown"), now: now)?.trusted, true)
        XCTAssertNotEqual(renderer.admit(ev("dblclick"), now: now)?.trusted, true, "a dblclick right after pointerdown starts a second gesture")
        XCTAssertEqual(renderer.admit(ev("click"), now: now)?.trusted, true)
        XCTAssertEqual(renderer.admit(ev("dblclick"), now: now)?.trusted, true)
    }

    func testOneHeavyBlockDoesNotTripButSustainedWorkDoes() {
        let heavy = MainTimeMeter(label: "open")
        var tripped = false
        heavy.onTrip = { tripped = true }
        let base: CFTimeInterval = 1000
        heavy.record(0.15, now: base)
        for i in 1..<30 {
            heavy.record(0.002, now: base + Double(i) * 0.1)
        }
        XCTAssertFalse(heavy.tripped, "one 150 ms first layout tripped the meter")
        let busy = MainTimeMeter(label: "flood")
        busy.onTrip = { tripped = true }
        for i in 0..<50 {
            busy.record(0.006, now: base + 10 + Double(i) * 0.1)
        }
        XCTAssertTrue(busy.tripped, "60 ms/s spread over 3 s did not trip")
        let quiet = MainTimeMeter(label: "quiet")
        for i in 0..<30 {
            quiet.record(0.002, now: base + 20 + Double(i) * 0.1)
        }
        XCTAssertFalse(quiet.tripped, "20 ms/s tripped")
        _ = drain()
        XCTAssertTrue(tripped)
    }

    func testTheGlobalLimitTripsTheHeaviestWidget() {
        let base: CFTimeInterval = 5000
        let meters = (0..<5).map { MainTimeMeter(label: "w\($0)") }
        for i in 0..<50 {
            for (index, meter) in meters.enumerated() {
                meter.record(index == 4 ? 0.0039 : 0.0025, now: base + Double(i) * 0.1)
            }
        }
        XCTAssertTrue(meters[4].tripped, "five widgets at 25-39 ms/s each did not trip the heaviest")
        XCTAssertFalse(meters[0].tripped, "the global limit tripped a lighter widget")
        _ = drain()
    }

    private func drain() -> Bool {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        return true
    }

    private static func liveBytes() -> Int {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return Int(stats.size_in_use)
    }

    func testParsedLiveBytesVersusEstimate() {
        let shapes: [(String, String)] = [
            ("slashes string", "{\"type\":\"result\",\"qid\":1,\"result\":\"" + String(repeating: "/", count: 1 << 20) + "\"}"),
            ("non-ascii+ascii string", "{\"type\":\"result\",\"qid\":1,\"result\":\"\u{00e9}" + String(repeating: "a", count: 1 << 20) + "\"}"),
            ("raw control chars", "{\"type\":\"result\",\"qid\":1,\"result\":\"" + String(repeating: "\u{01}", count: 1 << 20) + "\"}"),
            ("[0] arrays", Self.fill(1 << 20, prefix: "{\"type\":\"result\",\"qid\":1,\"result\":[", unit: "[0],", suffix: "]}")),
            ("doubles", Self.fill(1 << 20, prefix: "{\"type\":\"result\",\"qid\":1,\"result\":[", unit: "1.1,", suffix: "]}")),
            ("bigdecimals", Self.fill(1 << 20, prefix: "{\"type\":\"result\",\"qid\":1,\"result\":[", unit: "1.123456789012345678901234567890,", suffix: "]}")),
            ("12-char keys", "{\"type\":\"result\",\"qid\":1,\"result\":{" + (0..<(1 << 20) / 20).map { String(format: "\"k%011d\":0", $0) }.joined(separator: ",") + "}}"),
        ]
        for (name, json) in shapes {
            var held: [RendererInbound] = []
            let before = Self.liveBytes()
            for _ in 0..<4 { autoreleasepool { if let m = RendererInbound(json: json) { held.append(m) } } }
            let grown = Self.liveBytes() - before
            let estimate = RendererInbound.cost(of: json) * held.count
            print("R3 live \(name): \(json.utf8.count >> 10) KB x\(held.count), live +\(grown >> 20) MB, estimate \(estimate >> 20) MB, ratio \(String(format: "%.2f", Double(grown) / Double(max(1, estimate))))")
            if !held.isEmpty {
                XCTAssertLessThanOrEqual(Double(grown), Double(estimate) * 1.05, "the budget underestimates \(name)")
            }
            held.removeAll()
        }
    }

    func testDiagKindsGrowHostState() throws {
        var made: RemoteWidgetRenderer?
        let host = try WidgetHost(html: "<div>a</div>", theme: WidgetTheme(), width: 320, options: WidgetHost.Options(), rendererFactory: { _, theme, width in
            let renderer = RemoteWidgetRenderer(theme: theme, width: width)!
            made = renderer
            return renderer
        })
        defer { host.destroy() }
        let renderer = try XCTUnwrap(made)
        let receiver = renderer.receiver
        let stop = Atomic()
        let detail = String(repeating: "x", count: 4000)
        let before = Self.liveBytes()
        Thread.detachNewThread {
            var i = 0
            while !stop.value { i += 1; autoreleasepool { receiver.diag("k\(i)", detail: detail) } }
        }
        let m = measure(3)
        stop.value = true
        _ = measure(0.5)
        print("R3 unique-kind diags into WidgetHost: main busy \(String(format: "%.0f", m.busyMsPerSec)) ms/s worst \(String(format: "%.1f", m.worstMs)) ms, kinds \(host.diagnostics.diags.count), live +\((Self.liveBytes() - before) >> 20) MB, tripped \(receiver.budget.isTripped)")
        XCTAssertLessThanOrEqual(host.diagnostics.diags.count, WidgetHost.maxDiagKinds + 8)
        XCTAssertTrue(receiver.budget.isTripped || m.busyMsPerSec < 150)
    }

    struct Reply: Codable { var text: String? }


    func testValidatorReplyCostOffMain() {
        let clean = "[{\"op\":\"t\",\"v\":\"" + String(repeating: "x", count: (32 << 20) - 64) + "\"}]"
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try! encoder.encode(Reply(text: clean))
        let t0 = CACurrentMediaTime()
        for _ in 0..<3 {
            autoreleasepool {
                let r = try! PropertyListDecoder().decode(Reply.self, from: data)
                _ = try! JSONSerialization.jsonObject(with: Data(r.text!.utf8))
            }
        }
        print("R3 validator-queue decode+parse of a 32 MB reply: \(String(format: "%.1f", (CACurrentMediaTime() - t0) / 3 * 1000)) ms")
    }

    func testLayoutReadLoopWidget() throws {
        let html = "<div id='d'>a</div><script>var d=document.getElementById('d');var n=0;var s=0;var t0=Date.now();var iv=setInterval(function(){for(var i=0;i<120;i++){d.style.height=(n%50+1)+'px';s+=d.offsetHeight;n++;}if(Date.now()-t0>3000){clearInterval(iv);console.log('reads '+n+' in '+(Date.now()-t0)+' ms');}},1);</script>"
        var made: RemoteWidgetRenderer?
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 400, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        let host = try WidgetHost(html: html, theme: WidgetTheme(), width: 320, options: WidgetHost.Options(), rendererFactory: { _, theme, width in
            let renderer = RemoteWidgetRenderer(theme: theme, width: width)!
            made = renderer
            return renderer
        })
        defer { host.destroy() }
        host.view.frame = NSRect(x: 0, y: 0, width: 320, height: 300)
        window.contentView?.addSubview(host.view)
        let renderer = try XCTUnwrap(made)
        _ = measure(5)
        print("R3 layout-read loop widget: logs \(host.diagnostics.logs.map { $0.text }.suffix(3)), tripped \(renderer.receiver.budget.isTripped), died \(renderer.deathReason ?? "no"), dead \(host.diagnostics.dead ?? "no")")
    }
}

final class Atomic {
    private let lock = NSLock()
    private var flag = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return flag }
        set { lock.lock(); flag = newValue; lock.unlock() }
    }
}

