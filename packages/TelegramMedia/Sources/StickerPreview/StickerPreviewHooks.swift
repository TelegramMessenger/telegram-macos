import TelegramContext
import Foundation
import LoomCore
import LoomUI
import PlatformServices

public struct StickerPreviewHooks {
    public let presentStickerPreview: (QuickPreviewSource, PlatformWindow, any AccountContextProtocol, QuickPreviewTarget?, Bool) -> Bool

    public init(presentStickerPreview: @escaping (QuickPreviewSource, PlatformWindow, any AccountContextProtocol, QuickPreviewTarget?, Bool) -> Bool = { _, _, _, _, _ in false }) {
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
