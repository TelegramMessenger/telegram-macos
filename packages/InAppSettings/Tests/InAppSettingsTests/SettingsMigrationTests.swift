import Foundation
@testable import InAppSettings
import TelegramCore
import XCTest

class IsolatedSettingsTestCase: XCTestCase {
    func migrated(_ old: [String: Any]) -> AccountPreferences {
        AccountPreferences(1, store: SettingsTable(SettingsMigration.account(old, record: 1, peer: 42, records: [1])))
    }
    override func setUp() { DeviceSettings.store = SettingsTable() }
    override func tearDown() { DeviceSettings.store = DesktopSettingsBackend.device }
}

final class SettingsMigrationTests: IsolatedSettingsTestCase {
    func testDeviceKeysPreserveValuesAndIgnoreForeignPreferences() {
        let strings = ["kSendingType", "kDefaultScreenShare", "kDefaultVideoShare", "_uuid_default"]
        let numbers = ["kEntertainmentType", "kRecordingStateType", "kForceTouchAction", "kPlayingRate2", "kPlayingMusicRate", "kPlayingVideoRate", "kVolumeRate", "kStoryVolumeRate", "kUnmutedAudioVolume", "kContactsSort", "craft_about_shown_count", "disable_sharing_modal_shown_count_v4", "kLeftColumnWidth", "kVideoQuality", "_default_account_id", SettingsMigration.scaleKey]
        let flags = ["kDebugWebApp", "kInAppSoundsType", "kIsMinimisizeType", "kAutomaticConvertEmojiesType2", "kSuggestSwapEmoji", "kNeedCollage", "kRTFEnable", "kNeedShowChannelIntro", "kSVCShareMicro", "kShowEmptyTips", "kAnimateInputEmoji", "kUseNativeGraphicContext", "kPhotoSize", "kStoryMuted", "kHashtagChannel", "kCanViewPeerId", "kNewsSkipReadHistory", "kRightToLeftInterface", "kSidebarShownType2", "kAccessibilityTreeEnabled", "kAccessibilityServerDisabled", "open_in_quick_look_pdf"]
        var old: [String: Any] = ["kSidebarAlwaysEnabled1": true, "unrelated": "private", "kKeyboardShortcuts": Data([1, 2]), "dismissedPerks": ["stories"]]
        for key in strings { old[key] = "chosen" }
        for key in numbers { old[key] = 2 }
        for key in flags { old[key] = true }
        let saved = SettingsTable(SettingsMigration.device(old))
        for key in strings { XCTAssertEqual(saved.value(key), "chosen", key) }
        for key in numbers { XCTAssertEqual(saved.value(key), 2, key) }
        for key in flags { XCTAssertEqual(saved.value(key), true, key) }
        XCTAssertEqual(saved.value("kKeyboardShortcuts"), Data([1, 2]))
        XCTAssertNil(saved.value("dismissedPerks", as: [String].self))
        XCTAssertNil(saved.value("unrelated", as: String.self))
        DeviceSettings.store = SettingsTable(SettingsMigration.device([:]))
        XCTAssertEqual([DeviceSettings.sidebarShown, DeviceSettings.enableRTF, DeviceSettings.inAppSounds, DeviceSettings.isPossibleReplaceEmojies], [false, true, true, true])
        XCTAssertEqual([DeviceSettings.playingVideoRate, DeviceSettings.playingMusicRate, DeviceSettings.playingRate], [1, 1, 1])
        XCTAssertEqual([DeviceSettings.volumeRate, DeviceSettings.volumeStoryRate], [0.8, 0.8])
        XCTAssertEqual([DeviceSettings.accessibilityTreeEnabled, DeviceSettings.isNeedCollage, DeviceSettings.suggestSwapEmoji, DeviceSettings.needShowChannelIntro, DeviceSettings.emptyTips, DeviceSettings.useNativeGraphicContext, DeviceSettings.openInQuickLook("pdf")], Array(repeating: true, count: 7))
        XCTAssertEqual([DeviceSettings.accessibilityServerDisabled, DeviceSettings.hasHashtagChannelBadge, DeviceSettings.storyIsMuted, DeviceSettings.isMinimisize, DeviceSettings.canViewPeerId, DeviceSettings.newsSkipReadHistory, DeviceSettings.sendLargePhotos, DeviceSettings.animateInputEmoji, DeviceSettings.debugWebApp, DeviceSettings.rightToLeftInterfaceEnabled], Array(repeating: false, count: 10))
        XCTAssertEqual(DeviceSettings.videoQualityValue, 0)
        XCTAssertEqual(DeviceSettings.sendingType, .enter)
        XCTAssertEqual(DeviceSettings.contactsSort, .lastSeen)
        XCTAssertEqual(DeviceSettings.forceTouchAction, .react)
        XCTAssertNil(DeviceSettings.keyboardShortcuts)
        XCTAssertEqual(DeviceSettings.unmutedAudioVolume, 1)
        XCTAssertNil(migrated([:]).lastAgeVerification)
        XCTAssertNil(migrated(["kAgeVerification2": 1e100]).lastAgeVerification)
        XCTAssertNil(DeviceSettings.defaultScreenShare())
        XCTAssertNil(DeviceSettings.defaultVideoShare())
        DeviceSettings.store = saved
        XCTAssertEqual([DeviceSettings.sidebarShown, DeviceSettings.enableRTF, DeviceSettings.inAppSounds, DeviceSettings.isPossibleReplaceEmojies], [false, false, false, false])
        DeviceSettings.setPlayingVideoRate(10)
        DeviceSettings.setPlayingMusicRate(-1)
        DeviceSettings.setPlayingRate(0)
        XCTAssertEqual([DeviceSettings.playingVideoRate, DeviceSettings.playingMusicRate, DeviceSettings.playingRate], [2.5, 0.2, 1])
        XCTAssertEqual([DeviceSettings.volumeRate, DeviceSettings.volumeStoryRate], [1, 1])
        XCTAssertEqual(DeviceSettings.unmutedAudioVolume, 1)
        DeviceSettings.setVolumeRate(0.35)
        XCTAssertEqual(DeviceSettings.setVolumeRate(0, fromAudio: true), 0)
        XCTAssertEqual(DeviceSettings.unmutedAudioVolume, 0.35)
        XCTAssertEqual(Set(SettingsMigration.device([:]).keys), ["kSidebarShownType2"])
    }

    func testStoredBindingsUseTheCurrentCatalog() throws {
        let old = Data(#"{"overrides":{"find":"cmd+opt+J","edit":"cmd+E","off":""},"custom":{"plugin":"opt+cmd+J","quit":"cmd+Q"}}"#.utf8)
        DeviceSettings.store = SettingsTable(SettingsMigration.device(["kKeyboardShortcuts": old]))
        let shortcuts = Shortcuts()
        shortcuts.install(store: .init(load: { DeviceSettings.keyboardShortcuts }, save: { _ in XCTFail() }))
        let actions: [Any] = [["id": "find", "editable": true, "keys": ["cmd+K"]], ["id": "edit", "keys": ["UpArrow"]], ["id": "off", "editable": true, "keys": ["cmd+B"]]]
        shortcuts.setCatalog(try XCTUnwrap(ShortcutCatalog(plain: ["actions": actions, "reserved": ["cmd+Q"]])))
        XCTAssertEqual(shortcuts.settings, ShortcutSettings(overrides: ["find": "opt+cmd+J", "off": ""], custom: ["plugin": "opt+cmd+J"]))
        XCTAssertEqual(shortcuts.commands(for: try XCTUnwrap(KeyboardShortcut("cmd+opt+J"))), ["find", "plugin"])
        XCTAssertEqual(shortcuts.shortcuts(for: "edit").map(\.text), ["UpArrow"])
        XCTAssertEqual(shortcuts.shortcuts(for: "off"), [])
    }

    func testPeerValuesAndProfileBelongToTheMigratedAccount() {
        let peer = EnginePeer.Id(99), uuid = UUID()
        let old: [String: Any] = ["\(peer)_m_muted": true, "\(peer)_monoforum_state": 2, "\(peer)_confirm_paid_4_4": true, "promo_\(peer)_1": false, "IsSecretChatWebPreviewAvailable_1": true, "_uuid_1": uuid.uuidString]
        let prefs = migrated(old)
        XCTAssertTrue(prefs.isChannelMessagesMuted(peer) && prefs.needConfirmPaid(peer, price: 4))
        XCTAssertEqual(prefs.monoforumState(peer), .sidebar)
        XCTAssertEqual(prefs.secretChatWebPreviewAvailable, true)
        XCTAssertEqual(prefs.store.value("promo_\(peer)_1"), false)
        XCTAssertEqual(prefs.webProfile(), uuid)
        let other = AccountPreferences(2, store: SettingsTable())
        XCTAssertFalse(other.isChannelMessagesMuted(peer) || other.needConfirmPaid(peer, price: 4))
        XCTAssertEqual(other.monoforumState(peer), .vertical)
        XCTAssertNil(other.secretChatWebPreviewAvailable)
        XCTAssertNotEqual(other.webProfile(), uuid)
    }

    func testMissingAndBrokenPermissionsRequireConsent() {
        let capture = "wk2_bot_access_1_42_99", biometric = "_biometric_bot_99_42", requested = "_biometric_bot_99_requested_42", confirm = "99_kConfirmWebApp_42"
        XCTAssertNil(SettingsTable([capture: Data("[true,false]".utf8)]).value(capture, as: Bool.self))
        for value: Any in [true, false, 0, 1, 2, "true", NSNull()] {
            let keys = [capture, biometric, requested, confirm]
            let legacy = Dictionary(uniqueKeysWithValues: keys.map { ($0, value) })
            let account = migrated(legacy).store
            let other = SettingsMigration.account(legacy, record: 2, peer: 43, records: [1, 2])
            XCTAssertTrue(other.isEmpty)
            for key in keys { XCTAssertEqual(account.value(key, as: Bool.self), type(of: value) == Bool.self ? value as? Bool : nil, key) }
        }
    }

    func testPendingRequestsUseTheDomainThatReceivedTheDismissal() throws {
        let suite = UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let group = EnginePeer.Id(18492358), peer = EnginePeer.Id(3), key = "pendingRequests2_\(group)"
        defaults.set([peer.toInt64()], forKey: key)
        let prefs = migrated(defaults.dictionaryRepresentation())
        XCTAssertFalse(prefs.canBeShownPendingRequests([peer], for: group))
        XCTAssertEqual(defaults.array(forKey: key) as? [Int64], [peer.toInt64()])
    }
}
