import Foundation
import Darwin
import BoundedMemory
import ImageDecodeTransport

final class ImageDecodeWatchdog {
    static let shared = ImageDecodeWatchdog(limit: ImageDecodeLimits.watchdog, terminate: { _exit(EXIT_FAILURE) })
    private let limit: TimeInterval
    private let terminate: () -> Void
    private let clock: () -> TimeInterval
    private let lock = NSLock()
    private var active: [UUID: (TimeInterval, ImageDecodeLimits.Marker?)] = [:]
    private var timer: DispatchSourceTimer?
    private var timerArmed = false
    private var timerFires = 0

    var timerFireCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return timerFires
    }

    init(limit: TimeInterval, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, terminate: @escaping () -> Void) {
        self.limit = limit
        self.clock = clock
        self.terminate = terminate
    }

    deinit { timer?.cancel() }

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "org.telegram.ImageDecode.watchdog", qos: .utility))
        timer.schedule(deadline: .distantFuture)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.timerFires += 1
            self.lock.unlock()
            self.check()
        }
        self.timer = timer
        timer.resume()
        rescheduleLocked()
    }

    private func rescheduleLocked() {
        guard let timer else { return }
        var earliest: TimeInterval?
        for item in active.values {
            let deadline = item.0 + limit
            if let current = earliest {
                if deadline < current { earliest = deadline }
            } else {
                earliest = deadline
            }
        }
        guard let earliest else {
            if timerArmed {
                timerArmed = false
                timer.schedule(deadline: .distantFuture)
            }
            return
        }
        timerArmed = true
        let remaining = max(0, earliest - clock()) + 0.002
        timer.schedule(deadline: .now() + remaining, leeway: .milliseconds(5))
    }

    func check() {
        lock.lock()
        let overdue = active.values.filter { clock() - $0.0 > limit }
        overdue.forEach { $0.1?.value = 2 }
        rescheduleLocked()
        lock.unlock()
        if !overdue.isEmpty { terminate() }
    }

    func guarded<T>(marker: ImageDecodeLimits.Marker?, _ body: () -> T) -> T {
        let id = UUID()
        lock.lock()
        active[id] = (clock(), marker)
        marker?.value = 1
        rescheduleLocked()
        lock.unlock()
        defer {
            lock.lock()
            active.removeValue(forKey: id)
            if marker?.value == 1 { marker?.value = 0 }
            rescheduleLocked()
            lock.unlock()
        }
        return ImageDecodeCrashMarker.guarded(marker, body)
    }
}

enum ImageDecodeCrashMarker {
    static let culprit: UInt32 = 2

    static func install() {
        BoardCrashMarker.install(culprit: culprit)
    }

    static func guarded<T>(_ marker: ImageDecodeLimits.Marker?, _ body: () -> T) -> T {
        guard let marker else { return BoardWord.withoutCrashMarker(body) }
        return marker.withCrashMarker(body)
    }
}
