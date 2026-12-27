import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import InAppSettings

final class SettingsEqualityTests: XCTestCase {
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
        let value = try XCTUnwrap(PreferencesEntry(updated)), invalid = try XCTUnwrap(PreferencesEntry(AdditionalSettings.defaultSettings))
        let entries = ValuePromise<[ValueBoxKey: PreferencesEntry]>([:])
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
        let id = MediaId(namespace: 0, id: 1)
        let appearance = InstantViewAppearance(fontSerif: false, state: [id: IVReadState(blockId: 1, blockOffset: 2)])
        XCTAssertEqual(appearance, InstantViewAppearance(fontSerif: false, state: [id: IVReadState(blockId: 1, blockOffset: 2)]))
        XCTAssertNotEqual(appearance, appearance.with(\.fontSerif, true))
        XCTAssertNotEqual(appearance, InstantViewAppearance(fontSerif: false, state: [id: IVReadState(blockId: 1, blockOffset: 3)]))
    }
}
