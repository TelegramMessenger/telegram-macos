import Foundation
import LoomApp; import LoomCore
import LoomUI
import NeuralActivityViews

final class AIAssistantActivityLayer: LoomSlotLayer {
    private let activity: ChatNeuralActivitySurface?
    private let mosaic: ChatNeuralMosaicSurface?
    let nativeContent: LoomHostLayer
    let playsMedia = true
    let playsInBackgroundWindow = true

    init(image: LoomPixelImage? = nil) {
        if let image {
            let mosaic = ChatNeuralMosaicSurface(image: image)
            self.mosaic = mosaic
            self.activity = nil
            self.nativeContent = mosaic.layer
        } else {
            let activity = ChatNeuralActivitySurface()
            self.activity = activity
            self.mosaic = nil
            self.nativeContent = activity.layer
        }
    }

    func setPlayable(_ playable: Bool) {
        activity?.setPlaying(playable)
        mosaic?.setPlaying(playable)
    }

    func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        activity?.update(size: size, scale: scale, tint: theme.color(slot.foreground, default: "text"), space: space)
        mosaic?.update(size: size, scale: scale, space: space)
    }

    func finish(mark: LoomPixelImage?, markSize: CGSize, completion: @escaping () -> Void) {
        if let mosaic {
            mosaic.settle(completion: completion)
        } else if let activity, let mark {
            activity.morph(radius: 0.01, mark: mark, markSize: markSize, completion: completion)
        } else {
            completion()
        }
    }
}
