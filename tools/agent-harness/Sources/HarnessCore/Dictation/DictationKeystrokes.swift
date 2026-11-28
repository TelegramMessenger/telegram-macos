import Carbon.HIToolbox
import CoreGraphics
import Foundation

public struct DictationKeySpec: Equatable, Sendable {
    public var code: UInt16
    public var down: Bool
    public var flags: UInt64

    public init(code: UInt16, down: Bool, flags: UInt64) {
        self.code = code
        self.down = down
        self.flags = flags
    }
}

public enum DictationStroke: Equatable, Sendable {
    case text([UInt16])
    case lineBreak
}

public enum DictationKeystrokes {
    public static let commandKeyCode: UInt16 = 0x37
    public static let shiftKeyCode: UInt16 = 0x38
    public static let returnKeyCode: UInt16 = 0x24
    public static let defaultVKeyCode: UInt16 = UInt16(kVK_ANSI_V)
    public static let maxUnicodeUnits = 20
    public static let pasteModifiers: UInt64 = ShortcutFlags.command | ShortcutFlags.control | ShortcutFlags.option | ShortcutFlags.shift

    public static func shortcutSpecs(keyCode: UInt16, modifiers: [(flag: UInt64, key: UInt16)], count: Int = 1) -> [DictationKeySpec] {
        let all = modifiers.reduce(UInt64(0)) { $0 | $1.flag }
        var specs: [DictationKeySpec] = []
        var active: UInt64 = 0
        for modifier in modifiers {
            active |= modifier.flag
            specs.append(DictationKeySpec(code: modifier.key, down: true, flags: active))
        }
        for _ in 0 ..< max(count, 0) {
            specs.append(DictationKeySpec(code: keyCode, down: true, flags: all))
            specs.append(DictationKeySpec(code: keyCode, down: false, flags: all))
        }
        var remaining = all
        for modifier in modifiers.reversed() {
            remaining &= ~modifier.flag
            specs.append(DictationKeySpec(code: modifier.key, down: false, flags: remaining))
        }
        return specs
    }

    public static func pasteSpecs(vKeyCode: UInt16) -> [DictationKeySpec] {
        shortcutSpecs(keyCode: vKeyCode, modifiers: [(ShortcutFlags.command, commandKeyCode)])
    }

    public static var lineBreakSpecs: [DictationKeySpec] {
        shortcutSpecs(keyCode: returnKeyCode, modifiers: [(ShortcutFlags.shift, shiftKeyCode)])
    }

    public static func strokes(_ text: String) -> [DictationStroke] {
        var strokes: [DictationStroke] = []
        var units: [UInt16] = []
        var previousWasReturn = false
        for scalar in text.unicodeScalars {
            if scalar == "\n" && previousWasReturn {
                previousWasReturn = false
                continue
            }
            previousWasReturn = scalar == "\r"
            if scalar == "\r" || scalar == "\n" {
                if !units.isEmpty {
                    strokes.append(.text(units))
                    units = []
                }
                strokes.append(.lineBreak)
                continue
            }
            let encoded = Array(String(scalar).utf16)
            if units.count + encoded.count > maxUnicodeUnits {
                strokes.append(.text(units))
                units = []
            }
            units.append(contentsOf: encoded)
        }
        if !units.isEmpty {
            strokes.append(.text(units))
        }
        return strokes
    }

    public static func event(_ spec: DictationKeySpec) -> CGEvent? {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(spec.code), keyDown: spec.down) else {
            return nil
        }
        event.flags = CGEventFlags(rawValue: spec.flags)
        event.setIntegerValueField(.eventSourceUserData, value: DictationEventTap.marker)
        return event
    }

    public static func pasteEvents(vKeyCode: UInt16) -> [CGEvent]? {
        events(pasteSpecs(vKeyCode: vKeyCode))
    }

    public static func typingEvents(_ text: String) -> [CGEvent]? {
        var events: [CGEvent] = []
        for stroke in strokes(text) {
            switch stroke {
            case .text(let units):
                for down in [true, false] {
                    guard let event = event(DictationKeySpec(code: 0, down: down, flags: 0)) else {
                        return nil
                    }
                    units.withUnsafeBufferPointer { buffer in
                        event.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
                    }
                    events.append(event)
                }
            case .lineBreak:
                guard let breaks = Self.events(lineBreakSpecs) else {
                    return nil
                }
                events.append(contentsOf: breaks)
            }
        }
        return events
    }

    static func events(_ specs: [DictationKeySpec]) -> [CGEvent]? {
        let events = specs.compactMap(event)
        return events.count == specs.count ? events : nil
    }

    public static func modifiersHeld(_ flags: UInt64) -> Bool {
        flags & pasteModifiers != 0
    }
}

public struct DictationKeyLayout: Equatable, Sendable {
    public static let commandModifierState = UInt32(cmdKey >> 8)

    public var plain: [Character: UInt16]
    public var command: [Character: UInt16]

    public init(plain: [Character: UInt16] = [:], command: [Character: UInt16] = [:]) {
        self.plain = plain
        self.command = command
    }

    public func keyCode(for character: Character, command useCommand: Bool) -> UInt16? {
        let key = Self.asciiLowercased(character)
        if useCommand, let code = command[key] {
            return code
        }
        return plain[key]
    }

    public var commandV: UInt16 {
        keyCode(for: "v", command: true) ?? DictationKeystrokes.defaultVKeyCode
    }

    public static func collect(_ entries: [(Character, UInt16)]) -> [Character: UInt16] {
        var codes: [Character: UInt16] = [:]
        for (character, code) in entries where codes[character] == nil {
            codes[character] = code
        }
        return codes
    }

    public static func fillMissingASCIILetters(_ codes: inout [Character: UInt16], from fallback: [Character: UInt16]) {
        for (character, code) in fallback where character.isASCII && character.isLetter && codes[character] == nil {
            codes[character] = code
        }
    }

    public static func codes(modifierState: UInt32, translate: (UInt16, UInt32) -> String?) -> [Character: UInt16] {
        collect((0 ..< 128).compactMap { (code: UInt16) -> (Character, UInt16)? in
            guard let first = translate(code, modifierState)?.first else {
                return nil
            }
            return (asciiLowercased(first), code)
        })
    }

    public static func build(translate: (UInt16, UInt32) -> String?, asciiCapable: () -> [Character: UInt16]?) -> DictationKeyLayout {
        var plain = codes(modifierState: 0, translate: translate)
        let command = codes(modifierState: commandModifierState, translate: translate)
        let latin = "abcdefghijklmnopqrstuvwxyz"
        if latin.contains(where: { plain[$0] == nil }), let fallback = asciiCapable() {
            fillMissingASCIILetters(&plain, from: fallback)
        }
        return DictationKeyLayout(plain: plain, command: command)
    }

    public static func build(layoutData: Data, asciiCapableData: Data?, keyboardType: UInt32) -> DictationKeyLayout {
        build(
            translate: { translate(layoutData: layoutData, keyCode: $0, modifierState: $1, keyboardType: keyboardType) },
            asciiCapable: {
                asciiCapableData.map { data in
                    codes(modifierState: 0) { translate(layoutData: data, keyCode: $0, modifierState: $1, keyboardType: keyboardType) }
                }
            }
        )
    }

    public static func translate(layoutData: Data, keyCode: UInt16, modifierState: UInt32, keyboardType: UInt32) -> String? {
        layoutData.withUnsafeBytes { bytes -> String? in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else {
                return nil
            }
            var deadKeys: UInt32 = 0
            var length = 0
            var output = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDisplay), modifierState, keyboardType, 0, &deadKeys, output.count, &length, &output)
            guard status == noErr, length > 0 else {
                return nil
            }
            return String(utf16CodeUnits: output, count: length)
        }
    }

    static func asciiLowercased(_ character: Character) -> Character {
        character.isASCII ? Character(character.lowercased()) : character
    }
}
