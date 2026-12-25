import Foundation
import LoomCore
import LoomUI
import PlatformServices

public typealias TextureEffectFrame = (width: UInt32, height: UInt32, time: Float)
public typealias SpriteUniforms = (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)

public struct LayerContent {
    public let make: ((CGSize) -> LoomHostLayer)?
    public init(_ make: @escaping (CGSize) -> LoomHostLayer) { self.make = make }
    public init() { make = nil }
}

public final class ImageSurface: LoomSizedLayer {
    private let picture = SimpleLayer()

    public init(onResize: @escaping (CGSize) -> Void) {
        picture.contentsGravity = .resizeAspect
        super.init(picture, resize: onResize)
    }

    public func setImage(_ image: LoomPixelImage?, scale: CGFloat) {
        withoutLayerActions { (picture.contentsScale, picture.contents) = (scale, image) }
    }
}

public protocol SpriteSurface: LoomHostedLayer {
    var boundsSize: CGSize { get }
    func updateDrawableSize(scale: CGFloat)
    func setOpacity(_ value: Float)
    func setHidden(_ hidden: Bool)
    func setBackdropImage(_ image: LoomPixelImage, scale: CGFloat)
    func fadeOut(duration: Double, key: String, reduceMotion: Bool)
    func cancelFade(key: String)
    func point(_ point: CGPoint, in other: SpriteSurface) -> CGPoint
}

public protocol SpriteMask {
    var rect: CGRect { get }
}

public protocol SpriteProgram: AnyObject {
    func mask(_ label: LoomCoreTextBackend.Label, rect: CGRect, scale: CGFloat) -> SpriteMask?
    func draw(on background: SpriteSurface, overlay: SpriteSurface, mask: SpriteMask?, values: [SIMD4<Float>], instances: [Float],
              uniforms: SpriteUniforms, overlayUniforms: () -> SpriteUniforms) -> (() -> LoomPixelImage?)?
}

public final class LayerMount {
    public let slot = LoomLayerSlot()
    private let layer: LoomPlatformLayer
    public var attached: Bool { slot.view.window != nil }
    public var bounds: CGRect { slot.view.bounds }
    public var frame: CGRect {
        get { slot.view.frame }
        set { slot.view.frame = newValue }
    }

    public init(layer: LoomHostLayer, frame: CGRect) {
        self.layer = layer.drawn ?? SimpleLayer()
        slot.view.frame = frame
        slot.view.layer?.masksToBounds = false
        place(in: nil)
    }

    public func place(in container: LoomHostLayer?) {
        let parent = container?.drawn ?? slot.view.layer
        guard layer.superlayer !== parent else { return }
        layer.removeFromSuperlayer()
        parent?.addSublayer(layer)
    }

    public func tint(_ color: PlatformColor, amount: CGFloat) -> SIMD4<Float> {
        guard amount > 0.001, let shown = Hosts.current.shade(color, in: slot.view) else { return .zero }
        return SIMD4(shown, Float(min(1, amount)))
    }

    public func interaction(accepts: @escaping (CGPoint) -> Bool, begin: @escaping (CGPoint) -> Bool, move: @escaping (CGPoint, Bool) -> Bool,
                            cancel: @escaping () -> Void, zoom: @escaping (Bool, Bool, CGFloat) -> Bool) {
        Hosts.current.followPresses(on: slot, accepts: accepts, begin: begin, move: move, cancel: cancel, zoom: zoom)
    }
}

public protocol TexturePainter: AnyObject {
    var layer: LoomPlatformLayer { get }
    var maxFps: Double { get }
    var isSeen: Bool { get }
    func paint(_ frame: TextureEffectFrame, done: @escaping (Bool) -> Void)
}

final class TextureEffect: LoomLayerProvider {
    private let painter: TexturePainter
    private let frame: (Double, Double, Double, Double) -> TextureEffectFrame?
    private let start = ProcessInfo.processInfo.systemUptime
    private var link: LoomFrameLink?
    private var size = CGSize.zero
    private var shown: TextureEffectFrame?
    private var isPainting = false
    var nativeContent: LoomHostLayer { painter.layer }
    var playsMedia: Bool { true }

    init(_ painter: TexturePainter, opacity: Float, frame: @escaping (Double, Double, Double, Double) -> TextureEffectFrame?) {
        (self.painter, self.frame) = (painter, frame)
        painter.layer.opacity = opacity
        link = LoomScreenFrames.shared.link(maxFps: painter.maxFps, paused: true) { [weak self] _ in self?.draw() }
    }

    deinit { link?.invalidate() }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        self.size = size
        if size.width.isFinite, size.height.isFinite, painter.layer.bounds.size != size { painter.layer.bounds.size = size }
        painter.layer.contentsScale = scale.isFinite && scale > 0 ? scale : 1
    }

    func setPlayable(_ playable: Bool) { link?.isPaused = !playable }

    private func draw() {
        guard !isPainting, painter.isSeen, let next = frame(size.width, size.height, painter.layer.contentsScale, ProcessInfo.processInfo.systemUptime - start) else { return }
        if let shown, shown == next { return }
        isPainting = true
        painter.paint(next) { [weak self] painted in
            self?.isPainting = false
            if painted { self?.shown = next }
        }
    }
}
