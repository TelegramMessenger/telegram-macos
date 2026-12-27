import Foundation
import PlatformServices

final class PushOrPoll: PlatformObservation {
    typealias Timer = (_ interval: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation
    static let live: Timer = { PlatformBlockObservation.repeating(every: $0, after: $0, $1) }

    private let silentEvery: TimeInterval, makeTimer: Timer, action: () -> Void
    private let state = NSLock(), running = NSLock()
    private var source: PlatformObservation?, timer: PlatformObservation?, isCancelled = false

    init(silentEvery: TimeInterval, timer: @escaping Timer = PushOrPoll.live, silent: Bool? = nil, source: (@escaping () -> Void) -> PlatformObservation?, action: @escaping () -> Void) {
        (self.silentEvery, makeTimer, self.action) = (silentEvery, timer, action)
        let found = source { [weak self] in self?.told() }
        state.withLock { self.source = found }
        setSilent(silent ?? (found == nil))
    }

    deinit { cancel() }

    func setSilent(_ silent: Bool) {
        state.withLock {
            let wanted = silent || source == nil
            guard !isCancelled, wanted != (timer != nil) else { return }
            let old = timer
            timer = wanted ? makeTimer(silentEvery) { [weak self] in self?.told() } : nil
            old?.cancel()
        }
    }

    func cancel() {
        let (source, timer): (PlatformObservation?, PlatformObservation?) = state.withLock {
            defer { (self.source, self.timer, isCancelled) = (nil, nil, true) }
            return (self.source, self.timer)
        }
        source?.cancel()
        timer?.cancel()
    }

    func told() {
        guard !state.withLock({ isCancelled }) else { return }
        running.withLock { action() }
    }
}

/// The action of a `PushOrPoll` reaches it through this box; its source may call before `push` is set, from another thread.
final class PushBox: @unchecked Sendable {
    private let lock = NSLock()
    private weak var held: PushOrPoll?
    var push: PushOrPoll? {
        get { lock.withLock { held } }
        set { lock.withLock { held = newValue } }
    }
}
