import Foundation
import Localization

public final class AXAgentRateLimiter {
    public let limit: Int
    public let window: TimeInterval
    public let failureLimit: Int
    public let cooldown: TimeInterval

    private var times: [TimeInterval] = []
    private var failures = 0
    private var blockedUntil: TimeInterval = 0
    private let lock = NSLock()

    public init(limit: Int = 30, window: TimeInterval = 300, failureLimit: Int = 4, cooldown: TimeInterval = 60) {
        self.limit = limit
        self.window = window
        self.failureLimit = failureLimit
        self.cooldown = cooldown
    }

    public func admit(now: TimeInterval = Date().timeIntervalSince1970) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if now < blockedUntil {
            return strings().axAgentRateLimiterActionsPausedOther(Int(ceil(blockedUntil - now)))
        }
        times = times.filter { now - $0 < window }
        guard times.count < limit else {
            return strings().axAgentRateLimiterActionLimitReachedOther(limit, Int(window / 60))
        }
        times.append(now)
        return nil
    }

    public func record(success: Bool, now: TimeInterval = Date().timeIntervalSince1970) {
        lock.lock()
        defer { lock.unlock() }
        if success {
            failures = 0
            return
        }
        failures += 1
        if failures >= failureLimit {
            failures = 0
            blockedUntil = now + cooldown
        }
    }
}
