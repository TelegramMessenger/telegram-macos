import AppKit
import Postbox
import QuartzCore

public struct StickerFrame {
    public let fileId: MediaId
    public let layer: CALayer
    public let playback: (any LottieFramePlayback)?

    public init(fileId: MediaId, layer: CALayer, player: LottiePlayerView? = nil) {
        self.fileId = fileId
        self.layer = layer
        self.playback = player
    }

    public init(fileId: MediaId, layer: CALayer, playback: LottieLayerPlayer) {
        self.fileId = fileId
        self.layer = layer
        self.playback = playback
    }
}

public struct StickerFrameSource {
    public let view: NSView
    public let rowY: CGFloat?
    public let collect: () -> [StickerFrame]
    public let revealDidStart: () -> Void

    public init(view: NSView, rowY: CGFloat?, collect: @escaping () -> [StickerFrame], revealDidStart: @escaping () -> Void) {
        self.view = view
        self.rowY = rowY
        self.collect = collect
        self.revealDidStart = revealDidStart
    }
}
