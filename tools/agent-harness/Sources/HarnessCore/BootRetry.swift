import Foundation

public struct BootRetry {
    public static let delays: [TimeInterval] = [10, 30, 90]

    public private(set) var failures = 0

    public init() {}

    public mutating func failed() -> TimeInterval {
        let delay = BootRetry.delays[min(failures, BootRetry.delays.count - 1)]
        failures += 1
        return delay
    }

    public mutating func succeeded() {
        failures = 0
    }

    public static func shouldRetry(quitting: Bool, running: Bool, phase: HarnessPhase) -> Bool {
        return !quitting && !running && phase != .provisioning && phase != .installingPlugin
    }
}
