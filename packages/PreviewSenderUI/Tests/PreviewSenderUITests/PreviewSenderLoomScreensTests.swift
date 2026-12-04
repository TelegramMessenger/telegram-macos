import Cocoa
import XCTest
import InputDataUI
import LoomCore
import Postbox
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
@testable import PreviewSenderUI

final class PreviewSenderLoomScreensTests: XCTestCase {
    override func tearDown() {
        LoomScreenRegistry.unregister("media.paidprice")
        AppActions.unregister(.previewSenderMakeEmojies)
        AppActions.unregister(.previewSenderShowMessageEffectsWindow)
        super.tearDown()
    }

    func testRegisterPopulatesPreviewSenderScreensWithBundledDocuments() throws {
        PreviewSenderLoomScreens.register()
        let entry = try XCTUnwrap(LoomScreenRegistry.entry("media.paidprice"))
        XCTAssertEqual(entry.id, "media.paidprice")
        XCTAssertEqual(entry.access, .app)
        guard case let .bundled(bundledId, bundle) = entry.source else {
            XCTFail("media.paidprice must be bundled")
            return
        }
        XCTAssertEqual(bundledId, "media.paidprice")
        XCTAssertNotNil(bundle.url(forResource: "media.paidprice", withExtension: "loomb", subdirectory: "Loom"))
    }

    func testPreviewSenderAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<TelegramPresentationTheme, PreviewSenderEmojies?>.previewSenderMakeEmojies.name, "previewSender.makeEmojies")
        XCTAssertEqual(AppAction<(PeerId, [PreviewSenderEmojiSelectedItem], (StickerPackItem, NSRect?) -> Void, NSView & StickerFramesCollector), Void>.previewSenderShowMessageEffectsWindow.name, "previewSender.showMessageEffectsWindow")
        AppActions.register(.previewSenderMakeEmojies) { _, _ in nil }
        AppActions.register(.previewSenderShowMessageEffectsWindow) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.previewSenderMakeEmojies))
        XCTAssertTrue(AppActions.isRegistered(.previewSenderShowMessageEffectsWindow))
    }
}
