import AppKit
import LoomCore
import LoomUI
import XCTest
@testable import StoriesUI
import LoomAppKit; import FoundationUtils; import Colors
import InputDataUI

final class StoryViewerScrollTests: XCTestCase {
    private let bounds = NSRect(x: 0, y: 0, width: 900, height: 700)
    private let data: LoomRecord = ["viewportWidth": .int(900), "viewportHeight": .int(700), "contentWidth": .int(360)]

    private func viewerView(_ extra: [String: Value] = [:]) throws -> any LoomPageView {
        let document = try storyDocument("stories.viewer")
        let data = self.data.merging(extra) { _, value in value }
        let view = LoomPlatformView.openPage(document: document, initialState: ["data": .record(data)], frame: bounds, trust: .app, startsSources: false)
        view.updateNow()
        return view
    }

    private func scrollEvent(phase: Int64, dx: Int32, dy: Int32) throws -> NSEvent {
        let scroll = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0))
        scroll.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        scroll.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        scroll.location = CGPoint(x: 450, y: CGDisplayBounds(CGMainDisplayID()).height - 350)
        return try XCTUnwrap(NSEvent(cgEvent: scroll))
    }

    func testScrollFromNativeStoryContentReachesTheViewerDocument() throws {
        let view = try viewerView(["ready": .bool(true), "hasNextSlice": .bool(true)])
        let page = NSView(frame: bounds)
        let content = NSView(frame: NSRect(x: 270, y: 20, width: 360, height: 640))
        page.addSubview(content)
        view.addSubview(page)

        let steps: [(Int64, Int32, Int32, String, Double)] = [
            (1, 0, 15, "swipeY", 15), (2, 0, -30, "swipeY", 1), (8, 0, 0, "swipeY", 0),
            (1, -30, 0, "swipeX", -30), (2, -90, 0, "swipeX", -120), (4, 0, 0, "swipeX", 0)
        ]
        for (phase, dx, dy, axis, expected) in steps {
            content.scrollWheel(with: try scrollEvent(phase: phase, dx: dx, dy: dy))
            XCTAssertEqual(view.runtime.value(of: axis)?.asDouble, expected, "\(axis) phase \(phase)")
        }
    }

    func testOnlyTheNavigationBandsTakeHitsFromWiderNativeContent() throws {
        StoriesTestTheme.installWithApplication()
        let view = try viewerView()
        let page = StoryListView(size: bounds.size)
        view.addSubview(page.container)
        page.container.frame = NSRect(x: 240, y: 14, width: 420, height: 680)
        let nativeControl = NSButton(frame: page.container.bounds)
        page.container.addSubview(nativeControl)
        StoryListView.routeStageHits(in: view, pages: { [page] }, passes: { [weak view] windowPoint in
            guard let view else { return false }
            return StoryViewerLoomLibrary.navigationTakesHit(at: view.convert(windowPoint, from: nil), in: view)
        })

        let left = NSPoint(x: 250, y: 350)
        let right = NSPoint(x: 650, y: 350)
        XCTAssertTrue(view.hitTest(left) === view)
        XCTAssertTrue(view.hitTest(right) === view)
        for point in [NSPoint(x: 250, y: 40), NSPoint(x: 650, y: 650), NSPoint(x: 450, y: 350)] {
            XCTAssertTrue(view.hitTest(point) === nativeControl)
        }
        XCTAssertTrue(view.hitTest(NSPoint(x: 100, y: 690)) === view)

        for overlay in ["isInputFocused", "hasReactions"] {
            var updated = data
            updated[overlay] = .bool(true)
            view.runtime.set("data", .record(updated))
            view.updateNow()
            XCTAssertTrue(view.hitTest(left) === nativeControl)
            XCTAssertTrue(view.hitTest(right) === nativeControl)
        }
    }

    func testOverlaysKeepPageCoordinatesInsideTheMovingContainerAndTakeHitsOutsideIt() throws {
        StoriesTestTheme.installWithApplication()
        let loomTheme = LoomTheme(colors: [:], isDark: false)
        InputDataUIHooks.install(
            mainWindow: { Window(contentRect: .zero, styleMask: [], backing: .buffered, defer: false) },
            loomEnvironment: { _ in LoomUIEnvironment { LoomUIContext(theme: loomTheme, localize: { $0 }) } }
        )
        let view = try viewerView()
        let page = StoryListView(size: bounds.size)
        view.addSubview(page.container)
        page.container.frame = bounds.offsetBy(dx: 0, dy: 20)
        page.updateLayout()
        let rect = NSRect(x: 20, y: 200, width: 300, height: 300)
        let overlay = View(frame: rect)
        page.overlaySurface()?.addSubview(overlay)
        XCTAssertTrue(overlay.isDescendant(of: page.container))
        XCTAssertGreaterThan(page.containerBox.minX, rect.minX)
        XCTAssertEqual(view.convert(overlay.bounds, from: overlay), rect)

        let narrowBox = page.containerBox
        page.resize(CGSize(width: 1000, height: 700))
        XCTAssertNotEqual(page.containerBox.minX, narrowBox.minX)
        XCTAssertEqual(view.convert(overlay.bounds, from: overlay), rect)

        page.container.setFrameOrigin(NSPoint(x: 0, y: 60))
        XCTAssertEqual(view.convert(overlay.bounds, from: overlay), rect.offsetBy(dx: 0, dy: 40))

        let panel = NSButton(frame: rect)
        page.overlaySurface()?.addSubview(panel)
        var passes = false
        StoryListView.routeStageHits(in: view, pages: { [page] }, passes: { _ in passes })
        let outside = NSPoint(x: 30, y: 400)
        XCTAssertTrue(view.hitTest(outside) === panel)
        passes = true
        XCTAssertTrue(view.hitTest(outside) === view)
        passes = false
        XCTAssertFalse(view.hitTest(NSPoint(x: 600, y: 600))?.isDescendant(of: panel) ?? false)
    }
}
