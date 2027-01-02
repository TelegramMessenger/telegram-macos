public enum PlatformShortcutEvent: Equatable, Sendable {
    public static let mask = PlatformEventKind.keyDown.mask | PlatformEventKind.keyUp.mask | PlatformEventKind.modifiersChanged.mask
        | PlatformEventKind.otherMouseDown.mask | PlatformEventKind.otherMouseUp.mask

    public static func modifier(for code: UInt16) -> PlatformModifierFlags? {
        switch code {
        case 56, 60: return .shift
        case 59, 62: return .control
        case 58, 61: return .option
        case 55, 54: return .command
        default: return nil
        }
    }

    case keyDown(UInt16, isRepeat: Bool)
    case keyUp(UInt16)
    case mouseDown(Int)
    case mouseUp(Int)
    case modifierChanged(keyCode: UInt16, flags: UInt, isPressed: Bool)
    case interrupted
}
