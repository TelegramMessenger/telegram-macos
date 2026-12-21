import Foundation
import Darwin
import IOSurface
import DocumentXPC
import DocumentNative
import BoundedMemory

struct DocumentMarker {
    let board: IOSurface
    private let word: BoardWord

    init?(_ board: IOSurface) {
        guard let word = DocumentLimits.boardWord(board) else { return nil }
        self.board = board
        self.word = word
    }

    var value: UInt32 {
        get { word.value }
        nonmutating set { word.value = newValue }
    }
}

final class DocumentWatchdog {
    static let shared = DocumentWatchdog(limit: DocumentLimits.watchdog, terminate: { _exit(EXIT_FAILURE) })
    private let limit: TimeInterval
    private let terminate: () -> Void
    private let clock: () -> TimeInterval
    private let lock = NSLock()
    private var active: [UUID: (started: TimeInterval, marker: DocumentMarker?, expired: Bool)] = [:]
    private var timer: DispatchSourceTimer?
    #if DEBUG
    private(set) var scheduledDelay: TimeInterval?
    #endif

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
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "org.telegram.Document.watchdog", qos: .userInteractive))
        timer.schedule(deadline: .distantFuture)
        timer.setEventHandler { [weak self] in self?.check() }
        self.timer = timer
        timer.resume()
    }

    private func rescheduleLocked(now: TimeInterval) {
        if let started = active.values.filter({ !$0.expired }).map(\.started).min() {
            let delay = max(0.001, limit - (now - started))
            #if DEBUG
            scheduledDelay = delay
            #endif
            timer?.schedule(deadline: .now() + delay, leeway: .milliseconds(1))
        } else {
            #if DEBUG
            scheduledDelay = nil
            #endif
            timer?.schedule(deadline: .distantFuture)
        }
    }

    func check() {
        lock.lock()
        defer { lock.unlock() }
        let now = clock()
        let overdue = active.filter { !$0.value.expired && now - $0.value.started >= limit }
        for (id, entry) in overdue {
            entry.marker?.value = DocumentLimits.boardSlotCulprit
            active[id]?.expired = true
        }
        if !overdue.isEmpty { terminate() }
        rescheduleLocked(now: now)
    }

    func guarded<T>(marker: DocumentMarker?, lane: Int32 = 0, _ body: () -> T) -> T {
        start()
        let id = UUID()
        lock.lock()
        let started = clock()
        active[id] = (started, marker, false)
        marker?.value = DocumentLimits.boardSlotBusy
        rescheduleLocked(now: started)
        lock.unlock()
        let restore = marker.map { DocumentCrashMarker.enter($0, lane: lane) }
        defer {
            restore?()
            lock.lock()
            let now = clock()
            if let entry = active[id], !entry.expired, now - entry.started >= limit {
                marker?.value = DocumentLimits.boardSlotCulprit
                terminate()
            }
            active.removeValue(forKey: id)
            rescheduleLocked(now: now)
            if marker?.value == DocumentLimits.boardSlotBusy { marker?.value = DocumentLimits.boardSlotIdle }
            lock.unlock()
        }
        return autoreleasepool(invoking: body)
    }
}

enum DocumentCrashMarker {
    static let fatalSignals: [Int32] = [SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP, SIGSYS]
    static let alternateStackSize = 128 * 1024

    private(set) static var installed = false

    static func install() {
        document_crash_prepare_signal_stacks()
        installed = true
        let handler: @convention(c) (Int32) -> Void = { signal in
            DocumentCrashMarker.markCurrentAsCulprit()
            Darwin.signal(signal, SIG_DFL)
            raise(signal)
        }
        for signal in fatalSignals {
            var action = sigaction()
            action.__sigaction_u = __sigaction_u(__sa_handler: handler)
            action.sa_flags = SA_ONSTACK
            sigemptyset(&action.sa_mask)
            sigaction(signal, &action, nil)
        }
    }

    static func markCurrentAsCulprit() {
        document_crash_mark_active()
    }

    static func enter(_ marker: DocumentMarker, lane: Int32 = 0) -> () -> Void {
        let previous = document_crash_enter_lane(lane, marker.board as IOSurfaceRef, 0)
        if installed { prepareThread() }
        return {
            withExtendedLifetime(marker) {
                document_crash_leave_lane(lane, previous)
            }
        }
    }

    static func prepareThread() {
        _ = document_crash_prepare_thread(alternateStackSize)
    }
}
