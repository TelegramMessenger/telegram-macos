import Foundation

public enum PlatformMemoryPressureLevel: Comparable { case warning, critical }

public protocol PlatformMemoryPressure: AnyObject {
    func observe(on queue: DispatchQueue, _ handler: @escaping (PlatformMemoryPressureLevel) -> Void) -> PlatformObservation
}

final class UnknownMemoryPressure: PlatformMemoryPressure {
    func observe(on queue: DispatchQueue, _ handler: @escaping (PlatformMemoryPressureLevel) -> Void) -> PlatformObservation {
        PlatformBlockObservation {}
    }
}

public final class PlatformMemoryShortages: PlatformObservation {
    private static let calmBeforeNewShortage: TimeInterval = 60

    private let queue: DispatchQueue
    private let clock: () -> TimeInterval
    private let lock = NSLock()
    private var handler: ((PlatformMemoryPressureLevel) -> Void)?
    private var source: PlatformObservation?
    private var reported: PlatformMemoryPressureLevel?
    private var pending: PlatformMemoryPressureLevel?
    private var calmSince: TimeInterval?

    public init(queue: DispatchQueue, clock: @escaping () -> TimeInterval = { PlatformClock.now }, handler: @escaping (PlatformMemoryPressureLevel) -> Void) {
        (self.queue, self.clock, self.handler) = (queue, clock, handler)
    }

    deinit { cancel() }

    package var isActive: Bool { lock.withLock { handler != nil } }

    public func follow(_ source: PlatformObservation) {
        let unused: PlatformObservation? = lock.withLock {
            guard handler != nil else { return source }
            defer { self.source = source }
            return self.source
        }
        unused?.cancel()
    }

    public func report(_ level: PlatformMemoryPressureLevel?) {
        let isFirst: Bool = lock.withLock {
            guard handler != nil else { return false }
            guard let level else {
                calmSince = calmSince ?? clock()
                return false
            }
            if let calmSince, clock() - calmSince >= Self.calmBeforeNewShortage { reported = nil }
            calmSince = nil
            if let reported, level <= reported { return false }
            reported = level
            defer { pending = max(pending ?? level, level) }
            return pending == nil
        }
        if isFirst { queue.async { [weak self] in self?.deliver() } }
    }

    public func cancel() {
        let stopped = lock.withLock {
            defer { (source, handler) = (nil, nil) }
            return (source: source, handler: handler)
        }
        withExtendedLifetime(stopped.handler) { stopped.source?.cancel() }
    }

    private func deliver() {
        let (level, handler) = lock.withLock { () -> (PlatformMemoryPressureLevel?, ((PlatformMemoryPressureLevel) -> Void)?) in
            defer { pending = nil }
            return (pending, self.handler)
        }
        if let level { handler?(level) }
    }
}

public extension PlatformBlockObservation {
    static func repeating(every interval: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation {
        repeating(every: interval, after: 0, action)
    }

    static func repeating(every interval: TimeInterval, after delay: TimeInterval = 0, on queue: DispatchQueue = .global(qos: .utility), _ action: @escaping () -> Void) -> PlatformObservation {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.setEventHandler(handler: action)
        timer.schedule(deadline: .now() + delay, repeating: interval, leeway: .milliseconds(Int(interval * 100)))
        timer.resume()
        return PlatformBlockObservation(timer.cancel)
    }
}
