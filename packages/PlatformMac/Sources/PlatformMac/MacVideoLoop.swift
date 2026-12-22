import AVFoundation
import PlatformServices
import QuartzCore

public final class MacVideoLoop: PlatformVideoLoop {
    public let layer: CALayer
    private let player = AVQueuePlayer()
    private let looper: AVPlayerLooper

    init(url: URL, cornerRadius: CGFloat) {
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        player.isMuted = true
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        layer.cornerRadius = cornerRadius
        layer.masksToBounds = true
        self.layer = layer
    }

    deinit { player.pause() }

    public func play() {
        if player.rate == 0 { player.play() }
    }

    public func pause() {
        player.pause()
    }
}
