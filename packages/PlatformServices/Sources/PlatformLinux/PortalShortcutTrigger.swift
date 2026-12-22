import PlatformServices

public enum PortalShortcutTrigger {
    public static func preferred(keyCodes: [UInt16], modifiers: PlatformModifierFlags) -> String? {
        let unsupported = PlatformModifierFlags(rawValue: 1 << 16).union(.function)
        guard keyCodes.count == 1, modifiers.isDisjoint(with: unsupported), let key = names[keyCodes[0]] else { return nil }
        guard functionKeys[keyCodes[0]] != nil || !modifiers.isDisjoint(with: [.control, .option, .command]) else { return nil }
        let known: [(PlatformModifierFlags, String)] = [(.control, "CTRL"), (.option, "ALT"), (.shift, "SHIFT"), (.command, "LOGO")]
        return (known.filter { modifiers.contains($0.0) }.map(\.1) + [key]).joined(separator: "+")
    }

    private static let functionKeys: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    private static let names = functionKeys.merging([
        0: "a", 11: "b", 8: "c", 2: "d", 14: "e", 3: "f", 5: "g", 4: "h", 34: "i", 38: "j", 40: "k", 37: "l", 46: "m",
        45: "n", 31: "o", 35: "p", 12: "q", 15: "r", 1: "s", 17: "t", 32: "u", 9: "v", 13: "w", 7: "x", 16: "y", 6: "z",
        29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
        50: "grave", 27: "minus", 24: "equal", 33: "bracketleft", 30: "bracketright", 41: "semicolon", 39: "apostrophe",
        43: "comma", 47: "period", 44: "slash", 42: "backslash", 49: "space", 36: "Return", 48: "Tab", 51: "BackSpace",
        117: "Delete", 53: "Escape", 115: "Home", 119: "End", 116: "Page_Up", 121: "Page_Down",
        123: "Left", 124: "Right", 125: "Down", 126: "Up",
        82: "KP_0", 83: "KP_1", 84: "KP_2", 85: "KP_3", 86: "KP_4", 87: "KP_5", 88: "KP_6", 89: "KP_7", 91: "KP_8", 92: "KP_9",
        65: "KP_Decimal", 67: "KP_Multiply", 69: "KP_Add", 75: "KP_Divide", 78: "KP_Subtract", 81: "KP_Equal", 76: "KP_Enter",
    ]) { function, _ in function }
}
