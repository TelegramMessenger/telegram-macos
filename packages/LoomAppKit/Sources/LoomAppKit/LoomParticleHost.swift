import AppKit
import LoomCore
import LoomUI

public final class LoomParticleHost: LoomHostedLayer {
    private let surface = SimpleLayer()
    private var sprites: [(layer: SimpleLayer, opacity: Float)] = []
    private var link: LoomFrameLink?
    private var started = false
    public var layer: CALayer { surface }
    public var onLayout: ((CGSize) -> Void)?
    public var onFinish: () -> Void = {}

    public init() {}

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard !started, size.width > 0, size.height > 0, let onLayout else { return }
        started = true
        self.onLayout = nil
        onLayout(size)
    }

    public func overlay(in window: Window) -> CGSize? {
        guard let view = window.contentView, view.bounds.width >= 1, view.bounds.height >= 1 else { return nil }
        view.wantsLayer = true
        guard let parent = view.layer else { return nil }
        surface.frame = view.bounds
        surface.isGeometryFlipped = !view.isFlipped
        surface.masksToBounds = true
        parent.addSublayer(surface)
        surface.didExitHierarchy = { [self] in
            surface.didExitHierarchy = nil
            stop()
        }
        onFinish = { [weak surface] in surface?.removeFromSuperlayer() }
        return view.bounds.size
    }

    public func add(size: CGSize, position: CGPoint, color: CGColor? = nil, mask: CGImage? = nil, content: LoomSizedLayer.Content? = nil) {
        let sprite = SimpleLayer(frame: CGRect(origin: .zero, size: size))
        sprite.position = position
        sprite.backgroundColor = color
        if let content {
            LoomVectorLayerTools.addSublayer(content.make(size), to: sprite)
        } else if let mask {
            let shape = SimpleLayer(frame: sprite.bounds)
            shape.contents = mask
            sprite.mask = shape
        } else {
            sprite.cornerRadius = size.width / 2
        }
        sprites.append((sprite, 1))
        surface.addSublayer(sprite)
    }

    public func updateSprite(_ index: Int, position: CGPoint, rotation: Float, scale: CGFloat, opacity: Float) {
        let sprite = sprites[index].layer
        sprite.position = position
        sprite.transform = rotation == 0 ? CATransform3DMakeScale(scale, scale, CGFloat(opacity)) :
            CATransform3DMakeRotation(CGFloat(rotation), 0, 0, 1)
        guard sprites[index].opacity != opacity else { return }
        sprites[index].opacity = opacity
        sprite.opacity = opacity
    }

    public func play(firstStep: Double? = nil, advance: @escaping (LoomParticleHost, Double) -> Bool) {
        let tick: (Double) -> Void = { [weak self] duration in
            guard let self else { return }
            withoutLayerActions {
                if advance(self, duration) {
                    self.stop()
                    self.onFinish()
                }
            }
        }
        link = LoomScreenFrames.shared.link(maxFps: 0, paused: false, tick)
        if let firstStep { tick(firstStep) }
    }

    public func stop() {
        link?.invalidate()
        link = nil
        onLayout = nil
    }
}
