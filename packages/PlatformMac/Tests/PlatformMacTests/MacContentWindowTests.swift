import AppKit
import PlatformServices
import XCTest
@testable import PlatformMac

final class MacContentWindowTests: XCTestCase {
    func testAContentWindowShowsResizesAndReportsItsCloseOnce() throws {
        _ = NSApplication.shared
        let application = MacApplication()
        let content = NSView()
        var closed = 0
        let window = try XCTUnwrap(application.openWindow(showing: content, title: "Sandbox", size: CGSize(width: 440, height: 300)) { closed += 1 })
        let native = try XCTUnwrap(window as? NSWindow)
        XCTAssertTrue(application.windowState(window).isOrderedIn)
        XCTAssertTrue(native.contentView === content)
        XCTAssertEqual(native.title, "Sandbox")
        XCTAssertEqual(native.styleMask.intersection([.titled, .closable, .resizable, .miniaturizable]), [.titled, .closable, .resizable])
        XCTAssertEqual(content.frame.size, CGSize(width: 440, height: 300))
        window.setContentSize(CGSize(width: 500, height: 360))
        XCTAssertEqual(content.frame.size, CGSize(width: 500, height: 360))
        native.performClose(nil)
        XCTAssertEqual(closed, 1)
        XCTAssertFalse(application.windowState(window).isOrderedIn)
        XCTAssertNil(application.openWindow(showing: NSObject(), title: "", size: .zero) {})
    }

    @MainActor
    func testOnlyAScrollViewIsAScrollBoundary() {
        let scroll: PlatformHost = NSScrollView(), view: PlatformHost = NSView()
        XCTAssertTrue(scroll is PlatformScrollBoundary)
        XCTAssertFalse(view is PlatformScrollBoundary)
    }
}
