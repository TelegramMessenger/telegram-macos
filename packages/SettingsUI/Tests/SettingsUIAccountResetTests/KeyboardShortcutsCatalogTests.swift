import InAppSettings
import PlatformServices
import XCTest
@testable import SettingsUI

final class KeyboardShortcutsCatalogTests: XCTestCase {
    private let fixed: Set<String> = ["chat_open_info", "edit_message", "reply_to_message"]

    func testBundledScreenCarriesTheCatalog() throws {
        let catalog = try XCTUnwrap(KeyboardShortcutsCatalog.load())
        XCTAssertEqual(catalog.actions.count, 20)
        XCTAssertEqual(Set(catalog.actions.filter { !$0.editable }.map(\.id)), fixed)
        XCTAssertEqual(catalog.action("quick_search")?.defaults, [KeyboardShortcut(.K, .command)])
        XCTAssertEqual(catalog.action("quick_search")?.menu, "showQuickSwitcher:")
        XCTAssertEqual(catalog.action("global_search")?.menu, "globalSearch:")
        XCTAssertTrue(catalog.reserved.contains(KeyboardShortcut(.Q, .command)))
        XCTAssertTrue(catalog.reserved.contains(KeyboardShortcut(.Zero, .command)))
        XCTAssertFalse(catalog.allows(KeyboardShortcut(.W, .command)))
        XCTAssertFalse(catalog.allows(KeyboardShortcut(.B, .shift)))
        XCTAssertTrue(catalog.allows(KeyboardShortcut(.B, [.control, .option])))
        let defaults = catalog.actions.flatMap(\.defaults)
        XCTAssertEqual(Set(defaults).count, defaults.count)
        XCTAssertEqual(catalog.commands.map(\.id), ["open_saved_messages", "show_chats", "show_calls", "show_settings", "toggle_mute_chat"])
        XCTAssertEqual(catalog.command("toggle_mute_chat")?.scope, "chat")
    }

    func testEveryEditableActionHasAHandlerInTheApp() throws {
        let catalog = try XCTUnwrap(KeyboardShortcutsCatalog.load())
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var registered = Set<String>()
        for folder in ["packages", "Telegram-Mac"] {
            let enumerator = FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            while let url = enumerator?.nextObject() as? URL {
                if url.lastPathComponent == "Loom" && url.deletingLastPathComponent().lastPathComponent == "packages" || url.lastPathComponent == ".build" || url.lastPathComponent == "Tests" {
                    enumerator?.skipDescendants()
                    continue
                }
                guard url.pathExtension == "swift", let text = try? String(contentsOf: url, encoding: .utf8), ["shortcut: ", "hasPrefix(\"markdown_\")"].contains(where: text.contains) else { continue }
                for id in catalog.actions.map(\.id) + catalog.commands.map(\.id) where text.contains("shortcut: \"\(id)\"") || text.contains(" on(\"\(id)\"") || id.hasPrefix("markdown_") && text.contains("hasPrefix(\"markdown_\")") || (["command", "item.shortcut"].contains { text.contains("set(shortcut: \($0),") } && text.contains("(\"\(id)\",")) {
                    registered.insert(id)
                }
            }
        }
        let editable = Set(catalog.actions.filter(\.editable).map(\.id) + catalog.commands.map(\.id))
        XCTAssertEqual(editable.subtracting(registered), [])
        XCTAssertEqual(registered.intersection(fixed), [])
    }

    func testEveryActionRunsWithDefaultAndChangedBindings() throws {
        let catalog = try XCTUnwrap(KeyboardShortcutsCatalog.load())
        let shortcuts = Shortcuts()
        var stored: Data?
        shortcuts.install(store: Shortcuts.Store(load: { stored }, save: { stored = $0 }))
        shortcuts.catalogProvider = { catalog }
        let window = window(shortcuts)
        defer { window.close() }

        let owner = NSObject()
        var runs: [String] = []
        let editable = catalog.actions.filter(\.editable)
        for action in editable {
            window.set(shortcut: action.id, with: owner, priority: .medium) { _ in
                runs.append(action.id)
                return .invoked
            }
        }

        for action in editable {
            for shortcut in action.defaults {
                runs.removeAll()
                press(shortcut, in: window)
                XCTAssertEqual(runs, [action.id], "\(action.id) with \(shortcut.text)")
            }
        }

        let letters = "ABCDEFGHIJKLMNOPRSTUVWXYZ".map(String.init)
        var overrides: [String: String] = [:]
        for (index, action) in editable.enumerated() {
            overrides[action.id] = "ctrl+opt+cmd+\(letters[index])"
        }
        shortcuts.replaceSettings(ShortcutSettings(overrides: overrides))
        XCTAssertEqual(shortcuts.settings.overrides, overrides)

        for action in editable {
            let changed = try XCTUnwrap(KeyboardShortcut(try XCTUnwrap(overrides[action.id])))
            runs.removeAll()
            press(changed, in: window)
            XCTAssertEqual(runs, [action.id], "\(action.id) with \(changed.text)")
            for shortcut in action.defaults {
                runs.removeAll()
                press(shortcut, in: window)
                XCTAssertEqual(runs, [], "\(action.id) still runs on \(shortcut.text)")
            }
        }

        let restored = Shortcuts()
        restored.install(store: Shortcuts.Store(load: { stored }, save: { _ in }))
        restored.catalogProvider = { catalog }
        XCTAssertEqual(restored.settings.overrides, overrides)

        shortcuts.replaceSettings(ShortcutSettings())
        for action in editable {
            runs.removeAll()
            press(try XCTUnwrap(action.defaults.first), in: window)
            XCTAssertEqual(runs, [action.id])
        }
    }

    func testCustomShortcutsRunCommands() throws {
        let catalog = try XCTUnwrap(KeyboardShortcutsCatalog.load())
        let shortcuts = Shortcuts()
        shortcuts.install(store: Shortcuts.Store(load: { nil }, save: { _ in }))
        shortcuts.catalogProvider = { catalog }
        let window = window(shortcuts)
        defer { window.close() }

        let owner = NSObject()
        var runs: [String] = []
        for command in catalog.commands {
            window.set(shortcut: command.id, with: owner, priority: .low) { _ in
                runs.append(command.id)
                return .invoked
            }
        }
        let letters = ["A", "B", "C", "D", "E", "F", "G"]
        var custom: [String: String] = [:]
        for (index, command) in catalog.commands.enumerated() {
            custom[command.id] = "ctrl+opt+\(letters[index])"
        }
        for command in catalog.commands {
            runs.removeAll()
            press(try XCTUnwrap(KeyboardShortcut(try XCTUnwrap(custom[command.id]))), in: window)
            XCTAssertEqual(runs, [], "\(command.id) has no shortcut until one is added")
        }
        shortcuts.replaceSettings(ShortcutSettings(custom: custom))
        XCTAssertEqual(shortcuts.settings.custom, custom)
        for command in catalog.commands {
            runs.removeAll()
            press(try XCTUnwrap(KeyboardShortcut(try XCTUnwrap(custom[command.id]))), in: window)
            XCTAssertEqual(runs, [command.id])
        }
        shortcuts.replaceSettings(ShortcutSettings(custom: ["quick_search": "ctrl+opt+Q", "show_calls": "cmd+W"]))
        XCTAssertEqual(shortcuts.settings.custom, [:], "a custom shortcut can't name an action or use a reserved combination")
    }

    func testFixedActionsKeepTheirKeys() throws {
        let catalog = try XCTUnwrap(KeyboardShortcutsCatalog.load())
        let shortcuts = Shortcuts()
        shortcuts.install(store: Shortcuts.Store(load: { nil }, save: { _ in }))
        shortcuts.catalogProvider = { catalog }
        shortcuts.replaceSettings(ShortcutSettings(overrides: ["chat_open_info": "ctrl+opt+cmd+I", "edit_message": "", "reply_to_message": "ctrl+opt+cmd+R"]))
        XCTAssertEqual(shortcuts.settings.overrides, [:])
        for id in fixed {
            XCTAssertEqual(shortcuts.shortcuts(for: id), catalog.action(id)?.defaults)
        }
    }

    private func press(_ shortcut: KeyboardShortcut, in window: Window) {
        UITestBootstrap.press(shortcut.key, "", shortcut.modifiers, in: window)
    }

    private func window(_ shortcuts: Shortcuts) -> Window {
        let window = settingsTestWindow()
        #if os(macOS)
        window.shortcuts = shortcuts
        #else
        let commands = Window.commands
        Window.commands = { KeyboardShortcut(event: $0).map(shortcuts.commands) ?? [] }
        addTeardownBlock { Window.commands = commands }
        #endif
        return window
    }
}
