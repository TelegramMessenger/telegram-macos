import Foundation
import Darwin
import ImageDecodeTransport

final class ImageDecodeWatchdog {
    static let shared = ImageDecodeWatchdog(limit: ImageDecodeLimits.watchdog, terminate: { _exit(EXIT_FAILURE) })
    private let limit: TimeInterval
    private let terminate: () -> Void
    private let clock: () -> TimeInterval
    private let lock = NSLock()
    private var active: [UUID: (TimeInterval, UnsafeMutablePointer<UInt32>?)] = [:]
    private var timer: DispatchSourceTimer?

    init(limit: TimeInterval, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, terminate: @escaping () -> Void) {
        self.limit = limit
        self.clock = clock
        self.terminate = terminate
    }

    deinit { timer?.cancel() }

    func start() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in self?.check() }
        self.timer = timer
        timer.resume()
    }

    func check() {
        lock.lock()
        let overdue = active.values.filter { clock() - $0.0 > limit }
        overdue.forEach { $0.1?.pointee = 2 }
        lock.unlock()
        if !overdue.isEmpty { terminate() }
    }

    func guarded<T>(marker: UnsafeMutablePointer<UInt32>?, _ body: () -> T) -> T {
        let id = UUID()
        lock.lock()
        active[id] = (clock(), marker)
        marker?.pointee = 1
        lock.unlock()
        let previous = ImageDecodeCrashMarker.enter(marker)
        defer {
            ImageDecodeCrashMarker.leave(previous)
            lock.lock()
            active.removeValue(forKey: id)
            if marker?.pointee == 1 { marker?.pointee = 0 }
            lock.unlock()
        }
        return body()
    }
}

enum ImageDecodeCrashMarker {
    static let fatalSignals: [Int32] = [SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP, SIGSYS]
    static let alternateStackSize = 128 * 1024

    static let markerKey: pthread_key_t = {
        var key = pthread_key_t()
        pthread_key_create(&key, nil)
        return key
    }()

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
        _ = markerKey
        _ = stackKey
        _ = UInt32(2)
        installed = true
        let handler: @convention(c) (Int32) -> Void = { signal in
            ImageDecodeCrashMarker.markCurrentAsCulprit()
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
        if let address = pthread_getspecific(markerKey) {
            address.assumingMemoryBound(to: UInt32.self).pointee = UInt32(2)
        }
    }

    static func enter(_ address: UnsafeMutablePointer<UInt32>?) -> UnsafeMutableRawPointer? {
        let previous = pthread_getspecific(markerKey)
        pthread_setspecific(markerKey, address.map { UnsafeMutableRawPointer($0) })
        if installed, address != nil, pthread_getspecific(stackKey) == nil, let stack = malloc(alternateStackSize) {
            var alternate = stack_t(ss_sp: stack, ss_size: alternateStackSize, ss_flags: 0)
            if sigaltstack(&alternate, nil) == 0 {
                pthread_setspecific(stackKey, stack)
            } else {
                free(stack)
            }
        }
        return previous
    }

    static func leave(_ previous: UnsafeMutableRawPointer?) {
        pthread_setspecific(markerKey, previous)
    }
}

