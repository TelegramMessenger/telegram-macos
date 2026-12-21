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
        window = makeTestWindow()
    }

    override func tearDownWithError() throws {
        window.orderOut(nil)
        window.close()
        listener.invalidate()
        RemoteWidgetRenderer.endpoint = nil
    }

    private func makeHost(_ html: String, height: CGFloat = 300) throws -> (WidgetHost, RemoteWidgetRenderer) {
        try makeRemoteHost(html, in: window, height: height)
    }

    private func close(_ host: WidgetHost) {
        host.destroy()
        host.view.removeFromSuperview()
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
        _ = spinMain(until: { done }, timeout: 5)
        return result
    }

    func testAnAmbientAnimationKeepsItsFramePhase() throws {
        let (host, renderer) = try makeHost(spinning, height: 120)
        XCTAssertTrue(spinMain(until: { renderer.framesShown > 0 }))
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        let first = try XCTUnwrap(serverStats(renderer)?["framesRendered"] as? Int)
        let start = CACurrentMediaTime()
        RunLoop.main.run(until: Date().addingTimeInterval(4))
        let last = try XCTUnwrap(serverStats(renderer)?["framesRendered"] as? Int)
        let rate = Double(last - first) / (CACurrentMediaTime() - start)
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
        XCTAssertTrue(spinMain(until: { renderer.framesShown > 0 && opaquePixelCount(renderer.snapshot()) > 100 }))
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        let resets = renderer.surfaceResets
        renderer.setVisible(false)
        if afterTrim {
            XCTAssertTrue(spinMain(until: { renderer.surfaceResets > resets && renderer.heldSurfaces == 0 }, timeout: 4))
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        } else {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertGreaterThan(renderer.heldSurfaces, 0)
        }
        let frames = renderer.framesShown
        let received = renderer.surfacesReceived
        host.view.frame = NSRect(x: 0, y: 0, width: 320, height: 700)
        XCTAssertTrue(spinMain(until: { renderer.heldSurfaces == 0 }, timeout: 0.6))
        RunLoop.main.run(until: Date().addingTimeInterval(1.6))
        XCTAssertEqual(renderer.surfacesReceived - received, 0)
        XCTAssertEqual(renderer.framesShown - frames, 0)
        XCTAssertEqual(renderer.heldSurfaces, 0)
        XCTAssertNotNil(renderer.snapshot())
        renderer.setVisible(true)
        XCTAssertTrue(spinMain(until: { renderer.framesShown > frames && renderer.snapshot()?.size.height == 700 }, timeout: 5))
        XCTAssertGreaterThan(opaquePixelCount(renderer.snapshot()), 100)
        close(host)
    }

    func testIdleVisibleSessionsSkipTheRenderPathOnEveryRunLoopPass() throws {
        let idle = 24
        var hosts: [(WidgetHost, RemoteWidgetRenderer)] = []
        for _ in 0 ..< idle {
            hosts.append(try makeHost(still, height: 120))
        }
        XCTAssertTrue(spinMain(until: { hosts.allSatisfy { $0.1.framesShown > 0 } }, timeout: 30))
        RunLoop.main.run(until: Date().addingTimeInterval(WidgetRenderSession.idleTrimDelay + 1.5))
        let animated = try makeHost(spinning, height: 120)
        XCTAssertTrue(spinMain(until: { animated.1.framesShown > 0 }, timeout: 10))
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        let idleFramesBefore = hosts.map { $0.1.framesShown }.reduce(0, +)
        let emptyBefore = WidgetRenderSession.emptyRenders
        RunLoop.main.run(until: Date().addingTimeInterval(3))
        let empty = WidgetRenderSession.emptyRenders - emptyBefore
        let idleFrames = hosts.map { $0.1.framesShown }.reduce(0, +) - idleFramesBefore
        for (host, _) in hosts { close(host) }
        close(animated.0)
        XCTAssertTrue(spinMain(until: { WidgetRenderSession.alive == 0 }, timeout: 5))
        XCTAssertFalse(WidgetRenderSession.observing)
        XCTAssertEqual(idleFrames, 0)
        XCTAssertLessThanOrEqual(empty, idle)
    }
}
