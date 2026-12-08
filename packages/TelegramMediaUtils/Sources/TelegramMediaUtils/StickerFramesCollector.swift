import Postbox
import QuartzCore
import TelegramMedia

public struct StickerFrame {
    public let fileId: MediaId
    public let layer: CALayer
    public let player: LottiePlayerView?

    public init(fileId: MediaId, layer: CALayer, player: LottiePlayerView? = nil) {
        self.fileId = fileId
        self.layer = layer
        self.player = player
    }
}

public protocol StickerFramesCollector {
    var showMoreFrame: NSRect? { get }
    func collect() -> [StickerFrame]
    func revealDidStart()
}

public extension StickerFramesCollector {
    var showMoreFrame: NSRect? {
        nil
    }

    func revealDidStart() {
    }
}
