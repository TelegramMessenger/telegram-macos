import XCTest
@testable import QrStudioUI

final class QrStudioSheetMotionTests: XCTestCase {
    private func makeGeometry(height: CGFloat = 874) -> QrStudioSheetGeometry {
        return QrStudioSheetGeometry(screen: CGSize(width: 402, height: height), safeBottom: 34, capsuleWidth: 152, bottomCornerRadius: 55)
    }

    func testGeometryEndpoints() {
        let geometry = self.makeGeometry()
        XCTAssertEqual(geometry.sheet, CGRect(x: 0, y: 874 - 342, width: 402, height: 342))
        XCTAssertEqual(geometry.capsule, CGRect(x: 125, y: 874 - 34 - 44, width: 152, height: 44))
        XCTAssertEqual(geometry.frame(rise: 0, spread: 0, pull: 0, lift: 0), geometry.capsule)
        XCTAssertEqual(geometry.frame(rise: 1, spread: 1, pull: 0, lift: 0), geometry.sheet)
        XCTAssertEqual(geometry.travel, geometry.capsule.minY - geometry.sheet.minY)
    }

    func testPullShiftsOnlyTheOpenWindow() {
        let geometry = self.makeGeometry()
        XCTAssertEqual(geometry.frame(rise: 1, spread: 1, pull: 40, lift: 0), geometry.sheet.offsetBy(dx: 0, dy: 40))
        XCTAssertEqual(geometry.frame(rise: 0, spread: 0, pull: 40, lift: 0), geometry.capsule)
        XCTAssertEqual(geometry.frame(rise: 1, spread: 1, pull: 0, lift: 100), geometry.sheet.offsetBy(dx: 0, dy: -100))
    }

    func testCornersInterpolateAndRespectTinyFrames() {
        let geometry = self.makeGeometry()
        let closed = geometry.corners(rise: 0, frame: geometry.capsule)
        XCTAssertEqual(closed.top, 22)
        XCTAssertEqual(closed.bottom, 22)
        let open = geometry.corners(rise: 1, frame: geometry.sheet)
        XCTAssertEqual(open.top, 27)
        XCTAssertEqual(open.bottom, 55)
        let tiny = geometry.corners(rise: 1, frame: CGRect(x: 0, y: 0, width: 30, height: 20))
        XCTAssertEqual(tiny.top, 10)
        XCTAssertEqual(tiny.bottom, 10)
    }

    func testSearchLift() {
        let geometry = self.makeGeometry()
        XCTAssertEqual(geometry.searchLift(keyboard: 0), 0)
        XCTAssertEqual(geometry.searchLift(keyboard: 100), 0)
        XCTAssertEqual(geometry.searchLift(keyboard: 336), 336 + 146 - 342)
    }

    func testPhases() {
        let start = QrStudioSheetGeometry.phases(grown: 0)
        XCTAssertEqual(start.icons, 1)
        XCTAssertEqual(start.glass, 1)
        XCTAssertEqual(start.background, 0)
        XCTAssertEqual(start.content, 0)
        let end = QrStudioSheetGeometry.phases(grown: 1)
        XCTAssertEqual(end.icons, 0)
        XCTAssertEqual(end.glass, 0)
        XCTAssertEqual(end.background, 1)
        XCTAssertEqual(end.content, 1)
        let early = QrStudioSheetGeometry.phases(grown: 0.1)
        XCTAssertEqual(early.icons, 0)
        XCTAssertEqual(early.content, 0)
        XCTAssertGreaterThan(early.background, 0)
    }

    func testCardFitsOnTallScreen() {
        let geometry = self.makeGeometry()
        let result = QrStudioSheetGeometry.raise(card: 319, groupY: 874 / 2 - 9.5, panelTop: geometry.sheet.minY, gap: 35)
        XCTAssertEqual(result.fit, 1)
        let restTop = (874 / 2 - 9.5) - (319 + 40) / 2
        let liftedTop = restTop + result.lift
        XCTAssertEqual(liftedTop + 319 + 40 + 35, geometry.sheet.minY, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(liftedTop, 108 - 0.001)
    }

    func testCardStaysWhenShortSheetLeavesRoom() {
        let result = QrStudioSheetGeometry.raise(card: 319, groupY: 874 / 2 - 9.5, panelTop: 874 - 200, gap: 35)
        XCTAssertEqual(result.fit, 1)
        XCTAssertEqual(result.lift, 0)
    }

    func testCardScalesOnShortScreen() {
        let geometry = self.makeGeometry(height: 568)
        let result = QrStudioSheetGeometry.raise(card: 319, groupY: 568 / 2 - 9.5, panelTop: geometry.sheet.minY, gap: 35)
        XCTAssertLessThan(result.fit, 1)
        XCTAssertGreaterThanOrEqual(result.fit, 0.4)
        let restTop = (568.0 / 2 - 9.5) - (319.0 + 40) / 2
        let visibleTop = restTop + result.lift + 319 * (1 - result.fit)
        XCTAssertGreaterThanOrEqual(visibleTop, 108 - 0.001)
    }
}
