import Foundation

public struct DesktopMediaPosition {
    public let value, at, advance: Double
    public let limit: Double?

    public init(_ value: Double, at: Double, advance: Double, limit: Double? = nil) { (self.value, self.at, self.advance, self.limit) = (value, at, advance, limit) }

    public func expected(at time: Double) -> Double {
        let next = value + max(0, time - at) * advance
        return limit.map { min($0, next) } ?? next
    }

    public func jumped(to next: Double, at time: Double, isPlaying: Bool) -> Bool { abs(next - expected(at: time)) > (isPlaying ? 0.5 : 0.01) }
}

public struct DesktopMediaState {
    public let item: PlatformNowPlaying
    public let position, at, rate: Double
    public let track: Int
    public let available: PlatformMediaCommands

    public func status<T>(playing: T, paused: T, stopped: T) -> T {
        switch item.state { case .playing: return playing; case .paused: return paused; case .stopped: return stopped }
    }

    public static func text(_ value: String) -> String { String(String.UnicodeScalarView(value.unicodeScalars.filter { $0.value != 0 })) }
    public static func ticks(_ seconds: Double, perSecond: Double) -> Int64 { Int64(exactly: (seconds * perSecond).rounded()) ?? .max }
}

public final class DesktopMediaControls<Snapshot>: PlatformMediaControls {
    public typealias Schedule = (_ delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation
    public typealias Shown = (snapshot: Snapshot, position: DesktopMediaPosition)

    public enum Action {
        case apply(Snapshot, DesktopMediaPosition, () -> Bool)
        case export(Snapshot, DesktopMediaPosition, (@escaping (Bool) -> Void) -> Void)
    }

    private let now: () -> Double
    private let schedule: Schedule?
    private let plan: (DesktopMediaState, Shown?) -> Action?
    private let refreshDeadline: ((Snapshot, DesktopMediaPosition) -> Double?)?
    private let clearOutput: () -> Void
    private let handlers = PlatformMediaCommandHandlers()
    private let lock = NSLock()
    private var item: PlatformNowPlaying?, shown: Shown?, observation: PlatformObservation?
    private var publishedAt = 0.0, track = 0, rate = 1.0, generation = 0, refreshID = 0
    private var available: PlatformMediaCommands = []
    private var isPresent = true, isApplying = false, needsSync = false
    private var pendingGeneration: Int?, refresh: PlatformObservation?, nextRefresh: Double?

    public init(now: @escaping () -> Double, schedule: Schedule? = nil, plan: @escaping (DesktopMediaState, Shown?) -> Action?,
                refreshDeadline: ((Snapshot, DesktopMediaPosition) -> Double?)? = nil, clear: @escaping () -> Void) {
        (self.now, self.schedule, self.plan, self.refreshDeadline, self.clearOutput) = (now, schedule, plan, refreshDeadline, clear)
    }

    deinit {
        observation?.cancel()
        refresh?.cancel()
        if pendingGeneration != nil || shown != nil { clearOutput() }
    }

    public func keep(_ observation: PlatformObservation) { self.observation = observation }
    public func observeCommands(_ handler: @escaping (PlatformMediaCommand) -> Bool) -> PlatformObservation { handlers.add(handler) }
    public func scaledPosition(by factor: Double) -> Int64 { lock.withLock { DesktopMediaState.ticks(item.map { currentPosition(of: $0, at: now()) } ?? 0, perSecond: factor) } }

    public func publish(_ item: PlatformNowPlaying?) {
        lock.withLock {
            if let item, Self.isNewTrack(item, from: self.item) { track += 1 }
            if let item, item.rate > 0 { rate = item.rate }
            self.item = item
            publishedAt = now()
        }
        sync()
    }

    public func setAvailable(_ commands: PlatformMediaCommands) {
        lock.withLock { available = commands }
        sync()
    }

    public func setPresent(_ present: Bool) {
        lock.withLock { generation += 1; isPresent = present; pendingGeneration = nil; shown = nil }
        sync()
    }

    public func dispatch(_ make: (DesktopMediaState, Snapshot) -> PlatformMediaCommand?) {
        let command = lock.withLock { () -> PlatformMediaCommand? in
            guard let item, let shown, let command = make(state(for: item), shown.snapshot) else { return nil }
            return available.allows(command) ? command : nil
        }
        if let command { _ = handlers.send(command) }
    }

    private func state(for item: PlatformNowPlaying) -> DesktopMediaState {
        let time = now()
        return DesktopMediaState(item: item, position: currentPosition(of: item, at: time), at: time, rate: rate, track: track, available: available)
    }

    private func currentPosition(of item: PlatformNowPlaying, at time: Double) -> Double {
        item.state == .playing ? item.advanced(by: time - publishedAt).elapsed : item.elapsed
    }

    private func sync() {
        lock.lock()
        needsSync = true
        guard !isApplying else { lock.unlock(); return }
        isApplying = true
        while needsSync {
            needsSync = false
            guard isPresent else { continue }
            let savedGeneration = generation
            guard let item else {
                guard shown != nil || pendingGeneration != nil else { continue }
                generation += 1; pendingGeneration = nil; shown = nil
                lock.unlock(); clearOutput(); lock.lock()
                continue
            }
            guard pendingGeneration == nil else { continue }
            switch plan(state(for: item), shown) {
            case let .apply(next, position, perform):
                lock.unlock()
                let accepted = perform()
                lock.lock()
                shown = generation == savedGeneration && accepted ? (next, position) : nil
            case let .export(next, position, start):
                pendingGeneration = savedGeneration
                lock.unlock()
                start { [weak self] accepted in self?.finishExport(savedGeneration, (next, position), accepted: accepted) }
                lock.lock()
            case nil: break
            }
        }
        isApplying = false
        let deadline = shown.flatMap { refreshDeadline?($0.snapshot, $0.position) }
        guard nextRefresh != deadline else { lock.unlock(); return }
        let previous = refresh
        refresh = nil; refreshID &+= 1; let id = refreshID; nextRefresh = deadline
        lock.unlock()
        previous?.cancel()
        guard let deadline, let schedule else { return }
        let next = schedule(max(0.1, deadline - now())) { [weak self] in self?.fired(id) }
        if lock.withLock({ guard refreshID == id else { return true }; refresh = next; return false }) { next.cancel() }
    }

    private func finishExport(_ attempt: Int, _ exported: Shown, accepted: Bool) {
        let shouldSync = lock.withLock { () -> Bool in
            guard pendingGeneration == attempt else { return false }
            pendingGeneration = nil; shown = accepted ? exported : nil
            return accepted
        }
        if shouldSync { sync() }
    }

    private func fired(_ id: Int) {
        guard let completed = lock.withLock({ () -> PlatformObservation?? in
            guard refreshID == id else { return nil }
            defer { refresh = nil; nextRefresh = nil; refreshID &+= 1 }
            return .some(refresh)
        }) else { return }
        withExtendedLifetime(completed) { sync() }
    }

    private static func isNewTrack(_ next: PlatformNowPlaying, from previous: PlatformNowPlaying?) -> Bool {
        guard let previous else { return true }
        return previous.trackIdentity != nil || next.trackIdentity != nil
            ? previous.trackIdentity != next.trackIdentity
            : previous.title != next.title || previous.artist != next.artist || previous.kind != next.kind
    }
}
