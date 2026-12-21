import AppKit
import Strings
import XCTest
@testable import LoomAppKit

final class ShortcutsTests: XCTestCase {
    static let behaviour = [
        "a shortcut writes as ctrl+opt+shift+cmd+Key in one order and reads back; malformed text is refused: testShortcutTextRoundTrip",
        "the catalog decodes from the plain record the settings screen carries in its meta: testCatalogDecodesFromPlainRecord",
        "with no overrides every action resolves to its catalog defaults: testDefaultsComeFromTheCatalog",
        "an override moves an action to a new combination and the old one stops resolving: testOverrideReplacesTheDefault",
        "an empty override clears the action; a reset removes the override: testClearAndReset",
        "reserved combinations, combinations without Command, Control or Option, fixed actions and unknown ids are dropped: testSanitizingRefusesInvalidBindings",
        "two actions holding one combination both resolve, in catalog order; after a swap each resolves to its new combination: testConflictsResolveToEveryHolderAndSwapMovesThem",
        "custom shortcuts bind commands outside the catalog and never take a catalog action's id: testCustomShortcutsBindCommands",
        "settings are saved through the store and restored by a fresh registry; damaged data starts clean: testPersistence",
        "the catalog loads lazily on first use, and an unloaded registry keeps stored settings untouched: testCatalogLoadsLazily",
        "a window handler registered by command id runs for the combination resolved at key time, so a rebinding applies without registering again: testWindowResolvesAtEventTime",
        "modifiers must match exactly: Shift-Command-K does not run a Command-K command: testModifiersMatchExactly",
        "command handlers and legacy key handlers run in one priority order; at equal priority the command handler runs first: testPriorityAcrossCommandAndKeyHandlers",
        "perform(shortcut:) runs a command by id without an event, and removeAllHandlers drops it: testPerformByIdAndRemoval",
        "menu items named in the catalog take the current binding as their key equivalent, and lose it when cleared: testMainMenuFollowsBindings",
        "runtime commands join the command list until their registration is disposed: testRuntimeCommands",
        "every key has a spelled-out name equal to its KeyboardKey case, so a Release build without reflection metadata reads and writes the same text: testKeyNamesDoNotNeedReflection",
        "every default and reserved combination in shortcuts.catalog.loom parses and writes back unchanged: testCatalogKeysParse",
        "with the catalog of shortcuts.catalog.loom, the formatting shortcuts pass the window's key equivalents and reach the chat's handlers while a text view has focus, the input's Format menu shows them, and a rebinding moves them: testFormattingShortcutsReachTheFocusedInput",
    ]

    private func catalog() -> ShortcutCatalog {
        ShortcutCatalog(plain: [
            "actions": [
                ["id": "quick_search", "section": "search", "title": "Quick", "scope": "app", "editable": true, "keys": ["cmd+K"], "menu": "showQuickSwitcher:"],
                ["id": "global_search", "section": "search", "title": "Global", "scope": "main", "editable": true, "keys": ["shift+cmd+F"], "menu": "globalSearch:"],
                ["id": "markdown_bold", "section": "markdown", "title": "Bold", "scope": "input", "editable": true, "keys": ["cmd+B"]],
                ["id": "markdown_monospace", "section": "markdown", "title": "Mono", "scope": "input", "editable": true, "keys": ["shift+cmd+K"]],
                ["id": "edit_message", "section": "chat", "title": "Edit", "scope": "chat", "editable": false, "keys": ["UpArrow"]],
                ["id": "reply_to_message", "section": "chat", "title": "Reply", "scope": "chat", "editable": false, "keys": ["cmd+UpArrow", "cmd+DownArrow"]],
            ] as [Any],
            "commands": [
                ["id": "open_saved_messages", "section": "navigation", "title": "Saved", "scope": "main"],
            ] as [Any],
            "reserved": ["cmd+Q", "cmd+W", "cmd+C"],
        ] as [String: Any])!
    }

    private func registry(_ catalog: ShortcutCatalog? = nil, store: Shortcuts.Store? = nil) -> Shortcuts {
        let registry = Shortcuts()
        let catalog = catalog ?? self.catalog()
        registry.catalogProvider = { catalog }
        if let store { registry.install(store: store) }
        return registry
    }

    private func memoryStore(_ initial: Data? = nil) -> (Shortcuts.Store, () -> Data?) {
        var saved = initial
        return (Shortcuts.Store(load: { saved }, save: { saved = $0 }), { saved })
    }

    func testShortcutTextRoundTrip() {
        let shortcut = KeyboardShortcut(.K, [.command, .shift])
        XCTAssertEqual(shortcut.text, "shift+cmd+K")
        XCTAssertEqual(KeyboardShortcut("shift+cmd+K"), shortcut)
        XCTAssertEqual(KeyboardShortcut("cmd+shift+K"), shortcut)
        XCTAssertEqual(KeyboardShortcut(.Backslash, [.command, .option, .control, .shift]).text, "ctrl+opt+shift+cmd+Backslash")
        XCTAssertEqual(KeyboardShortcut(.UpArrow, [.command, .function, .numericPad]).text, "cmd+UpArrow")
        XCTAssertEqual(KeyboardShortcut("UpArrow"), KeyboardShortcut(.UpArrow))
        for bad in ["", "cmd+", "cmd+cmd+K", "K+cmd", "hyper+K", "cmd+Command", "cmd+All", "cmd+k"] {
            XCTAssertNil(KeyboardShortcut(bad), bad)
        }
        XCTAssertEqual(KeyboardShortcut(.K, .command).menuKeyEquivalent, "k")
        XCTAssertEqual(KeyboardShortcut(.Five, .command).menuKeyEquivalent, "5")
        XCTAssertNil(KeyboardShortcut(.Keypad5, .command).menuKeyEquivalent)
        XCTAssertFalse(KeyboardShortcut(.K, .shift).hasCommandModifier)
        XCTAssertTrue(KeyboardShortcut(.K, .option).hasCommandModifier)
    }

    func testCatalogDecodesFromPlainRecord() {
        let catalog = self.catalog()
        XCTAssertEqual(catalog.actions.map(\.id), ["quick_search", "global_search", "markdown_bold", "markdown_monospace", "edit_message", "reply_to_message"])
        XCTAssertEqual(catalog.action("quick_search"), ShortcutAction(id: "quick_search", section: "search", title: "Quick", scope: "app", editable: true, defaults: [KeyboardShortcut(.K, .command)], menu: "showQuickSwitcher:"))
        XCTAssertEqual(catalog.action("reply_to_message")?.defaults, [KeyboardShortcut(.UpArrow, .command), KeyboardShortcut(.DownArrow, .command)])
        XCTAssertEqual(catalog.action("edit_message")?.editable, false)
        XCTAssertEqual(catalog.commands.map(\.id), ["open_saved_messages"])
        XCTAssertEqual(catalog.reserved, [KeyboardShortcut(.Q, .command), KeyboardShortcut(.W, .command), KeyboardShortcut(.C, .command)])
        XCTAssertNil(ShortcutCatalog(plain: ["commands": []]))
        XCTAssertNil(ShortcutCatalog(plain: nil))
    }

    func testDefaultsComeFromTheCatalog() {
        let registry = self.registry()
        for action in catalog().actions {
            XCTAssertEqual(registry.shortcuts(for: action.id), action.defaults, action.id)
        }
        XCTAssertEqual(registry.commands(for: KeyboardShortcut(.K, .command)), ["quick_search"])
        XCTAssertEqual(registry.commands(for: KeyboardShortcut(.K, [.shift, .command])), ["markdown_monospace"])
        XCTAssertEqual(registry.commands(for: KeyboardShortcut(.DownArrow, .command)), ["reply_to_message"])
        XCTAssertEqual(registry.commands(for: KeyboardShortcut(.J, .command)), [])
    }

    func testOverrideReplacesTheDefault() {
        let registry = self.registry()
        var changes: [Int] = []
        let disposable = registry.changes.start(next: { changes.append($0) })
        defer { disposable.dispose() }
        registry.replaceSettings(ShortcutSettings(overrides: ["quick_search": "opt+cmd+J"]))
        XCTAssertEqual(registry.shortcuts(for: "quick_search"), [KeyboardShortcut(.J, [.option, .command])])
        XCTAssertEqual(registry.commands(for: KeyboardShortcut(.K, .command)), [])
        XCTAssertEqual(registry.commands(for: KeyboardShortcut(.J, [.option, .command])), ["quick_search"])
        XCTAssertEqual(changes.count, 2)
        registry.replaceSettings(ShortcutSettings(overrides: ["quick_search": "cmd+opt+J"]))
        XCTAssertEqual(changes.count, 2)
    }

    func testClearAndReset() {
        let registry = self.registry()
        registry.replaceSettings(ShortcutSettings(overrides: ["markdown_bold": ""]))
        XCTAssertEqual(registry.settings.overrides, ["markdown_bold": ""])
        XCTAssertEqual(registry.shortcuts(for: "markdown_bold"), [])
        XCTAssertEqual(registry.commands(for: KeyboardShortcut(.B, .command)), [])
        registry.replaceSettings(ShortcutSettings(overrides: ["markdown_bold": "cmd+B"]))
        XCTAssertEqual(registry.settings.overrides, [:])
        XCTAssertEqual(registry.commands(for: KeyboardShortcut(.B, .command)), ["markdown_bold"])
        registry.replaceSettings(ShortcutSettings(overrides: ["markdown_bold": "opt+cmd+B"]))
        registry.replaceSettings(ShortcutSettings())
        XCTAssertEqual(registry.shortcuts(for: "markdown_bold"), [KeyboardShortcut(.B, .command)])
    }

    func testSanitizingRefusesInvalidBindings() {
        let registry = self.registry()
        registry.replaceSettings(ShortcutSettings(overrides: [
            "quick_search": "cmd+Q",
            "global_search": "shift+F",
            "markdown_bold": "B",
            "markdown_monospace": "not a key",
            "edit_message": "cmd+E",
            "missing": "cmd+J",
        ], custom: ["open_saved_messages": "cmd+W", "toggle_mute": "J"]))
        XCTAssertEqual(registry.settings, ShortcutSettings())
        for action in catalog().actions {
            XCTAssertEqual(registry.shortcuts(for: action.id), action.defaults, action.id)
        }
        XCTAssertTrue(registry.catalog.allows(KeyboardShortcut(.J, .control)))
        XCTAssertFalse(registry.catalog.allows(KeyboardShortcut(.C, .command)))
        XCTAssertFalse(registry.catalog.allows(KeyboardShortcut(.Five, .shift)))
    }

    func testConflictsResolveToEveryHolderAndSwapMovesThem() {
        let registry = self.registry()
        registry.replaceSettings(ShortcutSettings(overrides: ["markdown_bold": "cmd+K"]))
        XCTAssertEqual(registry.commands(for: KeyboardShortcut(.K, .command)), ["quick_search", "markdown_bold"])
        registry.replaceSettings(ShortcutSettings(overrides: ["markdown_bold": "cmd+K", "quick_search": "cmd+B"]))
        XCTAssertEqual(registry.commands(for: KeyboardShortcut(.K, .command)), ["markdown_bold"])
        XCTAssertEqual(registry.commands(for: KeyboardShortcut(.B, .command)), ["quick_search"])
        registry.replaceSettings(ShortcutSettings(overrides: ["markdown_bold": "cmd+K", "quick_search": ""]))
        XCTAssertEqual(registry.commands(for: KeyboardShortcut(.K, .command)), ["markdown_bold"])
        XCTAssertEqual(registry.commands(for: KeyboardShortcut(.B, .command)), [])
    }

    func testCustomShortcutsBindCommands() {
        let registry = self.registry()
        registry.replaceSettings(ShortcutSettings(custom: ["open_saved_messages": "ctrl+cmd+S", "quick_search": "ctrl+cmd+Q", "plugin.wave": "ctrl+opt+W"]))
        XCTAssertEqual(registry.settings.custom, ["open_saved_messages": "ctrl+cmd+S", "plugin.wave": "ctrl+opt+W"])
        XCTAssertEqual(registry.commands(for: KeyboardShortcut(.S, [.control, .command])), ["open_saved_messages"])
        XCTAssertEqual(registry.shortcuts(for: "plugin.wave"), [KeyboardShortcut(.W, [.control, .option])])
        XCTAssertEqual(registry.shortcuts(for: "quick_search"), [KeyboardShortcut(.K, .command)])
    }

    func testPersistence() throws {
        let (store, saved) = memoryStore()
        let first = registry(store: store)
        first.replaceSettings(ShortcutSettings(overrides: ["quick_search": "opt+cmd+J", "markdown_bold": ""], custom: ["open_saved_messages": "ctrl+cmd+S"]))
        let data = try XCTUnwrap(saved())
        let second = registry(store: Shortcuts.Store(load: { data }, save: { _ in }))
        XCTAssertEqual(second.settings, first.settings)
        XCTAssertEqual(second.commands(for: KeyboardShortcut(.J, [.option, .command])), ["quick_search"])
        XCTAssertEqual(second.commands(for: KeyboardShortcut(.S, [.control, .command])), ["open_saved_messages"])

        let damaged = registry(store: Shortcuts.Store(load: { Data("{nope".utf8) }, save: { _ in }))
        XCTAssertEqual(damaged.settings, ShortcutSettings())
        XCTAssertEqual(damaged.shortcuts(for: "quick_search"), [KeyboardShortcut(.K, .command)])
    }

    func testCatalogLoadsLazily() throws {
        let stored = try JSONEncoder().encode(ShortcutSettings(overrides: ["quick_search": "opt+cmd+J", "markdown_bold": "cmd+Q"]))
        var loads = 0
        let catalog = self.catalog()
        let registry = Shortcuts()
        registry.catalogProvider = { loads += 1; return catalog }
        registry.install(store: Shortcuts.Store(load: { stored }, save: { _ in }))
        XCTAssertEqual(loads, 0)
        XCTAssertFalse(registry.isCatalogLoaded)
        XCTAssertTrue(registry.isCustomized)
        XCTAssertEqual(registry.commands(for: KeyboardShortcut(.J, [.option, .command])), ["quick_search"])
        XCTAssertEqual(loads, 1)
        XCTAssertEqual(registry.settings.overrides, ["quick_search": "opt+cmd+J"])
        _ = registry.commands(for: KeyboardShortcut(.B, .command))
        XCTAssertEqual(loads, 1)

        let unloaded = Shortcuts()
        unloaded.install(store: Shortcuts.Store(load: { stored }, save: { _ in }))
        XCTAssertEqual(unloaded.commands(for: KeyboardShortcut(.J, [.option, .command])), [])
        unloaded.catalogProvider = { catalog }
        XCTAssertEqual(unloaded.commands(for: KeyboardShortcut(.J, [.option, .command])), ["quick_search"])
    }

    func testWindowResolvesAtEventTime() throws {
        let window = makeWindow()
        defer { window.close() }
        let registry = self.registry()
        window.shortcuts = registry
        let owner = NSObject()
        var runs = 0
        window.set(shortcut: "quick_search", with: owner, priority: .medium) { _ in
            runs += 1
            return .invoked
        }
        XCTAssertEqual(window.routeKeyDown(try key(.K, in: window, modifiers: .command), isKeyWindow: { true }), .invoked)
        XCTAssertEqual(runs, 1)

        registry.replaceSettings(ShortcutSettings(overrides: ["quick_search": "opt+cmd+J"]))
        XCTAssertEqual(window.routeKeyDown(try key(.K, in: window, modifiers: .command), isKeyWindow: { true }), .invokeNext)
        XCTAssertEqual(runs, 1)
        XCTAssertEqual(window.routeKeyDown(try key(.J, in: window, modifiers: [.option, .command]), isKeyWindow: { true }), .invoked)
        XCTAssertEqual(runs, 2)

        registry.replaceSettings(ShortcutSettings())
        XCTAssertEqual(window.routeKeyDown(try key(.K, in: window, modifiers: .command), isKeyWindow: { true }), .invoked)
        XCTAssertEqual(runs, 3)
        XCTAssertEqual(window.routeKeyDown(try key(.K, in: window, modifiers: .command), isKeyWindow: { false }), .invokeNext)
        XCTAssertEqual(runs, 3)
    }

    func testModifiersMatchExactly() throws {
        let window = makeWindow()
        defer { window.close() }
        window.shortcuts = registry()
        let owner = NSObject()
        var calls: [String] = []
        window.set(shortcut: "quick_search", with: owner, priority: .high) { _ in calls.append("quick"); return .invoked }
        window.set(shortcut: "markdown_monospace", with: owner, priority: .medium) { _ in calls.append("mono"); return .invoked }
        XCTAssertEqual(window.routeKeyDown(try key(.K, in: window, modifiers: [.shift, .command]), isKeyWindow: { true }), .invoked)
        XCTAssertEqual(window.routeKeyDown(try key(.K, in: window, modifiers: [.command]), isKeyWindow: { true }), .invoked)
        XCTAssertEqual(window.routeKeyDown(try key(.K, in: window, modifiers: [.option, .command]), isKeyWindow: { true }), .invokeNext)
        XCTAssertEqual(calls, ["mono", "quick"])
    }

    func testPriorityAcrossCommandAndKeyHandlers() throws {
        let window = makeWindow()
        defer { window.close() }
        window.shortcuts = registry()
        let owner = NSObject()
        var calls: [String] = []
        window.set(handler: { _ in calls.append("legacy-modal"); return .rejected }, with: owner, for: .B, priority: .modal, modifierFlags: [.command])
        window.set(handler: { _ in calls.append("legacy-medium"); return .invoked }, with: owner, for: .B, priority: .medium, modifierFlags: [.command])
        window.set(shortcut: "markdown_bold", with: owner, priority: .medium) { _ in calls.append("bold"); return .rejected }
        window.set(handler: { _ in calls.append("legacy-low"); return .invoked }, with: owner, for: .B, priority: .low, modifierFlags: [.command])
        XCTAssertEqual(window.routeKeyDown(try key(.B, in: window, modifiers: .command), isKeyWindow: { true }), .invoked)
        XCTAssertEqual(calls, ["legacy-modal", "bold", "legacy-medium"])
    }

    func testPerformByIdAndRemoval() throws {
        let window = makeWindow()
        defer { window.close() }
        window.shortcuts = registry()
        let owner = NSObject()
        let other = NSObject()
        var events: [NSEvent?] = []
        window.set(shortcut: "open_saved_messages", with: owner, priority: .low) { event in events.append(event); return .invoked }
        window.set(shortcut: "open_saved_messages", with: other, priority: .high) { _ in .rejected }
        XCTAssertEqual(window.perform(shortcut: "open_saved_messages"), .invoked)
        XCTAssertEqual(events.count, 1)
        XCTAssertNil(events[0])
        window.removeAllHandlers(for: owner)
        XCTAssertEqual(window.perform(shortcut: "open_saved_messages"), .rejected)
        window.remove(shortcut: "open_saved_messages", object: other)
    }

    func testMainMenuFollowsBindings() {
        let registry = self.registry()
        let menu = NSMenu()
        let app = NSMenuItem(title: "App", action: nil, keyEquivalent: "")
        app.submenu = NSMenu()
        let quick = NSMenuItem(title: "Quick", action: NSSelectorFromString("showQuickSwitcher:"), keyEquivalent: "k")
        let find = NSMenuItem(title: "Find", action: NSSelectorFromString("globalSearch:"), keyEquivalent: "F")
        let other = NSMenuItem(title: "Other", action: NSSelectorFromString("terminate:"), keyEquivalent: "q")
        app.submenu?.addItem(quick)
        app.submenu?.addItem(find)
        app.submenu?.addItem(other)
        menu.addItem(app)

        registry.applyMenuEquivalents(to: menu)
        XCTAssertEqual(quick.keyEquivalent, "k")
        XCTAssertEqual(quick.keyEquivalentModifierMask, .command)
        XCTAssertEqual(find.keyEquivalent, "f")
        XCTAssertEqual(find.keyEquivalentModifierMask, [.shift, .command])

        registry.replaceSettings(ShortcutSettings(overrides: ["quick_search": "opt+cmd+J", "global_search": ""]))
        registry.applyMenuEquivalents(to: menu)
        XCTAssertEqual(quick.keyEquivalent, "j")
        XCTAssertEqual(quick.keyEquivalentModifierMask, [.option, .command])
        XCTAssertEqual(find.keyEquivalent, "")
        XCTAssertEqual(other.keyEquivalent, "q")

        registry.replaceSettings(ShortcutSettings(overrides: ["quick_search": "cmd+Keypad1"]))
        registry.applyMenuEquivalents(to: menu)
        XCTAssertEqual(quick.keyEquivalent, "")
        XCTAssertEqual(registry.menuSelector(for: "quick_search"), NSSelectorFromString("showQuickSwitcher:"))
    }

    func testRuntimeCommands() {
        let registry = self.registry()
        let disposable = registry.register(command: ShortcutCommand(id: "plugin.wave", section: "plugins", title: "Wave", scope: "main"))
        XCTAssertEqual(registry.commands.map(\.id), ["open_saved_messages", "plugin.wave"])
        disposable.dispose()
        let gone = expectation(description: "unregistered")
        DispatchQueue.main.async {
            XCTAssertEqual(registry.commands.map(\.id), ["open_saved_messages"])
            gone.fulfill()
        }
        wait(for: [gone], timeout: 2)
    }

    func testKeyNamesDoNotNeedReflection() {
        let names = KeyboardShortcut.supportedKeys.map(\.name)
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertEqual(Set(KeyboardShortcut.supportedKeys.map(\.key.rawValue)).count, names.count)
        for entry in KeyboardShortcut.supportedKeys {
            let shortcut = KeyboardShortcut(entry.key, [.shift, .command])
            XCTAssertEqual(shortcut.text, "shift+cmd+" + entry.name)
            XCTAssertEqual(KeyboardShortcut(shortcut.text), shortcut, entry.name)
        }
        XCTAssertEqual(KeyboardShortcut(.B, .command).text, "cmd+B")
        XCTAssertEqual(KeyboardShortcut(.Backslash, .command).text, "cmd+Backslash")
        XCTAssertEqual(KeyboardShortcut(.B, .command).menuKeyEquivalent, "b")
        XCTAssertEqual(KeyboardShortcut(.Seven, .command).menuKeyEquivalent, "7")
        let reflectionNamesCases = String(describing: KeyboardKey.B) == "B"
        for entry in KeyboardShortcut.supportedKeys where reflectionNamesCases {
            XCTAssertEqual(entry.name, String(describing: entry.key))
        }
    }

    func testCatalogKeysParse() throws {
        let file = try CatalogFile.load()
        XCTAssertEqual(file.actions.count, 20)
        let texts = file.actions.flatMap(\.keys) + file.reserved
        XCTAssertGreaterThan(texts.count, 60)
        for text in texts {
            XCTAssertEqual(KeyboardShortcut(text)?.text, text, text)
        }
        let catalog = try XCTUnwrap(file.catalog)
        XCTAssertEqual(catalog.action("markdown_bold")?.defaults, [KeyboardShortcut(.B, .command)])
        XCTAssertEqual(catalog.action("markdown_remove_formatting")?.defaults, [KeyboardShortcut(.Backslash, .command)])
        XCTAssertEqual(catalog.reserved.count, file.reserved.count)
    }

    func testFormattingShortcutsReachTheFocusedInput() throws {
        let catalog = try XCTUnwrap(CatalogFile.load().catalog)
        let registry = Shortcuts()
        registry.catalogProvider = { catalog }
        registry.install(store: Shortcuts.Store(load: { nil }, save: { _ in }))

        _ = NSApplication.shared
        let window = FocusedKeyWindow(contentRect: NSRect(x: -19000, y: 0, width: 320, height: 120), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.close() }
        window.shortcuts = registry
        let input = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 40))
        input.isRichText = true
        window.contentView?.addSubview(input)
        XCTAssertTrue(window.makeFirstResponder(input))

        let chat = NSObject()
        var runs: [String] = []
        let formatting: [(id: String, keys: String, priority: HandlerPriority)] = [
            ("markdown_bold", "cmd+B", .medium), ("markdown_italic", "cmd+I", .medium), ("markdown_monospace", "shift+cmd+K", .medium),
            ("markdown_url", "cmd+U", .medium), ("markdown_strikethrough", "shift+cmd+X", .medium), ("markdown_underline", "shift+cmd+U", .high),
            ("markdown_spoiler", "shift+cmd+P", .medium), ("markdown_quote", "shift+cmd+I", .high), ("markdown_remove_formatting", "cmd+Backslash", .medium),
        ]
        for command in formatting {
            window.set(shortcut: command.id, with: chat, priority: command.priority) { _ in
                runs.append(command.id)
                return .invoked
            }
        }
        window.set(handler: { _ in
            runs.append("attach")
            return .invoked
        }, with: chat, for: .O, priority: .medium, modifierFlags: [.command])

        func press(_ text: String) throws {
            let shortcut = try XCTUnwrap(KeyboardShortcut(text), text)
            let characters = shortcut.menuKeyEquivalent ?? ""
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shortcut.modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: shortcut.key.rawValue))
            XCTAssertFalse(window.performKeyEquivalent(with: event), text)
            window.sendEvent(event)
        }

        for command in formatting {
            XCTAssertEqual(registry.shortcuts(for: command.id).map(\.text), [command.keys], command.id)
            runs.removeAll()
            try press(command.keys)
            XCTAssertEqual(runs, [command.id], command.keys)
        }
        XCTAssertTrue(window.firstResponder === input)

        let bold = NSMenuItem(title: "Bold", action: nil, keyEquivalent: "")
        bold.apply(shortcut: registry.shortcuts(for: "markdown_bold").first { $0.menuKeyEquivalent != nil })
        XCTAssertEqual(bold.keyEquivalent, "b")
        XCTAssertEqual(bold.keyEquivalentModifierMask, .command)
        let monospace = NSMenuItem(title: "Monospace", action: nil, keyEquivalent: "")
        monospace.apply(shortcut: registry.shortcuts(for: "markdown_monospace").first { $0.menuKeyEquivalent != nil })
        XCTAssertEqual(monospace.keyEquivalent, "k")
        XCTAssertEqual(monospace.keyEquivalentModifierMask, [.shift, .command])

        registry.replaceSettings(ShortcutSettings(overrides: ["markdown_bold": "ctrl+opt+cmd+B"]))
        runs.removeAll()
        try press("cmd+B")
        XCTAssertEqual(runs, [])
        try press("ctrl+opt+cmd+B")
        XCTAssertEqual(runs, ["markdown_bold"])
        registry.replaceSettings(ShortcutSettings())
        runs.removeAll()
        try press("cmd+B")
        try press("cmd+O")
        XCTAssertEqual(runs, ["markdown_bold", "attach"])
    }

    private func makeWindow() -> Window {
        _ = NSApplication.shared
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    private func key(_ key: KeyboardKey, in window: Window, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 1, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key.rawValue))
    }
}

private final class FocusedKeyWindow: Window {
    override var isKeyWindow: Bool { true }
}

private struct CatalogFile {
    struct Action {
        let id: String
        let scope: String
        let editable: Bool
        let keys: [String]
        let menu: String?
    }

    let actions: [Action]
    let reserved: [String]

    var catalog: ShortcutCatalog? {
        ShortcutCatalog(plain: [
            "actions": actions.map { action -> [String: Any] in
                var entry: [String: Any] = ["id": action.id, "section": "", "title": action.id, "scope": action.scope, "editable": action.editable, "keys": action.keys]
                entry["menu"] = action.menu
                return entry
            },
            "commands": [Any](),
            "reserved": reserved,
        ] as [String: Any])
    }

    static func load() throws -> CatalogFile {
        let packages = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: packages.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/shortcuts.catalog.loom"), encoding: .utf8)
        let actions = try block("actions", in: source).components(separatedBy: "\n").filter { $0.contains("\"id\":") }.map { line in
            Action(id: try XCTUnwrap(field("id", in: line)), scope: try XCTUnwrap(field("scope", in: line)), editable: line.contains("\"editable\": true"),
                   keys: strings(in: try XCTUnwrap(match("\"keys\": \\[([^\\]]*)\\]", in: line))), menu: field("menu", in: line))
        }
        return CatalogFile(actions: actions, reserved: strings(in: try block("system", in: source)) + strings(in: try block("taken", in: source)))
    }

    private static func block(_ name: String, in source: String) throws -> String {
        try XCTUnwrap(match("export let \(name) = \\[([\\s\\S]*?)\\n\\]", in: source), name)
    }

    private static func field(_ name: String, in line: String) -> String? {
        match("\"\(name)\": \"([^\"]*)\"", in: line)
    }

    private static func strings(in text: String) -> [String] {
        let expression = try? NSRegularExpression(pattern: "\"([^\"]*)\"")
        let range = NSRange(text.startIndex..., in: text)
        return (expression?.matches(in: text, range: range) ?? []).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
    }

    private static func match(_ pattern: String, in text: String) -> String? {
        let expression = try? NSRegularExpression(pattern: pattern)
        guard let found = expression?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(found.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
