import Cocoa
import Strings
import SwiftSignalKit

public struct KeyboardShortcut: Hashable {
    public static let modifierMask: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    public let key: KeyboardKey
    public let modifiers: NSEvent.ModifierFlags

    public init(_ key: KeyboardKey, _ modifiers: NSEvent.ModifierFlags = []) {
        self.key = key
        self.modifiers = modifiers.intersection(KeyboardShortcut.modifierMask)
    }

    public init?(event: NSEvent) {
        guard let key = KeyboardKey(rawValue: event.keyCode), KeyboardShortcut.keyNames[key] != nil else { return nil }
        self.init(key, event.modifierFlags)
    }

    public init?(_ text: String) {
        var parts = text.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard let last = parts.popLast(), let key = KeyboardShortcut.keysByName[last] else { return nil }
        var modifiers: NSEvent.ModifierFlags = []
        for part in parts {
            guard let flag = KeyboardShortcut.modifierNames.first(where: { $0.name == part })?.flag, !modifiers.contains(flag) else { return nil }
            modifiers.insert(flag)
        }
        self.init(key, modifiers)
    }

    public var text: String {
        var parts = KeyboardShortcut.modifierNames.filter { modifiers.contains($0.flag) }.map(\.name)
        parts.append(KeyboardShortcut.keyNames[key] ?? "")
        return parts.joined(separator: "+")
    }

    public var hasCommandModifier: Bool {
        !modifiers.isDisjoint(with: [.command, .control, .option])
    }

    public var menuKeyEquivalent: String? {
        KeyboardShortcut.menuCharacters[key]
    }

    public static func == (lhs: KeyboardShortcut, rhs: KeyboardShortcut) -> Bool {
        lhs.key == rhs.key && lhs.modifiers.rawValue == rhs.modifiers.rawValue
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(key.rawValue)
        hasher.combine(modifiers.rawValue)
    }

    static let modifierNames: [(flag: NSEvent.ModifierFlags, name: String)] = [
        (.control, "ctrl"), (.option, "opt"), (.shift, "shift"), (.command, "cmd"),
    ]

    private static func functionKey(_ code: Int) -> String {
        String(Character(UnicodeScalar(UInt32(code)) ?? " "))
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
            (.ForwardDelete, "ForwardDelete", functionKey(NSDeleteFunctionKey)),
            (.LeftArrow, "LeftArrow", functionKey(NSLeftArrowFunctionKey)), (.RightArrow, "RightArrow", functionKey(NSRightArrowFunctionKey)),
            (.UpArrow, "UpArrow", functionKey(NSUpArrowFunctionKey)), (.DownArrow, "DownArrow", functionKey(NSDownArrowFunctionKey)),
            (.Home, "Home", functionKey(NSHomeFunctionKey)), (.End, "End", functionKey(NSEndFunctionKey)),
            (.PageUp, "PageUp", functionKey(NSPageUpFunctionKey)), (.PageDown, "PageDown", functionKey(NSPageDownFunctionKey)),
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
    static let menuCharacters: [KeyboardKey: String] = {
        var out: [KeyboardKey: String] = [:]
        for entry in supportedKeys {
            if let character = entry.character { out[entry.key] = character }
        }
        return out
    }()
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

    public var plain: [String: Any] {
        ["overrides": overrides, "custom": custom]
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
    private var loadedCatalog: ShortcutCatalog?
    private var runtimeCommands: [(token: Int, command: ShortcutCommand)] = []
    private var nextToken = 0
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
        currentSettings = sanitized(currentSettings, provided)
        index = nil
        return provided
    }

    public var isCatalogLoaded: Bool {
        loadedCatalog != nil
    }

    public var isCustomized: Bool {
        !currentSettings.overrides.isEmpty || !currentSettings.custom.isEmpty
    }

    public var commands: [ShortcutCommand] {
        catalog.commands + runtimeCommands.map(\.command).filter { command in !catalog.commands.contains { $0.id == command.id } }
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
        currentSettings = loadedCatalog.map { sanitized(decoded, $0) } ?? decoded
        changed()
    }

    public func setCatalog(_ catalog: ShortcutCatalog) {
        guard catalog != loadedCatalog else { return }
        loadedCatalog = catalog
        currentSettings = sanitized(currentSettings, catalog)
        changed()
    }

    public func replaceSettings(_ settings: ShortcutSettings) {
        let clean = sanitized(settings, catalog)
        guard clean != currentSettings else { return }
        currentSettings = clean
        if let store, let data = try? JSONEncoder().encode(clean) {
            store.save(data)
        }
        changed()
    }

    public func register(command: ShortcutCommand) -> Disposable {
        nextToken += 1
        let token = nextToken
        runtimeCommands.append((token, command))
        changed()
        return ActionDisposable { [weak self] in
            Queue.mainQueue().async {
                guard let self else { return }
                self.runtimeCommands.removeAll { $0.token == token }
                self.changed()
            }
        }
    }

    public func shortcuts(for command: String) -> [KeyboardShortcut] {
        _ = resolvedIndex()
        return bound[command] ?? []
    }

    public func commands(for shortcut: KeyboardShortcut) -> [String] {
        resolvedIndex()[shortcut] ?? []
    }

    public func menuSelector(for command: String) -> Selector? {
        let name = catalog.action(command)?.menu ?? commands.first { $0.id == command }?.menu
        return name.map(NSSelectorFromString)
    }

    public func applyMenuEquivalents(to menu: NSMenu) {
        var targets: [Selector: String] = [:]
        for action in catalog.actions {
            if let name = action.menu { targets[NSSelectorFromString(name)] = action.id }
        }
        for command in commands {
            if let name = command.menu { targets[NSSelectorFromString(name)] = command.id }
        }
        guard !targets.isEmpty else { return }
        func visit(_ menu: NSMenu) {
            for item in menu.items {
                if let action = item.action, let command = targets[action] {
                    item.apply(shortcut: shortcuts(for: command).first { $0.menuKeyEquivalent != nil })
                }
                if let submenu = item.submenu { visit(submenu) }
            }
        }
        visit(menu)
    }

    private func sanitized(_ settings: ShortcutSettings, _ catalog: ShortcutCatalog) -> ShortcutSettings {
        guard !catalog.actions.isEmpty else { return settings }
        var out = ShortcutSettings()
        for (id, text) in settings.overrides {
            guard let action = catalog.action(id), action.editable else { continue }
            if text.isEmpty {
                if !action.defaults.isEmpty { out.overrides[id] = "" }
                continue
            }
            guard let shortcut = KeyboardShortcut(text), catalog.allows(shortcut), action.defaults != [shortcut] else { continue }
            out.overrides[id] = shortcut.text
        }
        for (command, text) in settings.custom {
            guard !command.isEmpty, catalog.action(command) == nil, let shortcut = KeyboardShortcut(text), catalog.allows(shortcut) else { continue }
            out.custom[command] = shortcut.text
        }
        return out
    }

    private func resolvedIndex() -> [KeyboardShortcut: [String]] {
        if let index { return index }
        let catalog = self.catalog
        if let index { return index }
        var index: [KeyboardShortcut: [String]] = [:]
        var bound: [String: [KeyboardShortcut]] = [:]
        for action in catalog.actions {
            let shortcuts: [KeyboardShortcut]
            if let text = currentSettings.overrides[action.id] {
                shortcuts = KeyboardShortcut(text).map { [$0] } ?? []
            } else {
                shortcuts = action.defaults
            }
            bound[action.id] = shortcuts
            for shortcut in shortcuts { index[shortcut, default: []].append(action.id) }
        }
        for (command, text) in currentSettings.custom.sorted(by: { $0.key < $1.key }) {
            guard let shortcut = KeyboardShortcut(text) else { continue }
            bound[command, default: []].append(shortcut)
            index[shortcut, default: []].append(command)
        }
        self.index = index
        self.bound = bound
        return index
    }

    private func changed() {
        index = nil
        revisionValue += 1
        revision.set(revisionValue)
    }
}

public extension NSMenuItem {
    func apply(shortcut: KeyboardShortcut?) {
        if let shortcut, let character = shortcut.menuKeyEquivalent {
            keyEquivalent = character
            keyEquivalentModifierMask = shortcut.modifiers
        } else {
            keyEquivalent = ""
            keyEquivalentModifierMask = []
        }
    }

    func apply(shortcutFor command: String) {
        apply(shortcut: Shortcuts.shared.shortcuts(for: command).first { $0.menuKeyEquivalent != nil })
    }
}
