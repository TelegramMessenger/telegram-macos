import Foundation
import PlatformServices

public final class LottieRenderPolicy {
    private struct Record {
        var strikes = 0
        var blockedUntil: TimeInterval = 0
        var lastIncident = -TimeInterval.infinity
        var suspicions = 0
        var lastCrash = -1
        var touched: TimeInterval = 0
    }

    package static let failuresBeforePoisoned = 3
    package static let poisonBase: TimeInterval = 15
    package static let poisonLimit: TimeInterval = 600
    package static let suspicionsPerStrike = 2
    package static let maximumTerminalPayloads = 4096
    private static let rememberedCrashes = 64

    public var log: ((String) -> Void)?
    package var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    package var recordLifetime: TimeInterval = 3600
    package var maximumRecords = 2048
    private let lock = NSLock()
    private var records: [Int: Record] = [:]
    private var strikingCrashes: [Int] = []
    private var terminalPayloads: Set<Int> = []
    private var isTerminalLimitReached = false

    package init() {}

    package static func key(for input: Data) -> Int {
        var hasher = Hasher()
        hasher.combine(input)
        return hasher.finalize()
    }

    package var recordCount: Int { lock.withLock { records.count } }
    package func failureCount(_ key: Int) -> Int { lock.withLock { record(key)?.strikes ?? 0 } }
    package func suspicionCount(_ key: Int) -> Int { lock.withLock { record(key)?.suspicions ?? 0 } }
    package func hasTerminalFailure(_ key: Int) -> Bool { lock.withLock { isTerminal(key) } }

    package func isPoisoned(_ key: Int) -> Bool {
        lock.withLock {
            if isTerminal(key) { return true }
            guard let record = record(key), record.strikes >= Self.failuresBeforePoisoned else { return false }
            return clock() < record.blockedUntil
        }
    }

    package func charge(_ error: IsolatedServiceError, to key: Int, crash: Int, while activity: String) {
        switch error {
        case .crashed, .timeLimitExceeded, .invalidReply:
            recordCulprit(key, "while \(activity)")
        case .connectionLost, .protocolViolation:
            let isNew = lock.withLock { () -> Bool in
                update(key) { record, _ in
                    defer { record.lastCrash = crash }
                    return record.lastCrash != crash
                }
            }
            if isNew { recordSuspicion(key, "while \(activity)", crash: crash) }
        default:
            break
        }
    }

    package func recordCulprit(_ key: Int, _ reason: String) {
        lock.withLock {
            if terminalPayloads.count < Self.maximumTerminalPayloads {
                terminalPayloads.insert(key)
            } else if !terminalPayloads.contains(key) {
                isTerminalLimitReached = true
            }
        }
        log?("animation \(key) disabled for this session after attributed service failure \(reason)")
    }

    package func recordSuspicion(_ key: Int, _ reason: String, crash: Int? = nil) {
        let isStrike = lock.withLock { () -> Bool in
            update(key) { record, now in
                record.lastIncident = now
                record.suspicions += 1
                guard record.suspicions >= Self.suspicionsPerStrike else { return false }
                record.suspicions = 0
                return true
            }
        }
        if isStrike {
            recordFailure(key, "busy in \(Self.suspicionsPerStrike) service crashes, last \(reason)", crash: crash)
        } else {
            log?("animation \(key) was busy when the service died, \(reason)")
        }
    }

    package func recordFailure(_ key: Int, _ reason: String = "failure", crash: Int? = nil) {
        let (count, blocked, isSpared) = lock.withLock { strike(key, crash: crash) }
        if let blocked {
            log?("animation \(key) blocked for \(Int(blocked)) s after \(count) failures, last: \(reason)")
        } else {
            log?("animation \(key) \(reason) (\(count))" + (isSpared ? ", only suspected: this crash already struck another animation" : ""))
        }
    }

    private func strike(_ key: Int, crash: Int?) -> (count: Int, blocked: TimeInterval?, isSpared: Bool) {
        let isSpared = crash.map(strikingCrashes.contains) ?? false
        if !isSpared, let crash { strikingCrashes = strikingCrashes.suffix(Self.rememberedCrashes - 1) + [crash] }
        return update(key) { record, now in
            record.lastIncident = now
            guard !isSpared else {
                record.suspicions = Self.suspicionsPerStrike - 1
                return (record.strikes, nil, true)
            }
            record.strikes += 1
            guard record.strikes >= Self.failuresBeforePoisoned else { return (record.strikes, nil, false) }
            let duration = min(Self.poisonLimit, Self.poisonBase * pow(2, Double(record.strikes - Self.failuresBeforePoisoned)))
            record.blockedUntil = now + duration
            return (record.strikes, duration, false)
        }
    }

    package func recordSlowRender(_ key: Int, duration: TimeInterval, frames: Int32) -> Bool {
        guard frames >= 1, duration.isFinite, duration > LottieRenderLimits.slowFrame * Double(frames) else { return false }
        recordFailure(key, "slow render \(Int(min(duration, LottieRenderReply.longestRender) * 1000)) ms for \(frames) frames")
        return true
    }

    package func recordCleanLoop(_ key: Int, since: TimeInterval) {
        lock.withLock {
            guard var record = record(key), record.strikes > 0, record.lastIncident < since else { return }
            record.strikes = 0
            record.blockedUntil = 0
            record.touched = clock()
            records[key] = record
        }
    }

    private func isTerminal(_ key: Int) -> Bool { isTerminalLimitReached || terminalPayloads.contains(key) }
    private func isExpired(_ record: Record, _ now: TimeInterval) -> Bool { now >= record.blockedUntil && now - record.touched > recordLifetime }
    private func record(_ key: Int) -> Record? { records[key].flatMap { isExpired($0, clock()) ? nil : $0 } }

    private func update<T>(_ key: Int, _ change: (inout Record, TimeInterval) -> T) -> T {
        let now = clock()
        var record = self.record(key) ?? Record()
        let result = change(&record, now)
        record.touched = now
        records[key] = record
        if records.count > maximumRecords {
            records = records.filter { !isExpired($0.value, now) }
            let excess = max(0, records.count - maximumRecords)
            for (key, _) in records.sorted(by: { $0.value.touched < $1.value.touched }).prefix(excess) { records[key] = nil }
        }
        return result
    }
}
