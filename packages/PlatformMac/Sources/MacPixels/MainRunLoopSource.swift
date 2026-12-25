import BoundedMemory
import Foundation

public final class MainRunLoopSource {
    private final class PendingTurn {
        let lock = NSLock()
        var action: (() -> Void)?

        func perform() {
            lock.lock()
            let action = self.action
            self.action = nil
            lock.unlock()
            action?()
        }
    }

    private static let turns = CallbackContexts<PendingTurn>()

    private let pending = PendingTurn()
    private let token: UInt
    private let source: CFRunLoopSource

    public init() {
        token = Self.turns.register(pending)
        var context = CFRunLoopSourceContext(version: 0, info: BMContextFromToken(token), retain: nil, release: nil, copyDescription: nil, equal: nil, hash: nil, schedule: nil, cancel: nil, perform: { info in
            MainRunLoopSource.turns.value(BMContextToken(info))?.perform()
        })
        source = CFRunLoopSourceCreate(nil, 0, &context)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    public func schedule(_ action: @escaping () -> Void) {
        pending.lock.lock()
        pending.action = action
        pending.lock.unlock()
        CFRunLoopSourceSignal(source)
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    deinit {
        CFRunLoopSourceInvalidate(source)
        Self.turns.remove(token)
    }
}
