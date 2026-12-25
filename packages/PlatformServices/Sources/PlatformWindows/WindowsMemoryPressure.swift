import Foundation
import PlatformServices

public struct WindowsMemoryStatus: Equatable {
    public let isPhysicalMemoryLow: Bool
    public let availableCommit: UInt64
    public let commitLimit: UInt64

    public init(isPhysicalMemoryLow: Bool, availableCommit: UInt64, commitLimit: UInt64) {
        self.isPhysicalMemoryLow = isPhysicalMemoryLow
        self.availableCommit = availableCommit
        self.commitLimit = commitLimit
    }

    var level: PlatformMemoryPressureLevel? {
        if availableCommit < commitLimit / 20 { return .critical }
        return isPhysicalMemoryLow || availableCommit < commitLimit / 10 ? .warning : nil
    }
}

public protocol WindowsMemorySource: AnyObject {
    func currentMemoryStatus() -> WindowsMemoryStatus?
    func observeLowMemory(_ handler: @escaping () -> Void) -> PlatformObservation
}

public final class WindowsMemoryPressure: PlatformMemoryPressure {
    private let source: WindowsMemorySource
    private let clock: () -> TimeInterval
    private let schedule: (@escaping () -> Void) -> PlatformObservation

    public init(source: WindowsMemorySource, clock: @escaping () -> TimeInterval = { PlatformClock.now },
                schedule: @escaping (@escaping () -> Void) -> PlatformObservation = { PlatformBlockObservation.repeating(every: 10, $0) }) {
        (self.source, self.clock, self.schedule) = (source, clock, schedule)
    }

    public func observe(on queue: DispatchQueue, _ handler: @escaping (PlatformMemoryPressureLevel) -> Void) -> PlatformObservation {
        let shortages = PlatformMemoryShortages(queue: queue, clock: clock, handler: handler)
        let read: () -> Void = { [weak shortages, source] in
            guard let shortages, shortages.isActive, let status = source.currentMemoryStatus() else { return }
            if status.isPhysicalMemoryLow || (status.commitLimit > 0 && status.availableCommit <= status.commitLimit) { shortages.report(status.level) }
        }
        let notifications = source.observeLowMemory(read), readings = schedule(read)
        shortages.follow(PlatformBlockObservation {
            notifications.cancel()
            readings.cancel()
        })
        return shortages
    }
}
