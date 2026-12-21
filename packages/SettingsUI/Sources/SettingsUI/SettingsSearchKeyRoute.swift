import Strings

enum SettingsSearchKeyRoute {
    case dismiss, editor, rejected

    static let keys: [KeyboardKey] = [.Escape, .LeftArrow, .RightArrow]

    init(_ key: KeyboardKey, isFocused: Bool) {
        guard isFocused, Self.keys.contains(key) else { self = .rejected; return }
        self = key == .Escape ? .dismiss : .editor
    }
}
