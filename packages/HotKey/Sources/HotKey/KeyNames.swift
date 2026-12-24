public enum KeyNames {
    public static func text(keyCode: UInt16, modifiers: UInt = 0, character: (UInt16) -> String?) -> String {
        let held = modifierGlyphs.filter { modifiers & $0.flag != 0 }.map { $0.glyph }.joined()
        guard !leftModifierKeys.contains(keyCode) else { return held }
        return held + (glyphs[keyCode] ?? character(keyCode) ?? "")
    }

    private static let modifierGlyphs: [(flag: UInt, glyph: String)] = [(1 << 18, "⌃"), (1 << 19, "⌥"), (1 << 17, "⇧"), (1 << 20, "⌘")]
    private static let leftModifierKeys: Set<UInt16> = [55, 56, 58, 59]
    private static let glyphs: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "⎵", 51: "⌫", 53: "⎋", 117: "⌦",
        57: "⇪", 60: "⇧", 61: "⌥", 62: "⌃", 63: "fn",
        72: "🔊", 73: "🔈", 74: "🔇",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟", 123: "←", 124: "→", 125: "↓", 126: "↑",
    ]
}
