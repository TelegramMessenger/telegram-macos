import Localization
import Foundation
import TelegramContext

public protocol LocalAgentShortcutsEnvironment: AnyObject {
    func withShortcuts<T>(_ body: (AIShortcutStore) -> T) -> T?
    func showShortcutScreen(_ screen: String) -> Int?
    func runShortcut(_ id: String, peer: Int64, timeout: TimeInterval) -> Result<AIShortcutOutcome, LocalAgentActionError>?
}

public extension LocalAgentShortcutsEnvironment {
    func withShortcuts<T>(_ body: (AIShortcutStore) -> T) -> T? {
        return nil
    }

    func showShortcutScreen(_ screen: String) -> Int? {
        return nil
    }

    func runShortcut(_ id: String, peer: Int64, timeout: TimeInterval) -> Result<AIShortcutOutcome, LocalAgentActionError>? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    static let shortcutActions: Set<String> = ["list_shortcuts", "save_shortcut", "pin_shortcut", "delete_shortcut", "shortcut_screen", "run_shortcut"]
    static let shortcutScreens: Set<String> = ["library", "editor", "none"]

    func performShortcuts(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard LocalAgentActionDispatcher.shortcutActions.contains(action) else {
            return nil
        }
        if action == "shortcut_screen" {
            let screen = params["show"] as? String ?? "library"
            guard LocalAgentActionDispatcher.shortcutScreens.contains(screen) else {
                return .failure(.invalid(L10n.shortcutsActionsInvalidScreen))
            }
            guard let closed = environment.showShortcutScreen(screen) else {
                return .failure(.failed(L10n.shortcutsActionsUnavailable))
            }
            return .success(["shown": screen, "closed": closed, "note": L10n.shortcutsActionsCurrentScreenNote])
        }
        if action == "run_shortcut" {
            return runShortcut(params, permissions: permissions)
        }
        let unavailable: Result<Any, LocalAgentActionError> = .failure(.failed(L10n.shortcutsActionsUnavailable))
        switch action {
        case "list_shortcuts":
            return environment.withShortcuts { store in
                self.listShortcuts(store)
            } ?? unavailable
        case "save_shortcut":
            let title = (params["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let script = params["script"] as? String ?? ""
            let id = params["id"] as? String
            if id == nil && title.isEmpty {
                return .failure(.invalid(L10n.shortcutsActionsTitleRequired))
            }
            if !script.isEmpty, let problem = AIShortcutScript.check(script, tools: LocalAgentCatalog.tools) {
                return .failure(.invalid(L10n.shortcutsActionsScriptProblem(problem.description, AIShortcutScript.reference)))
            }
            return environment.withShortcuts { store -> Result<Any, LocalAgentActionError> in
                var shortcut: AIShortcut
                if let id {
                    guard let existing = store.shortcut(id) else {
                        return .failure(.invalid(L10n.shortcutsActionsShortcutNotFound(id)))
                    }
                    shortcut = existing
                    if !title.isEmpty {
                        shortcut.title = title
                    }
                } else {
                    guard !script.isEmpty else {
                        return .failure(.invalid(L10n.shortcutsActionsScriptRequired(AIShortcutScript.reference)))
                    }
                    shortcut = AIShortcut(title: title, script: script)
                }
                if !script.isEmpty {
                    shortcut.script = script
                }
                if let icon = params["icon"] as? String {
                    shortcut.icon = String(icon.trimmingCharacters(in: .whitespacesAndNewlines).prefix(8))
                    shortcut.iconFileId = nil
                }
                let saved = store.save(shortcut)
                let show = params["show"] as? Bool ?? (params["chat"] != nil)
                if show {
                    store.pin(saved.id)
                }
                return .success(["saved": self.shortcutJSON(saved, store: store, script: false), "note": store.isPinned(saved.id) ? L10n.shortcutsActionsSavedPinned : L10n.shortcutsActionsSavedLibrary])
            } ?? unavailable
        case "pin_shortcut":
            guard let id = params["id"] as? String, !id.isEmpty else {
                return .failure(.invalid(L10n.shortcutsActionsIdRequired))
            }
            let remove = params["remove"] as? Bool ?? false
            return environment.withShortcuts { store -> Result<Any, LocalAgentActionError> in
                guard let shortcut = store.shortcut(id) else {
                    return .failure(.invalid(L10n.shortcutsActionsShortcutNotFound(id)))
                }
                if remove {
                    store.unpin(shortcut.id)
                    return .success(["removed": true])
                }
                guard store.pinned.count < AIShortcutStore.maxPinned || store.isPinned(shortcut.id) else {
                    return .failure(.failed(L10n.shortcutsActionsPinnedLimitOther(AIShortcutStore.maxPinned)))
                }
                let saved = store.save(shortcut)
                store.pin(saved.id)
                return .success(["pinned": self.shortcutJSON(saved, store: store, script: false)])
            } ?? unavailable
        default:
            guard let id = params["id"] as? String, !id.isEmpty else {
                return .failure(.invalid(L10n.shortcutsActionsIdRequired))
            }
            guard let shortcut = environment.withShortcuts({ $0.shortcuts.first { $0.id == id } }) else {
                return unavailable
            }
            guard let shortcut else {
                return .failure(.invalid(L10n.shortcutsActionsSavedShortcutNotFound(id)))
            }
            return confirmIfNeeded(rule, request(L10n.shortcutsActionsDeleteShortcut(shortcut.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                environment.withShortcuts { store -> Result<Any, LocalAgentActionError> in
                    store.delete(shortcut.id)
                    return .success(["deleted": shortcut.title])
                } ?? unavailable
            }
        }
    }

    static let runTimeout: TimeInterval = 120

    private func runShortcut(_ params: [String: Any], permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError> {
        guard let id = params["id"] as? String, !id.isEmpty else {
            return .failure(.invalid(L10n.shortcutsActionsIdRequiredList))
        }
        let resolved: LocalAgentChat
        switch chat(params, permissions: permissions) {
        case let .success(chat):
            resolved = chat
        case let .failure(error):
            return .failure(error)
        }
        guard let peer = Int64(resolved.id) else {
            return .failure(.invalid(L10n.shortcutsActionsChatRequired))
        }
        let started = Date()
        guard let outcome = environment.runShortcut(id, peer: peer, timeout: LocalAgentActionDispatcher.runTimeout) else {
            return .failure(.failed(L10n.shortcutsActionsUnavailable))
        }
        let seconds = (Date().timeIntervalSince(started) * 10).rounded() / 10
        return outcome.flatMap { outcome -> Result<Any, LocalAgentActionError> in
            switch outcome {
            case .finished:
                return .success(["finished": true, "seconds": seconds, "note": L10n.shortcutsActionsResultNote])
            case .cancelled:
                return .success(["finished": false, "cancelled": true, "seconds": seconds])
            case let .failed(line, message):
                return .failure(.failed(L10n.shortcutsActionsStepFailed(line, message)))
            }
        }
    }

    private func listShortcuts(_ store: AIShortcutStore) -> Result<Any, LocalAgentActionError> {
        var result: [String: Any] = ["shortcuts": store.shortcuts.map { shortcutJSON($0, store: store, script: true) }]
        result["starters"] = store.starters.map { shortcutJSON($0, store: store, script: false) }
        result["shown"] = store.pinned.map(\.id)
        result["note"] = L10n.shortcutsActionsScriptGuide + AIShortcutScript.reference
        return .success(result)
    }

    private func shortcutJSON(_ shortcut: AIShortcut, store: AIShortcutStore, script: Bool) -> [String: Any] {
        var object: [String: Any] = ["id": shortcut.id, "title": shortcut.title, "icon": shortcut.displayIcon, "uses_ai": AIShortcutScript.usesAgent(shortcut.script), "shown": store.isPinned(shortcut.id)]
        if case let .success(lines) = AIShortcutScript.parse(shortcut.script) {
            object["steps"] = lines.count
        }
        if script {
            object["script"] = shortcut.script
        }
        return object
    }
}

extension TelegramAgentEnvironment {
    func showShortcutScreen(_ screen: String) -> Int? {
        guard let hook = LocalAgentHooks.shared?.shortcutScreen else {
            return nil
        }
        return onMain {
            hook(context, screen)
        }
    }

    func runShortcut(_ id: String, peer: Int64, timeout: TimeInterval) -> Result<AIShortcutOutcome, LocalAgentActionError>? {
        guard let hook = LocalAgentHooks.shared?.runShortcut else {
            return nil
        }
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<AIShortcutOutcome, LocalAgentActionError> = .failure(.failed(strings().shortcutsActionsTimeout))
        let lock = NSLock()
        self.onMainAsync { [context] in
            hook(context, id, peer) { outcome in
                lock.lock()
                result = outcome
                lock.unlock()
                semaphore.signal()
            }
        }
        _ = waitForAgentOperation(semaphore, timeout: timeout)
        lock.lock()
        defer { lock.unlock() }
        return result
    }

    func withShortcuts<T>(_ body: (AIShortcutStore) -> T) -> T? {
        guard let hook = LocalAgentHooks.shared?.shortcuts else {
            return nil
        }
        return onMain {
            applyShortcuts(hook, body)
        }
    }

    private func applyShortcuts<T>(_ hook: (any AccountContextProtocol) -> (store: AIShortcutStore, changed: () -> Void)?, _ body: (AIShortcutStore) -> T) -> T? {
        guard let library = hook(context) else {
            return nil
        }
        let result = body(library.store)
        library.changed()
        return result
    }
}
