import AppKit
import LoomCore
import LoomUI
import XCTest
@testable import StoriesUI
import LoomTelegram
import LoomCompiler
import LoomAppKit; import FoundationUtils; import Colors
import InputDataUI

final class StoryViewerScrollTests: XCTestCase {
    private func viewerView(_ data: LoomRecord, frame: NSRect) throws -> LoomView {
        let package = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = package.appendingPathComponent("Sources/StoriesUI/Loom/stories.viewer.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
        let view = LoomView(document: document, initialState: ["data": .record(data)], frame: frame, startsSources: false)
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
        let bounds = NSRect(x: 0, y: 0, width: 900, height: 700)
        let data: LoomRecord = ["ready": .bool(true), "hasNextSlice": .bool(true), "viewportWidth": .int(900), "viewportHeight": .int(700), "contentWidth": .int(360)]
        let view = try viewerView(data, frame: bounds)
        let page = NSView(frame: bounds)
        let content = NSView(frame: NSRect(x: 270, y: 20, width: 360, height: 640))
        page.addSubview(content)
        view.addSubview(page)

        content.scrollWheel(with: try scrollEvent(phase: 1, dx: 0, dy: 15))
        XCTAssertEqual(view.runtime.value(of: "swipeY")?.asDouble, 15)
        content.scrollWheel(with: try scrollEvent(phase: 2, dx: 0, dy: -30))
        XCTAssertEqual(view.runtime.value(of: "swipeY")?.asDouble, 1)
        content.scrollWheel(with: try scrollEvent(phase: 8, dx: 0, dy: 0))
        XCTAssertEqual(view.runtime.value(of: "swipeY")?.asDouble, 0)

        content.scrollWheel(with: try scrollEvent(phase: 1, dx: -30, dy: 0))
        XCTAssertEqual(view.runtime.value(of: "swipeX")?.asDouble, -30)
        content.scrollWheel(with: try scrollEvent(phase: 2, dx: -90, dy: 0))
        XCTAssertEqual(view.runtime.value(of: "swipeX")?.asDouble, -120)
        content.scrollWheel(with: try scrollEvent(phase: 4, dx: 0, dy: 0))
        XCTAssertEqual(view.runtime.value(of: "swipeX")?.asDouble, 0)
    }

    func testOnlyTheNavigationBandsTakeHitsFromWiderNativeContent() throws {
        _ = NSApplication.shared
        StoriesTestTheme.install()
        let bounds = NSRect(x: 0, y: 0, width: 900, height: 700)
        let data: LoomRecord = ["viewportWidth": .int(900), "viewportHeight": .int(700), "contentWidth": .int(360)]
        let view = try viewerView(data, frame: bounds)
        let page = StoryListView(frame: bounds)
        page.place(bounds.offsetBy(dx: 8, dy: 4))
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
        _ = NSApplication.shared
        StoriesTestTheme.install()
        let loomTheme = LoomTheme(colors: [:], isDark: false)
        InputDataUIHooks.install(InputDataUIHooks(
            mainWindow: { Window(contentRect: .zero, styleMask: [], backing: .buffered, defer: false) },
            loomEnvironment: { _ in LoomUIEnvironment { LoomUIContext(theme: loomTheme, localize: { $0 }) } }
        ))
        let bounds = NSRect(x: 0, y: 0, width: 900, height: 700)
        let data: LoomRecord = ["viewportWidth": .int(900), "viewportHeight": .int(700), "contentWidth": .int(360)]
        let view = try viewerView(data, frame: bounds)
        let page = StoryListView(frame: bounds)
        view.addSubview(page.container)
        page.updateLayout(size: bounds.size, transition: .immediate)
        let rect = NSRect(x: 20, y: 200, width: 300, height: 300)
        let overlay = View(frame: rect)
        page.addOverlay(overlay)
        XCTAssertTrue(overlay.isDescendant(of: page.container))
        XCTAssertGreaterThan(page.containerBox.minX, rect.minX)
        XCTAssertEqual(view.convert(overlay.bounds, from: overlay), rect)

        let narrowBox = page.containerBox
        page.place(NSRect(x: 0, y: 0, width: 1000, height: 700))
        XCTAssertNotEqual(page.containerBox.minX, narrowBox.minX)
        XCTAssertEqual(view.convert(overlay.bounds, from: overlay), rect)

        page.move(to: NSPoint(x: 0, y: 40), animated: false)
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

    func testContentPlacementCentersTheNativeContainerWithoutAWindow() {
        _ = NSApplication.shared
        StoriesTestTheme.install()
        let view = StoryListView(frame: CGRect(x: 0, y: 0, width: 801, height: 700))
        view.updateLayout(size: CGSize(width: 800, height: 690), transition: .immediate)
        XCTAssertEqual(view.container.frame, CGRect(x: 235, y: 20, width: 331, height: 690))
    }
}
