import Foundation
import InAppSettings
import PlatformServices
import XCTest

final class LaunchDefaultsTests: XCTestCase {
    private func withPreference(_ key: String, _ value: Int, check: () -> Void) {
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var preferences = original
        preferences[key] = value
        defaults.setVolatileDomain(preferences, forName: domain)
        defer { defaults.setVolatileDomain(original, forName: domain) }
        XCTAssertEqual(defaults.integer(forKey: key), value)
        check()
    }

    func testArchiveRestoresKnownStatesAndDefaultsToVisibleForUnknownValues() {
        for value in [0, 1, 2, 3, -1, Int.max, Int.min] {
            withPreference("kArchiveIsHidden", value) {
                XCTAssertEqual(FastSettings.archiveStatus, ItemHideStatus(rawValue: value) ?? .normal)
            }
        }
    }

    func testEntertainmentStateIgnoresOutOfRangeValues() {
        for value in [0, 1, 2, 3, -1, Int.max, Int.min, 1 << 32 | 2] {
            withPreference("kEntertainmentType", value) {
                XCTAssertEqual(FastSettings.entertainmentState, value == 1 ? .stickers : value == 2 ? .gifs : .emoji)
            }
        }
    }

    func testRecordingStateIgnoresOutOfRangeValues() {
        for value in [0, 1, 2, -1, Int.max, Int.min, 1 << 32 | 1] {
            withPreference("kRecordingStateType", value) {
                XCTAssertEqual(FastSettings.recordingState, value == 1 ? .video : .voice)
            }
        }
    }

    func testForceTouchIgnoresOutOfRangeValues() {
        for value in [0, 1, 2, 3, 4, 5, -1, Int.max, Int.min, 1 << 32] {
            withPreference("kForceTouchAction", value) {
                let expected = Int32(exactly: value).flatMap(ForceTouchAction.init(rawValue:)) ?? .react
                XCTAssertEqual(FastSettings.forceTouchAction, expected)
            }
        }
    }

    func testLeftColumnRestoresOnlyUsableRoundedWidths() {
        let defaults = UserDefaults.standard
        let key = "kLeftColumnWidth"
        let original = defaults.object(forKey: key)
        defer { defaults.set(original, forKey: key) }
        defaults.removeObject(forKey: key)
        XCTAssertEqual(FastSettings.leftColumnWidth, 300)
        for value in [Double.nan, .infinity, -.infinity, .greatestFiniteMagnitude, -1, 0, 0.4] {
            defaults.set(value, forKey: key)
            XCTAssertEqual(FastSettings.leftColumnWidth, 300)
        }
        defaults.set(Int.max, forKey: key)
        XCTAssertEqual(FastSettings.leftColumnWidth, 300)
        defaults.set("444", forKey: key)
        XCTAssertEqual(FastSettings.leftColumnWidth, 300)
        defaults.set(326.5, forKey: key)
        XCTAssertEqual(FastSettings.leftColumnWidth, 327)
        FastSettings.updateLeftColumnWidth(421.4)
        XCTAssertEqual(defaults.double(forKey: key), 421)
        for value in [CGFloat.nan, .infinity, -.infinity, .greatestFiniteMagnitude, -1, 0, 0.4, 421.3] {
            FastSettings.updateLeftColumnWidth(value)
            XCTAssertEqual(defaults.double(forKey: key), 421)
        }
        FastSettings.updateLeftColumnWidth(421.5)
        XCTAssertEqual(FastSettings.leftColumnWidth, 422)
        defaults.set(365, forKey: key)
        FastSettings.updateLeftColumnWidth(422)
        XCTAssertEqual(defaults.double(forKey: key), 422)
    }

    func testLogoutForgetsTheWebProfileAndNeverCreatesOne() throws {
        let id = Int64.random(in: 1 ... .max), key = "_uuid_\(id)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let profile = try XCTUnwrap(FastSettings.getUUID(id))
        FastSettings.clear_uuid(id, lastAccount: false) { _, finish in finish(false) }
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), profile.uuidString)
        var stores: [PlatformWebStore] = [], finish: ((Bool) -> Void)?
        FastSettings.clear_uuid(id, lastAccount: false) { stores.append($0); finish = $1 }
        XCTAssertEqual(stores, [.profile(profile)])
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), profile.uuidString)
        try XCTUnwrap(finish)(true)
        XCTAssertNil(UserDefaults.standard.object(forKey: key))
        FastSettings.clear_uuid(id, lastAccount: true) { stores.append($0); $1(true) }
        XCTAssertEqual(stores, [.profile(profile), .shared])
        XCTAssertNil(UserDefaults.standard.object(forKey: key))
    }

    func testClearOnlyMatchingStoredKeysIncludingPendingWrites() {
        let defaults = UserDefaults.standard
        let prefix = "dice_\(UUID().uuidString)_"
        let matching = [prefix, prefix + "42", prefix + "🎲"]
        let unrelated = ["other_" + prefix, prefix.uppercased(), String(prefix.dropLast())]
        defer {
            for key in matching + unrelated {
                defaults.removeObject(forKey: key)
            }
        }
        for key in matching + unrelated {
            defaults.set([1, 2, 3], forKey: key)
        }
        clearUserDefaultsObject(forKeyPrefix: prefix)
        for key in matching {
            XCTAssertNil(defaults.object(forKey: key))
        }
        defaults.set(true, forKey: prefix)
        clearUserDefaultsObject(forKeyPrefix: prefix)
        XCTAssertNil(defaults.object(forKey: prefix))
        for key in unrelated {
            XCTAssertEqual(defaults.array(forKey: key) as? [Int], [1, 2, 3])
        }
    }

    func testCleanupPreservesCharacterBoundariesAndCanonicalPrefixMatches() {
        let defaults = UserDefaults.standard
        let prefix = "dice_launchtest_"
        let keys = [
            prefix, prefix + "🎲", prefix + "42", prefix + "\u{301}", prefix + "\u{200D}9",
            "Dice_launchtest_", "dialog_launchtest_", "東京." + prefix,
            "K." + prefix, "K." + prefix + "legacy", "é." + prefix, "e\u{301}." + prefix + "other"
        ]
        defer {
            for key in keys { defaults.removeObject(forKey: key) }
        }
        for filter in [prefix, "K." + prefix, "e\u{301}." + prefix] {
            for key in keys { defaults.set(true, forKey: key) }
            clearUserDefaultsObject(forKeyPrefix: filter)
            for key in keys {
                XCTAssertEqual(defaults.bool(forKey: key), !key.hasPrefix(filter), key.debugDescription)
            }
        }
    }

    func testLaunchCleanupRejectsShortAndNearlyMatchingKeys() {
        let defaults = UserDefaults.standard
        let prefix = "roll_"
        let keys = ["r", "roll", "Roll_", "rolls", "role_", "rol_🎲", "ro\u{301}ll_", "roll_\u{301}", "roll_🎲", "roll_42"]
        let original = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, original) {
                defaults.set(value, forKey: key)
            }
        }
        for key in keys {
            defaults.set([1, 2, 3], forKey: key)
        }
        clearUserDefaultsObject(forKeyPrefix: prefix)
        for key in keys {
            XCTAssertEqual(defaults.array(forKey: key) as? [Int], key.hasPrefix(prefix) ? nil : [1, 2, 3], key.debugDescription)
        }
    }
}
