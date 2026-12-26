import Postbox
import SwiftSignalKit
import XCTest
@testable import InAppSettings

final class SettingsEqualityTests: XCTestCase {
    func testObservedSettingsKeepDefaultsKeysAndUpdates() throws {
        let key = ApplicationSpecificPreferencesKeys.stickerSettings, unrelated = ApplicationSpecificPreferencesKeys.autoplayMedia
        let initial = StickerSettings.defaultSettings, updated = initial.withUpdatedDynamicPackOrder(false)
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
        XCTAssertNotEqual(peers, peers.withUpdatedPrivateChats(false))
        XCTAssertNotEqual(peers, peers.withUpdatedGroupChats(false))
        XCTAssertNotEqual(peers, peers.withUpdatedChannels(false))
        XCTAssertNotEqual(peers, peers.withUpdatedSizeLimit(nil))
        XCTAssertNotEqual(peers, peers.withUpdatedSizeLimit(2048))
    }

    func testMediaDownloadCategories() {
        let settings = AutomaticMediaDownloadSettings.defaultSettings.categories
        XCTAssertEqual(settings, AutomaticMediaDownloadCategories(photo: settings.photo, video: settings.video, files: settings.files))
        XCTAssertNotEqual(settings, settings.withUpdatedPhoto(settings.photo.withUpdatedPrivateChats(false)))
        XCTAssertNotEqual(settings, settings.withUpdatedVideo(settings.video.withUpdatedPrivateChats(false)))
        XCTAssertNotEqual(settings, settings.withUpdatedFiles(settings.files.withUpdatedPrivateChats(true)))
    }

    func testMediaDownloadSettings() {
        let settings = AutomaticMediaDownloadSettings.defaultSettings.withUpdatedDownloadFolder("/Downloads")
        XCTAssertEqual(settings, AutomaticMediaDownloadSettings(categories: settings.categories, automaticDownload: true, downloadFolder: "/Downloads", automaticSaveDownloadedFiles: false))
        XCTAssertNotEqual(settings, settings.withUpdatedCategories(settings.categories.withUpdatedFiles(settings.categories.files.withUpdatedChannels(true))))
        XCTAssertNotEqual(settings, settings.withUpdatedAutomaticDownload(false))
        XCTAssertNotEqual(settings, settings.withUpdatedDownloadFolder("/Other"))
        XCTAssertNotEqual(settings, AutomaticMediaDownloadSettings(categories: settings.categories, automaticDownload: true, downloadFolder: "/Downloads", automaticSaveDownloadedFiles: true))
    }

    func testResetMediaDownloadKeepsTheDownloadFolder() {
        let folder = AutomaticMediaDownloadSettings.defaultSettings.withUpdatedDownloadFolder("/Custom")
        XCTAssertEqual(folder.withDefaultAutomaticDownload(), folder)
        let categories = folder.categories
        let changed = folder.withUpdatedAutomaticDownload(false)
            .withUpdatedCategories(categories.withUpdatedFiles(categories.files.withUpdatedChannels(true)))
        XCTAssertNotEqual(changed.withDefaultAutomaticDownload(), changed)
        XCTAssertEqual(changed.withDefaultAutomaticDownload(), folder)
    }

    func testAdditionalSettings() {
        let settings = AdditionalSettings(useTouchId: false, previewChats: false, alwaysDarkMode: nil)
        XCTAssertEqual(settings, AdditionalSettings(useTouchId: false, previewChats: false, alwaysDarkMode: nil))
        XCTAssertNotEqual(settings, settings.withUpdatedTouchId(true))
        XCTAssertNotEqual(settings, settings.withUpdatedPreviewChats(true))
        XCTAssertNotEqual(settings, AdditionalSettings(useTouchId: false, previewChats: false, alwaysDarkMode: false))
    }

    func testInstantViewAppearance() {
        let id = MediaId(namespace: 0, id: 1)
        let appearance = InstantViewAppearance(fontSerif: false, state: [id: IVReadState(blockId: 1, blockOffset: 2)])
        XCTAssertEqual(appearance, InstantViewAppearance(fontSerif: false, state: [id: IVReadState(blockId: 1, blockOffset: 2)]))
        XCTAssertNotEqual(appearance, appearance.withUpdatedFontSerif(true))
        XCTAssertNotEqual(appearance, InstantViewAppearance(fontSerif: false, state: [id: IVReadState(blockId: 1, blockOffset: 3)]))
    }
}
