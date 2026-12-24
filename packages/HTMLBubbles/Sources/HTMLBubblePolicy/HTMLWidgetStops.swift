import Foundation

package enum HTMLWidgetStops {
    static let engineProcessEnded = "the widget engine process ended"
    static let engineRestartBudgetExceeded = "the widget engine restart budget was exceeded"
    static let engineContentQuarantined = "the widget content is quarantined"

    package static func needsScript(_ html: String) -> Bool {
        return html.range(of: #"<script\b|\son[a-z]+\s*="#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func isServiceStop(_ reason: String?) -> Bool {
        return reason == engineProcessEnded || reason == engineRestartBudgetExceeded || reason == engineContentQuarantined
    }
}

package final class HTMLWidgetCrashes {
    package static let limit = 2

    private let lock = NSLock()
    private var counts: [String: Int] = [:]

    package init() {}

    package func record(_ key: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let count = (counts[key] ?? 0) + 1
        counts[key] = count
        return count
    }

    package func reset(_ key: String) {
        lock.lock()
        counts.removeValue(forKey: key)
        lock.unlock()
    }

    package func reachedLimit(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return counts[key] ?? 0 >= Self.limit
    }
}
