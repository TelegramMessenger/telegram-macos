import Cocoa
import XCTest
import SwiftSignalKit
import LoomAppKit; import Colors
import TelegramContext
import TelegramCore
@testable import AvatarEditorUI

final class AvatarEditorAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.avatarEditorMakeStickerPicker)
        AppActions.unregister(.avatarEditorMakeEmojiPicker)
        super.tearDown()
    }

    func testAvatarEditorAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<((TelegramMediaFile) -> Void, (TelegramMediaFile, AnyObject) -> Void), LoomScreenHost?>.avatarEditorMakeStickerPicker.name, "avatarEditor.makeStickerPicker")
        XCTAssertEqual(AppAction<((TelegramMediaFile) -> Void, (TelegramMediaFile, AnyObject) -> Void), LoomScreenHost?>.avatarEditorMakeEmojiPicker.name, "avatarEditor.makeEmojiPicker")
        AppActions.register(.avatarEditorMakeStickerPicker) { _, _ in nil }
        AppActions.register(.avatarEditorMakeEmojiPicker) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.avatarEditorMakeStickerPicker))
        XCTAssertTrue(AppActions.isRegistered(.avatarEditorMakeEmojiPicker))
    }
}
