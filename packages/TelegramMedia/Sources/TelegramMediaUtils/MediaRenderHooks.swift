import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum MediaRenderHooks {
    public static var interactiveSymbolData: (String, Bool) -> Signal<[(String, Data?, TelegramMediaFile)], NoError> = { _, _ in .complete() }
    public static var presentStickerPreview: (QuickPreviewSource, PlatformWindow, any AccountContextProtocol, QuickPreviewTarget?, Bool) -> Bool = { _, _, _, _, _ in false }
}
