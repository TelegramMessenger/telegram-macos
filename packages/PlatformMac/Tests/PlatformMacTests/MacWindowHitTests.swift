import AppKit
import PlatformServices
import XCTest
@testable import PlatformMac

final class MacWindowHitTests: XCTestCase {
    func testTheFrameHitReachesTheTitlebarAndReportsControls() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let button = NSButton(frame: CGRect(x: 10, y: 10, width: 80, height: 30))
        window.contentView?.addSubview(button)
        XCTAssertTrue(window.frameHost(at: CGPoint(x: 20, y: 20)) === button)
        XCTAssertTrue(window.frameHost(at: CGPoint(x: 20, y: 20)) is PlatformControlHost)
        XCTAssertFalse(window.contentHost is PlatformControlHost)
        let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
        let point = close.convert(CGPoint(x: close.bounds.midX, y: close.bounds.midY), to: nil)
        XCTAssertTrue(window.frameHost(at: point)?.isWithin(close) == true)
        XCTAssertNil(window.host(at: point))
        XCTAssertFalse(MacApplication().windowState(window).isFullScreen)
    }
}
