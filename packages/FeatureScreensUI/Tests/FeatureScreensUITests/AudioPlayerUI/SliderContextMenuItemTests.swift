import XCTest
@testable import FeatureScreensUI

final class SliderContextMenuItemTests: XCTestCase {
    func testVolumeScrubbingKeepsMenuOpenAndCommitsOnRelease() {
        var levels: [CGFloat] = [], synced: [Bool] = []
        let item = SliderContextMenuItem(volume: 1) { levels.append($0); synced.append($1) }
        for (event, value) in [("sliderStart", nil), ("slider", 1.5), ("slider", 2), ("sliderEnd", nil), ("slider", 1.0)] as [(String, Any?)] {
            XCTAssertFalse(item.rowEvent(event, value: value))
        }
        XCTAssertTrue(levels == [1.5, 2, 2, 1] && synced == [false, false, true, true])
    }
}
