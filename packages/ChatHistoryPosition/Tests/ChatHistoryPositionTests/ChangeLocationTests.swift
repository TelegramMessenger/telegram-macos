import XCTest
import ChatHistoryPosition

final class ChangeLocationTests: XCTestCase {
    private func assertMapping(_ location: ChangeLocation, oldHeight: Px = 100, newHeight: Px, _ cases: [(Px, Px)],
                               file: StaticString = #filePath, line: UInt = #line) {
        for (point, expected) in cases {
            XCTAssertEqual(location.map(pointPx: point, oldHeightPx: oldHeight, newHeightPx: newHeight), expected, file: file, line: line)
        }
    }

    func testChangeLocationMappings() {
        assertMapping(.end, newHeight: 150, [(0, 0), (30, 30), (100, 100)])
        assertMapping(.end, newHeight: 60, [(30, 30), (80, 60)])
        assertMapping(.end, newHeight: 0, [(100, 0)])
        assertMapping(.start, newHeight: 150, [(30, 80), (0, 50), (100, 150)])
        assertMapping(.start, newHeight: 60, [(80, 40), (30, 0), (100, 60)])
        assertMapping(.at(40), newHeight: 130, [(10, 10), (39, 39), (40, 70), (90, 120), (100, 130)])
        assertMapping(.at(0), newHeight: 130, [(0, 30)])
        assertMapping(.at(100), newHeight: 130, [(99, 99)])
        assertMapping(.at(-50), newHeight: 110, [(-20, 0)])
        assertMapping(.at(40), newHeight: 70, [(10, 10), (40, 40), (55, 40), (69, 40), (70, 40), (90, 60), (100, 70)])
        assertMapping(.at(80), newHeight: 50, [(90, 50)])
        assertMapping(.whole, newHeight: 60, [(30, 30), (80, 60)])
        assertMapping(.whole, newHeight: 150, [(80, 80), (100, 100)])
        assertMapping(.whole, newHeight: 0, [(50, 0)])
        assertMapping(.reflow, newHeight: 150, [(10, 15), (33, 50), (67, 101), (100, 150), (0, 0)])
        assertMapping(.reflow, newHeight: 70, [(33, 23), (50, 35)])
        assertMapping(.reflow, oldHeight: 3, newHeight: 2, [(1, 1)])
        assertMapping(.reflow, oldHeight: 3, newHeight: 1, [(1, 0)])
        assertMapping(.reflow, oldHeight: 0, newHeight: 150, [(20, 0)])
    }

    func testRegroupMapsIntoTheMergedRow() {
        let cases: [(ChangeLocation, Px, Px, Px, Px)] = [
            (.end, 100, 20, 260, 120), (.start, 100, 20, 260, 150), (.whole, 150, 70, 200, 200),
            (.reflow, 100, 20, 460, 240), (.at(100), 0, 20, 260, 20), (.at(100), 150, 10, 260, 190),
        ]
        for (loc, offset, point, newHeight, expected) in cases {
            XCTAssertEqual(loc.mapIntoRegroup(memberOffsetPx: offset, pointPx: point, runHeightPx: 230, newHeightPx: newHeight), expected)
        }
    }
}
