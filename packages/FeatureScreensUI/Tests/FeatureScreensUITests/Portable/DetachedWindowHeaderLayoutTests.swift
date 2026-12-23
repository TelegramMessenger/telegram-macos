import XCTest
@testable import FeatureScreensUI

final class DetachedWindowHeaderLayoutTests: XCTestCase {
    func testCompactLayoutStartsBelowTheStandardWidth() {
        XCTAssertTrue(DetachedWindowHeaderLayout.usesCompactLayout(width: 649.99))
        XCTAssertFalse(DetachedWindowHeaderLayout.usesCompactLayout(width: 650))
        XCTAssertFalse(DetachedWindowHeaderLayout.usesCompactLayout(width: 900))
    }

    func testButtonsArePlacedInsideTheCapsule() {
        let layout = DetachedWindowHeaderLayout(buttonsFrame: CGRect(x: 30, y: 5, width: 20, height: 20), titlebarFrame: CGRect(x: 0, y: 0, width: 650, height: 60))
        XCTAssertEqual(layout.buttonsOffset, CGPoint(x: -8, y: 17))
        XCTAssertEqual(layout.capsuleFrame, CGRect(x: 12, y: 12, width: 40, height: 40))
        XCTAssertEqual(layout.reservedWidth, 62)
    }

    func testVerticalPlacementDoesNotPassTheTitlebarEnd() {
        let layout = DetachedWindowHeaderLayout(buttonsFrame: CGRect(x: 12, y: 0, width: 20, height: 20), titlebarFrame: CGRect(x: 0, y: 0, width: 650, height: 30))
        XCTAssertEqual(layout.buttonsOffset.y, 10)
    }

    func testOddButtonHeightsUseWholePointPadding() {
        let layout = DetachedWindowHeaderLayout(buttonsFrame: CGRect(x: 12, y: 0, width: 21, height: 19), titlebarFrame: CGRect(x: 0, y: 0, width: 650, height: 60))
        XCTAssertEqual(layout.capsuleFrame.width, 41)
    }

    func testCapsuleWidthFollowsThePlacedButtons() {
        let narrow = DetachedWindowHeaderLayout(buttonsFrame: CGRect(x: 12, y: 0, width: 16, height: 20), titlebarFrame: CGRect(x: 0, y: 0, width: 650, height: 60))
        let wide = DetachedWindowHeaderLayout(buttonsFrame: CGRect(x: 12, y: 0, width: 44, height: 20), titlebarFrame: CGRect(x: 0, y: 0, width: 650, height: 60))
        XCTAssertEqual(narrow.capsuleFrame.width, 36)
        XCTAssertEqual(wide.capsuleFrame.width, 64)
        XCTAssertEqual(wide.reservedWidth - narrow.reservedWidth, 28)
    }
}
