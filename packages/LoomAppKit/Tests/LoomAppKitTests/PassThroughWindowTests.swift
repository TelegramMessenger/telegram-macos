import AppKit
import XCTest
@testable import LoomAppKit

final class PassThroughWindowTests: XCTestCase {
    private let frame = CGRect(x: 10, y: 20, width: 300, height: 200)

    private func makeWindow() -> PassThroughWindow {
        _ = NSApplication.shared
        return PassThroughWindow(frame: frame, title: "Assistant")
    }

    func testTheWindowFloatsWithoutTakingFocusOrClicks() {
        let window = makeWindow()
        defer { window.close() }
        XCTAssertEqual(window.title, "Assistant")
        XCTAssertEqual(window.frame, frame)
        XCTAssertEqual(window.level.rawValue, Int(CGWindowLevelForKey(.dockWindow)) + 1)
        XCTAssertFalse(window.isOpaque || window.hasShadow || window.canBecomeKey || window.canBecomeMain || window.isReleasedWhenClosed)
        XCTAssertTrue(window.ignoresMouseEvents)
    }

    func testPlacingTheWindowMovesItsContentOrigin() {
        let window = makeWindow()
        defer { window.close() }
        window.place(CGRect(x: 40, y: 50, width: 120, height: 90), contentOrigin: CGPoint(x: 7, y: 8), display: false)
        XCTAssertEqual(window.frame, CGRect(x: 40, y: 50, width: 120, height: 90))
        XCTAssertEqual(window.contentView?.bounds.origin, CGPoint(x: 7, y: 8))
        window.follow(.dark)
        XCTAssertEqual(window.appearance?.name, PlatformAppearance.dark.nsAppearance.name)
    }

    func testClosingAsksTheOwnerFirst() {
        let window = makeWindow()
        var requests = 0
        window.closeRequest = { requests += 1 }
        window.performClose(nil)
        window.close()
        XCTAssertEqual(requests, 2)
        window.closeRequest = nil
        window.close()
        XCTAssertEqual(requests, 2)
    }

    func testOpenMenusReportTheirScreenFrames() {
        let window = makeWindow()
        defer { window.close() }
        XCTAssertEqual(window.openMenuFrames, [])
        let host = LoomHostView(frame: CGRect(x: 5, y: 6, width: 50, height: 40)), panel = LoomHostView(frame: .zero)
        panel.identifier = LoomMenuPanel.identifier
        host.addSubview(panel)
        window.contentView?.addSubview(host)
        window.contentView?.addSubview(LoomHostView(frame: .zero))
        XCTAssertEqual(window.openMenuFrames, [CGRect(x: 15, y: 26, width: 50, height: 40)])
    }
}
