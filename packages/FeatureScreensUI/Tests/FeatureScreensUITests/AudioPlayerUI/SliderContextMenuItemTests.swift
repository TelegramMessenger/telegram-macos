import XCTest
@testable import FeatureScreensUI

final class SliderContextMenuItemTests: XCTestCase {
    func testSpeedScrubbingKeepsMenuOpenAndCommitsOnRelease() {
        var rates: [CGFloat] = [], synced: [Bool] = []
        let item = SliderContextMenuItem(volume: 1, minValue: 0.2, maxValue: 2.5, midValue: 1) { rates.append($0); synced.append($1) }
        for (event, value) in [("sliderStart", nil), ("slider", 1.5), ("slider", 2), ("sliderEnd", nil), ("slider", 1.0)] as [(String, Any?)] {
            XCTAssertFalse(item.rowEvent(event, value: value))
        }
        XCTAssertTrue(rates == [1.5, 2, 2, 1] && synced == [false, false, true, true])
    }
}
