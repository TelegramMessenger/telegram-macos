import Cocoa
import TelegramContext
import TGUIKit

public struct StickerPreviewHooks {
    public let presentStickerPreview: (ModalPreviewProtocol, Window, any AccountContextProtocol, (QuickPreviewMedia, NSView?)?, Bool) -> Bool

    public init(presentStickerPreview: @escaping (ModalPreviewProtocol, Window, any AccountContextProtocol, (QuickPreviewMedia, NSView?)?, Bool) -> Bool = { _, _, _, _, _ in false }) {
        self.presentStickerPreview = presentStickerPreview
    }

    private static var installed: StickerPreviewHooks?

    public static var shared: StickerPreviewHooks {
        guard let hooks = installed else {
            fatalError("StickerPreviewHooks.install must be called before sticker preview is used")
        }
        return hooks
    }

    public static func install(_ hooks: StickerPreviewHooks) {
        installed = hooks
    }
}
