import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext

public protocol AvatarStickerPreviewView: NSView {
    func updateSticker(file: TelegramMediaFile, size: NSSize, context: any AccountContextProtocol)
}

public extension AppAction where Input == NSRect, Output == AvatarStickerPreviewView {
    static var avatarEditorMakeStickerPreviewView: Self { .init("avatarEditor.makeStickerPreviewView") }
}

public extension AppAction where Input == ((TelegramMediaFile) -> Void, (TelegramMediaFile, NSView) -> Void), Output == ViewController? {
    static var avatarEditorMakeStickerPicker: Self { .init("avatarEditor.makeStickerPicker") }
    static var avatarEditorMakeEmojiPicker: Self { .init("avatarEditor.makeEmojiPicker") }
}

public extension AppAction where Input == NSPasteboard, Output == Signal<[URL], NoError> {
    static var avatarEditorPasteboardUrls: Self { .init("avatarEditor.pasteboardUrls") }
}
