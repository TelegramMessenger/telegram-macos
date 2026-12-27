import Strings

enum SettingsSearchKeyRoute {
    case dismiss, submit, editor, rejected

    static let keys: [KeyboardKey] = [.Escape, .Return, .LeftArrow, .RightArrow]

    init(_ key: KeyboardKey, isFocused: Bool) {
        guard isFocused, Self.keys.contains(key) else { self = .rejected; return }
        self = key == .Escape ? .dismiss : key == .Return ? .submit : .editor
    }
}
