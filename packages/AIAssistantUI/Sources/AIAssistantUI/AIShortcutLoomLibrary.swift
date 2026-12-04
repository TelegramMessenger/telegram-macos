import Cocoa
import SwiftSignalKit
import TGUIKit
import TelegramContext
import Localization
import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram
import LocalAgent

public enum AIShortcutLoomLibrary {
    public static func install(_ libraries: LoomLibraries) {
        libraries.implement("ai.appendShortcutStep") { args in
            guard args.count == 2 else { return args.first ?? .string("") }
            return .string(AIShortcutEditing.append(args[1].text, to: args[0].text))
        }
    }

    static func make(context: any AccountContextProtocol, shortcuts: AIAssistantShortcuts) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.ai])
        let session = AIShortcutEditorSession()
        libraries.implementAction("ai.writeShortcut") { args, call in
            guard args.count == 3 else { return }
            let event = args[0].text
            let description = args[1].text
            let script = args[2].text.isEmpty ? nil : args[2].text
            let signatures = LocalAgentActionService.actionSignatures
            let written: Signal<AIShortcut, LocalAgentError> = AIAssistantService.shared.perform { client in
                AIShortcutEditing.write(description, current: script, tools: LocalAgentCatalog.tools) { description, current in
                    client.shortcut(description: description, current: current, actions: signatures)
                }
            }
            session.writing.set((written |> deliverOnMainQueue).start(next: { generated in
                call.send(event, [.string(""), .record([
                    "title": .string(generated.title),
                    "icon": .string(generated.icon),
                    "script": .string(generated.script),
                    "problem": AIShortcutScript.check(generated.script, tools: LocalAgentCatalog.tools)?.loomValue ?? .string(""),
                ])])
            }, error: { error in
                call.send(event, [error.loomValue, .null])
            }))
        }
        libraries.implementAction("ai.saveShortcut") { [weak shortcuts] args, call in
            guard args.count == 7, let shortcuts else { return }
            let original = args[1].text.data(using: .utf8).flatMap { try? JSONDecoder().decode(AIShortcut.self, from: $0) }
            let iconFileId = args[4].asInt.map(Int64.init)
            switch AIShortcutEditing.save(original, title: args[2].text, icon: args[3].text, iconFileId: iconFileId, script: args[5].text, in: shortcuts.store, showInChats: args[6].isTruthy, tools: LocalAgentCatalog.tools) {
            case let .failure(problem):
                call.send(args[0].text, [problem.loomValue])
            case .success:
                shortcuts.changed()
                call.send(args[0].text, [.string("")])
            }
        }
        libraries.implementAction("ai.deleteShortcut") { [weak shortcuts] args, _ in
            guard let id = args.first?.text, let shortcuts else { return }
            shortcuts.store.delete(id)
            shortcuts.changed()
        }
        libraries.implementAction("ai.pickEmoji") { [weak context] args, call in
            guard args.count == 2, let context, let view = call.origin as? LoomView, let anchor = view.popoverAnchor(id: args[1].text), let pick = AIAssistantChats.pickEmoji else { return }
            let event = args[0].text
            pick(context, anchor, { emoji, fileId in
                call.send(event, [.string(emoji), fileId.map { .int(Int($0)) } ?? .null])
            })
        }
        return libraries
    }

    static func editorState(_ shortcut: AIShortcut?, store: AIShortcutStore) -> [String: Value] {
        let json = shortcut.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let pinned = shortcut.map { store.isPinned($0.id) } ?? true
        return [
            "original": .record(["id": .string(shortcut?.id ?? ""), "title": .string(shortcut?.title ?? ""), "json": .string(json), "pinned": .bool(pinned)]),
            "name": .string(shortcut?.title ?? ""),
            "icon": .string(shortcut?.icon ?? ""),
            "pickedIcon": .string(shortcut?.icon ?? ""),
            "iconFileId": shortcut?.iconFileId.map { .int(Int($0)) } ?? .null,
            "script": .string(shortcut?.script ?? ""),
            "showInChat": .bool(pinned),
            "canDelete": .bool(shortcut.map { item in store.shortcuts.contains { $0.id == item.id } } ?? false),
            "canPickEmoji": .bool(AIAssistantChats.pickEmoji != nil),
        ]
    }

    static func editorTitle(_ shortcut: AIShortcut?) -> String {
        shortcut == nil ? L.aiShortcut.editorControllerNewShortcut : L.aiShortcut.editorControllerEditShortcut
    }
}

private extension AIShortcutScriptError {
    var loomValue: Value {
        .record(["line": .int(line), "message": .string(message)])
    }
}

final class AIShortcutAnswer {
    private var completion: ((String?) -> Void)?

    init(_ completion: @escaping (String?) -> Void) {
        self.completion = completion
    }

    func finish(_ value: Value) {
        let text = value.asString
        completion?(text)
        completion = nil
    }

    deinit {
        completion?(nil)
    }
}

private final class AIShortcutEditorSession {
    let writing = MetaDisposable()

    deinit {
        writing.dispose()
    }
}
