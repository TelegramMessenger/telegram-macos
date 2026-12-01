import Foundation

public enum ModifierSide: String, Codable, CaseIterable, Sendable {
    case left
    case right
    case either
    case both
}

public enum ShortcutFlags {
    public static let shift: UInt64 = 1 << 17
    public static let control: UInt64 = 1 << 18
    public static let option: UInt64 = 1 << 19
    public static let command: UInt64 = 1 << 20
    public static let function: UInt64 = 1 << 23
    public static let modifiers: UInt64 = shift | control | option | command | function
    public static let leftControl: UInt64 = 0x1
    public static let leftShift: UInt64 = 0x2
    public static let rightShift: UInt64 = 0x4
    public static let leftCommand: UInt64 = 0x8
    public static let rightCommand: UInt64 = 0x10
    public static let leftOption: UInt64 = 0x20
    public static let rightOption: UInt64 = 0x40
    public static let rightControl: UInt64 = 0x2000
    public static let sides: [UInt64] = [leftControl, rightControl, leftOption, rightOption, leftShift, rightShift, leftCommand, rightCommand]
}

public struct ShortcutModifiers: Equatable, Hashable, Sendable {
    public var control: ModifierSide?
    public var option: ModifierSide?
    public var shift: ModifierSide?
    public var command: ModifierSide?
    public var fn: Bool

    public init(control: ModifierSide? = nil, option: ModifierSide? = nil, shift: ModifierSide? = nil, command: ModifierSide? = nil, fn: Bool = false) {
        self.control = control
        self.option = option
        self.shift = shift
        self.command = command
        self.fn = fn
    }

    public init(flags: UInt64) {
        control = Self.side(flags, ShortcutFlags.control, ShortcutFlags.leftControl, ShortcutFlags.rightControl)
        option = Self.side(flags, ShortcutFlags.option, ShortcutFlags.leftOption, ShortcutFlags.rightOption)
        shift = Self.side(flags, ShortcutFlags.shift, ShortcutFlags.leftShift, ShortcutFlags.rightShift)
        command = Self.side(flags, ShortcutFlags.command, ShortcutFlags.leftCommand, ShortcutFlags.rightCommand)
        fn = flags & ShortcutFlags.function != 0
    }

    static func side(_ flags: UInt64, _ general: UInt64, _ left: UInt64, _ right: UInt64) -> ModifierSide? {
        switch (flags & left != 0, flags & right != 0) {
        case (true, false):
            return .left
        case (false, true):
            return .right
        case (true, true):
            return .both
        case (false, false):
            return flags & general != 0 ? .either : nil
        }
    }

    var sided: [ModifierSide?] {
        [control, option, shift, command]
    }

    public var isEmpty: Bool {
        sided.allSatisfy { $0 == nil } && !fn
    }

    public var count: Int {
        sided.reduce(fn ? 1 : 0) { total, side in
            switch side {
            case nil:
                return total
            case .both:
                return total + 2
            default:
                return total + 1
            }
        }
    }

    public var mask: UInt64 {
        var mask: UInt64 = 0
        if control != nil { mask |= ShortcutFlags.control }
        if option != nil { mask |= ShortcutFlags.option }
        if shift != nil { mask |= ShortcutFlags.shift }
        if command != nil { mask |= ShortcutFlags.command }
        if fn { mask |= ShortcutFlags.function }
        return mask
    }

    public var recordedSides: ShortcutModifiers {
        if count == 1 {
            return self
        }
        let keepBoth: (ModifierSide?) -> ModifierSide? = { side in
            switch side {
            case nil:
                return nil
            case .both:
                return .both
            default:
                return .either
            }
        }
        return ShortcutModifiers(control: keepBoth(control), option: keepBoth(option), shift: keepBoth(shift), command: keepBoth(command), fn: fn)
    }

    public var withoutSideConstraints: ShortcutModifiers {
        let either: (ModifierSide?) -> ModifierSide? = { $0 == nil ? nil : .either }
        return ShortcutModifiers(control: either(control), option: either(option), shift: either(shift), command: either(command), fn: fn)
    }

    public func contains(_ required: ShortcutModifiers) -> Bool {
        Self.covers(control, required.control)
            && Self.covers(option, required.option)
            && Self.covers(shift, required.shift)
            && Self.covers(command, required.command)
            && (!required.fn || fn)
    }

    public func holdsExactly(_ required: ShortcutModifiers) -> Bool {
        Self.exact(control, required.control)
            && Self.exact(option, required.option)
            && Self.exact(shift, required.shift)
            && Self.exact(command, required.command)
            && fn == required.fn
    }

    public func overlaps(_ other: ShortcutModifiers) -> Bool {
        Self.overlap(control, other.control)
            && Self.overlap(option, other.option)
            && Self.overlap(shift, other.shift)
            && Self.overlap(command, other.command)
            && fn == other.fn
    }

    static func covers(_ held: ModifierSide?, _ required: ModifierSide?) -> Bool {
        switch (held, required) {
        case (_, nil):
            return true
        case (nil, _):
            return false
        case (_, .either):
            return true
        case (.both, .left), (.both, .right):
            return true
        default:
            return held == required
        }
    }

    static func exact(_ held: ModifierSide?, _ required: ModifierSide?) -> Bool {
        switch (held, required) {
        case (nil, nil):
            return true
        case (.some, .either):
            return true
        case (.some(let held), .some(let required)):
            return held == required
        default:
            return false
        }
    }

    static func overlap(_ left: ModifierSide?, _ right: ModifierSide?) -> Bool {
        switch (left, right) {
        case (nil, nil):
            return true
        case (.either, .some), (.some, .either):
            return true
        case (.some(let left), .some(let right)):
            return left == right
        default:
            return false
        }
    }

    public var keycaps: [String] {
        var caps: [String] = fn ? ["fn"] : []
        for (side, symbol) in [(control, "⌃"), (option, "⌥"), (shift, "⇧"), (command, "⌘")] {
            switch side {
            case nil:
                break
            case .left:
                caps.append("L" + symbol)
            case .right:
                caps.append("R" + symbol)
            case .either:
                caps.append(symbol)
            case .both:
                caps.append("L" + symbol)
                caps.append("R" + symbol)
            }
        }
        return caps
    }
}

public struct ShortcutBinding: Equatable, Hashable, Sendable {
    public var modifiers: ShortcutModifiers
    public var keyCode: UInt16?
    public var keyLabel: String

    public init(modifiers: ShortcutModifiers = ShortcutModifiers(), keyCode: UInt16? = nil, keyLabel: String = "") {
        self.modifiers = modifiers
        self.keyCode = keyCode
        self.keyLabel = keyLabel
    }

    public static let option = ShortcutBinding(modifiers: ShortcutModifiers(option: .either))
    public static let cancelDefault = ShortcutBinding(keyCode: ShortcutKeys.escape, keyLabel: "Esc")

    public var isEmpty: Bool {
        modifiers.isEmpty && keyCode == nil
    }

    public var display: String {
        (modifiers.keycaps + (keyCode == nil ? [] : [keyLabel])).joined()
    }

    public func exactModifiers(_ flags: UInt64) -> Bool {
        ShortcutModifiers(flags: withoutImpliedFunction(flags)).holdsExactly(modifiers)
    }

    public func requiredModifiersDown(_ flags: UInt64) -> Bool {
        ShortcutModifiers(flags: flags).contains(modifiers)
    }

    public func matchesKeyPress(code: UInt16, flags: UInt64) -> Bool {
        keyCode == code && exactModifiers(flags)
    }

    func withoutImpliedFunction(_ flags: UInt64) -> UInt64 {
        guard !modifiers.fn, let keyCode, ShortcutKeys.reportsFunctionFlag(keyCode) else {
            return flags
        }
        return flags & ~ShortcutFlags.function
    }

    public var bothSidesMasks: [(left: UInt64, right: UInt64)] {
        [
            (modifiers.control, ShortcutFlags.leftControl, ShortcutFlags.rightControl),
            (modifiers.option, ShortcutFlags.leftOption, ShortcutFlags.rightOption),
            (modifiers.shift, ShortcutFlags.leftShift, ShortcutFlags.rightShift),
            (modifiers.command, ShortcutFlags.leftCommand, ShortcutFlags.rightCommand)
        ]
        .filter { $0.0 == .both }
        .map { (left: $0.1, right: $0.2) }
    }

    public func overlaps(_ other: ShortcutBinding) -> Bool {
        keyCode == other.keyCode && modifiers.overlaps(other.modifiers)
    }

    public var standaloneSide: ModifierSide? {
        guard keyCode == nil, !modifiers.fn, modifiers.count == 1 else {
            return nil
        }
        return modifiers.sided.compactMap { $0 }.first
    }

    public mutating func setStandaloneSide(_ side: ModifierSide) {
        guard standaloneSide != nil, side != .both else {
            return
        }
        if modifiers.control != nil { modifiers.control = side }
        if modifiers.option != nil { modifiers.option = side }
        if modifiers.shift != nil { modifiers.shift = side }
        if modifiers.command != nil { modifiers.command = side }
    }
}

extension ShortcutBinding: Codable {
    enum CodingKeys: String, CodingKey {
        case control
        case option
        case shift
        case command
        case fn
        case keyCode
        case keyLabel
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func side(_ key: CodingKeys) -> ModifierSide? {
            if let flag = try? container.decodeIfPresent(Bool.self, forKey: key) {
                return flag ? .either : nil
            }
            guard let raw = try? container.decodeIfPresent(String.self, forKey: key) else {
                return nil
            }
            return ModifierSide(rawValue: raw) ?? .either
        }
        modifiers = ShortcutModifiers(
            control: side(.control),
            option: side(.option),
            shift: side(.shift),
            command: side(.command),
            fn: ((try? container.decodeIfPresent(Bool.self, forKey: .fn)) ?? nil) ?? false
        )
        keyCode = (try? container.decodeIfPresent(UInt16.self, forKey: .keyCode)) ?? nil
        keyLabel = ((try? container.decodeIfPresent(String.self, forKey: .keyLabel)) ?? nil) ?? ""
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(modifiers.control, forKey: .control)
        try container.encode(modifiers.option, forKey: .option)
        try container.encode(modifiers.shift, forKey: .shift)
        try container.encode(modifiers.command, forKey: .command)
        try container.encode(modifiers.fn, forKey: .fn)
        try container.encode(keyCode, forKey: .keyCode)
        try container.encode(keyLabel, forKey: .keyLabel)
    }
}

public enum ShortcutKeys {
    public static let escape: UInt16 = 53
    public static let space: UInt16 = 49
    public static let tab: UInt16 = 48
    public static let q: UInt16 = 12
    public static let functionKeys: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
    static let navigationKeys: [UInt16] = [123, 124, 125, 126, 115, 119, 116, 121, 117, 114]
    static let reportingFunctionFlag = Set(functionKeys + navigationKeys)

    static let labels: [UInt16: String] = {
        var labels: [UInt16: String] = [
            49: "Space", 36: "Return", 76: "Enter", 48: "Tab", 51: "Delete", 53: "Esc",
            117: "Fwd Delete", 114: "Help", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
            123: "←", 124: "→", 125: "↓", 126: "↑"
        ]
        for (index, code) in functionKeys.enumerated() {
            labels[code] = "F\(index + 1)"
        }
        return labels
    }()

    public static func reportsFunctionFlag(_ code: UInt16) -> Bool {
        reportingFunctionFlag.contains(code)
    }

    public static func isFunctionKey(_ code: UInt16) -> Bool {
        functionKeys.contains(code)
    }

    public static func label(code: UInt16, characters: String?) -> String? {
        if let label = labels[code] {
            return label
        }
        guard let characters = characters?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
              !characters.isEmpty,
              characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
            return nil
        }
        return characters
    }
}

public enum ShortcutCaptureEvent: Equatable, Sendable {
    case held(ShortcutModifiers)
    case captured(ShortcutBinding)
    case rejected(String)
    case cancelled
}

public struct ShortcutCapture: Sendable {
    public private(set) var peak = ShortcutModifiers()
    private var keyed = false

    public init() {
    }

    public mutating func keyDown(code: UInt16, isRepeat: Bool, characters: String?, flags: UInt64) -> ShortcutCaptureEvent? {
        if isRepeat {
            return nil
        }
        if code == ShortcutKeys.escape {
            return .cancelled
        }
        var modifiers = ShortcutModifiers(flags: flags).withoutSideConstraints
        modifiers.fn = false
        keyed = !modifiers.isEmpty
        peak = ShortcutModifiers()
        guard let label = ShortcutKeys.label(code: code, characters: characters) else {
            return .rejected(CoreL10n.tr("shortcutBinding.unsupported.key"))//TODOLANG
        }
        if modifiers.isEmpty && !ShortcutKeys.isFunctionKey(code) {
            return .rejected(CoreL10n.tr("shortcutBinding.add.a.modifier"))//TODOLANG
        }
        return .captured(ShortcutBinding(modifiers: modifiers, keyCode: code, keyLabel: label))
    }

    public mutating func flagsChanged(_ flags: UInt64) -> ShortcutCaptureEvent? {
        let current = ShortcutModifiers(flags: flags).recordedSides
        if !current.isEmpty {
            if keyed {
                return nil
            }
            if current.count >= peak.count {
                peak = current
            }
            return .held(peak)
        }
        let wasKeyed = keyed
        let recorded = peak
        keyed = false
        peak = ShortcutModifiers()
        if wasKeyed || recorded.isEmpty {
            return nil
        }
        return .captured(ShortcutBinding(modifiers: recorded))
    }
}

public enum ShortcutRole: Sendable {
    case dictation
    case cancel
}

public enum ShortcutValidation {
    public static let reserved: [ShortcutBinding] = [
        ShortcutBinding(modifiers: ShortcutModifiers(command: .either), keyCode: ShortcutKeys.q, keyLabel: "Q"),
        ShortcutBinding(modifiers: ShortcutModifiers(command: .either), keyCode: ShortcutKeys.tab, keyLabel: "Tab"),
        ShortcutBinding(modifiers: ShortcutModifiers(command: .either), keyCode: ShortcutKeys.space, keyLabel: "Space")
    ]

    public static func error(for binding: ShortcutBinding, role: ShortcutRole, others: [ShortcutBinding]) -> String? {
        if role == .cancel && binding.keyCode == nil {
            return CoreL10n.tr("shortcutBinding.add.a.key")//TODOLANG
        }
        if others.contains(where: { $0.overlaps(binding) }) {
            return CoreL10n.tr("shortcutBinding.already.in.use")//TODOLANG
        }
        return nil
    }

    public static func warnings(for binding: ShortcutBinding, systemShortcuts: [ShortcutBinding]) -> [String] {
        var warnings: [String] = []
        let taken = (reserved + systemShortcuts).contains { system in
            system.keyCode != nil && system.keyCode == binding.keyCode && system.modifiers.mask == binding.modifiers.mask
        }
        if taken {
            warnings.append(CoreL10n.tr("shortcutBinding.macos.uses.this.shortcut"))//TODOLANG
        }
        if binding.modifiers.fn {
            warnings.append(CoreL10n.tr("shortcutBinding.press.key.to.do.nothing"))//TODOLANG
        }
        return warnings
    }
}
