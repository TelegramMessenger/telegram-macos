import Foundation

public struct ClientAttempts: Codable, Equatable {
    static let free = 3
    static let longest: TimeInterval = 3600

    private(set) var count = 0
    private(set) var uptime: TimeInterval = 0

    static func delay(after count: Int) -> TimeInterval { count < free ? 0 : min(longest, 5 * pow(2, Double(min(count - free, 20)))) }

    func wait(at now: TimeInterval) -> TimeInterval {
        let passed = now >= uptime ? now - uptime : now
        return max(0, Self.delay(after: count) - max(0, passed))
    }

    mutating func start(at now: TimeInterval) {
        count += 1
        uptime = now
    }
}
