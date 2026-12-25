import Foundation

package struct HTMLWidgetValues {
    package static let writeDelay: TimeInterval = 1

    private var local: [HTMLWidgetKey: [String: String]] = [:]
    private var session: [HTMLWidgetKey: [String: String]] = [:]
    private var pending: Set<HTMLWidgetKey> = []
    private var writeScheduled = false

    package init() {}

    package mutating func local(_ key: HTMLWidgetKey, read: (String) -> [String: String]) -> [String: String] {
        let values = local[key] ?? read(key.path)
        local[key] = values
        return values
    }

    package func session(_ key: HTMLWidgetKey) -> [String: String] {
        session[key] ?? [:]
    }

    package mutating func setLocal(_ values: [String: String], for key: HTMLWidgetKey) -> Bool {
        local[key] = values
        pending.insert(key)
        defer { writeScheduled = true }
        return !writeScheduled
    }

    package mutating func setSession(_ values: [String: String], for key: HTMLWidgetKey) {
        session[key] = values
    }

    package mutating func takePending(_ key: HTMLWidgetKey) -> [String: String]? {
        pending.remove(key).flatMap { local[$0] }
    }

    package mutating func takePending() -> [(key: HTMLWidgetKey, values: [String: String])] {
        defer { (pending, writeScheduled) = ([], false) }
        return pending.compactMap { key in local[key].map { (key, $0) } }
    }

    package mutating func forget(_ removal: HTMLWidgetRemoval, basePath: String) {
        func isForgotten(_ key: HTMLWidgetKey) -> Bool {
            key.basePath == basePath && removal.covers(key.message)
        }
        local = local.filter { !isForgotten($0.key) }
        session = session.filter { !isForgotten($0.key) }
        pending = pending.filter { !isForgotten($0) }
    }
}

package struct HTMLWidgetPruning {
    private static let interval: TimeInterval = 60
    private var prunedAt: [String: TimeInterval] = [:]

    package init() {}

    package mutating func start(basePath: String, now: TimeInterval) -> Bool {
        if let last = prunedAt[basePath], now - last < Self.interval {
            return false
        }
        prunedAt[basePath] = now
        return true
    }
}
