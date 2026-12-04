import Cocoa
import XCTest
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
@testable import AvatarEditorUI

final class AvatarEditorAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.avatarEditorMakeStickerPreviewView)
        AppActions.unregister(.avatarEditorMakeStickerPicker)
        AppActions.unregister(.avatarEditorMakeEmojiPicker)
        AppActions.unregister(.avatarEditorPasteboardUrls)
        super.tearDown()
    }

    func testAvatarEditorAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<NSRect, AvatarStickerPreviewView>.avatarEditorMakeStickerPreviewView.name, "avatarEditor.makeStickerPreviewView")
        XCTAssertEqual(AppAction<((TelegramMediaFile) -> Void, (TelegramMediaFile, NSView) -> Void), ViewController?>.avatarEditorMakeStickerPicker.name, "avatarEditor.makeStickerPicker")
        XCTAssertEqual(AppAction<((TelegramMediaFile) -> Void, (TelegramMediaFile, NSView) -> Void), ViewController?>.avatarEditorMakeEmojiPicker.name, "avatarEditor.makeEmojiPicker")
        XCTAssertEqual(AppAction<NSPasteboard, Signal<[URL], NoError>>.avatarEditorPasteboardUrls.name, "avatarEditor.pasteboardUrls")
        AppActions.register(.avatarEditorMakeStickerPicker) { _, _ in nil }
        AppActions.register(.avatarEditorMakeEmojiPicker) { _, _ in nil }
        AppActions.register(.avatarEditorPasteboardUrls) { _, _ in .single([]) }
        XCTAssertTrue(AppActions.isRegistered(.avatarEditorMakeStickerPicker))
        XCTAssertTrue(AppActions.isRegistered(.avatarEditorMakeEmojiPicker))
        XCTAssertTrue(AppActions.isRegistered(.avatarEditorPasteboardUrls))
    }
}
