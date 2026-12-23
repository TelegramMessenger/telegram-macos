import Foundation
#if os(Windows)
import WinSDK
#endif

struct WindowsExecutionState: OptionSet {
    let rawValue: UInt32

    static let system = WindowsExecutionState(rawValue: 0x1)
    static let display = WindowsExecutionState(rawValue: 0x2)
    static let continuous = WindowsExecutionState(rawValue: 0x8000_0000)
}

private extension WindowsPowerRequestKind {
    var state: WindowsExecutionState { self == .system ? .system : .display }
}

final class WindowsThreadPowerRequest: WindowsPowerRequest {
    private let condition = NSCondition()
    private var held: WindowsExecutionState = .continuous
    private var pending: WindowsExecutionState?
    private var accepted = false
    private var closed = false

    init(apply: @escaping (WindowsExecutionState) -> Bool) {
        let thread = Thread { [self] in serve(apply) }
        thread.name = "display-awake"
        thread.start()
    }

    func set(_ kind: WindowsPowerRequestKind) -> Bool { change { $0.union(kind.state) } }
    func clear(_ kind: WindowsPowerRequestKind) { _ = change { $0.subtracting(kind.state) } }

    func close() {
        condition.lock()
        defer { condition.unlock() }
        closed = true
        condition.broadcast()
    }

    private func change(_ next: (WindowsExecutionState) -> WindowsExecutionState) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        while pending != nil { condition.wait() }
        guard !closed else { return false }
        let state = next(held)
        pending = state
        condition.broadcast()
        while pending != nil { condition.wait() }
        if accepted { held = state }
        return accepted
    }

    private func serve(_ apply: (WindowsExecutionState) -> Bool) {
        condition.lock()
        defer { condition.unlock() }
        while true {
            if let state = pending {
                accepted = apply(state)
                pending = nil
                condition.broadcast()
            } else if closed {
                return
            } else {
                condition.wait()
            }
        }
    }
}

public extension WindowsDisplayAwake {
    static var system: WindowsDisplayAwake? {
        #if os(Windows)
        return WindowsDisplayAwake { _ in WindowsThreadPowerRequest { SetThreadExecutionState($0.rawValue) != 0 } }
        #else
        return nil
        #endif
    }
}
