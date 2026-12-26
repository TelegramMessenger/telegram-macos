import Foundation
import Postbox
import TelegramContext
import TelegramTheme
import LoomUI

public protocol WallpaperChatPreview: AnyObject {
    func update(messages: [Message], presentation: TelegramPresentationTheme)
    func height(width: Double) -> Double
    func makeControl() -> LoomNativeControl?
}

public struct WallpaperHooks {
    public let makeChatPreview: (any AccountContextProtocol) -> (any WallpaperChatPreview)?

    public init(makeChatPreview: @escaping (any AccountContextProtocol) -> (any WallpaperChatPreview)?) {
        self.makeChatPreview = makeChatPreview
    }

    public private(set) static var shared = placeholder

    public static func install(_ hooks: WallpaperHooks) {
        assert(Thread.isMainThread, "WallpaperHooks.install must be called on the main thread")
        shared = hooks
    }

    public static let placeholder = WallpaperHooks(makeChatPreview: { _ in nil })
}
