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

final class PortableTextureEffect: LoomLayerProvider {
    typealias Frame = (Double, Double, Double, Double) -> TextureEffectFrame?
    static let painting = DispatchQueue(label: "org.telegram.texture-effect", qos: .userInteractive)
    private let layer = SimpleLayer()
    private let rain: MatrixRain
    private let frame: Frame
    private let start = ProcessInfo.processInfo.systemUptime
    private var link: LoomFrameLink?
    private var size = CGSize.zero
    private var shown: TextureEffectFrame?
    private var isPainting = false
    var nativeContent: LoomHostLayer { layer }
    var playsMedia: Bool { true }

    init(_ rain: MatrixRain, opacity: Float, frame: @escaping Frame) {
        (self.rain, self.frame) = (rain, frame)
        layer.opacity = opacity
        link = LoomScreenFrames.shared.link(maxFps: 30, paused: true) { [weak self] _ in self?.draw() }
    }

    convenience init?(vertex: String, fragment: String, images: [String], opacity: Float, frame: @escaping Frame) {
        let pictures = images.compactMap { name in
            Bundle.main.url(forResource: name, withExtension: nil).flatMap { try? Data(contentsOf: $0) }.flatMap { LoomPictureBackends.current?.image(from: $0, size: nil, scale: 1) }
        }
        guard vertex == "matrixVertex", fragment == "matrixFragment", images.count == 2, pictures.count == 2, let rain = MatrixRain(symbols: pictures[0], noise: pictures[1]) else { return nil }
        self.init(rain, opacity: opacity, frame: frame)
    }

    deinit { link?.invalidate() }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        self.size = size
        if size.width.isFinite, size.height.isFinite, layer.bounds.size != size { layer.bounds.size = size }
        layer.contentsScale = scale.isFinite && scale > 0 ? scale : 1
    }

    func setPlayable(_ playable: Bool) { link?.isPaused = !playable }

    private var isSeen: Bool {
        guard let host = layer.hostView, let window = host.window, let parent = host.superview else { return true }
        return window.isVisible && !host.isHidden && parent.visibleRect.intersects(host.frame)
    }

    private func draw() {
        guard !isPainting, isSeen, let next = frame(size.width, size.height, layer.contentsScale, ProcessInfo.processInfo.systemUptime - start) else { return }
        if let shown, shown == next { return }
        isPainting = true
        Self.painting.async { [weak self, rain] in
            let image = rain.image(width: Int(next.width), height: Int(next.height), time: next.time)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isPainting = false
                guard let image else { return }
                self.layer.contents = image
                self.shown = next
            }
        }
    }
}
#endif
