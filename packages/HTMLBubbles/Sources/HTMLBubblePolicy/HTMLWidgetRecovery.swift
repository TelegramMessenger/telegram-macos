import Foundation
import TelegramRust

private final class HTMLWidgetGuard {
    enum Operation: UInt8 {
        case step = 1, restart, suspend, resume, trip, active, record, reset, reached
    }

    private let object = telegram_html_rules(.max, [1], 1).object

    deinit {
        if let object { _ = loom_bridge_free(object) }
    }

    func ask(_ operation: Operation, _ payload: [UInt8] = []) -> [UInt8] {
        let input = [operation.rawValue] + payload
        return object.flatMap { telegram_html_rules($0, input, input.count).bytes } ?? []
    }

    func ask(_ operation: Operation, time: TimeInterval) -> [UInt8] {
        var payload: [UInt8] = []
        payload.append(littleEndian: time.bitPattern)
        return ask(operation, payload)
    }

    func seconds(_ operation: Operation, time: TimeInterval) -> TimeInterval {
        var reader = TelegramRustReader(ask(operation, time: time))
        return reader.f64() ?? HTMLBubbleLayoutPolicy.serviceBackoffLimit
    }
}

package final class HTMLWidgetRecovery {
    package enum Step: UInt8 {
        case wait
        case restart
        case suspend
        case crash
    }

    package static let restartWindow: TimeInterval = 60

    package private(set) var isSuspended = false
    package private(set) var restartCount = 0
    private let hostStops: [String]
    private let rules = HTMLWidgetGuard()

    package init(hostStops: [String]) {
        self.hostStops = hostStops
    }

    package func restart(at now: TimeInterval) -> Bool {
        let reply = rules.ask(.restart, time: now)
        guard reply.count == 2 else { return false }
        restartCount = Int(reply[1])
        return reply[0] == 1
    }

    package func step(after reason: String?, restarting: Bool, at now: TimeInterval) -> Step {
        let isHostStop = reason.map(hostStops.contains) ?? false
        var input: [UInt8] = [(reason == nil ? 0 : 1) | (isHostStop ? 2 : 0) | (restarting ? 4 : 0)]
        input.append(littleEndian: now.bitPattern)
        input.append(contentsOf: (reason ?? "").utf8)
        let reply = rules.ask(.step, input)
        guard reply.count == 2, let step = Step(rawValue: reply[0]) else { return .suspend }
        restartCount = Int(reply[1])
        return step
    }

    package func suspend(start: TimeInterval) -> TimeInterval {
        isSuspended = true
        return rules.seconds(.suspend, time: start)
    }

    package func resume() {
        isSuspended = false
        restartCount = 0
        _ = rules.ask(.resume)
    }
}

package final class HTMLServicePause {
    package private(set) var length: TimeInterval = 0
    private let rules = HTMLWidgetGuard()

    package init() {}

    package func trip(at now: TimeInterval) {
        length = rules.seconds(.trip, time: now)
    }

    package func isActive(at now: TimeInterval) -> Bool {
        return rules.ask(.active, time: now) != [0]
    }
}

package final class HTMLWidgetCrashes {
    package static let limit = 2

    private let rules = HTMLWidgetGuard()

    package init() {}

    package func record(_ key: String) -> Int {
        var reader = TelegramRustReader(rules.ask(.record, Array(key.utf8)))
        return reader.u32().map(Int.init) ?? Self.limit
    }

    package func reset(_ key: String) {
        _ = rules.ask(.reset, Array(key.utf8))
    }

    package func reachedLimit(_ key: String) -> Bool {
        return rules.ask(.reached, Array(key.utf8)) != [0]
    }
}
