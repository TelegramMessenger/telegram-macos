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

    func testTheControlsStayDarkUnderEveryDimAndThenRestore() throws {
        let window = makeWindow(), first = ObjectIdentifier(NSObject.self), second = ObjectIdentifier(NSView.self)
        defer { window.close() }
        let close = try XCTUnwrap(window.standardWindowButton(.closeButton)), content = try XCTUnwrap(window.contentView)
        func check(_ controls: Bool, _ page: Bool, _ step: String) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertEqual(close.effectiveAppearance.loomIsDark, controls, "controls " + step)
            XCTAssertEqual(content.effectiveAppearance.loomIsDark, page, "content " + step)
        }
        window.appearance = .loom(dark: false)
        window.dimControls(alpha: 0.5, for: first); check(false, false, "with a titlebar outside the dim")
        window.applyChrome(.standard); check(true, false, "after the titlebar joins the content")
        window.applyChrome(.compact); check(false, false, "after the titlebar leaves the content")
        window.applyChrome(.standard)
        for owner in [first, first, second] { window.dimControls(alpha: 0.5, for: owner) }
        window.dimControls(alpha: 0, for: first); check(true, false, "while the second dim is up")
        window.appearance = .loom(dark: true); check(true, true, "after a dark theme")
        window.appearance = .loom(dark: false); check(true, false, "after a light theme")
        window.dimControls(alpha: 0, for: second); check(false, false, "after the last dim")
        XCTAssertEqual(window.appearance, .loom(dark: false))
        XCTAssertNil(content.appearance)

        for alpha: CGFloat in [0, 1] { window.dimControls(alpha: alpha, for: first); check(false, false, "with alpha \(alpha)") }

        content.appearance = .loom(dark: false)
        window.dimControls(alpha: 0.5, for: first)
        window.appearance = .loom(dark: true)
        window.dimControls(alpha: 0, for: first); check(true, false, "after a theme change during the dim")
        XCTAssertEqual(content.appearance, .loom(dark: false))
    }
}
