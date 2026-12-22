import AppKit
import Carbon.HIToolbox
import PlatformServices

private let shortcutMask: NSEvent.EventTypeMask = [.keyUp, .keyDown, .flagsChanged, .otherMouseUp, .otherMouseDown]

extension MacApplication {
    func monitorGlobalShortcuts(_ handler: @escaping (PlatformShortcutEvent) -> Void) -> PlatformObservation? {
        GlobalKeyboardEventTap.shared.subscribe(handler)
    }

    func monitorLocalShortcuts(_ handler: @escaping (PlatformShortcutEvent, Int) -> Void) -> PlatformObservation? {
        monitorLocal(matching: shortcutMask) { event in
            if let input = event.shortcutEvent { handler(input, event.windowNumber) }
            return event
        }
    }
}

extension NSEvent {
    private var isModifierPressed: Bool {
        switch Int(keyCode) {
        case kVK_Shift, kVK_RightShift: return modifierFlags.contains(.shift)
        case kVK_Control, kVK_RightControl: return modifierFlags.contains(.control)
        case kVK_Option, kVK_RightOption: return modifierFlags.contains(.option)
        case kVK_Command, kVK_RightCommand: return modifierFlags.contains(.command)
        case kVK_CapsLock: return modifierFlags.contains(.capsLock)
        case kVK_Function: return modifierFlags.contains(.function)
        default: return true
        }
    }

    var shortcutEvent: PlatformShortcutEvent? {
        switch type {
        case .keyDown: return .keyDown(keyCode, isRepeat: isARepeat)
        case .keyUp: return .keyUp(keyCode)
        case .otherMouseDown: return .mouseDown(buttonNumber)
        case .otherMouseUp: return .mouseUp(buttonNumber)
        case .flagsChanged: return .modifierChanged(keyCode: keyCode, flags: modifierFlags.rawValue, isPressed: isModifierPressed)
        default: return nil
        }
    }
}

final class GlobalKeyboardEventTap {
    static let shared = GlobalKeyboardEventTap()

    private let lock = NSLock()
    private var subscribers: [(id: UUID, process: (PlatformShortcutEvent) -> Void)] = []
    private var tap: (port: CFMachPort, source: CFRunLoopSource)?

    private init() {}

    var subscriberCount: Int { lock.withLock { subscribers.count } }

    func subscribe(_ process: @escaping (PlatformShortcutEvent) -> Void) -> PlatformObservation? {
        lock.lock()
        defer { lock.unlock() }
        if tap == nil {
            guard let port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .listenOnly,
                                               eventsOfInterest: CGEventMask(shortcutMask.rawValue), callback: { _, type, event, _ in
                GlobalKeyboardEventTap.shared.handle(type: type, event: event)
                return nil
            }, userInfo: nil) else { return nil }
            guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
                CFMachPortInvalidate(port)
                return nil
            }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            tap = (port, source)
        }
        let id = UUID()
        subscribers.append((id, process))
        return PlatformBlockObservation { [weak self] in self?.unsubscribe(id) }
    }

    private func unsubscribe(_ id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        subscribers.removeAll { $0.id == id }
        guard subscribers.isEmpty, let tap else { return }
        CGEvent.tapEnable(tap: tap.port, enable: false)
        CFRunLoopSourceInvalidate(tap.source)
        CFMachPortInvalidate(tap.port)
        self.tap = nil
    }

    func handle(type: CGEventType, event: CGEvent) {
        let (port, listeners) = lock.withLock { (tap?.port, subscribers) }
        guard let port else { return }
        let input: PlatformShortcutEvent
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            CGEvent.tapEnable(tap: port, enable: true)
            input = .interrupted
        default:
            guard let shortcut = NSEvent(cgEvent: event)?.shortcutEvent else { return }
            input = shortcut
        }
        for listener in listeners { listener.process(input) }
    }
}
