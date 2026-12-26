import CCallEngine
import Foundation

final class CallWakes {
    static let shared = CallWakes()

    private let lock = NSLock()
    private var handlers: [CallEngineID: () -> Void] = [:]
    private var log: ((String) -> Void)?

    private init() {
        call_engine_set_wake { CallWakes.shared.wake($0) }
    }

    func set(_ handler: (() -> Void)?, for id: CallEngineID) {
        lock.lock()
        let previous = handlers[id]
        handlers[id] = handler
        lock.unlock()
        withExtendedLifetime(previous) {}
    }

    func start(_ handler: @escaping () -> Void, for id: CallEngineID) {
        set(handler, for: id)
        handler()
    }

    func setLog(_ handler: @escaping (String) -> Void) {
        lock.lock()
        log = handler
        lock.unlock()
        call_engine_set_log { CallWakes.shared.write(String(cString: $0)) }
    }

    private func wake(_ id: CallEngineID) {
        lock.lock()
        let handler = handlers[id]
        lock.unlock()
        handler?() ?? CallDecoders.shared.read(id)
    }

    private func write(_ line: String) {
        lock.lock()
        let log = self.log
        lock.unlock()
        log?(line)
    }
}
