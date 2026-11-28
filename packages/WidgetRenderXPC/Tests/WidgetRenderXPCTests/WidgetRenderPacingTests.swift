import AppKit
import XCTest
import WidgetSandbox
import WidgetSandboxNova
@testable import WidgetRenderXPC
@testable import WidgetRenderServer

final class WidgetRenderPacingTests: XCTestCase {
    private var listener: NSXPCListener!
    private var service: WidgetRenderService!
    private var window: NSWindow!

    private let still = """
    <!DOCTYPE html><html><head><meta charset="utf-8"><style>
    body { margin: 0; font: 16px system-ui, sans-serif; }
    .card { margin: 4px; padding: 8px; border-radius: 10px; background: #3a7bfd; color: #fff; }
    </style></head><body>
    <div class="card">One</div><div class="card">Two</div><div class="card">Three</div>
    <p>Static content drawn by the render service</p>
    </body></html>
    """

    private let spinning = """
    <!DOCTYPE html><html><head><meta charset="utf-8"><style>
    body { margin: 0; }
    #spin { width: 40px; height: 40px; background: #0000ff; animation: spin 1s linear infinite; }
    @keyframes spin { from { transform: rotate(0deg); } to { transform: rotate(360deg); } }
    </style></head><body><div id="spin"></div></body></html>
    """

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
        window.contentView?.wantsLayer = true
        window.orderFrontRegardless()
    }

    override func tearDownWithError() throws {
        window.orderOut(nil)
        window.close()
        listener.invalidate()
        RemoteWidgetRenderer.endpoint = nil
    }

    private func spin(until condition: () -> Bool, timeout: TimeInterval = 20) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    private func makeHost(_ html: String, height: CGFloat = 300) throws -> (WidgetHost, RemoteWidgetRenderer) {
        var made: RemoteWidgetRenderer?
        var options = WidgetHost.Options()
        options.maximumHeight = 600
        let host = try WidgetHost(html: html, theme: WidgetTheme(), width: 320, options: options, rendererFactory: { _, theme, width in
            let renderer = RemoteWidgetRenderer(theme: theme, width: width)!
            made = renderer
            return renderer
        })
        host.view.frame = NSRect(x: 0, y: 0, width: 320, height: height)
        window.contentView?.addSubview(host.view)
        return (host, try XCTUnwrap(made))
    }

    private func close(_ host: WidgetHost) {
        host.destroy()
        host.view.removeFromSuperview()
    }

    private func opaquePixels(_ image: NSImage?) -> Int {
        guard let cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil), let data = cgImage.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else {
            return 0
        }
        var count = 0
        let row = cgImage.bytesPerRow
        for y in stride(from: 0, to: cgImage.height, by: 2) {
            for x in stride(from: 0, to: cgImage.width, by: 2) where bytes[y * row + x * 4 + 3] > 0 {
                count += 1
            }
        }
        return count
    }

    private func serverStats(_ renderer: RemoteWidgetRenderer) -> [String: Any]? {
        var result: [String: Any]?
        var done = false
        renderer.ask(WidgetRemoteAsk(call: .stats)) { answer in
            if let json = answer.json {
                result = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
            }
            done = true
        }
        _ = spin(until: { done }, timeout: 5)
        return result
    }

    func testAnAmbientAnimationKeepsItsFramePhase() throws {
        let (host, renderer) = try makeHost(spinning, height: 120)
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 }))
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        var stamps: [CFTimeInterval] = []
        renderer.onFrame = { _ in stamps.append(CACurrentMediaTime()) }
        let first = try XCTUnwrap(serverStats(renderer)?["framesRendered"] as? Int)
        let start = CACurrentMediaTime()
        RunLoop.main.run(until: Date().addingTimeInterval(4))
        let last = try XCTUnwrap(serverStats(renderer)?["framesRendered"] as? Int)
        let rate = Double(last - first) / (CACurrentMediaTime() - start)
        renderer.onFrame = nil
        let gaps = zip(stamps.dropFirst(), stamps).map { ($0 - $1) * 1000 }.sorted()
        let median = gaps.isEmpty ? 0 : gaps[gaps.count / 2]
        print("WidgetRenderPacingTests ambient pacing: target \(WidgetRenderSession.ambientFrameRate), server rendered \(String(format: "%.1f", rate)) fps, client gap median \(String(format: "%.1f", median)) ms over \(gaps.count) gaps")
        XCTAssertGreaterThanOrEqual(rate, 58, "a 60 fps animation lost its phase to timer lateness: \(rate) fps")
        XCTAssertLessThanOrEqual(rate, 61, "the pacing ran ahead of the ambient rate: \(rate) fps")
        close(host)
    }

    func testResizingAHiddenWidgetAfterItsTrimNeitherAllocatesNorRenders() throws {
        try resizeWhileHidden(afterTrim: true)
    }

    func testResizingAJustHiddenWidgetGivesItsSurfacesBackWithoutRendering() throws {
        try resizeWhileHidden(afterTrim: false)
    }

    private func resizeWhileHidden(afterTrim: Bool) throws {
        let (host, renderer) = try makeHost(still)
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 && self.opaquePixels(renderer.snapshot()) > 100 }))
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        let resets = renderer.surfaceResets
        renderer.setVisible(false)
        if afterTrim {
            XCTAssertTrue(spin(until: { renderer.surfaceResets > resets && renderer.heldSurfaces == 0 }, timeout: 4), "a hidden widget never gave its surfaces back")
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        } else {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertGreaterThan(renderer.heldSurfaces, 0)
        }
        let frames = renderer.framesShown
        let received = renderer.surfacesReceived
        host.view.frame = NSRect(x: 0, y: 0, width: 320, height: 700)
        XCTAssertTrue(spin(until: { renderer.heldSurfaces == 0 }, timeout: 0.6), "a hidden widget kept \(renderer.heldSurfaces) surfaces after a resize")
        RunLoop.main.run(until: Date().addingTimeInterval(1.6))
        let framesWhileHidden = renderer.framesShown - frames
        let surfacesWhileHidden = renderer.surfacesReceived - received
        print("WidgetRenderPacingTests hidden resize (after trim: \(afterTrim)): frames \(framesWhileHidden), surfaces \(surfacesWhileHidden), held \(renderer.heldSurfaces)")
        XCTAssertEqual(surfacesWhileHidden, 0, "a hidden widget allocated \(surfacesWhileHidden) surfaces after a resize")
        XCTAssertEqual(framesWhileHidden, 0, "a hidden widget rendered \(framesWhileHidden) frames after a resize")
        XCTAssertEqual(renderer.heldSurfaces, 0, "a hidden widget holds \(renderer.heldSurfaces) surfaces after a resize")
        XCTAssertNotNil(renderer.snapshot(), "the frame on screen stays while the widget is hidden")
        renderer.setVisible(true)
        XCTAssertTrue(spin(until: { renderer.framesShown > frames && renderer.snapshot()?.size.height == 700 }, timeout: 5), "the widget didn't draw at its new size when shown: \(String(describing: renderer.snapshot()?.size))")
        XCTAssertGreaterThan(opaquePixels(renderer.snapshot()), 100)
        close(host)
    }

    private func countingPasses(_ body: () -> Void) -> Int {
        var passes = 0
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, _ in
            passes += 1
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        body()
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
        return passes
    }

    private func mainCPUPerPass() -> Double {
        var best = Double.infinity
        for _ in 0 ..< 3 {
            var cpu = 0.0
            let passes = countingPasses {
                let before = MainTimeMeter.threadCPUTime()
                for _ in 0 ..< 2000 {
                    _ = CFRunLoopRunInMode(.defaultMode, 0.0002, false)
                }
                cpu = MainTimeMeter.threadCPUTime() - before
            }
            best = min(best, cpu / Double(max(1, passes)))
        }
        return best
    }

    func testIdleVisibleSessionsSkipTheRenderPathOnEveryRunLoopPass() throws {
        let idle = 24
        let base = mainCPUPerPass()
        var hosts: [(WidgetHost, RemoteWidgetRenderer)] = []
        for _ in 0 ..< idle {
            hosts.append(try makeHost(still, height: 120))
        }
        XCTAssertTrue(spin(until: { hosts.allSatisfy { $0.1.framesShown > 0 } }, timeout: 30))
        RunLoop.main.run(until: Date().addingTimeInterval(WidgetRenderSession.idleTrimDelay + 1.5))
        let loaded = mainCPUPerPass()
        let perSession = (loaded - base) / Double(idle)
        let animated = try makeHost(spinning, height: 120)
        XCTAssertTrue(spin(until: { animated.1.framesShown > 0 }, timeout: 10))
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        let framesBefore = animated.1.framesShown
        let idleFramesBefore = hosts.map { $0.1.framesShown }.reduce(0, +)
        let emptyBefore = WidgetRenderSession.emptyRenders
        let passes = countingPasses {
            RunLoop.main.run(until: Date().addingTimeInterval(3))
        }
        let empty = WidgetRenderSession.emptyRenders - emptyBefore
        let idleFrames = hosts.map { $0.1.framesShown }.reduce(0, +) - idleFramesBefore
        let frames = animated.1.framesShown - framesBefore
        print("WidgetRenderPacingTests idle sessions: \(String(format: "%.2f", perSession * 1e6)) us of main CPU per idle session per run-loop pass (\(String(format: "%.2f", base * 1e6)) us a pass alone, \(String(format: "%.2f", loaded * 1e6)) us with \(idle) idle); with one animation: \(passes) passes, \(empty) renders with nothing to draw, \(frames) animated frames")
        for (host, _) in hosts {
            close(host)
        }
        close(animated.0)
        XCTAssertTrue(spin(until: { WidgetRenderSession.alive == 0 }, timeout: 5))
        XCTAssertFalse(WidgetRenderSession.observing, "the shared run-loop observer stayed after the last session closed")
        XCTAssertEqual(idleFrames, 0, "still widgets produced frames")
        XCTAssertLessThanOrEqual(empty, idle, "idle sessions entered the render path without a change \(empty) times over \(passes) run-loop passes")
    }
}
