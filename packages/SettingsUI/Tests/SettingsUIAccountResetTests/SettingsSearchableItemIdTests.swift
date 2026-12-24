import Postbox
import XCTest
@testable import SettingsUI

final class SettingsSearchableItemIdTests: XCTestCase {
    func testRecentSearchKeysKeepTheirLittleEndianBytes() {
        XCTAssertEqual(settingsSearchRecentItemKey(0x0102_0304_0506_0708).makeData(), Data([8, 7, 6, 5, 4, 3, 2, 1]))
        for index: Int64 in [0, 1, -1, .min, .max, 3 << 32 | 7, 9 << 32 | Int64(UInt32.max)] {
            XCTAssertEqual(settingsSearchRecentItemValue(settingsSearchRecentItemKey(index)), index)
        }
    }
}
