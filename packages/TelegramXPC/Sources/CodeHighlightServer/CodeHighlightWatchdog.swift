import BoundedMemory
import Foundation
import Darwin
import CodeHighlightXPC

protocol CodeHighlightRequestMarker {
    var value: UInt32 { get nonmutating set }
    func withCrashMarker<T>(_ body: () -> T) -> T
}

extension CodeHighlightLimits.Marker: CodeHighlightRequestMarker {}

final class CodeHighlightWatchdog {
    static let shared = CodeHighlightWatchdog(limit: CodeHighlightLimits.watchdog, terminate: { _exit(EXIT_FAILURE) })
    private let limit: TimeInterval
    private let terminate: () -> Void
    private let clock: () -> TimeInterval
    private let lock = NSLock()
    private var active: [UUID: (started: TimeInterval, marker: (any CodeHighlightRequestMarker)?, expired: Bool)] = [:]
    private var timer: DispatchSourceTimer?
    private var timerFires: Int = 0

    var timerFireCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return timerFires
    }

    var hasActiveEntries: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !active.isEmpty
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
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "org.telegram.CodeHighlight.watchdog", qos: .userInteractive))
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
        for entry in active.values where !entry.expired {
            let deadline = entry.started + limit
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
        timer.schedule(deadline: .now() + remaining, leeway: .milliseconds(2))
    }

    func check() {
        lock.lock()
        defer { lock.unlock() }
        let now = clock()
        let overdue = active.filter { !$0.value.expired && now - $0.value.started >= limit }
        for (id, entry) in overdue {
            entry.marker?.value = CodeHighlightLimits.boardSlotCulprit
            active[id]?.expired = true
        }
        rescheduleLocked()
        if !overdue.isEmpty { terminate() }
    }

    func guarded<T>(marker: (any CodeHighlightRequestMarker)?, _ body: () -> T) -> T {
        let id = UUID()
        lock.lock()
        active[id] = (clock(), marker, false)
        marker?.value = CodeHighlightLimits.boardSlotBusy
        rescheduleLocked()
        lock.unlock()
        defer {
            lock.lock()
            let entry = active.removeValue(forKey: id)
            rescheduleLocked()
            if let entry, !entry.expired, clock() - entry.started >= limit {
                marker?.value = CodeHighlightLimits.boardSlotCulprit
                terminate()
            }
            if marker?.value == CodeHighlightLimits.boardSlotBusy { marker?.value = CodeHighlightLimits.boardSlotIdle }
            lock.unlock()
        }
        return CodeHighlightCrashMarker.withMarker(marker, body)
    }
}

enum CodeHighlightCrashMarker {
    static var installed: Bool { BoardCrashMarker.installed }

    static func install() {
        BoardCrashMarker.install(culprit: CodeHighlightLimits.boardSlotCulprit)
    }

    static func withMarker<T>(_ marker: (any CodeHighlightRequestMarker)?, _ body: () -> T) -> T {
        guard let marker else { return BoardWord.withoutCrashMarker(body) }
        return marker.withCrashMarker(body)
    }
}
