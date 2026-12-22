import Foundation
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramContext

public protocol AvatarEditorStickerPremiumPreview: AnyObject {
    func rawRecord(file: TelegramMediaFile, width: CGFloat, dark: Bool) -> Value
    func hostedLayer(for element: Element) -> LoomHostedLayer?
    func stickerLayer(file: TelegramMediaFile) -> LoomHostedLayer
}

public extension AppAction where Input == Void, Output == (any AvatarEditorStickerPremiumPreview)? {
    static var avatarEditorMakeStickerPremiumPreview: Self { .init("avatarEditor.makeStickerPremiumPreview") }
}

public extension AppAction where Input == ((TelegramMediaFile) -> Void, (TelegramMediaFile, AnyObject) -> Void), Output == LoomScreenHost? {
    static var avatarEditorMakeStickerPicker: Self { .init("avatarEditor.makeStickerPicker") }
    static var avatarEditorMakeEmojiPicker: Self { .init("avatarEditor.makeEmojiPicker") }
}
