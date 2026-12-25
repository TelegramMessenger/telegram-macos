import Foundation

package struct HTMLWidgetRecovery {
    package enum Step {
        case wait
        case restart
        case suspend
        case crash
    }

    package static let restartWindow: TimeInterval = 60
    static let restartLimit = 3

    package private(set) var isSuspended = false
    private var backoff: TimeInterval = 0
    private let hostStops: [String]
    private var restarts: [TimeInterval] = []

    package init(hostStops: [String]) {
        self.hostStops = hostStops
    }

    package var restartCount: Int {
        return restarts.count
    }

    func isEngineLoss(_ reason: String?) -> Bool {
        guard let reason else { return false }
        return reason == HTMLWidgetStops.engineProcessEnded || hostStops.contains(reason)
    }

    package mutating func restart(at now: TimeInterval) -> Bool {
        let recent = restarts.filter { now - $0 < Self.restartWindow }
        guard recent.count < Self.restartLimit else { return false }
        restarts = recent + [now]
        return true
    }

    package mutating func step(after reason: String?, restarting: Bool, at now: TimeInterval) -> Step {
        if isEngineLoss(reason) {
            if restarting { return .wait }
            if restart(at: now) { return .restart }
        }
        return HTMLWidgetStops.isServiceStop(reason) ? .suspend : .crash
    }

    package mutating func suspend(start: TimeInterval) -> TimeInterval {
        isSuspended = true
        backoff = HTMLBubbleLayoutPolicy.nextServiceBackoff(current: backoff, start: start)
        return backoff
    }

    package mutating func resume() {
        isSuspended = false
        restarts.removeAll()
    }
}

package struct HTMLServicePause {
    static let quietReset: TimeInterval = 600

    package private(set) var length: TimeInterval = 0
    private var end: TimeInterval = 0
    private var lastTrip: TimeInterval = -.infinity

    package init() {}

    package mutating func trip(at now: TimeInterval) {
        if now - lastTrip > Self.quietReset {
            length = 0
        }
        length = HTMLBubbleLayoutPolicy.nextServiceBackoff(current: length)
        lastTrip = now
        end = now + length
    }

    package func isActive(at now: TimeInterval) -> Bool {
        return now < end
    }
}
