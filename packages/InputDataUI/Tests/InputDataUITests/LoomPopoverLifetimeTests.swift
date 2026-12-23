import AppKit
import LoomAppKit
import LoomCore
import LoomUI
import XCTest
@testable import InputDataUI

final class LoomPopoverLifetimeTests: XCTestCase {
    private var windows: [Window] = []
    private var anchor: LoomView!

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        windows = [0, 500].map {
            let window = Window(contentRect: NSRect(x: $0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            return window
        }
        anchor = LoomView(document: Document(nodes: [Node(kind: .spacer)]), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:],
                          frame: NSRect(x: 100, y: 100, width: 40, height: 20), trust: .app)
        windows[0].contentView?.addSubview(anchor)
    }

    override func tearDown() {
        windows.forEach { LoomPopovers.closeAll(in: $0); $0.close() }
        (windows, anchor) = ([], nil)
        super.tearDown()
    }

    private func open() throws -> LoomPopoverHandle {
        let handle = try XCTUnwrap(LoomPopovers.show(LoomScreenHost(frame: NSRect(x: 0, y: 0, width: 120, height: 80)), in: anchor, rect: { NSRect(x: 0, y: 0, width: 40, height: 20) }, isStatic: true))
        XCTAssertTrue(handle.isActive)
        return handle
    }

    func testPopoverClosesWhenItsAnchorLeavesOrChangesWindow() throws {
        let removed = try open()
        anchor.removeFromSuperview()
        XCTAssertFalse(removed.isActive)
        windows[0].contentView?.addSubview(anchor)
        let moved = try open()
        windows[1].contentView?.addSubview(anchor)
        XCTAssertFalse(moved.isActive)
    }

    func testPopoverClosesWhenItsOwnWindowResizesOrCloses() throws {
        let resized = try open()
        windows[1].setContentSize(NSSize(width: 420, height: 320))
        XCTAssertTrue(resized.isActive)
        windows[0].setContentSize(NSSize(width: 420, height: 320))
        XCTAssertFalse(resized.isActive)
        let closed = try open()
        windows[0].close()
        XCTAssertFalse(closed.isActive)
    }

    func testClosedPopoverIsReleased() throws {
        weak var released: LoomPopoverHandle?
        try autoreleasepool {
            let handle = try open()
            released = handle
            handle.close(animated: false)
        }
        XCTAssertNil(released)
    }
}
