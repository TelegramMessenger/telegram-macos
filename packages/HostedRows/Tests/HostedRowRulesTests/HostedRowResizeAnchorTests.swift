import Foundation
import HostedRowRules
import XCTest

final class HostedRowResizeAnchorTests: XCTestCase {
    func testTopAndBottomResizeAnchors() {
        XCTAssertEqual(HostedRowResizeAnchor.top, HostedRowResizeAnchor(from: 0, to: 0))
        XCTAssertEqual(HostedRowResizeAnchor.duration, 0.2)

        let grown = HostedRowResizeAnchor.bottom(oldHeight: 44, newHeight: 96)
        XCTAssertEqual(grown.from, 44)
        XCTAssertEqual(grown.to, 96)
        XCTAssertEqual(grown, HostedRowResizeAnchor(from: 44, to: 96))
        XCTAssertNotEqual(grown, HostedRowResizeAnchor.top)
    }
}
