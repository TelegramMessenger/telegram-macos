import XCTest
import WidgetSandbox
import WidgetSandboxNova
@testable import WidgetRenderXPC
@testable import WidgetRenderServer

final class MainTimeMeterTests: XCTestCase {
    private var trips = 0

    override func setUp() {
        super.setUp()
        trips = 0
        MainTimeMeter.onServiceTrip = { [weak self] in self?.trips += 1 }
    }

    override func tearDown() {
        MainTimeMeter.onServiceTrip = nil
        super.tearDown()
    }

    private func drain(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func simulate(_ label: String, seconds: Double, blocks: (Double) -> [(start: Double, length: Double)]) -> Bool {
        let meter = MainTimeMeter(label: label)
        let base: Double = 100_000
        for b in blocks(seconds) {
            meter.record(b.length, now: base + b.start + b.length)
        }
        drain(0.01)
        return meter.tripped
    }

    func testOneHeavyBlockDoesNotTripButSustainedWorkDoes() {
        let base: CFTimeInterval = 1000
        var tripped = false
        let heavy = MainTimeMeter(label: "open")
        heavy.onTrip = { tripped = true }
        heavy.record(0.15, now: base)
        for i in 1..<30 { heavy.record(0.002, now: base + Double(i) * 0.1) }
        XCTAssertFalse(heavy.tripped)
        let busy = MainTimeMeter(label: "flood")
        busy.onTrip = { tripped = true }
        for i in 0..<50 { busy.record(0.006, now: base + 10 + Double(i) * 0.1) }
        XCTAssertTrue(busy.tripped)
        let quiet = MainTimeMeter(label: "quiet")
        for i in 0..<30 { quiet.record(0.002, now: base + 20 + Double(i) * 0.1) }
        XCTAssertFalse(quiet.tripped)
        drain()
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
        XCTAssertTrue(meters[4].tripped)
        XCTAssertFalse(meters[0].tripped)
        drain()
    }

    func testMeterScheduleShaping() {
        let periodic: [(String, Double, Double, Double, Double)] = [
            ("300ms/2s", 60, 2.0, 0.01, 0.3),
            ("1000ms/2s", 60, 2.0, 0.01, 1.0),
            ("200ms back-to-back", 60, 0.2, 0.001, 0.199),
            ("150ms/200ms", 60, 0.2, 0.03, 0.15),
            ("7ms/100ms uniform", 10, 0.1, 0.01, 0.007),
        ]
        for (label, secs, step, offset, len) in periodic {
            XCTAssertTrue(simulate(label, seconds: secs) { s in stride(from: 0.0, to: s, by: step).map { ($0 + offset, len) } }, label)
        }
        let burstPatterns: [(String, Double, Double)] = [
            ("every other 100ms slot", 0.2, 0.0995),
            ("first 500ms/s", 1.0, 0.4995),
            ("first 600ms/s", 1.0, 0.5995),
        ]
        for (label, period, active) in burstPatterns {
            XCTAssertTrue(simulate(label, seconds: 60) { s in
                var out: [(Double, Double)] = []
                var start = 0.0
                while start < s {
                    var t = start + 0.0005
                    while t + 0.001 < start + active { out.append((t, 0.001)); t += 0.001 }
                    start += period
                }
                return out
            }, label)
        }
        let meters = (0..<10).map { MainTimeMeter(label: "g\($0)") }
        let base: Double = 200_000
        var t = 0.0
        while t < 10 {
            if Int(((t * 10).rounded(.down)).rounded()) % 2 == 0 {
                for m in meters { m.record(0.009, now: base + t + 0.0001) }
            }
            t += 0.1
        }
        drain(0.01)
        XCTAssertEqual(meters.filter { $0.tripped }.count, 10)
        let quiet = MainTimeMeter(label: "quiet")
        for i in 0..<100 { quiet.record(0.002, now: 400_000 + Double(i) * 0.1) }
        XCTAssertFalse(quiet.tripped)
        let opening = MainTimeMeter(label: "open")
        opening.record(0.15, now: 500_000.9)
        for i in 0..<60 { opening.record(0.002, now: 500_001 + Double(i) * 0.1) }
        XCTAssertFalse(opening.tripped)
        let late = MainTimeMeter(label: "late")
        late.record(0.001, now: 600_000)
        late.record(0.15, now: 600_003)
        XCTAssertTrue(late.tripped)
    }

    func testTenWidgetsRotatingSlots() {
        let meters = (0..<10).map { MainTimeMeter(label: "rot\($0)") }
        let base: Double = 300_000
        var t = 0.0
        while t < 30 {
            let owner = meters[Int((t * 10).rounded()) % 10]
            var u = t + 0.0005
            while u + 0.001 < t + 0.0995 { owner.record(0.001, now: base + u + 0.001); u += 0.001 }
            t += 0.1
        }
        drain(0.01)
        XCTAssertGreaterThan(meters.filter { $0.tripped }.count, 0)
    }

    func testGlobalIgnoresGracedWidgets() {
        let base: CFTimeInterval = 900_000
        let steady = (0..<3).map { MainTimeMeter(label: "steady\($0)") }
        for (i, m) in steady.enumerated() { m.record(0.0001, now: base - 10 + Double(i) * 0.001) }
        let graced = MainTimeMeter(label: "graced")
        graced.record(0.05, now: base)
        var t = 0.0
        while t < 1.9 {
            for m in steady { m.record(0.0039, now: base + t + 0.001) }
            graced.record(0.05, now: base + t + 0.06)
            t += 0.1
        }
        drain(0.01)
        let late = MainTimeMeter(label: "late-start")
        for (dt, len) in [(0.0, 0.5), (0.6, 0.5), (1.2, 0.5), (1.7, 0.4)] {
            late.record(len, now: base + 100 + dt)
        }
        XCTAssertTrue(late.tripped)
        XCTAssertGreaterThan(steady.filter { $0.tripped }.count + (graced.tripped ? 1 : 0), 0)
    }

    func testAKeyGetsOneGraceAndNoneAfterATrip() {
        let base: CFTimeInterval = 7_000_000
        let first = MainTimeMeter(label: "a", key: "msg-1")
        first.record(0.05, now: base)
        XCTAssertTrue(first.inGrace(now: base + 1))
        for i in 0..<20 { first.record(0.02, now: base + 0.1 + Double(i) * 0.05) }
        XCTAssertTrue(first.tripped)
        let rebuilt = MainTimeMeter(label: "a again", key: "msg-1")
        rebuilt.record(0.001, now: base + 5)
        XCTAssertFalse(rebuilt.inGrace(now: base + 5.1))
        let scrolled = MainTimeMeter(label: "b", key: "msg-2")
        scrolled.record(0.001, now: base + 10)
        let again = MainTimeMeter(label: "b again", key: "msg-2")
        again.record(0.001, now: base + 20)
        XCTAssertFalse(again.inGrace(now: base + 20.1))
        drain()
    }

    func testChainedGracesEndInAServiceTrip() {
        let base: CFTimeInterval = 8_000_000
        var meters: [MainTimeMeter] = []
        var t = 0.0
        var spent = 0.0
        while t < 30 && trips == 0 {
            let meter = MainTimeMeter(label: "chain", key: "chain-\(Int(t * 10))")
            meters.append(meter)
            for i in 0..<10 {
                meter.record(0.025, now: base + t + Double(i) * 0.05)
                spent += 0.025
            }
            t += 0.5
            drain()
        }
        XCTAssertEqual(trips, 1)
        XCTAssertLessThan(spent, MainTimeMeter.serviceWindow * MainTimeMeter.serviceLimit + 0.5)
    }

    func testStaggeredScrollRebuildEndsInAServiceTrip() {
        let base: CFTimeInterval = 9_000_000
        var meters: [MainTimeMeter] = []
        for round in 0..<10 where trips == 0 {
            for w in 0..<12 {
                let meter = MainTimeMeter(label: "scroll", key: "scroll-\(round)-\(w)")
                meters.append(meter)
                for i in 0..<3 {
                    meter.record(0.03, now: base + Double(round) * 2 + Double(w) * 0.15 + Double(i) * 0.04)
                }
            }
            drain()
        }
        XCTAssertEqual(trips, 1)
        XCTAssertTrue(meters.allSatisfy { $0.tripped })
    }

    func testALegitimateChatStaysUnderTheBreaker() {
        let base: CFTimeInterval = 10_000_000
        let meters = (0..<10).map { w -> MainTimeMeter in
            let meter = MainTimeMeter(label: "chat", key: "chat-\(w)")
            meter.record(0.08, now: base + Double(w) * 0.3)
            return meter
        }
        for i in 0..<200 {
            for (w, meter) in meters.enumerated() {
                meter.record(0.0008, now: base + 3 + Double(i) * 0.1 + Double(w) * 0.001)
            }
        }
        drain()
        XCTAssertEqual(trips, 0)
    }

    func testFreshKeyEveryTwoSecondsTripsEachMeter() {
        let base: CFTimeInterval = 20_000_000
        var meters: [MainTimeMeter] = []
        var k = 0
        var t = 0.0
        while t < 120.0 {
            let meter = MainTimeMeter(label: "fresh", key: "fresh-\(k)")
            meters.append(meter)
            for i in 0..<29 { meter.record(0.00996, now: base + t + Double(i) * 0.069) }
            k += 1
            t += 2
            if k % 5 == 0 { drain(0.02) }
        }
        drain(0.02)
        XCTAssertEqual(meters.filter { $0.tripped }.count, meters.count)
    }

    func testHonestSteadyWidgetsStayUnderTheBreaker() {
        let cases: [(Double, Int, Double, String)] = [
            (21_000_000, 3, 0.0039 - 0.00002, "steady"),
            (22_000_000, 4, 0.00299 - 0.00002, "s4"),
        ]
        for (base, count, perSlot, prefix) in cases {
            trips = 0
            let meters = (0..<count).map { MainTimeMeter(label: "\(prefix)\($0)", key: "\(prefix)-\($0)") }
            for (w, m) in meters.enumerated() { m.record(0.0001, now: base + Double(w) * 0.001) }
            var t = 2.5
            while t < 62.5 {
                for (w, m) in meters.enumerated() { m.record(perSlot, now: base + t + Double(w) * 0.003) }
                t += 0.1
            }
            drain(0.02)
            XCTAssertEqual(trips, 0, prefix)
        }
    }

    func testSameWidgetRestartDoesNotGetFreshGrace() {
        let base: CFTimeInterval = 23_000_000
        let first = MainTimeMeter(label: "same", key: "same-1")
        first.record(0.01, now: base)
        XCTAssertTrue(first.inGrace(now: base + 0.5))
        var t = 2.1
        while !first.tripped && t < 6 {
            first.record(0.005, now: base + t)
            t += 0.1
        }
        XCTAssertTrue(first.tripped)
        var now = base + t + 0.5
        for round in 0..<3 {
            let restarted = MainTimeMeter(label: "same r\(round)", key: "same-1")
            restarted.record(0.25, now: now)
            XCTAssertFalse(restarted.inGrace(now: now + 0.01))
            now += 5
        }
        drain(0.02)
    }

    func testTripPathEndsRendererWithoutStallingMain() throws {
        QuickJSBackend.useNovaEverywhere()
        let service = WidgetRenderService()
        service.requiresSandbox = false
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        RemoteWidgetRenderer.endpoint = listener.endpoint
        let window = makeTestWindow()
        defer {
            window.orderOut(nil)
            window.close()
            listener.invalidate()
            RemoteWidgetRenderer.endpoint = nil
        }
        let (host, renderer) = try makeRemoteHost("<div style='height:200px'>a</div>", in: window, asyncValidation: true)
        defer { host.destroy(); host.view.removeFromSuperview() }
        _ = drainMainGap(MainTimeMeter.grace + 0.2)
        let meter = try XCTUnwrap(host.mainMeter)
        var died = false
        renderer.onDied = { _ in died = true }
        let now = ProcessInfo.processInfo.systemUptime
        for i in 0..<20 { meter.record(0.009, now: now + Double(i) * 0.1) }
        let worst = drainMainGap(0.5)
        XCTAssertTrue(meter.tripped)
        XCTAssertTrue(died)
        XCTAssertLessThan(worst, 0.1)
    }
}
