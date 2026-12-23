import AppKit
import PlatformServices
@testable import PlatformMac
import XCTest

final class MacWindowInfoTests: XCTestCase {
    func testWindowIsDescribedInScreenCoordinates() throws {
        let screens = MacScreens()
        let visible = try XCTUnwrap(screens.primary, "needs a display").visibleFrame
        let window = NSWindow(contentRect: CGRect(x: visible.minX + 40, y: visible.minY + 60, width: 200, height: 120), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.animationBehavior = .none
        window.orderFrontRegardless()
        defer { window.close() }
        let deadline = Date(timeIntervalSinceNow: 5)
        while screens.windowInfo(number: window.windowNumber) == nil, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        let info = try XCTUnwrap(screens.windowInfo(number: window.windowNumber))
        XCTAssertEqual(info.frame, window.frame)
        XCTAssertEqual(info.layer, 0)
        XCTAssertEqual(info.processIdentifier, getpid())
    }

    func testUnknownWindowsHaveNoDescription() {
        let screens = MacScreens()
        for number in [0, -1, Int.max] { XCTAssertNil(screens.windowInfo(number: number)) }
    }
}
