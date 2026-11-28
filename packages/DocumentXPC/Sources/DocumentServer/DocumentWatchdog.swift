import Foundation
import Darwin
import DocumentXPC
import DocumentNative

final class DocumentWatchdog {
    static let shared = DocumentWatchdog(limit: DocumentLimits.watchdog, terminate: { _exit(EXIT_FAILURE) })
    private let limit: TimeInterval
    private let terminate: () -> Void
    private let clock: () -> TimeInterval
    private let lock = NSLock()
    private var active: [UUID: (started: TimeInterval, marker: UnsafeMutablePointer<UInt32>?, expired: Bool)] = [:]
    private var timer: DispatchSourceTimer?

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

    func check() {
        lock.lock()
        defer { lock.unlock() }
        let now = clock()
        let overdue = active.filter { !$0.value.expired && now - $0.value.started >= limit }
        for (id, entry) in overdue {
            entry.marker?.pointee = DocumentLimits.boardSlotCulprit
            active[id]?.expired = true
        }
        if !overdue.isEmpty { terminate() }
        if let started = active.values.filter({ !$0.expired }).map(\.started).min() {
            timer?.schedule(deadline: .now() + max(0.001, limit - (now - started)), leeway: .milliseconds(1))
        } else {
            timer?.schedule(deadline: .distantFuture)
        }
    }

    func guarded<T>(marker: UnsafeMutablePointer<UInt32>?, lane: Int32 = 0, _ body: () -> T) -> T {
        start()
        let id = UUID()
        lock.lock()
        active[id] = (clock(), marker, false)
        marker?.pointee = DocumentLimits.boardSlotBusy
        timer?.schedule(deadline: .now() + limit, leeway: .milliseconds(1))
        lock.unlock()
        let previous = marker.map { DocumentCrashMarker.enter($0, lane: lane) }
        defer {
            if let previous { DocumentCrashMarker.leave(previous, lane: lane) }
            lock.lock()
            if let entry = active[id], !entry.expired, clock() - entry.started >= limit {
                marker?.pointee = DocumentLimits.boardSlotCulprit
                terminate()
            }
            active.removeValue(forKey: id)
            if active.isEmpty { timer?.schedule(deadline: .distantFuture) }
            if marker?.pointee == DocumentLimits.boardSlotBusy { marker?.pointee = DocumentLimits.boardSlotIdle }
            lock.unlock()
        }
        return autoreleasepool(invoking: body)
    }
}

enum DocumentCrashMarker {
    static let fatalSignals: [Int32] = [SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP, SIGSYS]
    static let alternateStackSize = 128 * 1024

    static let stackKey: pthread_key_t = {
        var key = pthread_key_t()
        pthread_key_create(&key, { stack in
            var disabled = stack_t()
            disabled.ss_flags = SS_DISABLE
            sigaltstack(&disabled, nil)
            free(stack)
        })
        return key
    }()

    private(set) static var installed = false

    static func install() {
        _ = stackKey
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

    static func enter(_ address: UnsafeMutablePointer<UInt32>?, lane: Int32 = 0) -> UnsafeMutableRawPointer? {
        let previous = document_crash_set_lane_marker(lane, address).map { UnsafeMutableRawPointer($0) }
        if installed, address != nil { prepareThread() }
        return previous
    }

    static func prepareThread() {
        if pthread_getspecific(stackKey) == nil, let stack = malloc(alternateStackSize) {
            var alternate = stack_t(ss_sp: stack, ss_size: alternateStackSize, ss_flags: 0)
            if sigaltstack(&alternate, nil) == 0 {
                pthread_setspecific(stackKey, stack)
            } else {
                free(stack)
            }
        }
    }

    static func leave(_ previous: UnsafeMutableRawPointer?, lane: Int32 = 0) {
        _ = document_crash_set_lane_marker(lane, previous?.assumingMemoryBound(to: UInt32.self))
    }
}
