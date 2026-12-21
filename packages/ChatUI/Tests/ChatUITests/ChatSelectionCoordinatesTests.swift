import AppKit
import XCTest
@testable import ChatUI

final class ChatSelectionCoordinatesTests: XCTestCase {
    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    func testDrawnSelectionAndWidgetGeometryMatchTheUnflippedDocumentDuringScroll() {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 60, width: 400, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        window.contentView = content

        for container in [NSView(frame: NSRect(x: 27, y: 18, width: 348, height: 265)),
                          FlippedView(frame: NSRect(x: 27, y: 18, width: 348, height: 265))] {
            content.addSubview(container)
            container.setBoundsOrigin(NSPoint(x: 6, y: 12))
            let hidden = NSView(frame: .zero)
            hidden.isHidden = true
            container.addSubview(hidden)

            let origin = NSPoint(x: 44, y: 140)
            var dragAnchor: NSPoint?
            for offset: CGFloat in [0, 86, 300] {
                let frame = NSRect(x: 0, y: 265 + offset - 940, width: 348, height: 940)
                hidden.frame = frame
                let coordinates = ChatSelectionCoordinates(container: container, documentFrame: frame)
                let anchor = dragAnchor ?? coordinates.point(fromWindow: origin)
                dragAnchor = anchor

                XCTAssertEqual(coordinates.point(fromWindow: origin), hidden.convert(origin, from: nil))
                XCTAssertEqual(coordinates.point(inWindow: anchor), hidden.convert(anchor, to: nil))
                XCTAssertEqual(coordinates.point(inView: anchor), hidden.convert(anchor, to: container))

                let textFrame = NSRect(x: 20, y: 106, width: 177, height: 51)
                let documentRect = hidden.convert(textFrame, from: container)
                XCTAssertEqual(coordinates.rect(fromView: textFrame), documentRect)
            }
            hidden.removeFromSuperview()
            _ = ChatSelectionCoordinates(container: container, documentFrame: NSRect(x: 0, y: -60, width: 348, height: 450))
            XCTAssertTrue(container.subviews.isEmpty)
            container.removeFromSuperview()
        }
    }

    func testMountedDocumentKeepsItsAppKitConversion() {
        let view = FlippedView(frame: NSRect(x: 12, y: 23, width: 140, height: 128))
        view.setBoundsOrigin(NSPoint(x: 6, y: 8))
        let coordinates = ChatSelectionCoordinates(container: view)
        let point = NSPoint(x: 18, y: 48)
        let rect = NSRect(x: 11, y: 17, width: 41, height: 75)
        XCTAssertEqual(coordinates.point(fromWindow: point), view.convert(point, from: nil))
        XCTAssertEqual(coordinates.point(inWindow: point), view.convert(point, to: nil))
        XCTAssertEqual(coordinates.point(inView: point), point)
        XCTAssertEqual(coordinates.rect(fromView: rect), rect)
    }
}
