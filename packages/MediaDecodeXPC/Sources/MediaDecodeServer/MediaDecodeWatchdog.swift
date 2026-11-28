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
    private var active: [UUID: (TimeInterval, UnsafeMutableRawPointer, Bool, TimeInterval?)] = [:]
    private var timer: DispatchSourceTimer?

    init(limit: TimeInterval, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, terminate: @escaping () -> Void) {
        self.limit = limit; self.clock = clock; self.terminate = terminate
    }

    deinit { timer?.cancel() }

    func start() {
        lock.lock(); defer { lock.unlock() }
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "org.telegram.MediaDecode.watchdog", qos: .userInteractive))
        timer.schedule(deadline: .now() + .milliseconds(10), repeating: .milliseconds(10))
        timer.setEventHandler { [weak self] in self?.check() }
        self.timer = timer; timer.resume()
    }

    func check() {
        lock.lock(); defer { lock.unlock() }
        var expired = false
        for (key, item) in active where !item.2 && item.3 == nil && clock() - item.0 >= limit {
            MDAtomicStore32(item.1, 3)
            active[key]?.2 = true
            expired = true
        }
        if expired { terminate() }
    }

    func suspend(marker: UnsafeMutableRawPointer) {
        lock.lock(); defer { lock.unlock() }
        for key in active.keys where active[key]?.1 == marker && active[key]?.3 == nil {
            active[key]?.3 = clock()
        }
        if MDAtomicLoad32(marker) == 1 { MDAtomicStore32(marker, 0) }
    }

    func resume(marker: UnsafeMutableRawPointer) {
        lock.lock(); defer { lock.unlock() }
        for key in active.keys where active[key]?.1 == marker {
            if let suspended = active[key]?.3 {
                active[key]?.0 += clock() - suspended
                active[key]?.3 = nil
            }
        }
        if MDAtomicLoad32(marker) == 0 { MDAtomicStore32(marker, 1) }
    }

    func guarded<T>(marker: UnsafeMutableRawPointer, _ body: () -> T) -> T {
        let token = UUID()
        lock.lock()
        active[token] = (clock(), marker, false, nil)
        MDAtomicStore32(marker, 1)
        lock.unlock()
        let previous = MDCrashEnter(marker)
        defer {
            MDCrashLeave(previous)
            lock.lock()
            if let item = active.removeValue(forKey: token), !item.2, clock() - item.0 >= limit {
                MDAtomicStore32(marker, 3); terminate()
            }
            if MDAtomicLoad32(marker) == 1 { MDAtomicStore32(marker, 0) }
            lock.unlock()
        }
        return body()
    }
}
