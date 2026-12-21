import Postbox
import XCTest
@testable import SettingsUI

final class SettingsSearchableItemIdTests: XCTestCase {
    func testRecentSearchIDsPreserveTheirStorageFormat() {
        let constructors: [(Int32) -> SettingsSearchableItemId] = [
            SettingsSearchableItemId.profile, SettingsSearchableItemId.proxy, SettingsSearchableItemId.savedMessages,
            SettingsSearchableItemId.calls, SettingsSearchableItemId.stickers, SettingsSearchableItemId.notifications,
            SettingsSearchableItemId.privacy, SettingsSearchableItemId.data, SettingsSearchableItemId.appearance,
            SettingsSearchableItemId.language, SettingsSearchableItemId.watch, SettingsSearchableItemId.passport,
            SettingsSearchableItemId.wallet, SettingsSearchableItemId.support, SettingsSearchableItemId.faq,
            SettingsSearchableItemId.general,
        ]
        for (offset, makeID) in constructors.enumerated() {
            let namespace = Int64(offset + 1) << 32
            for id: Int32 in [0, 1, .max] {
                XCTAssertEqual(makeID(id).index, namespace | Int64(id))
                XCTAssertEqual(SettingsSearchableItemId(index: namespace | Int64(id)), makeID(id))
            }
            XCTAssertEqual(makeID(-1).index, -1)
            XCTAssertEqual(SettingsSearchableItemId(index: namespace | Int64(UInt32.max)), makeID(-1))
            XCTAssertEqual(SettingsSearchableItemId(index: Int64.min | namespace), makeID(0))
        }
        for index: Int64 in [0, -1, .min, .max, 17 << 32] {
            XCTAssertNil(SettingsSearchableItemId(index: index))
        }
    }

    func testRecentSearchKeysKeepTheirLittleEndianBytes() {
        XCTAssertEqual(settingsSearchRecentItemKey(0x0102_0304_0506_0708).makeData(), Data([8, 7, 6, 5, 4, 3, 2, 1]))
        for index: Int64 in [0, 1, -1, .min, .max, 3 << 32 | 7, 9 << 32 | Int64(UInt32.max)] {
            XCTAssertEqual(settingsSearchRecentItemValue(settingsSearchRecentItemKey(index)), index)
        }
    }
}
