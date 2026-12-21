import Foundation
import Darwin
import MediaDecodeTransport
import MediaDecodeXPC

final class MediaDecodeWatchdog {
    static let shared = MediaDecodeWatchdog(limit: MediaDecodeLimits.watchdog, terminate: { _exit(EXIT_FAILURE) })
    private let lock = NSLock()
    private let limit: TimeInterval
    private let clock: () -> TimeInterval
    private let terminate: () -> Void
    private var active: [UUID: (TimeInterval, MediaDecodeLimits.Marker, Bool, TimeInterval?)] = [:]
    private var timer: DispatchSourceTimer?
    private var timerFires: Int = 0

    var timerFireCount: Int {
        lock.lock(); defer { lock.unlock() }
        return timerFires
    }

    init(limit: TimeInterval, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, terminate: @escaping () -> Void) {
        self.limit = limit; self.clock = clock; self.terminate = terminate
    }

    deinit { timer?.cancel() }

    func start() {
        lock.lock(); defer { lock.unlock() }
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "org.telegram.MediaDecode.watchdog", qos: .userInteractive))
        timer.schedule(deadline: .distantFuture)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.timerFires += 1
            self.lock.unlock()
            self.check()
        }
        self.timer = timer; timer.resume()
        rescheduleLocked()
    }

    private func rescheduleLocked() {
        guard let timer else { return }
        var earliest: TimeInterval?
        for item in active.values where !item.2 && item.3 == nil {
            let deadline = item.0 + limit
            if let current = earliest {
                if deadline < current { earliest = deadline }
            } else {
                earliest = deadline
            }
        }
        guard let earliest else {
            timer.schedule(deadline: .distantFuture)
            return
        }
        let remaining = max(0, earliest - clock())
        timer.schedule(deadline: .now() + remaining, leeway: .milliseconds(5))
    }

    func check() {
        lock.lock(); defer { lock.unlock() }
        var expired = false
        for (key, item) in active where !item.2 && item.3 == nil && clock() - item.0 >= limit {
            item.1.state = 3
            active[key]?.2 = true
            expired = true
        }
        rescheduleLocked()
        if expired { terminate() }
    }

    func suspend(marker: MediaDecodeLimits.Marker) {
        lock.lock(); defer { lock.unlock() }
        for key in active.keys where active[key]?.1 == marker && active[key]?.3 == nil {
            active[key]?.3 = clock()
        }
        if marker.state == 1 { marker.state = 0 }
        rescheduleLocked()
    }

    func resume(marker: MediaDecodeLimits.Marker) {
        lock.lock(); defer { lock.unlock() }
        for key in active.keys where active[key]?.1 == marker {
            if let suspended = active[key]?.3 {
                active[key]?.0 += clock() - suspended
                active[key]?.3 = nil
            }
        }
        if marker.state == 0 { marker.state = 1 }
        rescheduleLocked()
    }

    func guarded<T>(marker: MediaDecodeLimits.Marker, _ body: () -> T) -> T {
        let token = UUID()
        lock.lock()
        active[token] = (clock(), marker, false, nil)
        marker.state = 1
        rescheduleLocked()
        lock.unlock()
        defer {
            lock.lock()
            let removed = active.removeValue(forKey: token)
            rescheduleLocked()
            if let item = removed, !item.2, clock() - item.0 >= limit {
                marker.state = 3; terminate()
            }
            if marker.state == 1 { marker.state = 0 }
            lock.unlock()
        }
        return marker.withCrashAttribution(body)
    }
}
