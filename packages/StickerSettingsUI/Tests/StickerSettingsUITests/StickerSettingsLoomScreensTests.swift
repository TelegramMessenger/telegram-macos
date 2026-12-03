import XCTest
import InputDataUI
import LoomCore
import Postbox
import TGUIKit
import TelegramContext
@testable import StickerSettingsUI

final class StickerSettingsLoomScreensTests: XCTestCase {
    private let screenIds = [
        "stickers.archived",
        "stickers.customEmoji",
        "stickers.featured",
        "stickers.installed",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.stickerSettingsMakeStickerPackPreview)
        AppActions.unregister(.stickerSettingsOpenStickersBot)
        super.tearDown()
    }

    func testRegisterPopulatesStickerSettingsScreensWithBundledDocuments() throws {
        StickerSettingsLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }

    func testStickerSettingsAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(PeerId?, [StickerSettingsPackPreviewSource]), ModalViewController?>.stickerSettingsMakeStickerPackPreview.name, "stickerSettings.makeStickerPackPreview")
        XCTAssertEqual(AppAction<Void, Void>.stickerSettingsOpenStickersBot.name, "stickerSettings.openStickersBot")
        AppActions.register(.stickerSettingsMakeStickerPackPreview) { _, _ in nil }
        AppActions.register(.stickerSettingsOpenStickersBot) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.stickerSettingsMakeStickerPackPreview))
        XCTAssertTrue(AppActions.isRegistered(.stickerSettingsOpenStickersBot))
    }
}
