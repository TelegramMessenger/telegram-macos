import QuartzCore
import LoomUI

final class NewsDisplayLink: NSObject {
    private var tick: ((CFTimeInterval) -> Bool)?
    private var link: AnyObject?
    private var frames: (() -> Void)?

    var isRunning: Bool {
        link != nil || frames != nil
    }

    func start(on view: LoomView, tick: @escaping (CFTimeInterval) -> Bool) {
        self.tick = tick
        guard !isRunning else { return }
        if #available(macOS 14.0, *) {
            let created = view.displayLink(target: self, selector: #selector(fire(_:)))
            created.add(to: .main, forMode: .common)
            link = created
        } else {
            frames = view.loomFrames(maxFps: 0) { [weak self] _ in
                self?.step(ProcessInfo.processInfo.systemUptime + 1.0 / 60.0)
            }
        }
    }

    @available(macOS 14.0, *)
    @objc private func fire(_ link: CADisplayLink) {
        step(link.targetTimestamp)
    }

    private func step(_ time: CFTimeInterval) {
        NewsViewUpdates.joinRunLoopCommit()
        if tick?(time) != true {
            stop()
        }
    }

    func stop() {
        if #available(macOS 14.0, *), let created = link as? CADisplayLink {
            created.invalidate()
        }
        link = nil
        frames?()
        frames = nil
    }
}
