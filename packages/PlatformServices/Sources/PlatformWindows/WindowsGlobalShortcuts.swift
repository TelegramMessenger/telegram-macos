import Foundation
import PlatformServices

public enum WindowsHookEvent: Equatable, Sendable {
    case keyboard(virtualKey: UInt32, scanCode: UInt32, flags: UInt32)
    case mouse(message: UInt32, data: UInt32)
}

public protocol WindowsHookHost: AnyObject {
    func installHooks(_ receive: @escaping (WindowsHookEvent) -> Void) -> PlatformObservation?
    func scanCode(forVirtualKey virtualKey: UInt32) -> UInt32
    func isKeyDown(_ virtualKey: UInt32) -> Bool
}

public final class WindowsGlobalShortcuts: DesktopShortcutMonitor {
    public typealias Schedule = (_ delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation

    public static let checkInterval: TimeInterval = 0.25

    private enum Input: Hashable {
        case key(UInt16), modifier(UInt16, flag: UInt), button(Int)

        var flag: UInt {
            if case let .modifier(_, flag) = self { return flag }
            return 0
        }
    }

    private struct Press {
        let virtualKey: UInt32
        var isSettled = false
    }

    private let host: WindowsHookHost
    private let schedule: Schedule
    private let onMain: (@escaping () -> Void) -> Void
    private let installing = NSRecursiveLock()
    private var hooks: PlatformObservation?
    private let lock = NSLock()
    private var installation = 0
    private var session = 0
    private var lastID = 0
    private var subscribers: [Int: (PlatformShortcutEvent) -> Void] = [:]
    private var held: [Input: Press] = [:]
    private var check: PlatformObservation?
    private var isChecking = false

    public init(host: WindowsHookHost, schedule: @escaping Schedule = WindowsLocation.scheduleOnBackgroundQueue,
                onMain: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.host = host
        self.schedule = schedule
        self.onMain = onMain
    }

    deinit {
        hooks?.cancel()
        check?.cancel()
    }

    public func monitorShortcuts(_ handler: @escaping (PlatformShortcutEvent) -> Void) -> PlatformObservation? {
        installing.lock()
        defer { installing.unlock() }
        if hooks == nil { install() }
        guard hooks != nil else { return nil }
        let id: Int = lock.withLock {
            lastID += 1
            subscribers[lastID] = handler
            return lastID
        }
        return PlatformBlockObservation { [weak self] in self?.remove(id) }
    }

    private func install() {
        let current: Int = lock.withLock {
            installation += 1
            return installation
        }
        hooks = host.installHooks { [weak self] in self?.receive($0, from: current) }
    }

    private func remove(_ id: Int) {
        installing.lock()
        defer { installing.unlock() }
        let removed: (handler: ((PlatformShortcutEvent) -> Void)?, isLast: Bool, check: PlatformObservation?) = lock.withLock {
            let handler = subscribers.removeValue(forKey: id)
            guard handler != nil, subscribers.isEmpty else { return (handler, false, nil) }
            defer { check = nil }
            installation += 1
            session += 1
            held = [:]
            isChecking = false
            return (handler, true, check)
        }
        guard removed.isLast else { return }
        removed.check?.cancel()
        hooks?.cancel()
        hooks = nil
    }

    private func receive(_ event: WindowsHookEvent, from source: Int) {
        guard let (input, virtualKey, isDown) = translate(event) else { return }
        let next: (event: PlatformShortcutEvent?, starts: Bool, session: Int) = lock.withLock {
            guard source == installation, !subscribers.isEmpty else { return (nil, false, session) }
            let wasHeld = held[input] != nil
            if isDown {
                if !wasHeld { held[input] = Press(virtualKey: virtualKey) }
            } else {
                held[input] = nil
            }
            defer { isChecking = isChecking || !held.isEmpty }
            return (change(input, isDown: isDown, wasHeld: wasHeld), !isChecking && !held.isEmpty, session)
        }
        if let event = next.event { send(event) }
        if next.starts { scheduleCheck(next.session) }
    }

    private func change(_ input: Input, isDown: Bool, wasHeld: Bool) -> PlatformShortcutEvent? {
        switch input {
        case let .key(code):
            if isDown { return .keyDown(code, isRepeat: wasHeld) }
            return wasHeld ? .keyUp(code) : nil
        case let .modifier(code, _):
            guard isDown != wasHeld else { return nil }
            return .modifierChanged(keyCode: code, flags: held.keys.reduce(0) { $0 | $1.flag }, isPressed: isDown)
        case let .button(number):
            guard isDown != wasHeld else { return nil }
            return isDown ? .mouseDown(number) : .mouseUp(number)
        }
    }

    private func translate(_ event: WindowsHookEvent) -> (Input, UInt32, Bool)? {
        switch event {
        case let .keyboard(virtualKey, scanCode, flags):
            let isAltGrControl = scanCode == 0x21D, isText = virtualKey == 0xE7
            guard !isAltGrControl, !isText else { return nil }
            let isDown = flags & 0x80 == 0
            if let modifier = WindowsShortcutKeys.modifier(virtualKey) {
                return (.modifier(modifier.keyCode, flag: modifier.flag), virtualKey, isDown)
            }
            let known = scanCode == 0 ? host.scanCode(forVirtualKey: virtualKey) : scanCode
            let isExtended = scanCode == 0 ? known & 0xFF00 == 0xE000 : flags & 0x01 != 0
            return WindowsShortcutKeys.keyCode(scanCode: known & 0xFF, isExtended: isExtended).map { (Input.key($0), virtualKey, isDown) }
        case let .mouse(message, data):
            switch (message, data >> 16) {
            case (0x207, _), (0x208, _): return (.button(2), 0x04, message == 0x207)
            case (0x20B, 1), (0x20C, 1): return (.button(3), 0x05, message == 0x20B)
            case (0x20B, 2), (0x20C, 2): return (.button(4), 0x06, message == 0x20B)
            default: return nil
            }
        }
    }

    private func send(_ event: PlatformShortcutEvent) {
        let ids = lock.withLock { subscribers.keys.sorted() }
        onMain { [weak self] in
            for id in ids { self?.handler(id)?(event) }
        }
    }

    private func handler(_ id: Int) -> ((PlatformShortcutEvent) -> Void)? { lock.withLock { subscribers[id] } }

    private func scheduleCheck(_ current: Int) {
        let next = schedule(Self.checkInterval) { [weak self] in self?.checkHeldKeys(current) }
        let unused: PlatformObservation? = lock.withLock {
            guard session == current else { return next }
            defer { check = next }
            return check
        }
        unused?.cancel()
    }

    private func checkHeldKeys(_ current: Int) {
        let settled = lock.withLock { session == current ? held.filter { $0.value.isSettled } : [:] }
        let lost = settled.filter { !host.isKeyDown($0.value.virtualKey) }.keys
        let result: (isLost: Bool, continues: Bool) = lock.withLock {
            guard session == current else { return (false, false) }
            let missed = lost.filter { held[$0]?.isSettled == true }
            missed.forEach { held[$0] = nil }
            Array(held.keys).forEach { held[$0]?.isSettled = true }
            isChecking = !held.isEmpty
            return (!missed.isEmpty, isChecking)
        }
        if result.isLost {
            send(.interrupted)
            reinstall(current)
        }
        if result.continues { scheduleCheck(current) }
    }

    private func reinstall(_ current: Int) {
        installing.lock()
        defer { installing.unlock() }
        guard let previous = hooks, lock.withLock({ session == current }) else { return }
        previous.cancel()
        install()
    }
}
