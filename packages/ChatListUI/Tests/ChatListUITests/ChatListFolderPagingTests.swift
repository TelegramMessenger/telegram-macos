import AppKit
import LoomUI
import XCTest

final class ChatListFolderPagingTests: XCTestCase {
    private enum WheelPhase: Int64 {
        case began = 1
        case changed = 2
        case ended = 4
        case cancelled = 8
    }

    func testAnotherSwipeCanStartDuringThePreviousSpring() throws {
        _ = NSApplication.shared
        let size = CGSize(width: 360, height: 280)
        let pointer = NSEvent.mouseLocation
        let frame = CGRect(x: pointer.x - size.width / 2, y: pointer.y - size.height / 2, width: size.width, height: size.height)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let pages = (0..<4).map { _ in
            let page = NSView()
            page.wantsLayer = true
            return page
        }
        let section = LoomSections(frame: CGRect(origin: .zero, size: size), pages: pages)
        window.contentView = section.view
        section.canPage = { _ in true }
        var selections: [Int] = []
        section.onSelect = { selections.append($0) }
        var position: CGFloat = 0
        section.onPosition = { value, _ in position = value }

        var time = ProcessInfo.processInfo.systemUptime
        func scroll(_ delta: Int32, phase: WheelPhase) throws {
            time += 0.02
            let dx = LoomView.isScrollInverted ? delta : -delta
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: dx, wheel3: 0))
            event.timestamp = CGEventTimestamp(time * 1e9)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase.rawValue)
            XCTAssertTrue(section.handleScrollEvent(try XCTUnwrap(NSEvent(cgEvent: event))))
        }

        try scroll(-20, phase: .began)
        try scroll(-60, phase: .changed)
        XCTAssertEqual(pages[0].frame.minX, -80)
        XCTAssertEqual(pages[1].frame.minX, section.bounds.width - 80)
        XCTAssertGreaterThan(position, 0)
        XCTAssertLessThan(position, 1)
        try scroll(0, phase: .cancelled)
        XCTAssertEqual(section.selectedIndex, 0)
        XCTAssertTrue(selections.isEmpty)

        try scroll(-100, phase: .began)
        try scroll(-120, phase: .changed)
        try scroll(0, phase: .ended)
        XCTAssertEqual(selections, [1])
        XCTAssertNotNil(pages[1].layer?.animation(forKey: "position"))

        try scroll(-100, phase: .began)
        try scroll(-450, phase: .changed)
        try scroll(0, phase: .ended)
        XCTAssertEqual(section.selectedIndex, 2)
        XCTAssertEqual(selections, [1, 2])
    }
}
