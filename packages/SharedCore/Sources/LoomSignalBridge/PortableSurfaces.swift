#if !os(macOS)
import Foundation
import LoomCore
import LoomUI

class PortableSizedLayer: LoomLayerProvider {
    let nativeContent: LoomHostLayer
    private let resize: (CGSize) -> Void

    init(_ layer: LoomHostLayer, resize: @escaping (CGSize) -> Void) {
        (nativeContent, self.resize) = (layer, resize)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        guard size.width.isFinite, size.height.isFinite else { return }
        if nativeContent.bounds.size != size { nativeContent.bounds = CGRect(origin: .zero, size: size) }
        resize(size)
    }
}

final class PortableSurface: PortableSizedLayer, ImageSurface, SpriteSurface {
    private let layer = SimpleLayer()

    init(onResize: @escaping (CGSize) -> Void) {
        super.init(layer, resize: onResize)
    }

    var boundsSize: CGSize { layer.bounds.size }
    func updateDrawableSize(scale: CGFloat) {}
    func setOpacity(_ value: Float) { layer.opacity = value }
    func setHidden(_ hidden: Bool) { layer.isHidden = hidden }
    func setBackdropImage(_ image: LoomPixelImage, scale: CGFloat) { setImage(image, scale: scale) }
    func fadeOut(duration: Double, key: String, reduceMotion: Bool) { layer.opacity = 0 }
    func cancelFade(key: String) { layer.opacity = 1 }
    func point(_ point: CGPoint, in other: SpriteSurface) -> CGPoint { (other as? PortableSurface).map { layer.convert(point, to: $0.layer) } ?? point }

    func setImage(_ image: LoomPixelImage?, scale: CGFloat) {
        layer.contentsScale = scale
        layer.contents = image
    }
}
#endif
