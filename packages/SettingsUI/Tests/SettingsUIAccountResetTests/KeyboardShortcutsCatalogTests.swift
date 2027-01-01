import InAppSettings
import PlatformServices
import XCTest
@testable import SettingsUI

final class KeyboardShortcutsCatalogTests: XCTestCase {
    private let owner = NSObject()
    private let fixed: Set<String> = ["chat_open_info", "edit_message", "reply_to_message"]

    func testBundledScreenCarriesTheCatalog() throws {
        let catalog = try XCTUnwrap(KeyboardShortcutsCatalog.load())
        XCTAssertEqual(catalog.actions.count, 20)
        XCTAssertEqual(Set(catalog.actions.filter { !$0.editable }.map(\.id)), fixed)
        XCTAssertEqual(catalog.action("quick_search")?.defaults, [KeyboardShortcut(.K, .command)])
        XCTAssertEqual(catalog.action("quick_search")?.menu, "showQuickSwitcher:")
        XCTAssertEqual(catalog.action("global_search")?.menu, "globalSearch:")
        XCTAssertTrue([KeyboardShortcut(.Q, .command), KeyboardShortcut(.Zero, .command)].allSatisfy(catalog.reserved.contains))
        XCTAssertFalse(catalog.allows(KeyboardShortcut(.W, .command)))
        XCTAssertFalse(catalog.allows(KeyboardShortcut(.B, .shift)))
        XCTAssertTrue(catalog.allows(KeyboardShortcut(.B, [.control, .option])))
        let macOnly = try ["shift+cmd+Three", "shift+cmd+Four", "shift+cmd+Five", "cmd+H"].map { try XCTUnwrap(KeyboardShortcut($0)) }
        #if os(macOS)
        XCTAssertEqual(macOnly.filter(catalog.allows), [])
        #else
        XCTAssertEqual(macOnly.filter(catalog.allows), macOnly)
        #endif
        let defaults = catalog.actions.flatMap(\.defaults)
        XCTAssertEqual(Set(defaults).count, defaults.count)
        XCTAssertEqual(catalog.commands.map(\.id), ["open_saved_messages", "show_chats", "show_calls", "show_settings", "toggle_mute_chat"])
        XCTAssertEqual(catalog.command("toggle_mute_chat")?.scope, "chat")
    }

    func testEveryEditableActionHasAHandlerInTheApp() throws {
        let catalog = try XCTUnwrap(KeyboardShortcutsCatalog.load())
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var registered = Set<String>()
        for folder in try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("packages").path).filter({ $0 != "Loom" }).map({ "packages/\($0)/Sources" }) + ["Telegram-Mac"] {
            let enumerator = FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            while let url = enumerator?.nextObject() as? URL {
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
        var stored: Data?
        let (catalog, shortcuts) = try open(Shortcuts.Store(load: { stored }, save: { stored = $0 }))
        let window = window(shortcuts)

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

        var overrides = Dictionary(uniqueKeysWithValues: zip(editable, "ABCDEFGHIJKLMNOPRSTUVWXYZ").map { ($0.id, "ctrl+opt+cmd+\($1)") })
        #if !os(macOS)
        overrides["quick_search"] = "shift+cmd+Three"
        #endif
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

        let (_, restored) = try open(Shortcuts.Store(load: { stored }, save: { _ in }))
        XCTAssertEqual(restored.settings.overrides, overrides)

        shortcuts.replaceSettings(ShortcutSettings())
        for action in editable {
            runs.removeAll()
            press(try XCTUnwrap(action.defaults.first), in: window)
            XCTAssertEqual(runs, [action.id])
        }
    }

    func testCustomShortcutsRunCommands() throws {
        let (catalog, shortcuts) = try open()
        let window = window(shortcuts)

        var runs: [String] = []
        for command in catalog.commands {
            window.set(shortcut: command.id, with: owner, priority: .low) { _ in
                runs.append(command.id)
                return .invoked
            }
        }
        let custom = Dictionary(uniqueKeysWithValues: zip(catalog.commands, "ABCDEFG").map { ($0.id, "ctrl+opt+\($1)") })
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
        let (catalog, shortcuts) = try open()
        shortcuts.replaceSettings(ShortcutSettings(overrides: ["chat_open_info": "ctrl+opt+cmd+I", "edit_message": "", "reply_to_message": "ctrl+opt+cmd+R"]))
        XCTAssertEqual(shortcuts.settings.overrides, [:])
        for id in fixed {
            XCTAssertEqual(shortcuts.shortcuts(for: id), catalog.action(id)?.defaults)
        }
    }

    private func open(_ store: Shortcuts.Store = Shortcuts.Store(load: { nil }, save: { _ in })) throws -> (ShortcutCatalog, Shortcuts) {
        let catalog = try XCTUnwrap(KeyboardShortcutsCatalog.load()), shortcuts = Shortcuts()
        shortcuts.install(store: store)
        shortcuts.catalogProvider = { catalog }
        return (catalog, shortcuts)
    }

    private func press(_ shortcut: KeyboardShortcut, in window: Window) {
        UITestBootstrap.press(shortcut.key, "", shortcut.modifiers, in: window)
    }

    private func window(_ shortcuts: Shortcuts) -> Window {
        let window = settingsTestWindow()
        addTeardownBlock { window.close() }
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
