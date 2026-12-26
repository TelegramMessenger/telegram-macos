import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore

public struct MediaLottieRenderer {
    public let endFrame: () -> Int32
    public let renderFrameIfPossible: (Int32, inout [UInt8], Int32, Int32, Int32) -> Bool
    public init(endFrame: @escaping () -> Int32, renderFrameIfPossible: @escaping (Int32, inout [UInt8], Int32, Int32, Int32) -> Bool) {
        self.endFrame = endFrame; self.renderFrameIfPossible = renderFrameIfPossible
    }
}

public enum MediaRenderHooks {
    public static var interactiveSymbolData: (String, Bool) -> Signal<[(String, Data?, TelegramMediaFile)], NoError> = { _, _ in .complete() }
    public static var presentStickerPreview: (QuickPreviewSource, PlatformWindow, any AccountContextProtocol, QuickPreviewTarget?, Bool) -> Bool = { _, _, _, _, _ in false }
    public static var makeLottieRendererFromData: (Data, Int32?, Int) -> MediaLottieRenderer? = { _, _, _ in nil }
}
