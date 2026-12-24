import XCTest
@testable import GalleryUI

final class PipPlacementTests: XCTestCase {
    func testPrimaryDisplayPlacesPipAtTopRight() {
        let frame = initialPipFrame(
            size: NSMakeSize(585, 250),
            screenFrame: NSMakeRect(0, 0, 1728, 1117),
            visibleFrame: NSMakeRect(0, 0, 1728, 1084)
        )
        XCTAssertEqual(frame, NSMakeRect(1113, 817, 585, 250))
    }

    func testLeftSecondaryDisplayUsesScreenOrigin() {
        let frame = initialPipFrame(
            size: NSMakeSize(585, 250),
            screenFrame: NSMakeRect(-2560, -87, 2560, 1440),
            visibleFrame: NSMakeRect(-2560, -33, 2560, 1386)
        )
        XCTAssertEqual(frame, NSMakeRect(-615, 1053, 585, 250))
    }

    func testRightAndBelowSecondaryDisplaysUseScreenOrigin() {
        let right = initialPipFrame(
            size: NSMakeSize(400, 225),
            screenFrame: NSMakeRect(1728, 100, 1920, 1080),
            visibleFrame: NSMakeRect(1728, 100, 1920, 1055)
        )
        XCTAssertEqual(right, NSMakeRect(3218, 905, 400, 225))

        let below = initialPipFrame(
            size: NSMakeSize(400, 225),
            screenFrame: NSMakeRect(0, -1440, 2560, 1440),
            visibleFrame: NSMakeRect(0, -1440, 2560, 1410)
        )
        XCTAssertEqual(below, NSMakeRect(2130, -275, 400, 225))
    }

    func testClampsIntoVisibleFrame() {
        let tallMenuBar = initialPipFrame(
            size: NSMakeSize(585, 250),
            screenFrame: NSMakeRect(0, 0, 1728, 1117),
            visibleFrame: NSMakeRect(0, 0, 1728, 1050)
        )
        XCTAssertEqual(tallMenuBar, NSMakeRect(1113, 800, 585, 250))

        let oversized = initialPipFrame(
            size: NSMakeSize(585, 250),
            screenFrame: NSMakeRect(-500, 100, 400, 300),
            visibleFrame: NSMakeRect(-450, 120, 300, 200)
        )
        XCTAssertEqual(oversized, NSMakeRect(-450, 120, 585, 250))
    }
}
