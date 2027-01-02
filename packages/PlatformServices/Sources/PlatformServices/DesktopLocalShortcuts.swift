import Foundation

extension DesktopInput {
    public func monitorLocalShortcuts(_ handler: @escaping (PlatformShortcutEvent, Int) -> Void) -> PlatformObservation? {
        let modifiers = DesktopHeldModifiers()
        return monitorLocal(mask: PlatformShortcutEvent.mask) { event in
            guard let input = event as? DesktopInputEvent else { return event }
            let window = input.hostWindow?.windowNumber ?? 0
            for shortcut in modifiers.shortcuts(for: input) { handler(shortcut, window) }
            return event
        }
    }
}

private final class DesktopHeldModifiers {
    private let lock = NSLock()
    private var held: [UInt16] = []

    func shortcuts(for event: DesktopInputEvent) -> [PlatformShortcutEvent] {
        lock.lock()
        defer { lock.unlock() }
        let changed = event.kind == .modifiersChanged ? event.keyPress : nil
        let missed = held.filter { $0 != changed && PlatformShortcutEvent.modifier(for: $0).map(event.modifiers.contains) == false }
        held.removeAll(where: missed.contains)
        var result = missed.map { PlatformShortcutEvent.modifierChanged(keyCode: $0, flags: event.modifiers.rawValue, isPressed: false) }
        if let code = changed, let flag = PlatformShortcutEvent.modifier(for: code) {
            let isPressed = event.modifiers.contains(flag) && !held.contains(code)
            if isPressed { held.append(code) } else { held.removeAll { $0 == code } }
            result.append(.modifierChanged(keyCode: code, flags: event.modifiers.rawValue, isPressed: isPressed))
        } else if let shortcut = event.keyOrMouseShortcut {
            result.append(shortcut)
        }
        return result
    }
}
