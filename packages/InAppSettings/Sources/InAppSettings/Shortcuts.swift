import Foundation
import PlatformServices
import Strings
import SwiftSignalKit
import TelegramRust

public struct KeyboardShortcut: Hashable {
    public static let modifierMask: PlatformModifierFlags = [.control, .option, .shift, .command]

    public let key: KeyboardKey
    public let modifiers: PlatformModifierFlags

    public init(_ key: KeyboardKey, _ modifiers: PlatformModifierFlags = []) {
        self.key = key
        self.modifiers = modifiers.intersection(KeyboardShortcut.modifierMask)
    }

    public init?(keyCode: UInt16, modifiers: PlatformModifierFlags) {
        guard let key = KeyboardKey(rawValue: keyCode), KeyboardShortcut.keyNames[key] != nil else { return nil }
        self.init(key, modifiers)
    }

    public init?(event: PlatformInputEvent) {
        guard let key = event.keyPress else { return nil }
        self.init(keyCode: key, modifiers: event.modifiers)
    }

    public init?(_ text: String) {
        var parts = text.utf8.split(separator: UInt8(ascii: "+"), omittingEmptySubsequences: false)
        guard let last = parts.popLast(), let key = KeyboardShortcut.keysByName[String(decoding: last, as: UTF8.self)] else { return nil }
        var modifiers: PlatformModifierFlags = []
        for part in parts {
            let name = String(decoding: part, as: UTF8.self)
            guard let flag = KeyboardShortcut.modifierNames.first(where: { $0.name == name })?.flag, !modifiers.contains(flag) else { return nil }
            modifiers.insert(flag)
        }
        self.init(key, modifiers)
    }

    public var text: String {
        var text = ""
        for (flag, name) in Self.modifierNames where modifiers.contains(flag) {
            text += name + "+"
        }
        return text + (Self.keyNames[key] ?? "")
    }

    public var hasCommandModifier: Bool {
        !modifiers.isDisjoint(with: [.command, .control, .option])
    }

    public var menuKeyEquivalent: String? { Self.menuCharacters[key] }

    static let modifierNames: [(flag: PlatformModifierFlags, name: String)] = [
        (.control, "ctrl"), (.option, "opt"), (.shift, "shift"), (.command, "cmd"),
    ]

    fileprivate var code: UInt32 {
        UInt32(key.rawValue) | UInt32(modifiers.rawValue)
    }

    static let supportedKeys: [(key: KeyboardKey, name: String, character: String?)] = {
        let letters: [KeyboardKey] = [.A, .B, .C, .D, .E, .F, .G, .H, .I, .J, .K, .L, .M, .N, .O, .P, .Q, .R, .S, .T, .U, .V, .W, .X, .Y, .Z]
        var keys: [(key: KeyboardKey, name: String, character: String?)] = zip(letters, "ABCDEFGHIJKLMNOPQRSTUVWXYZ").map { key, letter in
            (key, String(letter), String(letter).lowercased())
        }
        let digits: [(KeyboardKey, String)] = [
            (.Zero, "Zero"), (.One, "One"), (.Two, "Two"), (.Three, "Three"), (.Four, "Four"),
            (.Five, "Five"), (.Six, "Six"), (.Seven, "Seven"), (.Eight, "Eight"), (.Nine, "Nine"),
        ]
        keys += digits.enumerated().map { digit in (digit.element.0, digit.element.1, String(digit.offset)) }
        keys += [
            (.Minus, "Minus", "-"), (.Equal, "Equal", "="), (.LeftBracket, "LeftBracket", "["), (.RightBracket, "RightBracket", "]"),
            (.Semicolon, "Semicolon", ";"), (.Quote, "Quote", "'"), (.Comma, "Comma", ","), (.Period, "Period", "."),
            (.Slash, "Slash", "/"), (.Backslash, "Backslash", "\\"), (.Grave, "Grave", "`"), (.SectionSign, "SectionSign", "§"),
            (.Space, "Space", " "), (.Return, "Return", "\r"), (.Tab, "Tab", "\t"), (.Delete, "Delete", "\u{8}"), (.Escape, "Escape", "\u{1b}"),
            (.ForwardDelete, "ForwardDelete", "\u{F728}"),
            (.LeftArrow, "LeftArrow", "\u{F702}"), (.RightArrow, "RightArrow", "\u{F703}"),
            (.UpArrow, "UpArrow", "\u{F700}"), (.DownArrow, "DownArrow", "\u{F701}"),
            (.Home, "Home", "\u{F729}"), (.End, "End", "\u{F72B}"),
            (.PageUp, "PageUp", "\u{F72C}"), (.PageDown, "PageDown", "\u{F72D}"),
        ]
        let keypad: [(KeyboardKey, String)] = [
            (.Keypad0, "Keypad0"), (.Keypad1, "Keypad1"), (.Keypad2, "Keypad2"), (.Keypad3, "Keypad3"), (.Keypad4, "Keypad4"),
            (.Keypad5, "Keypad5"), (.Keypad6, "Keypad6"), (.Keypad7, "Keypad7"), (.Keypad8, "Keypad8"), (.Keypad9, "Keypad9"),
            (.KeypadDecimal, "KeypadDecimal"), (.KeypadMultiply, "KeypadMultiply"), (.KeypadPlus, "KeypadPlus"), (.KeypadDivide, "KeypadDivide"),
            (.KeypadMinus, "KeypadMinus"), (.KeypadEquals, "KeypadEquals"), (.KeypadClear, "KeypadClear"), (.KeypadEnter, "KeypadEnter"),
        ]
        return keys + keypad.map { ($0.0, $0.1, nil) }
    }()

    static let keyNames: [KeyboardKey: String] = Dictionary(uniqueKeysWithValues: supportedKeys.map { ($0.key, $0.name) })
    static let keysByName: [String: KeyboardKey] = Dictionary(uniqueKeysWithValues: supportedKeys.map { ($0.name, $0.key) })
    static let menuCharacters = Dictionary(uniqueKeysWithValues: supportedKeys.compactMap { entry in
        entry.character.map { (entry.key, $0) }
    })
}

public struct ShortcutAction: Equatable {
    public let id: String
    public let section: String
    public let title: String
    public let scope: String
    public let editable: Bool
    public let defaults: [KeyboardShortcut]
    public let menu: String?

    public init(id: String, section: String, title: String, scope: String, editable: Bool, defaults: [KeyboardShortcut], menu: String? = nil) {
        self.id = id
        self.section = section
        self.title = title
        self.scope = scope
        self.editable = editable
        self.defaults = defaults
        self.menu = menu
    }
}

public struct ShortcutCommand: Equatable {
    public let id: String
    public let section: String
    public let title: String
    public let scope: String
    public let menu: String?

    public init(id: String, section: String, title: String, scope: String, menu: String? = nil) {
        self.id = id
        self.section = section
        self.title = title
        self.scope = scope
        self.menu = menu
    }
}

public struct ShortcutCatalog: Equatable {
    public var actions: [ShortcutAction]
    public var commands: [ShortcutCommand]
    public var reserved: [KeyboardShortcut]

    public init(actions: [ShortcutAction] = [], commands: [ShortcutCommand] = [], reserved: [KeyboardShortcut] = []) {
        self.actions = actions
        self.commands = commands
        self.reserved = reserved
    }

    public init?(plain: Any?) {
        guard let record = plain as? [String: Any], let actions = record["actions"] as? [Any] else { return nil }
        func string(_ value: Any?) -> String { value as? String ?? "" }
        func shortcuts(_ value: Any?) -> [KeyboardShortcut] { ((value as? [Any]) ?? []).compactMap { ($0 as? String).flatMap(KeyboardShortcut.init) } }
        func menu(_ value: Any?) -> String? { (value as? String).flatMap { $0.isEmpty ? nil : $0 } }
        self.actions = actions.compactMap { item in
            guard let entry = item as? [String: Any], let id = entry["id"] as? String, !id.isEmpty else { return nil }
            return ShortcutAction(id: id, section: string(entry["section"]), title: string(entry["title"]), scope: string(entry["scope"]),
                                  editable: entry["editable"] as? Bool ?? false, defaults: shortcuts(entry["keys"]), menu: menu(entry["menu"]))
        }
        self.commands = ((record["commands"] as? [Any]) ?? []).compactMap { item in
            guard let entry = item as? [String: Any], let id = entry["id"] as? String, !id.isEmpty else { return nil }
            return ShortcutCommand(id: id, section: string(entry["section"]), title: string(entry["title"]), scope: string(entry["scope"]), menu: menu(entry["menu"]))
        }
        self.reserved = shortcuts(record["reserved"])
        #if !os(macOS)
        self.reserved.removeAll(where: Set(shortcuts(record["macReserved"])).contains)
        #endif
    }

    public func action(_ id: String) -> ShortcutAction? {
        actions.first { $0.id == id }
    }

    public func command(_ id: String) -> ShortcutCommand? {
        commands.first { $0.id == id }
    }

    public func allows(_ shortcut: KeyboardShortcut) -> Bool {
        shortcut.hasCommandModifier && !reserved.contains(shortcut)
    }
}

public struct ShortcutSettings: Equatable, Codable {
    public var overrides: [String: String]
    public var custom: [String: String]

    public init(overrides: [String: String] = [:], custom: [String: String] = [:]) {
        self.overrides = overrides
        self.custom = custom
    }
}

public final class Shortcuts {
    public static let shared = Shortcuts()

    public struct Store {
        public let load: () -> Data?
        public let save: (Data) -> Void

        public init(load: @escaping () -> Data?, save: @escaping (Data) -> Void) {
            self.load = load
            self.save = save
        }
    }

    public var catalogProvider: (() -> ShortcutCatalog?)? {
        didSet {
            loadedCatalog = nil
            index = nil
        }
    }
    public var callKey: () -> KeyboardShortcut? = { nil }
    private var loadedCatalog: ShortcutCatalog?
    private var currentSettings = ShortcutSettings()
    private var store: Store?
    private var index: [KeyboardShortcut: [String]]?
    private var bound: [String: [KeyboardShortcut]] = [:]
    private let revision = ValuePromise<Int>(0, ignoreRepeated: true)
    private var revisionValue = 0

    public init() {}

    public var catalog: ShortcutCatalog {
        if let loadedCatalog { return loadedCatalog }
        guard let provider = catalogProvider else { return ShortcutCatalog() }
        let provided = provider() ?? ShortcutCatalog()
        loadedCatalog = provided
        currentSettings = resolve(currentSettings, provided)
        return provided
    }

    public var isCatalogLoaded: Bool {
        loadedCatalog != nil
    }

    public var isCustomized: Bool {
        !currentSettings.overrides.isEmpty || !currentSettings.custom.isEmpty
    }

    public var commands: [ShortcutCommand] {
        catalog.commands
    }

    public var settings: ShortcutSettings {
        _ = catalog
        return currentSettings
    }

    public var changes: Signal<Int, NoError> {
        revision.get()
    }

    public func install(store: Store) {
        self.store = store
        let decoded = store.load().flatMap { try? JSONDecoder().decode(ShortcutSettings.self, from: $0) } ?? ShortcutSettings()
        index = nil
        currentSettings = loadedCatalog.map { resolve(decoded, $0) } ?? decoded
        changed()
    }

    public func setCatalog(_ catalog: ShortcutCatalog) {
        guard catalog != loadedCatalog else { return }
        loadedCatalog = catalog
        index = nil
        currentSettings = resolve(currentSettings, catalog)
        changed()
    }

    public func replaceSettings(_ settings: ShortcutSettings) {
        let catalog = self.catalog
        guard settings != currentSettings else { return }
        let clean = resolve(settings, catalog)
        guard clean != currentSettings else { return }
        currentSettings = clean
        if let store, let data = try? JSONEncoder().encode(clean) {
            store.save(data)
        }
        changed()
    }

    public func shortcuts(for command: String) -> [KeyboardShortcut] {
        _ = resolvedIndex()
        return bound[command] ?? []
    }

    public func menuShortcut(for command: String) -> KeyboardShortcut? { shortcuts(for: command).first { $0.menuKeyEquivalent != nil } }
    public func menuAction(for command: String) -> String? { catalog.action(command)?.menu ?? commands.first { $0.id == command }?.menu }

    public func menuCommands<Key: Hashable>(keyedBy key: (String) -> Key) -> [Key: String] {
        var targets: [Key: String] = [:]
        for action in catalog.actions { if let name = action.menu { targets[key(name)] = action.id } }
        for command in commands { if let name = command.menu { targets[key(name)] = command.id } }
        return targets
    }

    public func commands(for shortcut: KeyboardShortcut) -> [String] {
        shortcut == callKey() ? [] : resolvedIndex()[shortcut] ?? []
    }

    public func belongsToCall(_ event: PlatformInputEvent) -> Bool {
        guard let key = callKey(), event.keyPress == key.key.rawValue else { return false }
        return event.modifiers.intersection(KeyboardShortcut.modifierMask) == key.modifiers
    }

    private func resolve(_ settings: ShortcutSettings, _ catalog: ShortcutCatalog) -> ShortcutSettings {
        let edits = Array(settings.overrides) + settings.custom.sorted { $0.key < $1.key }
        let keys = edits.map { KeyboardShortcut($0.value) }
        var accepted: [UInt8] = []
        if !edits.isEmpty {
            var input: [UInt8] = [99, catalog.actions.isEmpty ? 0 : 1]
            input.reserveCapacity(10 + 4 * catalog.reserved.count + 11 * edits.count)
            input.append(littleEndian: UInt32(settings.overrides.count))
            input.append(littleEndian: UInt32(catalog.reserved.count))
            for key in catalog.reserved { input.append(littleEndian: key.code) }
            for ((id, text), key) in zip(edits, keys) {
                let action = catalog.action(id)
                input.append(id.isEmpty ? 0 : 1)
                input.append(action.map { $0.editable ? 2 : 1 } ?? 0)
                input.append(key.map { $0.hasCommandModifier ? 3 : 2 } ?? (text.isEmpty ? 0 : 1))
                input.append(littleEndian: key?.code ?? 0)
                input.append(littleEndian: UInt32(action?.defaults.count ?? 0))
                for key in action?.defaults ?? [] { input.append(littleEndian: key.code) }
            }
            guard let result = telegram_helper_rules(0, input, input.count).bytes, result.count == edits.count else { preconditionFailure() }
            accepted = result
        }

        var out = catalog.actions.isEmpty ? settings : ShortcutSettings()
        if !catalog.actions.isEmpty {
            for i in edits.indices where accepted[i] != 0 {
                let id = edits[i].key, text = keys[i]?.text ?? ""
                if i < settings.overrides.count { out.overrides[id] = text }
                else { out.custom[id] = text }
            }
        }
        if index != nil && out == currentSettings { return out }

        var index: [KeyboardShortcut: [String]] = [:]
        var bound: [String: [KeyboardShortcut]] = [:]
        for i in 0 ..< settings.overrides.count where accepted[i] != 0 {
            bound[edits[i].key] = keys[i].map { [$0] } ?? []
        }
        for action in catalog.actions {
            let shortcuts = out.overrides[action.id] == nil ? action.defaults : bound[action.id] ?? []
            bound[action.id] = shortcuts
            for shortcut in shortcuts { index[shortcut, default: []].append(action.id) }
        }
        for i in settings.overrides.count ..< edits.count where accepted[i] != 0 {
            guard let key = keys[i] else { preconditionFailure() }
            let id = edits[i].key
            bound[id] = [key]
            index[key, default: []].append(id)
        }
        self.index = index
        self.bound = bound
        return out
    }

    private func resolvedIndex() -> [KeyboardShortcut: [String]] {
        if let index { return index }
        let catalog = self.catalog
        if index == nil { _ = resolve(currentSettings, catalog) }
        return index ?? [:]
    }

    private func changed() {
        revisionValue += 1
        revision.set(revisionValue)
    }
}
