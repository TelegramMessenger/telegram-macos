import Foundation
import LoomUI
import LoomAppKit; import FoundationUtils
import SwiftSignalKit
import ChatModeTypes
import TelegramContext
import TelegramTheme
import LocalAgent
import InputDataUI
import LoomCore

final class AIAssistantShortcuts {
    let store: AIShortcutStore
    private weak var chats: AIAssistantChats?
    private let version = ValuePromise<Int>(0, ignoreRepeated: true)
    private var versionValue = 0
    private var runners: [String: AIShortcutRunner] = [:]
    private var screens: [Weak<LoomScreenModal>] = []

    init(chats: AIAssistantChats) {
        self.chats = chats
        self.store = AIShortcutStore(file: chats.store.directory.appendingPathComponent("shortcuts.json"))
    }

    func changed() {
        versionValue += 1
        version.set(versionValue)
    }

    func scope(_ contents: AIAssistantChatContents) -> String {
        return AIShortcutStore.scope(peer: chats?.store.conversation(contents.conversationId)?.peer, conversation: contents.conversationId)
    }

    func chat(_ contents: AIAssistantChatContents) -> (title: String, id: Int64)? {
        guard let peer = chats?.store.conversation(contents.conversationId)?.peer else {
            return nil
        }
        let title = contents.companion.map { $0.displayTitle } ?? chats?.store.conversation(contents.conversationId)?.title ?? ""
        return (title, peer)
    }

    private static let hiddenKey = "aiAssistantShortcutChipsHidden"

    private var chipsHidden: Bool {
        get {
            return UserDefaults.standard.bool(forKey: AIAssistantShortcuts.hiddenKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: AIAssistantShortcuts.hiddenKey)
            changed()
        }
    }

    private func hasChat(_ contents: AIAssistantChatContents) -> Bool {
        return AIAssistantProtectedChat.chipsHaveChat(chat(contents) != nil, protected: contents.protectedChat)
    }

    private func storedChips(_ contents: AIAssistantChatContents) -> [AIShortcutChip] {
        return store.chips(in: scope(contents), hasChat: hasChat(contents))
    }

    func chips(_ contents: AIAssistantChatContents) -> Signal<[ChatCustomActionChip], NoError> {
        return version.get() |> deliverOnMainQueue |> map { [weak self, weak contents] _ -> [ChatCustomActionChip] in
            guard let self, let contents, !self.chipsHidden else {
                return []
            }
            let scope = self.scope(contents)
            return self.storedChips(contents).map { chip in
                self.chip(chip, contents: contents, scope: scope)
            }
        }
    }

    func menuItems(_ contents: AIAssistantChatContents) -> [ContextMenuItem] {
        var items: [ContextMenuItem] = []
        if !storedChips(contents).isEmpty {
            items.append(ContextMenuItem(chipsHidden ? L.aiAssistant.shortcutsShowShortcuts : L.aiAssistant.shortcutsHideShortcuts, handler: { [weak self] in
                guard let self else {
                    return
                }
                self.chipsHidden = !self.chipsHidden
            }, itemImage: "menu_apps"))
        }
        items.append(ContextMenuItem(L.aiAssistant.shortcutsNewShortcut, handler: { [weak self, weak contents] in
            self?.chipsHidden = false
            self?.edit(nil, window: contents?.floatingWindow)
        }, itemImage: "menu_add"))
        items.append(ContextMenuItem(L.aiAssistant.shortcutsShortcutLibrary, handler: { [weak self, weak contents] in
            self?.openLibrary(contents: contents)
        }, itemImage: "menu_folder"))
        return items
    }

    static let messageChipLimit = 8

    func messageChips(_ contents: AIAssistantChatContents, focus: AIAssistantRecord.Quote) -> [ChatCustomActionChip] {
        let scope = self.scope(contents)
        let chips = store.chips(in: scope, hasChat: chat(contents) != nil).filter { $0.kind == .pinned }.prefix(AIAssistantShortcuts.messageChipLimit).map { chip in
            messageChip(chip, scope: scope, run: { [weak self, weak contents] shortcut in
                guard let self, let contents else {
                    return
                }
                self.run(shortcut, contents: contents, focus: focus)
            })
        }
        return chips + [addChip(contents: contents)]
    }

    func messageChip(_ chip: AIShortcutChip, scope: String, run: @escaping (AIShortcut) -> Void) -> ChatCustomActionChip {
        let shortcut = chip.shortcut
        return ChatCustomActionChip(id: shortcut.id, title: shortcut.title, icon: shortcut.displayIcon, iconFileId: shortcut.iconFileId, style: chip.kind == .pinned ? .pinned : .suggested, isRunning: runners[key(shortcut.id, scope)] != nil, tap: { [weak self] _ in
            guard let self, self.runners[self.key(shortcut.id, scope)] == nil else {
                return
            }
            run(shortcut)
        })
    }

    func addChip(contents: AIAssistantChatContents?) -> ChatCustomActionChip {
        return ChatCustomActionChip(id: "add", title: "", icon: "", style: .add, tap: { [weak self, weak contents] _ in
            self?.openLibrary(contents: contents)
        })
    }

    private func chip(_ chip: AIShortcutChip, contents: AIAssistantChatContents, scope: String) -> ChatCustomActionChip {
        let shortcut = chip.shortcut
        let isRunning = runners[key(shortcut.id, scope)] != nil
        return ChatCustomActionChip(id: shortcut.id, title: shortcut.title, icon: shortcut.displayIcon, iconFileId: shortcut.iconFileId, style: chip.kind == .pinned ? .pinned : .suggested, isRunning: isRunning, tap: { [weak self, weak contents] _ in
            guard let self, let contents else {
                return
            }
            if self.runners[self.key(shortcut.id, scope)] == nil {
                self.chipsHidden = true
            }
            self.run(shortcut, contents: contents)
        }, menu: { [weak self, weak contents] view in
            guard let self, let contents else {
                return []
            }
            return self.menu(shortcut, kind: chip.kind, contents: contents, scope: scope, from: view)
        })
    }

    private func menu(_ shortcut: AIShortcut, kind: AIShortcutChip.Kind, contents: AIAssistantChatContents, scope: String, from source: InteractionContentAnchor.Region) -> [ContextMenuItem] {
        let rect = source.rect
        let region: () -> ModalMorphRegion? = { [weak view = source.view] in
            view.map { ModalMorphRegion(view: $0, rect: rect) }
        }
        let data: Value = .record(["pinned": .bool(kind == .pinned), "running": .bool(runners[key(shortcut.id, scope)] != nil)])
        return LoomMenuHost.items("ai.shortcut.menu", bundle: .module, data: data) { [weak self, weak contents] id in
            guard let self, let contents else {
                return
            }
            switch id.asString {
            case "stop":
                self.stop(shortcut.id, scope: scope)
            case "edit":
                self.edit(shortcut, window: contents.floatingWindow, morphRegion: region)
            case "library":
                self.openLibrary(contents: contents, morphRegion: region)
            case "delete":
                if let window = contents.window() {
                    self.confirmDelete(shortcut, window: window)
                }
            case "keep":
                AIShortcutChipMenu.apply(.keep, to: shortcut, in: scope, store: self.store)
                self.changed()
            case "hide":
                AIShortcutChipMenu.apply(.hide, to: shortcut, in: scope, store: self.store)
                self.changed()
            case "remove":
                AIShortcutChipMenu.apply(.remove, to: shortcut, in: scope, store: self.store)
                self.changed()
            default:
                break
            }
        }
    }

    func confirmDelete(_ shortcut: AIShortcut, window: Window, done: (() -> Void)? = nil) {
        LoomAppUI.ask(AIShortcutChipMenu.deleteInformation(shortcut, store: store), title: L.aiAssistant.shortcutsDeleteShortcut(shortcut.title), ok: L.aiAssistant.shortcutsDelete, plain: true, for: window) { [weak self] answer in
            guard answer.ok else { return }
            self?.store.delete(shortcut.id)
            self?.changed()
            done?()
        }
    }

    func learn(_ text: String, contents: AIAssistantChatContents) {
        let scope = self.scope(contents)
        let hasChat = self.hasChat(contents)
        let before = store.suggestions(in: scope, hasChat: hasChat).map(\.id)
        store.learn(text, in: scope)
        if store.suggestions(in: scope, hasChat: hasChat).map(\.id) != before {
            changed()
        }
    }

    func observe(_ action: String, params: [String: Any], conversation: Int32) {
        let peer = chats?.store.conversation(conversation)?.peer
        let scope = AIShortcutStore.scope(peer: peer, conversation: conversation)
        let before = store.suggestions(in: scope, hasChat: peer != nil)
        store.observe(action: action, params: params, in: scope)
        if store.suggestions(in: scope, hasChat: peer != nil) != before {
            changed()
        }
    }

    private func key(_ id: String, _ scope: String) -> String {
        return scope + "|" + id
    }

    func isRunning(in contents: AIAssistantChatContents) -> Bool {
        guard !runners.isEmpty else {
            return false
        }
        let prefix = scope(contents) + "|"
        return runners.keys.contains { $0.hasPrefix(prefix) }
    }

    func stop(_ id: String, scope: String) {
        runners[key(id, scope)]?.cancel()
    }

    func run(_ shortcut: AIShortcut, contents: AIAssistantChatContents, focus picked: AIAssistantRecord.Quote? = nil, done: ((AIShortcutOutcome) -> Void)? = nil) {
        let scope = self.scope(contents)
        let runKey = key(shortcut.id, scope)
        if let running = runners[runKey] {
            running.cancel()
            done?(.cancelled)
            return
        }
        if let problem = AIShortcutScript.check(shortcut.script, tools: LocalAgentCatalog.tools) {
            contents.shortcutNote(L.aiAssistant.shortcutsCannotRun(shortcut.displayIcon, shortcut.title, problem.description))
            done?(.failed(line: problem.line, message: problem.message))
            return
        }
        if shortcut.needsReview == true {
            guard let window = contents.window() else {
                done?(.cancelled)
                return
            }
            LoomAppUI.ask(L.aiAssistant.shortcutsReviewInformation(shortcut.script), title: L.aiAssistant.shortcutsReviewHeader(shortcut.title), ok: L.aiAssistant.shortcutsContinue, plain: true, for: window) { [weak self, weak contents] answer in
                guard answer.ok else {
                    done?(.cancelled)
                    return
                }
                guard let self, let contents else {
                    return
                }
                var reviewed = shortcut
                reviewed.needsReview = nil
                let saved = self.store.save(reviewed)
                self.changed()
                self.run(saved, contents: contents, focus: picked, done: done)
            }
            return
        }
        let focus = picked ?? contents.takeShortcutFocus()
        if let protectedChat = contents.protectedChat, protectedChat.blocks(shortcut, focused: focus != nil) {
            contents.shortcutNote(protectedChat.notice)
            done?(.failed(line: 1, message: protectedChat.notice))
            return
        }
        let host = AIAssistantShortcutHost(context: chats?.context, contents: contents, shortcut: shortcut, quote: focus)
        let runner = AIShortcutRunner(shortcut: shortcut, chat: chat(contents), host: host, focus: focus)
        runners[runKey] = runner
        if AIShortcutScript.usesModel(shortcut.script) {
            host.announce()
        }
        changed()
        runner.start { [weak self, weak contents] outcome in
            guard let self else {
                return
            }
            self.runners.removeValue(forKey: runKey)
            self.changed()
            done?(outcome)
            guard let contents else {
                return
            }
            switch outcome {
            case let .finished(result):
                let quiet = AIShortcutScript.usesModel(shortcut.script) || shortcut.script.contains("say:") || shortcut.script.contains("send:")
                if !quiet {
                    let text = result.trimmingCharacters(in: .whitespacesAndNewlines)
                    contents.shortcutNote("\(shortcut.displayIcon) **\(shortcut.title)**\n\n" + (text.isEmpty ? L.aiAssistant.shortcutsDone : String(text.prefix(4000))))
                }
            case .cancelled:
                break
            case let .failed(line, message):
                contents.shortcutNote(L.aiAssistant.shortcutsStoppedAtStep(shortcut.displayIcon, shortcut.title, Int(line), message))
            }
        }
    }

    func edit(_ shortcut: AIShortcut?, window: Window? = nil, from source: LoomHost? = nil, morphRegion: (() -> ModalMorphRegion?)? = nil) {
        guard let chats else {
            return
        }
        let window = window ?? chats.context.window
        let json = shortcut.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let pinned = shortcut.map { store.isPinned($0.id) } ?? true
        let state: [String: Value] = ["original": .record(["id": .string(shortcut?.id ?? ""), "title": .string(shortcut?.title ?? ""), "json": .string(json), "pinned": .bool(pinned), "icon": .string(shortcut?.icon ?? "")]), "name": .string(shortcut?.title ?? ""), "icon": .string(shortcut?.icon ?? ""), "iconFileId": shortcut?.iconFileId.map { .int(Int($0)) } ?? .null, "script": .string(shortcut?.script ?? ""), "canDelete": .bool(shortcut.map { item in store.shortcuts.contains { $0.id == item.id } } ?? false), "canPickEmoji": .bool(AIAssistantChats.pickEmoji != nil)]
        guard let controller = LoomScreens.modal(
            "ai.shortcut.edit",
            context: chats.context,
            state: state,
            native: ["shortcuts": AIShortcutsBox(context: chats.context, shortcuts: self, contents: nil)]
        ) else {
            return
        }
        screens.append(Weak(controller))
        LoomScreens.present(controller, for: window, source: morphRegion.map(LoomModalSource.region) ?? source.map { view in .region { [weak view] in view.map { .init(host: $0, rect: $0.bounds) } } } ?? .automatic)
    }

    func openLibrary(contents: AIAssistantChatContents?, from source: LoomHost? = nil, morphRegion: (() -> ModalMorphRegion?)? = nil) {
        guard let chats else {
            return
        }
        let window = contents?.floatingWindow ?? chats.context.window
        guard let controller = LoomScreens.modal("ai.shortcut.library", context: chats.context, native: ["shortcuts": AIShortcutsBox(context: chats.context, shortcuts: self, contents: contents)]) else {
            return
        }
        screens.append(Weak(controller))
        LoomScreens.present(controller, for: window, source: morphRegion.map(LoomModalSource.region) ?? source.map { view in .region { [weak view] in view.map { .init(host: $0, rect: $0.bounds) } } } ?? .automatic)
    }

    func closeScreens() -> Int {
        let open = screens.compactMap { $0.value?.modal }
        screens.removeAll()
        open.forEach { $0.close() }
        return open.count
    }

    var changes: Signal<Int, NoError> {
        return version.get()
    }
}

final class AIAssistantShortcutHost: AIShortcutHost {
    private weak var context: (any AccountContextProtocol)?
    private weak var contents: AIAssistantChatContents?
    private let shortcut: AIShortcut
    private var quote: AIAssistantRecord.Quote?
    private var announced: Int32?
    private let focused: Bool

    init(context: (any AccountContextProtocol)?, contents: AIAssistantChatContents, shortcut: AIShortcut, quote: AIAssistantRecord.Quote? = nil) {
        self.context = context
        self.contents = contents
        self.shortcut = shortcut
        self.quote = quote
        self.focused = quote != nil
    }

    private func takeQuote() -> AIAssistantRecord.Quote? {
        defer { quote = nil }
        return quote
    }

    private func takeAnnounced() -> Int32? {
        defer { announced = nil }
        return announced
    }

    func announce() {
        guard announced == nil, let contents else {
            return
        }
        announced = contents.announceShortcut("\(shortcut.displayIcon) \(shortcut.title)", quote: takeQuote())
    }

    func perform(action: String, params: [String: Any], completion: @escaping (Result<Any, LocalAgentActionError>) -> Void) {
        LocalAgentActionService.shared.perform(action: action, params: params, chatKey: contents?.chatKey, completion: completion)
    }

    func ask(_ prompt: String, title: String, completion: @escaping (String?) -> Void) {
        guard let contents else {
            completion(nil)
            return
        }
        contents.askShortcut(prompt, shown: "\(shortcut.displayIcon) \(title)", quote: takeQuote(), announced: takeAnnounced(), focused: focused, completion: completion)
    }

    func write(_ prompt: String, completion: @escaping (String?) -> Void) {
        guard let contents else {
            completion(nil)
            return
        }
        contents.composeShortcut(prompt, shown: "\(shortcut.displayIcon) \(shortcut.title)", quote: takeQuote(), announced: takeAnnounced(), completion: completion)
    }

    func input(_ prompt: String, completion: @escaping (String?) -> Void) {
        guard let window = contents?.window(), let context else {
            completion(nil)
            return
        }
        final class Answer {
            private var completion: ((String?) -> Void)?
            init(_ completion: @escaping (String?) -> Void) { self.completion = completion }
            func finish(_ value: Value) { completion?(value.asString); completion = nil }
            deinit { completion?(nil) }
        }
        let answer = Answer(completion)
        if let controller = LoomScreens.controller(
            "ai.shortcut.input",
            context: context,
            state: ["prompt": .string(prompt)],
            onResult: answer.finish
        ) as? LoomScreenModal {
            controller.screen.titleText = shortcut.title
            LoomScreens.present(controller, for: window)
        }
    }

    func confirm(_ text: String, completion: @escaping (Bool) -> Void) {
        guard let window = contents?.window() else {
            completion(false)
            return
        }
        LoomAppUI.ask(text, title: shortcut.title, ok: L.aiAssistant.shortcutsContinue, plain: true, for: window) { answer in
            completion(answer.ok)
        }
    }

    func say(_ text: String) {
        contents?.shortcutNote(text)
    }
}

public extension AIAssistantChats {
    static var pickEmoji: ((any AccountContextProtocol, LoomHost, @escaping (String, Int64?) -> Void) -> Void)?

    static func shortcutLibrary(context: any AccountContextProtocol) -> (store: AIShortcutStore, changed: () -> Void) {
        let shortcuts = shared(context: context).shortcuts
        return (shortcuts.store, { [weak shortcuts] in
            shortcuts?.changed()
        })
    }

    static func runShortcut(context: any AccountContextProtocol, id: String, peer: Int64, completion: @escaping (Result<AIShortcutOutcome, LocalAgentActionError>) -> Void) {
        let chats = shared(context: context)
        guard let conversation = chats.store.conversation(peer: peer) else {
            completion(.failure(.failed(L.aiAssistant.shortcutsConversationRequired)))
            return
        }
        let contents = chats.contents(conversation.id)
        let scope = chats.shortcuts.scope(contents)
        guard let shortcut = chats.shortcuts.store.shortcut(id) ?? chats.shortcuts.store.suggestion(id, in: scope) else {
            completion(.failure(.invalid(L.aiAssistant.shortcutsShortcutNotFound(id))))
            return
        }
        chats.shortcuts.run(shortcut, contents: contents, done: { outcome in
            completion(.success(outcome))
        })
    }

    static func showShortcutScreen(context: any AccountContextProtocol, screen: String) -> Int {
        let shortcuts = shared(context: context).shortcuts
        let closed = shortcuts.closeScreens()
        switch screen {
        case "library":
            shortcuts.openLibrary(contents: nil)
        case "editor":
            shortcuts.edit(nil)
        default:
            break
        }
        return closed
    }
}
