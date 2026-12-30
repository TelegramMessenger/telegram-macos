import Foundation
@testable import InAppSettings
import PlatformServices
import XCTest

final class LaunchDefaultsTests: IsolatedSettingsTestCase {
    func testArchiveRestoresKnownStatesAndDefaultsToVisibleForUnknownValues() {
        for value in [0, 1, 2, 3, -1, Int.max, Int.min] {
            XCTAssertEqual(migrated(["kArchiveIsHidden": value]).archiveStatus, ItemHideStatus(rawValue: value) ?? .normal)
        }
    }

    func testEntertainmentStateIgnoresOutOfRangeValues() {
        for value in [0, 1, 2, 3, -1, Int.max, Int.min, 1 << 32 | 2] {
            DeviceSettings.store = SettingsTable(SettingsMigration.device(["kEntertainmentType": value]))
            XCTAssertEqual(DeviceSettings.entertainmentState, value == 1 ? .stickers : value == 2 ? .gifs : .emoji)
        }
    }

    func testRecordingStateIgnoresOutOfRangeValues() {
        for value in [0, 1, 2, -1, Int.max, Int.min, 1 << 32 | 1] {
            DeviceSettings.store = SettingsTable(SettingsMigration.device(["kRecordingStateType": value]))
            XCTAssertEqual(DeviceSettings.recordingState, value == 1 ? .video : .voice)
        }
    }

    func testForceTouchIgnoresOutOfRangeValues() {
        for value in [0, 1, 2, 3, 4, 5, -1, Int.max, Int.min, 1 << 32] {
            DeviceSettings.store = SettingsTable(SettingsMigration.device(["kForceTouchAction": value]))
            let expected = Int32(exactly: value).flatMap(ForceTouchAction.init(rawValue:)) ?? .react
            XCTAssertEqual(DeviceSettings.forceTouchAction, expected)
        }
    }

    func testLeftColumnRestoresOnlyUsableRoundedWidths() {
        let key = "kLeftColumnWidth"
        XCTAssertEqual(DeviceSettings.leftColumnWidth, 300)
        for value in [Double.nan, Double.infinity, -Double.infinity, Double.greatestFiniteMagnitude, -1.0, 0.0, 0.4, Int.max, "444"] as [Any] {
            DeviceSettings.store = SettingsTable(SettingsMigration.device([key: value]))
            XCTAssertEqual(DeviceSettings.leftColumnWidth, 300)
        }
        DeviceSettings.store = SettingsTable(SettingsMigration.device([key: 326.5]))
        XCTAssertEqual(DeviceSettings.leftColumnWidth, 327)
        DeviceSettings.updateLeftColumnWidth(421.4)
        XCTAssertEqual(DeviceSettings.store.value(key, as: Double.self), 421)
        for value in [CGFloat.nan, .infinity, -.infinity, .greatestFiniteMagnitude, -1, 0, 0.4, 421.3] {
            DeviceSettings.updateLeftColumnWidth(value)
            XCTAssertEqual(DeviceSettings.store.value(key, as: Double.self), 421)
        }
        DeviceSettings.updateLeftColumnWidth(421.5)
        XCTAssertEqual(DeviceSettings.leftColumnWidth, 422)
        DeviceSettings.store = SettingsTable(SettingsMigration.device([key: 365]))
        DeviceSettings.updateLeftColumnWidth(422)
        XCTAssertEqual(DeviceSettings.store.value(key, as: Double.self), 422)
    }

    func testLogoutForgetsTheWebProfileAndNeverCreatesOne() throws {
        let id = Int64.random(in: 1 ... .max), key = "_uuid_\(id)"
        let prefs = AccountPreferences(id, store: SettingsTable())
        let profile = try XCTUnwrap(prefs.webProfile())
        prefs.clearWebProfile(lastAccount: false) { _, finish in finish(false) }
        XCTAssertEqual(prefs.store.value(key, as: String.self), profile.uuidString)
        var stores: [PlatformWebStore] = [], finish: ((Bool) -> Void)?
        prefs.clearWebProfile(lastAccount: false) { stores.append($0); finish = $1 }
        XCTAssertEqual(stores, [.profile(profile)])
        XCTAssertEqual(prefs.store.value(key, as: String.self), profile.uuidString)
        try XCTUnwrap(finish)(true)
        XCTAssertNil(prefs.store.value(key, as: String.self))
        prefs.clearWebProfile(lastAccount: true) { stores.append($0); $1(true) }
        XCTAssertEqual(stores, [.profile(profile), .shared])
        XCTAssertNil(prefs.store.value(key, as: String.self))
    }

    func testClearOnlyMatchingStoredKeysIncludingPendingWrites() {
        let defaults = UserDefaults.standard
        let prefix = "dice_\(UUID().uuidString)_"
        let matching = [prefix, prefix + "42", prefix + "🎲"]
        let unrelated = ["other_" + prefix, prefix.uppercased(), String(prefix.dropLast())]
        defer { for key in matching + unrelated { defaults.removeObject(forKey: key) } }
        for key in matching + unrelated { defaults.set([1, 2, 3], forKey: key) }
        clearUserDefaultsObject(forKeyPrefix: prefix)
        for key in matching { XCTAssertNil(defaults.object(forKey: key)) }
        defaults.set(true, forKey: prefix)
        clearUserDefaultsObject(forKeyPrefix: prefix)
        XCTAssertNil(defaults.object(forKey: prefix))
        for key in unrelated { XCTAssertEqual(defaults.array(forKey: key) as? [Int], [1, 2, 3]) }
    }

    func testCleanupPreservesCharacterBoundariesAndCanonicalPrefixMatches() {
        let defaults = UserDefaults.standard
        let prefix = "dice_launchtest_"
        let keys = [
            prefix, prefix + "🎲", prefix + "42", prefix + "\u{301}", prefix + "\u{200D}9",
            "Dice_launchtest_", "dialog_launchtest_", "東京." + prefix,
            "K." + prefix, "K." + prefix + "legacy", "é." + prefix, "e\u{301}." + prefix + "other"
        ]
        defer { for key in keys { defaults.removeObject(forKey: key) } }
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
        defer { for (key, value) in zip(keys, original) { defaults.set(value, forKey: key) } }
        for key in keys { defaults.set([1, 2, 3], forKey: key) }
        clearUserDefaultsObject(forKeyPrefix: prefix)
        for key in keys {
            XCTAssertEqual(defaults.array(forKey: key) as? [Int], key.hasPrefix(prefix) ? nil : [1, 2, 3], key.debugDescription)
        }
    }
}
