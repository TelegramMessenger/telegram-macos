import AppKit
import XCTest
import WidgetSandbox
import WidgetSandboxNova
@testable import WidgetRenderXPC
@testable import WidgetRenderServer

final class RecheckProbeTests: XCTestCase {
    private var listener: NSXPCListener!
    private var service: WidgetRenderService!
    private var window: NSWindow!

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
        window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 400, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
    }

    override func tearDownWithError() throws {
        window.orderOut(nil)
        window.close()
        listener.invalidate()
        RemoteWidgetRenderer.endpoint = nil
    }

    private func drain(_ seconds: TimeInterval, until condition: (() -> Bool)? = nil) -> CFTimeInterval {
        var worst: CFTimeInterval = 0
        var last = CACurrentMediaTime()
        let timer = Timer(timeInterval: 0.001, repeats: true) { _ in
            let now = CACurrentMediaTime()
            worst = max(worst, now - last)
            last = now
        }
        RunLoop.main.add(timer, forMode: .common)
        let end = Date().addingTimeInterval(seconds)
        while Date() < end && !(condition?() ?? false) {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        timer.invalidate()
        return worst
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

    private static func ev(_ type: String, trusted: Bool = true, detail: Int = 1) -> RendererInbound {
        return RendererInbound(json: "{\"type\":\"event\",\"trusted\":\(trusted),\"ev\":{\"type\":\"\(type)\",\"detail\":\(detail)}}")!
    }

    private static func nested(_ bytes: Int, prefix: String, suffix: String = "]}") -> String {
        let n = (bytes - 128) / 4
        return prefix + Array(repeating: "[0]", count: n).joined(separator: ",") + suffix
    }

    func testAMenuFloodGoesThroughTheBudget() throws {
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        defer { renderer.destroy() }
        let receiver = renderer.receiver
        let menu = WidgetRemoteMenu(items: [WidgetRemoteMenu.Item(kind: .option, title: "A", enabled: true, selected: false)], x: 1, top: 1, width: 10, height: 10)
        let data = WidgetRenderXPCInterface.encode(menu)
        var replies = 0
        let lock = NSLock()
        let sent = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            for _ in 0..<200_000 {
                autoreleasepool {
                    receiver.menu(data) { _ in lock.lock(); replies += 1; lock.unlock() }
                }
            }
            sent.signal()
        }
        XCTAssertEqual(sent.wait(timeout: .now() + 60), .success)
        let pending = receiver.budget.pending
        let worst = drain(3)
        print("PROBE-MENU 200k menus: budget pending \(pending), tripped \(receiver.budget.isTripped), worst main gap \(String(format: "%.0f", worst * 1000)) ms, replies \(replies)")
        XCTAssertTrue(receiver.budget.isTripped, "200,000 menus never tripped the budget")
        XCTAssertLessThanOrEqual(pending.blocks, MainBudget.maxBlocks)
        XCTAssertLessThan(worst, 0.25)
    }

    func testLargeEventsAndResizesAreDroppedAndResultsArriveEncoded() throws {
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        defer { renderer.destroy() }
        let receiver = renderer.receiver
        let event = Self.nested(RemoteWidgetRenderer.maxPlainMessageBytes, prefix: "{\"type\":\"event\",\"ev\":{\"type\":\"pointermove\",\"a\":[", suffix: "]}}")
        let resize = Self.nested(256 << 10, prefix: "{\"type\":\"resize\",\"entries\":[", suffix: "]}")
        receiver.message(event)
        receiver.message(resize)
        XCTAssertEqual(receiver.budget.pending.blocks, 0, "an oversized event or resize was queued for the main thread")
        let result = Self.nested(WidgetRenderXPCInterface.maxMessageBytes, prefix: "{\"type\":\"result\",\"qid\":5,\"result\":[")
        let started = CACurrentMediaTime()
        let inbound = try XCTUnwrap(RendererInbound(json: result))
        let offMain = CACurrentMediaTime() - started
        XCTAssertNotNil(inbound.encoded["result"], "the result's JSON is written where the message is parsed")
        print("PROBE-SER result \(result.utf8.count) bytes parsed and re-encoded off main in \(String(format: "%.0f", offMain * 1000)) ms; cost \(RendererInbound.cost(of: result) >> 20) MB of the budget")
        XCTAssertGreaterThan(RendererInbound.cost(of: result), result.utf8.count * 10, "the budget counts the parsed size of an array-heavy message")
    }

    func testMatchingQueryAnswersKeepTheMainThreadResponsive() throws {
        let html = "<div id='d'>a</div><script>var d=document.getElementById('d');setInterval(function(){for(var i=0;i<4;i++){d.style.height=(10+i)+'px';d.textContent='h'+d.offsetHeight;}},16);</script>"
        var made: RemoteWidgetRenderer?
        var options = WidgetHost.Options()
        options.maximumHeight = 600
        let host = try WidgetHost(html: html, theme: WidgetTheme(), width: 320, options: options, rendererFactory: { _, theme, width in
            let renderer = RemoteWidgetRenderer(theme: theme, width: width)!
            made = renderer
            return renderer
        })
        defer { host.destroy() }
        host.view.frame = NSRect(x: 0, y: 0, width: 320, height: 300)
        window.contentView?.addSubview(host.view)
        let renderer = try XCTUnwrap(made)
        _ = drain(10, until: { host.diagnostics.loaded && renderer.framesShown > 0 })
        let receiver = renderer.receiver
        let padding = Self.nested(1 << 20, prefix: "", suffix: "")
        func currentQid() -> Int {
            return Mirror(reflecting: host).children.first { $0.label == "qid" }?.value as? Int ?? 0
        }
        let before = Self.footprint()
        var worst: CFTimeInterval = 0
        for _ in 0..<6 {
            let qid = currentQid()
            let answers = (qid ... qid + 3).map { "{\"type\":\"result\",\"qid\":\($0),\"result\":[\(padding)0]}" }
            XCTAssertLessThanOrEqual(RendererInbound.cost(of: answers[0]), MainBudget.maxBytes, "the answers fit the budget and reach the host")
            DispatchQueue.global(qos: .userInitiated).async {
                for answer in answers {
                    autoreleasepool {
                        receiver.message(answer)
                    }
                }
            }
            worst = max(worst, drain(0.6))
        }
        let grown = Self.footprint() - before
        print("PROBE-QUERY matching 1 MB array answers (250k nodes): worst main gap \(String(format: "%.0f", worst * 1000)) ms, footprint +\(grown >> 20) MB, tripped \(receiver.budget.isTripped), died \(renderer.deathReason ?? "no")")
        XCTAssertLessThan(worst, 0.25, "matching query answers blocked the main thread")
        XCTAssertLessThan(grown, 256 << 20)
    }

    func testAStreamOfMessagesPastTheRateTripsTheBudget() throws {
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        defer { renderer.destroy() }
        let receiver = renderer.receiver
        let event = "{\"type\":\"event\",\"trusted\":false,\"ev\":{\"type\":\"pointermove\"}}"
        for _ in 0..<(InboundRate.maxMessagesPerSecond + 10) {
            receiver.message(event)
        }
        XCTAssertTrue(receiver.budget.isTripped, "messages past the per-second rate kept coming")
        _ = drain(0.5)
    }

    func testOnePressOneGestureEvenWithAClaimBetweenClickAndDoubleClick() throws {
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        defer { renderer.destroy() }
        let gesture = RendererInbound(json: "{\"type\":\"gesture\",\"x\":1}")!
        renderer.input(WidgetRemoteInput(kind: .down, x: 1, y: 1))
        let now = CACurrentMediaTime()
        XCTAssertNotNil(renderer.admit(gesture, now: now), "the press's own claim, before its events")
        for type in ["pointerdown", "mousedown", "pointerup", "mouseup", "click"] {
            XCTAssertEqual(renderer.admit(Self.ev(type), now: now)?.trusted, true, type)
        }
        XCTAssertNil(renderer.admit(gesture, now: now), "a second claim would start a second gesture")
        renderer.input(WidgetRemoteInput(kind: .down, x: 1, y: 1))
        let later = CACurrentMediaTime()
        XCTAssertEqual(renderer.admit(Self.ev("pointerdown"), now: later)?.trusted, true)
        XCTAssertNil(renderer.admit(gesture, now: later), "a claim after the press's first activation")
    }

    func testAThreeSecondDragKeepsItsReleaseAndClick() throws {
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        defer { renderer.destroy() }
        renderer.input(WidgetRemoteInput(kind: .down, x: 1, y: 1))
        XCTAssertEqual(renderer.admit(Self.ev("pointerdown"), now: CACurrentMediaTime())?.trusted, true)
        let end = Date().addingTimeInterval(3)
        var x = 1.0
        while Date() < end {
            x += 3
            renderer.input(WidgetRemoteInput(kind: .drag, x: x, y: 1))
            XCTAssertEqual(renderer.admit(Self.ev("pointermove"), now: CACurrentMediaTime())?.trusted, true, "a move while dragging")
            Thread.sleep(forTimeInterval: 0.25)
        }
        renderer.input(WidgetRemoteInput(kind: .up, x: x, y: 1))
        let now = CACurrentMediaTime()
        for type in ["pointerup", "mouseup", "click"] {
            XCTAssertEqual(renderer.admit(Self.ev(type), now: now)?.trusted, true, "\(type) after a 3 s drag")
        }
        let replay = try XCTUnwrap(renderer.admit(Self.ev("click"), now: now), "a replayed click is delivered")
        XCTAssertFalse(replay.trusted, "but not as trusted")
        let late = try XCTUnwrap(renderer.admit(Self.ev("pointerup"), now: now + 2), "a late release is delivered")
        XCTAssertFalse(late.trusted)
        XCTAssertNil(renderer.admit(Self.ev("pointerdown"), now: now + 2), "a pointerdown no press made is dropped")
    }
}
