import InputDataUI
import LocalAgent
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TGUIKit

public enum AIShortcutLibraryLoomLibrary {
    static func make(context: any AccountContextProtocol, shortcuts: AIAssistantShortcuts, contents: AIAssistantChatContents?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.shortcutLibrary])
        let store = shortcuts.store
        libraries.implementSource("shortcutLibrary.items") { [weak contents] _, _, update in
            let disposable = (shortcuts.changes |> deliverOnMainQueue).start(next: { [weak contents] _ in
                update(value(saved: store.shortcuts, starters: store.starters, pinned: Set(store.pinned.map(\.id)),
                             hasContents: contents != nil, hasChat: contents.flatMap { shortcuts.chat($0) } != nil))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("shortcutLibrary.edit") { [weak contents] args, call in
            let shortcut = args[0].asString.flatMap { store.shortcut($0) }
            guard args[0] == .null || shortcut != nil else { return }
            let window = contents?.floatingWindow ?? context.window
            let source = (call.origin as? LoomView)?.interactionView(id: args[1].text)
            shortcuts.edit(shortcut, window: window, from: source)
        }
        libraries.implementAction("shortcutLibrary.run") { [weak contents] args, _ in
            guard let contents, let shortcut = store.shortcut(args[0].text),
                  !AIShortcutScript.needsChat(shortcut.script) || shortcuts.chat(contents) != nil else { return }
            shortcuts.run(shortcut, contents: contents)
        }
        libraries.implementAction("shortcutLibrary.setPinned") { args, _ in
            guard let shortcut = store.shortcut(args[0].text) else { return }
            if args[1].isTruthy {
                store.pin(store.save(shortcut).id)
            } else {
                store.unpin(shortcut.id)
            }
            shortcuts.changed()
        }
        libraries.implementAction("shortcutLibrary.duplicate") { args, _ in
            guard let shortcut = store.shortcut(args[0].text), let title = args[1].asString else { return }
            var copy = AIShortcut(title: title, icon: shortcut.icon, script: shortcut.script)
            copy.iconFileId = shortcut.iconFileId
            copy.needsReview = shortcut.needsReview
            store.save(copy)
            shortcuts.changed()
        }
        libraries.implementAction("shortcutLibrary.delete") { args, _ in
            let id = args[0].text
            guard store.shortcuts.contains(where: { $0.id == id }) else { return }
            store.delete(id)
            shortcuts.changed()
        }
        libraries.implementAction("shortcutLibrary.move") { args, _ in
            let id = args[0].text
            let saved = store.shortcuts
            guard let to = args[1].asInt, saved.indices.contains(to), saved[to].id != id,
                  saved.contains(where: { $0.id == id }) else { return }
            store.move(id, to: to)
            shortcuts.changed()
        }
        return libraries
    }

    public static func value(saved: [AIShortcut], starters: [AIShortcut], pinned: Set<String>, hasContents: Bool, hasChat: Bool) -> Value {
        func row(_ shortcut: AIShortcut) -> Value {
            let steps = try? AIShortcutScript.parse(shortcut.script).get()
            return .record([
                "id": .string(shortcut.id),
                "title": .string(shortcut.title),
                "icon": .string(shortcut.icon),
                "steps": steps.map { .list($0.map { .string($0.step.keyword) }) } ?? .null,
                "needsChat": .bool(AIShortcutScript.needsChat(shortcut.script)),
            ])
        }

        return .record([
            "saved": .list(saved.map(row)),
            "starters": .list(starters.map(row)),
            "pinned": .record(Dictionary(uniqueKeysWithValues: pinned.map { ($0, .bool(true)) })),
            "hasContents": .bool(hasContents),
            "hasChat": .bool(hasChat),
        ])
    }
}
