import Foundation
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import InAppSettings

final class SettingsEqualityTests: XCTestCase {
    func testUnreadStyleKeepsItsStoredValuesAndFallback() throws {
        let data = try JSONEncoder().encode(InAppNotificationSettings.defaultSettings)
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for code in [0, 1, 2] {
            stored["tds"] = code
            let bytes = try JSONSerialization.data(withJSONObject: stored)
            let settings = try JSONDecoder().decode(InAppNotificationSettings.self, from: bytes)
            XCTAssertEqual(settings.totalUnreadCountDisplayStyle, code == 1 ? .raw : .filtered)
            let encoded = try JSONEncoder().encode(settings)
            let updated = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            XCTAssertEqual(updated["tds"] as? Int, code == 1 ? 1 : 0)
        }
    }

    func testOldNotificationRecordsKeepSoundIdsAndBadgeDefaults() throws {
        var old: [String: Any] = ["e": 1, "s": 1, "p": 1, "m2": 0, "naa": true, "tds": 0, "totalUnreadCountDisplayCategory": 0, "snoof": 1, "badge": true, "requestUserAttention": false]
        func read() throws -> InAppNotificationSettings {
            try JSONDecoder().decode(InAppNotificationSettings.self, from: JSONSerialization.data(withJSONObject: old))
        }
        XCTAssertEqual(try read(), .defaultSettings)
        let hidden = [ExcludedUnreadCount(count: 6, isRemovedFromTotal: true, tags: .group)]
        XCTAssertEqual(excludedUnreadValue(hidden, inAppSettings: try read()), 0)
        old["tds"] = 1
        old["totalUnreadCountDisplayCategory"] = 1
        XCTAssertEqual(excludedUnreadValue(hidden, inAppSettings: try read()), 6)
        for (tone, expected) in [
            (["s1.v": 0], PeerMessageSound.none), (["s1.v": 1, "s1.i": 7], .bundledModern(id: 7)),
            (["s1.v": 2, "s1.i": 8], .bundledClassic(id: 8)), (["s1.v": 3], .default),
            (["s1.v": 4, "s1.i": 9007199254740993], .cloud(fileId: 9007199254740993))
        ] {
            old["tone"] = tone
            let settings = try read()
            XCTAssertEqual(settings.tone, expected)
            let written = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
            XCTAssertEqual(written["tone"] as? [String: Int], tone)
            XCTAssertEqual(EnginePreferencesEntry(settings)?.get(InAppNotificationSettings.self), settings)
        }
        old["tone"] = ["s1.v": 99]
        XCTAssertEqual(try read().tone, .bundledModern(id: 0))
        old["tone"] = ["s1.v": 4]
        XCTAssertThrowsError(try read())
    }

    func testCallSettingsKeepTheirStoredForm() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let key = PushToTalkValue(keyCodes: [12], otherMouse: [3], modifierFlags: [.init(keyCode: 59, flag: 1 << 18)], string: "Ctrl+Q")
        let changed = VoiceCallSettings.defaultSettings.with(\.audioInputDeviceId, "in").with(\.mode, .pushToTalk).with(\.pushToTalk, key).with(\.noiseSuppression, false)
        for (settings, stored) in [
            (.defaultSettings, #"{"ai":null,"ao":null,"ci":null,"m2":0,"ns":true,"ptt4":null,"se":false,"tt":[0]}"#),
            (changed, #"{"ai":"in","ao":null,"ci":null,"m2":2,"ns":false,"ptt4":{"kc":[12],"mf":[{"f":262144,"kc":59}],"om":[3],"s":"Ctrl+Q"},"se":false,"tt":[0]}"#),
        ] as [(VoiceCallSettings, String)] {
            XCTAssertEqual(String(decoding: try encoder.encode(settings), as: UTF8.self), stored)
            XCTAssertEqual(try JSONDecoder().decode(VoiceCallSettings.self, from: Data(stored.utf8)), settings)
        }
    }

    func testObservedSettingsKeepDefaultsKeysAndUpdates() throws {
        let key = ApplicationSpecificPreferencesKeys.stickerSettings, unrelated = ApplicationSpecificPreferencesKeys.autoplayMedia
        let initial = StickerSettings.defaultSettings, updated = initial.with(\.dynamicPackOrder, false)
        let value = try XCTUnwrap(EnginePreferencesEntry(updated)), invalid = try XCTUnwrap(EnginePreferencesEntry(AdditionalSettings.defaultSettings))
        let entries = ValuePromise<[EngineRawValueBoxKey: EnginePreferencesEntry]>([:])
        var observed: [StickerSettings] = []
        let subscription = readObservedSetting(entries.get(), key: key, default: initial, entries: { $0 }).start(next: { observed.append($0) })
        entries.set([unrelated: value])
        entries.set([key: value])
        entries.set([key: invalid])
        entries.set([:])
        subscription.dispose()
        XCTAssertEqual(observed, [initial, initial, updated, initial, initial])
    }

    func testMediaDownloadCategoryPeers() {
        let peers = AutomaticMediaDownloadCategoryPeers(privateChats: true, groupChats: true, channels: true, fileSize: 1024)
        XCTAssertEqual(peers, AutomaticMediaDownloadCategoryPeers(privateChats: true, groupChats: true, channels: true, fileSize: 1024))
        XCTAssertNotEqual(peers, peers.with(\.privateChats, false))
        XCTAssertNotEqual(peers, peers.with(\.groupChats, false))
        XCTAssertNotEqual(peers, peers.with(\.channels, false))
        XCTAssertNotEqual(peers, peers.with(\.fileSize, nil))
        XCTAssertNotEqual(peers, peers.with(\.fileSize, 2048))
    }

    func testMediaDownloadCategories() {
        let settings = AutomaticMediaDownloadSettings.defaultSettings.categories
        XCTAssertEqual(settings, AutomaticMediaDownloadCategories(photo: settings.photo, video: settings.video, files: settings.files))
        XCTAssertNotEqual(settings, settings.with(\.photo, settings.photo.with(\.privateChats, false)))
        XCTAssertNotEqual(settings, settings.with(\.video, settings.video.with(\.privateChats, false)))
        XCTAssertNotEqual(settings, settings.with(\.files, settings.files.with(\.privateChats, true)))
    }

    func testMediaDownloadSettings() {
        let settings = AutomaticMediaDownloadSettings.defaultSettings.with(\.downloadFolder, "/Downloads")
        XCTAssertEqual(settings, AutomaticMediaDownloadSettings(categories: settings.categories, automaticDownload: true, downloadFolder: "/Downloads", automaticSaveDownloadedFiles: false))
        XCTAssertNotEqual(settings, settings.with(\.categories, settings.categories.with(\.files, settings.categories.files.with(\.channels, true))))
        XCTAssertNotEqual(settings, settings.with(\.automaticDownload, false))
        XCTAssertNotEqual(settings, settings.with(\.downloadFolder, "/Other"))
        XCTAssertNotEqual(settings, AutomaticMediaDownloadSettings(categories: settings.categories, automaticDownload: true, downloadFolder: "/Downloads", automaticSaveDownloadedFiles: true))
    }

    func testResetMediaDownloadKeepsTheDownloadFolder() {
        let folder = AutomaticMediaDownloadSettings.defaultSettings.with(\.downloadFolder, "/Custom")
        XCTAssertEqual(folder.withDefaultAutomaticDownload(), folder)
        let categories = folder.categories
        let changed = folder.with(\.automaticDownload, false)
            .with(\.categories, categories.with(\.files, categories.files.with(\.channels, true)))
        XCTAssertNotEqual(changed.withDefaultAutomaticDownload(), changed)
        XCTAssertEqual(changed.withDefaultAutomaticDownload(), folder)
    }

    func testAdditionalSettings() {
        let settings = AdditionalSettings(useTouchId: false, previewChats: false, alwaysDarkMode: nil)
        XCTAssertEqual(settings, AdditionalSettings(useTouchId: false, previewChats: false, alwaysDarkMode: nil))
        XCTAssertNotEqual(settings, settings.with(\.useTouchId, true))
        XCTAssertNotEqual(settings, settings.with(\.previewChats, true))
        XCTAssertNotEqual(settings, AdditionalSettings(useTouchId: false, previewChats: false, alwaysDarkMode: false))
    }

    func testInstantViewAppearance() {
        let appearance = InstantViewAppearance(fontSerif: false)
        XCTAssertEqual(appearance, .defaultSettings)
        XCTAssertNotEqual(appearance, appearance.with(\.fontSerif, true))
    }
}
