import Foundation
import QuartzCore
import LoomCore
import LoomUI
import NeuralActivityViews

final class AIAssistantActivityLayer: LoomHostedLayer {
    private let activity: ChatNeuralActivitySurface?
    private let mosaic: ChatNeuralMosaicSurface?
    let layer: CALayer
    let playsMedia = true
    let playsInBackgroundWindow = true

    init(image: CGImage? = nil) {
        if let image {
            let mosaic = ChatNeuralMosaicSurface(image: image)
            self.mosaic = mosaic
            self.activity = nil
            self.layer = mosaic.layer
        } else {
            let activity = ChatNeuralActivitySurface()
            self.activity = activity
            self.mosaic = nil
            self.layer = activity.layer
        }
    }

    func setPlayable(_ playable: Bool) {
        activity?.setPlaying(playable)
        mosaic?.setPlaying(playable)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        activity?.update(size: size, scale: scale, tint: theme.color(element.style.foreground, default: "text"), space: space)
        mosaic?.update(size: size, scale: scale, space: space)
    }

    func finish(mark: CGImage?, markSize: CGSize, completion: @escaping () -> Void) {
        if let mosaic {
            mosaic.settle(completion: completion)
        } else if let activity, let mark {
            activity.morph(radius: 0.01, mark: mark, markSize: markSize, completion: completion)
        } else {
            completion()
        }
    }
}
