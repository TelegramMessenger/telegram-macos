import AppKit
@_spi(NavigationAnimation) import LoomNative
import QuartzCore
@testable import TGUIKit

class HeadlessNavigationWindow: Window {
    var simulatedSheets: [NSWindow] = []
    override var sheets: [NSWindow] { simulatedSheets + super.sheets }
    override var isKeyWindow: Bool { true }
}

func withUncommittedLayerUpdates<T>(_ body: () throws -> T) rethrows -> T {
    CATransaction.begin()
    defer { CATransaction.commit() }
    return try body()
}

final class NavigationTestClock {
    private final class Link: SharedDisplayLinkDriverLink {
        var isPaused = false
        var tick: (() -> Void)?

        init(_ tick: @escaping () -> Void) { self.tick = tick }

        func invalidate() { tick = nil }
    }

    static let frequency = 120.0
    private(set) var frame = 0
    private var links: [Link] = []

    var time: CFTimeInterval { Double(frame) / Self.frequency }

    var displayLink: DisplayLinkAnimator.Clock {
        .init(now: { [weak self] in self?.time ?? 0 }, subscribe: { [weak self] tick in
            let link = Link(tick)
            self?.links.append(link)
            return link
        })
    }

    func step(_ count: Int = 1, layout: () -> Void = {}) {
        for _ in 0..<count {
            layout()
            frame += 1
            for link in links where !link.isPaused { link.tick?() }
            links.removeAll { $0.tick == nil }
            layout()
        }
    }
}

struct SoftwareAnimationFrame {
    let elapsed: CFTimeInterval
    private var sampled: [ObjectIdentifier: CALayer] = [:]

    init(elapsed: CFTimeInterval) {
        self.elapsed = elapsed
    }

    mutating func layer(_ source: CALayer) -> CALayer {
        let id = ObjectIdentifier(source)
        if let existing = sampled[id] { return existing }
        let target = CALayer()
        sampled[id] = target
        target.anchorPoint = source.anchorPoint
        target.bounds = source.bounds
        target.position = source.position
        target.transform = source.transform
        target.sublayerTransform = source.sublayerTransform
        target.isGeometryFlipped = source.isGeometryFlipped
        target.isHidden = source.isHidden
        target.masksToBounds = source.masksToBounds
        target.backgroundColor = source.backgroundColor
        target.cornerRadius = source.cornerRadius
        target.contents = source.contents
        target.contentsRect = source.contentsRect
        target.contentsGravity = source.contentsGravity
        target.contentsScale = source.contentsScale
        target.opacity = source.opacity
        let animations = (source.animationKeys() ?? []).compactMap { source.animation(forKey: $0) as? CABasicAnimation }
        for animation in animations where !animation.isAdditive { apply(animation, to: target) }
        for animation in animations where animation.isAdditive { apply(animation, to: target) }
        for child in source.sublayers ?? [] { target.addSublayer(layer(child)) }
        return target
    }

    mutating func image(of source: CALayer) -> CGImage? {
        let root = layer(source)
        let size = source.bounds.size
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        root.render(in: context)
        return context.makeImage()
    }

    private func apply(_ animation: CABasicAnimation, to target: CALayer) {
        guard let key = animation.keyPath, let from = animation.fromValue as? NSValue,
              let to = animation.toValue as? NSValue, animation.duration > 0 else { return }
        let time = min(animation.duration, max(0, elapsed * Double(animation.speed) + animation.timeOffset))
        let fraction = progress(animation, at: time)
        func blend(_ a: CGFloat, _ b: CGFloat, base: CGFloat) -> CGFloat {
            a + (b - a) * fraction + (animation.isAdditive ? base : 0)
        }
        switch key {
        case "position":
            let a = from.pointValue, b = to.pointValue
            target.position = CGPoint(x: blend(a.x, b.x, base: target.position.x), y: blend(a.y, b.y, base: target.position.y))
        case "bounds":
            let a = from.rectValue, b = to.rectValue, base = target.bounds
            target.bounds = CGRect(x: blend(a.minX, b.minX, base: base.minX), y: blend(a.minY, b.minY, base: base.minY),
                                   width: blend(a.width, b.width, base: base.width), height: blend(a.height, b.height, base: base.height))
        case "position.x", "position.y", "bounds.size.height", "bounds.origin.y", "opacity":
            guard let a = from as? NSNumber, let b = to as? NSNumber,
                  let base = target.value(forKeyPath: key) as? NSNumber else { return }
            target.setValue(blend(CGFloat(a.doubleValue), CGFloat(b.doubleValue), base: CGFloat(base.doubleValue)), forKeyPath: key)
        default:
            break
        }
    }

    private func progress(_ animation: CABasicAnimation, at time: CFTimeInterval) -> CGFloat {
        if time == 0 { return 0 }
        if time >= animation.duration { return 1 }
        if let spring = animation as? CASpringAnimation {
            let t = CGFloat(time)
            let decay = spring.damping / (2 * spring.mass)
            let frequencySquared = spring.stiffness / spring.mass
            let discriminant = decay * decay - frequencySquared
            let velocity = spring.initialVelocity
            if discriminant > 0 {
                let r = sqrt(discriminant)
                let slow = -decay + r, fast = -decay - r
                let coefficient = (velocity + fast) / (fast - slow)
                return 1 - coefficient * exp(slow * t) - (1 - coefficient) * exp(fast * t)
            }
            if discriminant < 0 {
                let r = sqrt(-discriminant)
                return 1 - exp(-decay * t) * (cos(r * t) + (decay - velocity) * sin(r * t) / r)
            }
            return 1 - exp(-decay * t) * (1 + (decay - velocity) * t)
        }
        let linear = CGFloat(time / animation.duration)
        guard let timing = animation.timingFunction else { return linear }
        var first: [Float] = [0, 0], second: [Float] = [0, 0]
        timing.getControlPoint(at: 1, values: &first)
        timing.getControlPoint(at: 2, values: &second)
        func coordinate(_ t: CGFloat, axis: Int) -> CGFloat {
            let remaining = 1 - t
            return 3 * remaining * remaining * t * CGFloat(first[axis])
                + 3 * remaining * t * t * CGFloat(second[axis]) + t * t * t
        }
        var low: CGFloat = 0, high: CGFloat = 1
        for _ in 0..<20 {
            let middle = (low + high) / 2
            if coordinate(middle, axis: 0) < linear { low = middle } else { high = middle }
        }
        return coordinate((low + high) / 2, axis: 1)
    }
}
