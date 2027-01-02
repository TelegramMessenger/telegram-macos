import AppKit
import LoomUI
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
import UITestSupport
@testable import StoriesUI

final class StoryVolumeLoomMenuTests: XCTestCase {
    private func pointer(_ type: NSEvent.EventType, fraction: CGFloat, in slider: any LoomPageView) throws -> NSEvent {
        let window = try XCTUnwrap(slider.window)
        let point = slider.convert(NSPoint(x: 34 + 7 + 139 * fraction, y: 6 + 13), to: nil)
        return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    func testBundledSliderKeepsBetaLayoutAndSnapsOnlyPointerChanges() throws {
        let document = try storyDocument("stories.viewer-volume")
        let context = LoomUIContext(theme: .light, localize: { $0 })
        var amounts: [Float] = []
        let page = StoryVolumeLoomMenu.makeContent(document, context: context, value: 0.25) { amounts.append($0) }
        let view = try XCTUnwrap(page.platformView)
        defer { withExtendedLifetime(page) {} }
        let size = LoomMenuLayout.measure(view, maxHeight: 600, screenHeight: 880)
        XCTAssertEqual(size, CGSize(width: 200, height: 38))
        let window = show(view)
        view.updateNow()

        XCTAssertTrue(view.subviews.isEmpty)
        XCTAssertNil(view.nativeView(id: "volume"))
        XCTAssertEqual(view.pageRect(id: "track"), NSRect(x: 43, y: 16, width: 141, height: 6))
        XCTAssertEqual(view.pageRect(id: "thumb"), NSRect(x: 73.75, y: 14, width: 6, height: 10))
        XCTAssertEqual(view.pageRect(id: "volume"), NSRect(x: 34, y: 6, width: 159, height: 26))
        XCTAssertTrue(view.hitTest(NSPoint(x: 90, y: 19)) === view)

        let firstPress = try pointer(.leftMouseDown, fraction: 0.07, in: view)
        XCTAssertTrue(view.acceptsFirstMouse(for: firstPress))
        view.mouseDown(with: firstPress)
        for fraction: CGFloat in [0.4, 0.55, 0.91, 0.95] {
            view.mouseDragged(with: try pointer(.leftMouseDragged, fraction: fraction, in: view))
        }
        view.mouseUp(with: try pointer(.leftMouseUp, fraction: 0.8, in: view))
        XCTAssertEqual(amounts, [0, 0.4, 0.5, 0.91, 1, 1])
        view.updateNow()
        XCTAssertEqual(view.pageRect(id: "thumb"), NSRect(x: 178, y: 14, width: 6, height: 10))

        let slider = try XCTUnwrap(view.accessibilityChildren()?.first as? NSAccessibilityElement)
        XCTAssertFalse(try XCTUnwrap(slider.accessibilityLabel()).isEmpty)
        XCTAssertEqual(slider.accessibilityRole(), .slider)
        XCTAssertEqual(slider.accessibilityValue() as? String, "100%")
        XCTAssertTrue(slider.accessibilityPerformDecrement())
        XCTAssertEqual(slider.accessibilityValue() as? String, "95%")
        XCTAssertEqual(amounts.last, 0.95)
        XCTAssertTrue(slider.accessibilityPerformIncrement())
        XCTAssertEqual(amounts.last, 1)
    }

    func testNamedVolumePanelDoesNotPauseTheStory() throws {
        let document = try storyDocument("stories.viewer-volume")
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 500))
        let window = TestWindow.make(host.bounds.size, titled: true)
        window.contentView = host; defer { window.close() }
        let page = StoryVolumeLoomMenu.makeContent(document, context: .init(theme: .light, localize: { $0 }), value: 0.5) { _ in }
        let presenter = LoomMenuPresenter(entries: [.init(title: "", enabled: false)],
            style: .init(backdrop: .veil, dark: false, fill: CGColor(gray: 1, alpha: 1))) { _ in page.platformView }
        var volumeView: (any LoomPageView)?
        presenter.onLevel = { view, _ in volumeView = view }
        presenter.name = StoryVolumeLoomMenu.make(volume: 0.5) { _ in }.name
        presenter.blocksParentInput = true
        defer { presenter.close() }
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 80, y: 300),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let parent = try XCTUnwrap(window as? PointerWindow); parent.hostsMenu = true; defer { parent.hostsMenu = false }
        presenter.show(event: event, from: host)
        let menuFrame = try XCTUnwrap(presenter.menuFrame)
        XCTAssertEqual(menuFrame.size, NSSize(width: 240, height: 78))
        let content = try XCTUnwrap(volumeView)
        let hostWindow = try XCTUnwrap(content.window)
        XCTAssertEqual(hostWindow.convertToScreen(content.convert(content.bounds, to: nil)), menuFrame.insetBy(dx: 20, dy: 20))
        XCTAssertTrue(LoomMenuPresenter.isShown)
        XCTAssertFalse(StoryInteraction.menuIsShown)
        presenter.name = nil
        XCTAssertTrue(StoryInteraction.menuIsShown)
    }
}
