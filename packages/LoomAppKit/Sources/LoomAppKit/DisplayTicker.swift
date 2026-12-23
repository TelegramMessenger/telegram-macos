import AppKit
import LoomUI

public final class DisplayTicker: NSObject {
    private let beforeTick: () -> Void
    private var tick: ((CFTimeInterval) -> Bool)?
    private var link: AnyObject?
    private var frames: (() -> Void)?

    public var isRunning: Bool { link != nil || frames != nil }

    public init(beforeTick: @escaping () -> Void = {}) { self.beforeTick = beforeTick }

    public func start(on view: LoomView, tick: @escaping (CFTimeInterval) -> Bool) {
        self.tick = tick
        guard !isRunning else { return }
        if #available(macOS 14.0, *) {
            let created = view.displayLink(target: self, selector: #selector(fire(_:)))
            created.add(to: .main, forMode: .common)
            link = created
        } else {
            frames = view.loomFrames(maxFps: 0) { [weak self] _ in self?.step(ProcessInfo.processInfo.systemUptime + 1.0 / 60.0) }
        }
    }

    @available(macOS 14.0, *)
    @objc private func fire(_ link: CADisplayLink) { step(link.targetTimestamp) }

    private func step(_ time: CFTimeInterval) {
        beforeTick()
        if tick?(time) != true { stop() }
    }

    public func stop() {
        if #available(macOS 14.0, *) { (link as? CADisplayLink)?.invalidate() }
        frames?()
        (link, frames) = (nil, nil)
    }
}

public typealias LayerGlide = (begin: CFTimeInterval, duration: CFTimeInterval, isAdditive: Bool, offsets: [CGFloat], times: [Double])

public extension CALayer {
    var glide: LayerGlide? {
        guard let animation = animation(forKey: LoomView.glideAnimationKey) as? CAKeyframeAnimation, animation.calculationMode == .discrete,
              let offsets = animation.values?.compactMap({ ($0 as? NSValue)?.pointValue.y }), let times = animation.keyTimes?.map(\.doubleValue),
              !offsets.isEmpty, times.count >= offsets.count else { return nil }
        return (animation.beginTime, animation.duration, animation.isAdditive, offsets, times)
    }
}
