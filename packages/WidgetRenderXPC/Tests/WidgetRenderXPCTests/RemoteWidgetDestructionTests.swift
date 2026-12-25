import AppKit
import IOSurface
import PlatformServices
import QuartzCore
import PlatformMac
import XCTest
@testable import WidgetRenderXPC

final class RemoteWidgetDestructionTests: XCTestCase {
    private let rig = WidgetHelperRig { _ in IsolatedChannel.Handlers(onMessage: { _ in }, onEnd: {}) }

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
    }

    private func makeRenderer() -> RemoteWidgetRenderer {
        return RemoteWidgetRenderer(channels: rig.channels, theme: "light", width: 32, selectsTextByDefault: false)
    }

    private func makeSurface() -> IOSurface { makeTestSurface(32, 32) }

    private func drain(until condition: () -> Bool) {
        _ = spinMain(until: condition, timeout: 1, step: 0.01)
    }

    func testDestroyReleasesShownSurfaceAndClearsContentWithoutAnimation() throws {
        let renderer = makeRenderer()
        let content = try XCTUnwrap(renderer.host.compositingSurface?.childSurfaces.first?.nativeLayer)
        weak var shown: IOSurface?
        autoreleasepool {
            let surface = makeSurface()
            shown = surface
            renderer.receiver.surface(0, surface: surface)
            renderer.receiver.frame(1, slot: 0, width: 32, height: 32, top: 0, sizes: 0)
            drain(until: { renderer.framesShown == 1 })
            XCTAssertTrue(renderer.shownSurface === surface)
            XCTAssertNotNil(content.contents)
        }
        let action = CountingAction()
        content.actions = ["contents": action]
        renderer.destroy()
        XCTAssertNil(renderer.shownSurface)
        XCTAssertNil(content.contents)
        XCTAssertNil(renderer.snapshot())
        XCTAssertEqual(action.runs, 0)
        CATransaction.flush()
        drain(until: { shown == nil })
        XCTAssertNil(shown)
        renderer.destroy()
        XCTAssertNil(content.contents)
    }

    func testDestroyDropsPendingAndLateSurfaces() throws {
        let renderer = makeRenderer()
        weak var pending: IOSurface?
        autoreleasepool {
            let surface = makeSurface()
            pending = surface
            renderer.receiver.surface(0, surface: surface)
            renderer.receiver.frame(1, slot: 0, width: 32, height: 32, top: 0, sizes: 0)
            renderer.destroy()
        }
        XCTAssertNil(pending)
        weak var late: IOSurface?
        autoreleasepool {
            let surface = makeSurface()
            late = surface
            renderer.receiver.surface(1, surface: surface)
        }
        XCTAssertNil(late)
        drain(until: { renderer.receiver.budget.pending.blocks == 0 })
        XCTAssertEqual(renderer.framesShown, 0)
        XCTAssertEqual(renderer.heldSurfaces, 0)
    }

    func testResetAndVisibilityKeepTheShownSurface() throws {
        let renderer = makeRenderer()
        defer { renderer.destroy() }
        let surface = makeSurface()
        let content = try XCTUnwrap(renderer.host.compositingSurface?.childSurfaces.first?.nativeLayer)
        renderer.receiver.surface(0, surface: surface)
        renderer.receiver.frame(1, slot: 0, width: 32, height: 32, top: 0, sizes: 0)
        drain(until: { renderer.framesShown == 1 })
        renderer.receiver.reset()
        drain(until: { renderer.surfaceResets == 1 })
        XCTAssertEqual(renderer.heldSurfaces, 0)
        XCTAssertTrue(renderer.shownSurface === surface)
        XCTAssertTrue((content.contents as? IOSurface) === surface)
        renderer.setVisible(false)
        renderer.setVisible(true)
        XCTAssertTrue(renderer.shownSurface === surface)
        XCTAssertTrue((content.contents as? IOSurface) === surface)
        XCTAssertNotNil(renderer.snapshot())
        var answers = 0
        renderer.snapshot { image in
            XCTAssertNotNil(image)
            answers += 1
        }
        XCTAssertEqual(answers, 1)
    }

    func testCoalescingOrderProtectsSurfaceIdentityAndReleasesReplaced() throws {
        let renderer = makeRenderer()
        defer { renderer.destroy() }
        let receiver = renderer.receiver
        let a = makeTestSurface(640, 600)
        let b = makeTestSurface(640, 600)
        let c = makeTestSurface(320, 100)
        let flush = { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        receiver.surface(1, surface: a)
        receiver.frame(3, slot: 1, width: 320, height: 300, top: 0, sizes: 0)
        receiver.surface(1, surface: c)
        let shown = renderer.framesShown
        flush()
        XCTAssertFalse(renderer.shownSurface === c && renderer.framesShown > shown)
        weak var weakD: IOSurface?
        autoreleasepool {
            var d: IOSurface? = makeTestSurface(64, 64)
            weakD = d
            receiver.surface(2, surface: d!)
            receiver.surface(2, surface: b)
            d = nil
        }
        flush()
        XCTAssertNil(weakD)
    }

    private final class CountingAction: NSObject, CAAction {
        var runs = 0

        func run(forKey event: String, object anObject: Any, arguments dict: [AnyHashable: Any]?) {
            runs += 1
        }
    }
}
