import SettingsState
import XCTest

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

    func testSavedSearchesOfEveryKindStillOpen() {
        let saved: [(Int64, SettingsSearchableItemId)] = [
            (4294967301, .profile(5)), (8589934593, .proxy(1)), (12884901888, .savedMessages(0)), (17179869185, .calls(1)),
            (21474836482, .stickers(2)), (25769803779, .notifications(3)), (30064771076, .privacy(4)), (34359738373, .data(5)),
            (38654705671, .appearance(7)), (42949672961, .language(1)), (47244640256, .watch(0)), (51539607552, .passport(0)),
            (55834574848, .wallet(0)), (60129542144, .support(0)), (64424509452, .faq(12)), (68719476737, .general(1)),
        ]
        for (index, id) in saved {
            XCTAssertEqual(SettingsSearchableItemId(index: index), id)
            XCTAssertEqual(id.index, index)
        }
        XCTAssertEqual(Set(saved.map { $0.1 }).count, 16)
    }

    func testUnknownKindsAreSkippedWhateverTheirNumber() {
        for kind: Int64 in [0, 17, 18, 0xffff, 0x7fffffff, -1, -17] {
            for id: Int64 in [0, 1, 0x7fffffff, 0x80000000, 0xffffffff] {
                XCTAssertNil(SettingsSearchableItemId(index: kind << 32 | id))
            }
        }
    }

    func testNegativeNumbersLoseTheirKindWhenSaved() {
        for id: Int32 in [-1, -2, .min] {
            XCTAssertEqual(SettingsSearchableItemId.faq(id).index, Int64(id))
            XCTAssertNil(SettingsSearchableItemId(index: Int64(id)))
        }
        XCTAssertEqual(SettingsSearchableItemId(index: 1 << 32 | 0x80000000), .profile(.min))
        XCTAssertEqual(SettingsSearchableItemId(index: 16 << 32 | 0xffffffff), .general(-1))
    }
}
