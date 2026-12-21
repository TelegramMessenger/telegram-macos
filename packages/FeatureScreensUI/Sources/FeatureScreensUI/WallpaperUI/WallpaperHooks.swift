import Foundation
import CoreGraphics
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import LoomUI

public protocol WallpaperChatPreview: AnyObject {
    func update(messages: [Message], presentation: TelegramPresentationTheme)
    func height(width: CGFloat) -> CGFloat
    func makeControl() -> LoomNativeControl?
}

public struct WallpaperHooks {
    public let makeChatPreview: (any AccountContextProtocol) -> (any WallpaperChatPreview)?
    public let animatedEmojies: (any AccountContextProtocol, Set<String>) -> Signal<[String: StickerPackItem], NoError>
    public init(makeChatPreview: @escaping (any AccountContextProtocol) -> (any WallpaperChatPreview)?,
                animatedEmojies: @escaping (any AccountContextProtocol, Set<String>) -> Signal<[String: StickerPackItem], NoError> = { _, _ in .single([:]) }) {
        (self.makeChatPreview, self.animatedEmojies) = (makeChatPreview, animatedEmojies)
    }

    private static var _shared: WallpaperHooks?
    public static var shared: WallpaperHooks {
        if let value = _shared { return value }
        assertionFailure("WallpaperHooks.install must be called before wallpaper screens are used")
        return .placeholder
    }

    public static func install(_ hooks: WallpaperHooks) {
        assert(Thread.isMainThread, "WallpaperHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = WallpaperHooks(makeChatPreview: { _ in nil })
}
