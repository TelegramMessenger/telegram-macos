public enum PlatformShortcutEvent: Equatable, Sendable {
    case keyDown(UInt16, isRepeat: Bool)
    case keyUp(UInt16)
    case mouseDown(Int)
    case mouseUp(Int)
    case modifierChanged(keyCode: UInt16, flags: UInt, isPressed: Bool)
    case interrupted
}
