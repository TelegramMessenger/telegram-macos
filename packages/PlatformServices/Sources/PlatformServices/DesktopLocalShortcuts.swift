import Foundation

extension DesktopInput {
    public func monitorLocalShortcuts(_ handler: @escaping (PlatformShortcutEvent, Int) -> Void) -> PlatformObservation? {
        let kinds: [PlatformEventKind] = [.keyDown, .keyUp, .modifiersChanged, .otherMouseDown, .otherMouseUp]
        let modifiers = DesktopHeldModifiers()
        return monitorLocal(mask: kinds.reduce(0) { $0 | DesktopInputEvent.mask(for: $1) }) { event in
            guard let input = event as? DesktopInputEvent else { return event }
            let window = input.hostWindow?.windowNumber ?? 0
            for shortcut in modifiers.releases(before: input) + [input.shortcut(modifiers)].compactMap({ $0 }) { handler(shortcut, window) }
            return event
        }
    }
}

private extension DesktopInputEvent {
    func shortcut(_ held: DesktopHeldModifiers) -> PlatformShortcutEvent? {
        switch kind {
        case .keyDown: return keyPress.map { .keyDown($0, isRepeat: isARepeat) }
        case .keyUp: return keyPress.map { .keyUp($0) }
        case .modifiersChanged: return keyPress.flatMap { held.change($0, modifiers) }
        case .otherMouseDown: return buttonNumber > 1 ? .mouseDown(buttonNumber) : nil
        case .otherMouseUp: return buttonNumber > 1 ? .mouseUp(buttonNumber) : nil
        default: return nil
        }
    }
}

private final class DesktopHeldModifiers {
    private static let flags: [UInt16: PlatformModifierFlags] = [
        56: .shift, 60: .shift, 59: .control, 62: .control, 58: .option, 61: .option, 55: .command, 54: .command,
    ]

    private let lock = NSLock()
    private var held: [UInt16] = []

    func releases(before event: DesktopInputEvent) -> [PlatformShortcutEvent] {
        lock.lock()
        defer { lock.unlock() }
        let changed = event.kind == .modifiersChanged ? event.keyPress : nil
        let missed = held.filter { $0 != changed && !isDown($0, event.modifiers) }
        held.removeAll(where: missed.contains)
        return missed.map { .modifierChanged(keyCode: $0, flags: event.modifiers.rawValue, isPressed: false) }
    }

    func change(_ code: UInt16, _ modifiers: PlatformModifierFlags) -> PlatformShortcutEvent? {
        guard Self.flags[code] != nil else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let isPressed = isDown(code, modifiers) && !held.contains(code)
        if isPressed { held.append(code) } else { held.removeAll { $0 == code } }
        return .modifierChanged(keyCode: code, flags: modifiers.rawValue, isPressed: isPressed)
    }

    private func isDown(_ code: UInt16, _ modifiers: PlatformModifierFlags) -> Bool {
        Self.flags[code].map(modifiers.contains) ?? false
    }
}
