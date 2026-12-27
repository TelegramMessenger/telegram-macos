import XCTest
@testable import GalleryUI

final class PipWindowPlacementTests: XCTestCase {
    func testSecondaryDisplayOriginIsIncludedWhenPlacingTheWindow() {
        let screen = NSRect(x: -2560, y: -87, width: 2560, height: 1440)
        let size = NSSize(width: 500, height: 300)

        XCTAssertEqual(
            pictureInPictureWindowOrigin(screenFrame: screen, contentSize: size),
            NSPoint(x: -530, y: 1003)
        )
    }

    func testPrimaryDisplayPlacementRemainsInTheTopRightCorner() {
        let screen = NSRect(x: 0, y: 0, width: 1728, height: 1117)
        let size = NSSize(width: 500, height: 300)

        XCTAssertEqual(
            pictureInPictureWindowOrigin(screenFrame: screen, contentSize: size),
            NSPoint(x: 1198, y: 767)
        )
    }
}
