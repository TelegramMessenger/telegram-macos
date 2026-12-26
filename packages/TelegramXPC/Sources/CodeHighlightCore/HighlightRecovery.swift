import Foundation

package struct HighlightRecovery {
    package static let maximumFailures = 4096
    private var transient: [String: (attempts: Int, until: TimeInterval, accessed: TimeInterval, lost: Bool)] = [:]
    private var languages: [String: (failures: [TimeInterval], until: TimeInterval)] = [:]

    package init() {}

    package func contains(key: String, language: String, now: TimeInterval) -> Bool {
        (languages[language]?.until ?? 0) > now || (transient[key]?.until ?? 0) > now
    }

    package mutating func crashed(key: String, language: String, now: TimeInterval) {
        transient.removeValue(forKey: key)
        var failures = languages[language]?.failures.filter { now - $0 < 600 } ?? []
        failures.append(now)
        languages[language] = (Array(failures.suffix(3)), failures.count >= 3 ? now + 300 : 0)
    }

    package mutating func recordTransient(key: String, now: TimeInterval) {
        transient = transient.filter { now - $0.value.accessed < 300 }
        let attempts = min((transient[key]?.attempts ?? 0) + 1, 8)
        transient[key] = (attempts, now + min(30, 0.25 * pow(2, Double(attempts - 1))), now, transient[key]?.lost ?? false)
        if transient.count > Self.maximumFailures, let oldest = transient.min(by: { $0.value.accessed < $1.value.accessed })?.key {
            transient.removeValue(forKey: oldest)
        }
    }

    package mutating func recordLoss(key: String, now: TimeInterval) -> Bool {
        if let last = transient[key], last.lost, now - last.accessed < 300 { return true }
        recordTransient(key: key, now: now)
        transient[key]?.lost = true
        return false
    }

    package mutating func succeeded(key: String) {
        transient.removeValue(forKey: key)
    }
}
