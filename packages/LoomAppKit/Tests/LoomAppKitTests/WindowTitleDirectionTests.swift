import AppKit
import XCTest
@testable import LoomAppKit

final class WindowTitleDirectionTests: XCTestCase {
    override func tearDown() {
        Window.trafficLightsOnRight = false
        super.tearDown()
    }

    private func makeWindow() -> Window {
        let window = Window(contentRect: NSRect(x: 200, y: 200, width: 480, height: 328), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Telegram"
        window.orderFrontRegardless()
        window.layoutIfNeeded()
        return window
    }

    private func titleField(_ window: Window) throws -> NSView {
        let titlebar = try XCTUnwrap(window.standardWindowButton(.closeButton)?.superview)
        return try XCTUnwrap(titlebar.subviews.first { $0 is NSTextField })
    }

    func testTheTitleFollowsTheTrafficLightsToTheRightAndBack() throws {
        let window = makeWindow()
        defer { window.close() }
        let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
        let zoom = try XCTUnwrap(window.standardWindowButton(.zoomButton))
        let title = try titleField(window)
        let leading = title.frame.minX
        let gap = leading - zoom.frame.maxX
        XCTAssertGreaterThan(gap, 0)

        Window.trafficLightsOnRight = true
        window.layoutIfNeeded()
        let width = try XCTUnwrap(close.superview).bounds.width
        XCTAssertGreaterThan(close.frame.minX, zoom.frame.minX)
        XCTAssertEqual(title.frame.maxX, zoom.frame.minX - gap, accuracy: 0.5, "the title sits left of the mirrored buttons with the same gap")
        XCTAssertEqual(title.frame.maxX, width - leading, accuracy: 0.5)

        window.title = "Telegram @ Alice Cooper"
        window.layoutIfNeeded()
        XCTAssertEqual(title.frame.maxX, width - leading, accuracy: 0.5, "a longer title keeps its trailing edge by the buttons")

        Window.trafficLightsOnRight = false
        window.layoutIfNeeded()
        XCTAssertEqual(title.frame.minX, leading, accuracy: 0.5)
        XCTAssertLessThan(close.frame.minX, zoom.frame.minX)
    }
}
