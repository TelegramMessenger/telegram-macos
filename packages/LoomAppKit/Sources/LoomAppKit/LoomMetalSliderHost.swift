import AppKit
import Foundation
import LoomCore
import LoomUI
import Metal
import QuartzCore

public final class LoomMetalSliderSurface {
    public enum Kind {
        case particles
        case ash
        case lock
    }

    private final class DisplayClock: NSObject {
        var tick: (() -> Void)?

        @objc func fire() {
            tick?()
        }
    }

    private final class HostedSliderLayer: LoomHostedLayer {
        let layer: CALayer
        private let resized: (CGSize) -> Void

        init(_ layer: CALayer, resized: @escaping (CGSize) -> Void) {
            self.layer = layer
            self.resized = resized
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            resized(size)
        }
    }

    private let fill = CALayer()
    private let particleField = CAMetalLayer()
    private let ashField = CAMetalLayer()
    private let lockIcon = CALayer()
    private let clock = DisplayClock()
    private var displayLink: AnyObject?
    private var fallbackTimer: Timer?

    public init(device: MTLDevice?) {
        ashField.device = device
        ashField.pixelFormat = .bgra8Unorm
        ashField.isOpaque = false
        ashField.framebufferOnly = true
        fill.addSublayer(particleField)
        particleField.device = device
        particleField.pixelFormat = .bgra8Unorm
        particleField.isOpaque = false
        particleField.framebufferOnly = false
        lockIcon.contentsGravity = .resizeAspect
        let actions = Dictionary(uniqueKeysWithValues: ["position", "bounds", "frame", "contents", "contentsScale", "opacity", "hidden"].map { ($0, NSNull() as CAAction) })
        for sliderLayer in [fill, lockIcon, particleField, ashField] {
            sliderLayer.actions = actions
        }
    }

    deinit {
        stopDisplayLink()
    }

    public func hostedLayer(for kind: Kind, resized: @escaping (CGSize) -> Void) -> LoomHostedLayer {
        switch kind {
        case .particles:
            return HostedSliderLayer(fill, resized: resized)
        case .ash:
            return HostedSliderLayer(ashField, resized: resized)
        case .lock:
            return HostedSliderLayer(lockIcon, resized: resized)
        }
    }

    public var isRunningDisplayLink: Bool {
        displayLink != nil || fallbackTimer != nil
    }

    public func startDisplayLink(for view: LoomView, onTick: @escaping () -> Void) {
        guard displayLink == nil, fallbackTimer == nil else { return }
        clock.tick = onTick
        if #available(macOS 14.0, *) {
            let link = view.displayLink(target: clock, selector: #selector(DisplayClock.fire))
            link.add(to: .main, forMode: .common)
            displayLink = link
        } else {
            let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in self?.clock.tick?() }
            RunLoop.main.add(timer, forMode: .common)
            fallbackTimer = timer
        }
    }

    public func stopDisplayLink() {
        if #available(macOS 14.0, *) { (displayLink as? CADisplayLink)?.invalidate() }
        displayLink = nil
        fallbackTimer?.invalidate()
        fallbackTimer = nil
    }

    public func fadeOutParticles(reduceMotion: Bool) {
        let opacity = particleField.presentation()?.opacity ?? particleField.opacity
        if opacity > 0, !reduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = opacity
            fade.toValue = 0
            fade.duration = 0.16
            particleField.add(fade, forKey: "dismiss")
            ashField.add(fade, forKey: "dismiss")
        }
    }

    public func resumeParticles() {
        particleField.removeAnimation(forKey: "dismiss")
        ashField.removeAnimation(forKey: "dismiss")
    }

    public func setParticlesOpacity(_ value: Float) {
        withoutLayerActions {
            ashField.opacity = value
            particleField.opacity = value
        }
    }

    public func setParticlesHidden(_ hidden: Bool) {
        withoutLayerActions {
            particleField.isHidden = hidden
            ashField.isHidden = hidden
        }
    }

    public func setFillSnapshot(_ image: CGImage, scale: CGFloat) {
        withoutLayerActions {
            fill.contents = image
            fill.contentsGravity = .resize
            fill.contentsScale = scale
        }
    }

    public func updateVisuals(lockImage: CGImage?, scale: CGFloat) {
        withoutLayerActions {
            lockIcon.contentsScale = scale
            lockIcon.contents = lockImage
            ashField.contentsScale = scale
            ashField.drawableSize = CGSize(width: ashField.bounds.width * scale, height: ashField.bounds.height * scale)
            particleField.frame = fill.bounds
            particleField.contentsScale = scale
            particleField.drawableSize = CGSize(width: particleField.bounds.width * scale, height: particleField.bounds.height * scale)
        }
    }

    public func presentFrame(
        overflow: CGFloat,
        size: CGSize,
        command: MTLCommandBuffer,
        encodeTrack: (MTLTexture) -> Void,
        encodeAsh: (MTLTexture, CGSize, CGPoint) -> Void
    ) -> MTLTexture? {
        var presented: MTLTexture?
        withoutLayerActions {
            guard let drawable = particleField.nextDrawable() else { return }
            encodeTrack(drawable.texture)
            if let ashDrawable = ashField.nextDrawable() {
                let canvas = ashField.bounds.size
                let origin = fill.convert(CGPoint(x: 0, y: overflow + size.height), to: ashField)
                encodeAsh(ashDrawable.texture, canvas, CGPoint(x: origin.x, y: canvas.height - origin.y))
                command.present(ashDrawable)
            }
            command.present(drawable)
            command.commit()
            presented = drawable.texture
        }
        return presented
    }
}
