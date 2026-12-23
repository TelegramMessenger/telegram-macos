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
    func testOwnBoundsObserverIgnoresTheEnclosingClipAndCanBeCancelled() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 360, height: 240), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = try XCTUnwrap(window.contentView)
        let scroll = NSScrollView(frame: root.bounds)
        let document = NSView(frame: CGRect(x: 0, y: 0, width: 720, height: 720))
        let source = NSView(frame: CGRect(x: 40, y: 40, width: 150, height: 75))
        root.addSubview(scroll)
        scroll.documentView = document
        document.addSubview(source)
        source.postsBoundsChangedNotifications = false
        var notifications = 0
        let observation = source.observeOwnBounds { notifications += 1 }
        XCTAssertTrue(source.postsBoundsChangedNotifications)
        source.setBoundsOrigin(CGPoint(x: 3, y: 4))
        let deadline = Date().addingTimeInterval(1)
        while notifications == 0 && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        let afterOwnChange = notifications
        XCTAssertGreaterThan(afterOwnChange, 0)
        scroll.contentView.scroll(to: CGPoint(x: 1, y: 7))
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        XCTAssertEqual(notifications, afterOwnChange)
        observation.cancel()
        source.setBoundsOrigin(CGPoint(x: 8, y: 9))
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: source)
        XCTAssertEqual(notifications, afterOwnChange)
        let scrollHost: PlatformHost = scroll
        let sourceHost: PlatformHost = source
        XCTAssertTrue(scrollHost is PlatformScrollBoundary)
        XCTAssertFalse(sourceHost is PlatformScrollBoundary)
    }
}
