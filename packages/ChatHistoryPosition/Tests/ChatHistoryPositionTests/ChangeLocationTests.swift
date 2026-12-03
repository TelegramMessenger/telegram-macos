import XCTest
import ChatHistoryPosition

final class ChangeLocationTests: XCTestCase {
    func testEndKeepsTheDistanceFromTheTop() {
        let location = ChangeLocation.end
        XCTAssertEqual(location.map(pointPx: 0, oldHeightPx: 100, newHeightPx: 150), 0)
        XCTAssertEqual(location.map(pointPx: 30, oldHeightPx: 100, newHeightPx: 150), 30)
        XCTAssertEqual(location.map(pointPx: 100, oldHeightPx: 100, newHeightPx: 150), 100)
        XCTAssertEqual(location.map(pointPx: 30, oldHeightPx: 100, newHeightPx: 60), 30)
        XCTAssertEqual(location.map(pointPx: 80, oldHeightPx: 100, newHeightPx: 60), 60)
        XCTAssertEqual(location.map(pointPx: 100, oldHeightPx: 100, newHeightPx: 0), 0)
    }

    func testStartKeepsTheDistanceFromTheBottom() {
        let location = ChangeLocation.start
        XCTAssertEqual(location.map(pointPx: 30, oldHeightPx: 100, newHeightPx: 150), 80)
        XCTAssertEqual(location.map(pointPx: 0, oldHeightPx: 100, newHeightPx: 150), 50)
        XCTAssertEqual(location.map(pointPx: 100, oldHeightPx: 100, newHeightPx: 150), 150)
        XCTAssertEqual(location.map(pointPx: 80, oldHeightPx: 100, newHeightPx: 60), 40)
        XCTAssertEqual(location.map(pointPx: 30, oldHeightPx: 100, newHeightPx: 60), 0)
        XCTAssertEqual(location.map(pointPx: 100, oldHeightPx: 100, newHeightPx: 60), 60)
    }

    func testAtSplitsPointsAboveAndBelow() {
        let location = ChangeLocation.at(40)
        XCTAssertEqual(location.map(pointPx: 10, oldHeightPx: 100, newHeightPx: 130), 10)
        XCTAssertEqual(location.map(pointPx: 39, oldHeightPx: 100, newHeightPx: 130), 39)
        XCTAssertEqual(location.map(pointPx: 40, oldHeightPx: 100, newHeightPx: 130), 70)
        XCTAssertEqual(location.map(pointPx: 90, oldHeightPx: 100, newHeightPx: 130), 120)
        XCTAssertEqual(location.map(pointPx: 100, oldHeightPx: 100, newHeightPx: 130), 130)
        XCTAssertEqual(ChangeLocation.at(0).map(pointPx: 0, oldHeightPx: 100, newHeightPx: 130), 30)
        XCTAssertEqual(ChangeLocation.at(100).map(pointPx: 99, oldHeightPx: 100, newHeightPx: 130), 99)
    }

    func testAtShrinkClampsPointsInsideTheRemovedSpan() {
        let location = ChangeLocation.at(40)
        XCTAssertEqual(location.map(pointPx: 10, oldHeightPx: 100, newHeightPx: 70), 10)
        XCTAssertEqual(location.map(pointPx: 40, oldHeightPx: 100, newHeightPx: 70), 40)
        XCTAssertEqual(location.map(pointPx: 55, oldHeightPx: 100, newHeightPx: 70), 40)
        XCTAssertEqual(location.map(pointPx: 69, oldHeightPx: 100, newHeightPx: 70), 40)
        XCTAssertEqual(location.map(pointPx: 70, oldHeightPx: 100, newHeightPx: 70), 40)
        XCTAssertEqual(location.map(pointPx: 90, oldHeightPx: 100, newHeightPx: 70), 60)
        XCTAssertEqual(location.map(pointPx: 100, oldHeightPx: 100, newHeightPx: 70), 70)
        XCTAssertEqual(ChangeLocation.at(80).map(pointPx: 90, oldHeightPx: 100, newHeightPx: 50), 50)
    }

    func testWholeClampsToTheNewHeight() {
        let location = ChangeLocation.whole
        XCTAssertEqual(location.map(pointPx: 30, oldHeightPx: 100, newHeightPx: 60), 30)
        XCTAssertEqual(location.map(pointPx: 80, oldHeightPx: 100, newHeightPx: 60), 60)
        XCTAssertEqual(location.map(pointPx: 80, oldHeightPx: 100, newHeightPx: 150), 80)
        XCTAssertEqual(location.map(pointPx: 100, oldHeightPx: 100, newHeightPx: 150), 100)
        XCTAssertEqual(location.map(pointPx: 50, oldHeightPx: 100, newHeightPx: 0), 0)
    }

    func testReflowKeepsTheFractionToTheNearestPixel() {
        let location = ChangeLocation.reflow
        XCTAssertEqual(location.map(pointPx: 10, oldHeightPx: 100, newHeightPx: 150), 15)
        XCTAssertEqual(location.map(pointPx: 33, oldHeightPx: 100, newHeightPx: 150), 50)
        XCTAssertEqual(location.map(pointPx: 67, oldHeightPx: 100, newHeightPx: 150), 101)
        XCTAssertEqual(location.map(pointPx: 100, oldHeightPx: 100, newHeightPx: 150), 150)
        XCTAssertEqual(location.map(pointPx: 33, oldHeightPx: 100, newHeightPx: 70), 23)
        XCTAssertEqual(location.map(pointPx: 50, oldHeightPx: 100, newHeightPx: 70), 35)
        XCTAssertEqual(location.map(pointPx: 1, oldHeightPx: 3, newHeightPx: 2), 1)
        XCTAssertEqual(location.map(pointPx: 1, oldHeightPx: 3, newHeightPx: 1), 0)
        XCTAssertEqual(location.map(pointPx: 0, oldHeightPx: 100, newHeightPx: 150), 0)
        XCTAssertEqual(location.map(pointPx: 20, oldHeightPx: 0, newHeightPx: 150), 0)
    }

    func testRegroupMapsIntoTheMergedRow() {
        let memberHeights: [Px] = [100, 50, 80]
        let runHeight = memberHeights.reduce(0, +)
        let secondMemberOffset: Px = 100
        let thirdMemberOffset: Px = 150
        XCTAssertEqual(ChangeLocation.end.mapIntoRegroup(memberOffsetPx: secondMemberOffset, pointPx: 20, runHeightPx: runHeight, newHeightPx: 260), 120)
        XCTAssertEqual(ChangeLocation.start.mapIntoRegroup(memberOffsetPx: secondMemberOffset, pointPx: 20, runHeightPx: runHeight, newHeightPx: 260), 150)
        XCTAssertEqual(ChangeLocation.whole.mapIntoRegroup(memberOffsetPx: thirdMemberOffset, pointPx: 70, runHeightPx: runHeight, newHeightPx: 200), 200)
        XCTAssertEqual(ChangeLocation.reflow.mapIntoRegroup(memberOffsetPx: secondMemberOffset, pointPx: 20, runHeightPx: runHeight, newHeightPx: 460), 240)
        XCTAssertEqual(ChangeLocation.at(100).mapIntoRegroup(memberOffsetPx: 0, pointPx: 20, runHeightPx: runHeight, newHeightPx: 260), 20)
        XCTAssertEqual(ChangeLocation.at(100).mapIntoRegroup(memberOffsetPx: thirdMemberOffset, pointPx: 10, runHeightPx: runHeight, newHeightPx: 260), 190)
    }
}
