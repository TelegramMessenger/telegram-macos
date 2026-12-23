import AVFoundation
import LoomUI

public final class PlayerHostedLayer: LoomHostedLayer {
    public let layer: CALayer

    public init(_ player: AVPlayer, gravity: AVLayerVideoGravity = .resizeAspectFill) {
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = gravity
        self.layer = layer
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
}
