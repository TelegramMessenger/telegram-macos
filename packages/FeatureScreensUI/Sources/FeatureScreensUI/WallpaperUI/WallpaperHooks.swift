import Foundation
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import LoomUI

public protocol WallpaperChatPreview: AnyObject {
    func update(messages: [Message], presentation: TelegramPresentationTheme)
    func height(width: Double) -> Double
    func makeControl() -> LoomNativeControl?
}

public enum WallpaperHooks {
    public static var makeChatPreview: (any AccountContextProtocol) -> (any WallpaperChatPreview)? = { _ in nil }
}
