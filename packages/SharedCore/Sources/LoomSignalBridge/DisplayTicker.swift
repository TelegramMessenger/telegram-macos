import Foundation
import LoomCore

public final class DisplayTicker {
    private let beforeTick: () -> Void
    private var tick: ((TimeInterval) -> Bool)?
    private var cancel: (() -> Void)?

    public var isRunning: Bool { cancel != nil }

    public init(beforeTick: @escaping () -> Void = {}) { self.beforeTick = beforeTick }

    public func start(on view: LoomFrameHost & LoomFrameDriver, tick: @escaping (TimeInterval) -> Bool) {
        self.tick = tick
        guard !isRunning else { return }
        if let link = view.makeDisplayLink({ [weak self] in self?.step($0.target) }) {
            cancel = link.invalidate
        } else {
            cancel = view.loomFrames(maxFps: 0) { [weak self] _ in self?.step(ProcessInfo.processInfo.systemUptime + 1.0 / 60.0) }
        }
    }

    private func step(_ time: TimeInterval) {
        beforeTick()
        if tick?(time) != true { stop() }
    }

    public func stop() {
        cancel?()
        cancel = nil
    }
}
