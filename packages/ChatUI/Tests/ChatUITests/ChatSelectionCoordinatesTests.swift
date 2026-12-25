import Foundation
import LoomUI
import XCTest
@testable import ChatUI

final class ChatSelectionCoordinatesTests: XCTestCase {
    private final class FlippedView: LoomPlatformView {
        override var isFlipped: Bool { true }
    }

    func testTheDrawnDocumentGrowsUpwardsInAFlippedContainerDuringScroll() {
        UITestBootstrap.install()
        let window = UITestBootstrap.window(size: CGSize(width: 400, height: 300), deferred: false)
        defer { window.close() }
        let container = FlippedView(frame: CGRect(x: 27, y: 18, width: 348, height: 265)), pressed = CGPoint(x: 44, y: 140)
        window.mount(container)
        for offset: CGFloat in [0, 86, 300] {
            let coordinates = ChatSelectionCoordinates(container: container, documentFrame: CGRect(x: 0, y: 265 + offset - 940, width: 348, height: 940))
            XCTAssertEqual(coordinates.point(inView: CGPoint(x: 17, y: 143 + offset)), CGPoint(x: 17, y: 122))
            XCTAssertEqual(coordinates.rect(fromView: CGRect(x: 20, y: 106, width: 177, height: 51)), CGRect(x: 20, y: 108 + offset, width: 177, height: 51))
            XCTAssertEqual(coordinates.point(inWindow: coordinates.point(fromWindow: pressed)), pressed)
            XCTAssertEqual(coordinates.point(inView: coordinates.point(fromWindow: pressed)), container.convert(pressed, from: nil))
        }
        XCTAssertTrue(container.subviews.isEmpty)
    }

    func testMountedDocumentKeepsTheConversionOfItsView() {
        let view = FlippedView(frame: NSRect(x: 12, y: 23, width: 140, height: 128))
        #if canImport(AppKit)
        view.setBoundsOrigin(NSPoint(x: 6, y: 8))
        #endif
        let coordinates = ChatSelectionCoordinates(container: view)
        let point = NSPoint(x: 18, y: 48)
        let rect = NSRect(x: 11, y: 17, width: 41, height: 75)
        XCTAssertEqual(coordinates.point(fromWindow: point), view.convert(point, from: nil))
        XCTAssertEqual(coordinates.point(inWindow: point), view.convert(point, to: nil))
        XCTAssertEqual(coordinates.point(inView: point), point)
        XCTAssertEqual(coordinates.rect(fromView: rect), rect)
    }
}
