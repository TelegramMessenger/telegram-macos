public enum UserInputKind: UInt8, Hashable, Codable {
    case trackpad
    case momentum
    case wheel
    case keyboard
    case scroller
    case accessibility
    case selectionAutoscroll
}
