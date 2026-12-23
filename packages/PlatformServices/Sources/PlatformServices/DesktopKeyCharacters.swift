import Foundation

public struct DesktopKeyLayout {
    private let character: (UInt16) -> String?

    public init(characterForScanCode: @escaping (UInt16) -> String?) {
        character = characterForScanCode
    }

    func text(_ scanCode: UInt16) -> String? {
        guard let text = character(scanCode), text.count == 1,
              text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.union(.whitespacesAndNewlines).contains($0) }) else { return nil }
        return text
    }

    var isLatin: Bool {
        let letters = DesktopKeyCharacters.letterScanCodes
        return letters.filter { text($0)?.unicodeScalars.allSatisfy { ("a"..."z").contains($0) } == true }.count * 2 > letters.count
    }
}

public protocol DesktopKeyLayoutHost: DesktopInputHost {
    var keyLayouts: [DesktopKeyLayout] { get }
}

enum DesktopKeyCharacters {
    static let letterScanCodes = Array(16...25) + Array(30...38) + Array(44...50) as [UInt16]

    static func latin(_ keyCode: UInt16, layouts: [DesktopKeyLayout]) -> String? {
        if let character = keypad[keyCode] { return character }
        guard let key = keys[keyCode] else { return nil }
        guard let layout = layouts.first(where: \.isLatin) else { return key.character }
        return layout.text(key.scanCode)
    }

    private static let keypad: [UInt16: String] = [
        82: "0", 83: "1", 84: "2", 85: "3", 86: "4", 87: "5", 88: "6", 89: "7", 91: "8", 92: "9",
        65: ".", 67: "*", 69: "+", 75: "/", 78: "-", 81: "=",
    ]

    private static let keys: [UInt16: (scanCode: UInt16, character: String)] = [
        18: (2, "1"), 19: (3, "2"), 20: (4, "3"), 21: (5, "4"), 23: (6, "5"), 22: (7, "6"), 26: (8, "7"), 28: (9, "8"), 25: (10, "9"), 29: (11, "0"),
        27: (12, "-"), 24: (13, "="),
        12: (16, "q"), 13: (17, "w"), 14: (18, "e"), 15: (19, "r"), 17: (20, "t"), 16: (21, "y"), 32: (22, "u"), 34: (23, "i"), 31: (24, "o"), 35: (25, "p"),
        33: (26, "["), 30: (27, "]"),
        0: (30, "a"), 1: (31, "s"), 2: (32, "d"), 3: (33, "f"), 5: (34, "g"), 4: (35, "h"), 38: (36, "j"), 40: (37, "k"), 37: (38, "l"),
        41: (39, ";"), 39: (40, "'"), 50: (41, "`"), 42: (43, "\\"),
        6: (44, "z"), 7: (45, "x"), 8: (46, "c"), 9: (47, "v"), 11: (48, "b"), 45: (49, "n"), 46: (50, "m"),
        43: (51, ","), 47: (52, "."), 44: (53, "/"), 10: (86, "\\"),
    ]
}
