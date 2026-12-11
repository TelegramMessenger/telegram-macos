import Cocoa
import LoomCore
import LoomUI
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext

public protocol AvatarStickerPreviewView: NSView {
    func updateSticker(file: TelegramMediaFile, size: NSSize, context: any AccountContextProtocol)
}

public protocol AvatarEditorStickerPremiumPreview: AnyObject {
    func rawRecord(file: TelegramMediaFile, width: CGFloat, dark: Bool) -> Value
    func hostedLayer(for element: Element) -> LoomHostedLayer?
}

public extension AppAction where Input == Void, Output == (any AvatarEditorStickerPremiumPreview)? {
    static var avatarEditorMakeStickerPremiumPreview: Self { .init("avatarEditor.makeStickerPremiumPreview") }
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
