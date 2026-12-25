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

public struct MediaRenderHooks {
    public let interactiveSymbolData: (String, Bool) -> Signal<[(String, Data?, TelegramMediaFile)], NoError>
    public let presentStickerPreview: (QuickPreviewSource, PlatformWindow, any AccountContextProtocol, QuickPreviewTarget?, Bool) -> Bool
    public let makeLottieRendererFromData: (Data, Int32?, Int) -> MediaLottieRenderer?

    public init(interactiveSymbolData: @escaping (String, Bool) -> Signal<[(String, Data?, TelegramMediaFile)], NoError> = { _, _ in .complete() },
                presentStickerPreview: @escaping (QuickPreviewSource, PlatformWindow, any AccountContextProtocol, QuickPreviewTarget?, Bool) -> Bool = { _, _, _, _, _ in false },
                makeLottieRendererFromData: @escaping (Data, Int32?, Int) -> MediaLottieRenderer? = { _, _, _ in nil }) {
        self.interactiveSymbolData = interactiveSymbolData
        self.presentStickerPreview = presentStickerPreview
        self.makeLottieRendererFromData = makeLottieRendererFromData
    }

    public private(set) static var shared = MediaRenderHooks()

    public static func install(_ hooks: MediaRenderHooks) {
        shared = hooks
    }
}
