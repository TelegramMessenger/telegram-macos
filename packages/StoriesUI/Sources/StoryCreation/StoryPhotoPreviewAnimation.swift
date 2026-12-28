import LoomCore
import LoomUI
import PlatformServices

package final class StoryPhotoPreviewAnimation {
    package let layer = SimpleLayer()
    private var make: (() -> LoomHostedArtwork?)?
    private var photo: LoomHostedArtwork?
    package var isShown = false { didSet { refresh() } }
    package var isPlayable = false { didSet { refresh() } }

    package init() {}

    package func show(_ image: PlatformImage?, canvas: (any StoryCanvasEdits)?) {
        photo?.layer.removeFromSuperlayer()
        photo = nil
        make = { image?.cgImage.flatMap { canvas?.animatedPhoto($0) } }
    }

    package func place(_ frame: CGRect, scale: CGFloat) {
        for layer in [layer, photo?.layer].compactMap({ $0 }) {
            (layer.contentsScale, layer.frame) = (scale, frame)
            layer.layoutSublayers()
        }
    }

    private func refresh() {
        if isShown, photo == nil, let next = make?() {
            photo = next
            layer.addSublayer(next.layer)
            place(layer.frame, scale: layer.contentsScale)
        }
        layer.isHidden = !isShown
        photo?.setPlayable(isShown && isPlayable)
    }
}
