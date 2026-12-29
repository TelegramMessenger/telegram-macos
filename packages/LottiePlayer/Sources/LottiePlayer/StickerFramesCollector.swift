import Foundation
import LoomUI
import TelegramCore

public struct StickerFrame {
    public let fileId: EngineMedia.Id
    public let layer: SimpleLayer
    public let playback: (any LottieFramePlayback)?

    #if canImport(QuartzCore) && !LOOM_PORTABLE
    public init(fileId: EngineMedia.Id, layer: SimpleLayer, player: LottiePlayerView? = nil) {
        self.fileId = fileId
        self.layer = layer
        self.playback = player
    }
    #else
    public init(fileId: EngineMedia.Id, layer: SimpleLayer) { (self.fileId, self.layer, playback) = (fileId, layer, nil) }
    #endif

    public init(fileId: EngineMedia.Id, layer: SimpleLayer, playback: LottieLayerPlayer) {
        self.fileId = fileId
        self.layer = layer
        self.playback = playback
    }
}

public struct StickerFrameSource {
    public let view: LoomHost
    public let rowY: CGFloat?
    public let collect: () -> [StickerFrame]
    public let revealDidStart: () -> Void

    public init(view: LoomHost, rowY: CGFloat?, collect: @escaping () -> [StickerFrame], revealDidStart: @escaping () -> Void) {
        self.view = view
        self.rowY = rowY
        self.collect = collect
        self.revealDidStart = revealDidStart
    }
}
