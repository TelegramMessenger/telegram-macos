import Foundation
import LoomCore

public final class LoomResourcePlayback: LoomPlaybackSlot {
    public enum Event {
        case ready(Double)
        case playing(Double, Double)
        case paused(Double, Double, Date)
        case finished

        fileprivate var value: Value {
            func timing(_ phase: String, _ current: Double, _ duration: Double, _ time: Value = .null) -> Value {
                ["phase": .string(phase), "current": .double(current), "duration": .double(duration), "time": time]
            }
            switch self {
            case let .ready(duration): return timing("ready", 0, duration)
            case let .playing(current, duration): return timing("playing", current, duration)
            case let .paused(current, duration, date): return timing("paused", current, duration, .double(date.timeIntervalSince1970))
            case .finished: return ["phase": "finished"]
            }
        }
    }

    public typealias Start = (@escaping (Event) -> Void) -> () -> Void
    private let allowed: () -> Bool
    private let start: Start
    private var observers: [UUID: (Value) -> Void] = [:]
    private var current: Value = .null
    private var started = false
    public private(set) var released = false
    private var cancel: (() -> Void)?

    public init(allowed: @escaping () -> Bool, start: @escaping Start) {
        self.allowed = allowed
        self.start = start
    }

    public var allowsConsumption: Bool { allowed() }

    public func observePlayback(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = UUID()
        observers[id] = update
        update(current)
        return { [weak self] in self?.observers[id] = nil }
    }

    private func publish(_ event: Event) {
        let value = event.value
        guard value != current else { return }
        current = value
        for update in observers.values { update(value) }
    }

    public func play() {
        guard !started, !released, allowed() else { return }
        started = true
        let stop = start { [weak self] event in
            guard let self, !self.released else { return }
            self.publish(event)
        }
        if released { stop() } else { cancel = stop }
    }

    public func stop() {
        releasePlayback()
        publish(.finished)
    }

    public func replay() {}

    public func releasePlayback() {
        guard !released else { return }
        released = true
        cancel?()
        cancel = nil
    }

    deinit { releasePlayback() }
}
