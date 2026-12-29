import PlatformServices
import Foundation
import InputDataUI
import LocalAgent
import LoomCore
import LoomTelegramAPI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramCoreBackend
import TelegramTheme
import TelegramUtils

final class AIShortcutsBox: LoomScreenLibrary, LoomPageBackend {
    let context: any AccountContextProtocol
    let shortcuts: AIAssistantShortcuts
    weak var contents: AIAssistantChatContents?
    init(context: any AccountContextProtocol, shortcuts: AIAssistantShortcuts, contents: AIAssistantChatContents?) {
        self.context = context; self.shortcuts = shortcuts; self.contents = contents
    }

    private static func libraryValue(saved: [AIShortcut], starters: [AIShortcut], pinned: Set<String>, hasContents: Bool, hasChat: Bool) -> Value {
        func row(_ s: AIShortcut) -> Value {
            let steps = try? AIShortcutScript.parse(s.script).get()
            return .record(["id": .string(s.id), "title": .string(s.title), "icon": .string(s.icon), "steps": steps.map { .list($0.map { .string($0.step.keyword) }) } ?? .null, "needsChat": .bool(AIShortcutScript.needsChat(s.script))])
        }
        return .record(["saved": .list(saved.map(row)), "starters": .list(starters.map(row)), "pinned": .record(Dictionary(uniqueKeysWithValues: pinned.map { ($0, .bool(true)) })), "hasContents": .bool(hasContents), "hasChat": .bool(hasChat)])
    }

    func observe(_ requestRead: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case .shortcutLibraryItems = requestRead.fields else { return nil }
        let store = shortcuts.store
        return (shortcuts.changes |> deliverOnMainQueue).start(next: { [weak self] _ in
            guard let self else { return }
            let hasContents = self.contents != nil
            let hasChat = self.contents.flatMap { self.shortcuts.chat($0) } != nil
            emit(LoomAppDataUpdate(Self.libraryValue(saved: store.shortcuts, starters: store.starters, pinned: Set(store.pinned.map(\.id)), hasContents: hasContents, hasChat: hasChat)))
        }).dispose
    }

    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        let store = shortcuts.store
        switch requestAction.fields {
        case .aiSaveShortcut(let inputEvent, let inputOriginal, let inputTitle, let inputIcon, let inputIconFileId, let inputScript, let inputShowInChats):
            let orig = inputOriginal.data(using: .utf8).flatMap { try? JSONDecoder().decode(AIShortcut.self, from: $0) }
            switch AIShortcutEditing.save(orig, title: inputTitle, icon: inputIcon, iconFileId: (inputIconFileId.map { Value.int(Int($0)) } ?? .null).asInt.map(Int64.init), script: inputScript, in: store, showInChats: inputShowInChats, tools: LocalAgentCatalog.tools) {
            case let .failure(p): call.send(inputEvent, [.record(["line": .int(p.line), "message": .string(p.message)])])
            case .success: shortcuts.changed(); call.send(inputEvent, [.string("")])
            }
        case .aiDeleteShortcut(let inputId):
            store.delete(inputId); shortcuts.changed()
        case .shortcutLibraryEdit(let inputId, let inputRow):
            let s = inputId.flatMap { store.shortcut($0) }
            if inputId == nil || s != nil {
                shortcuts.edit(s, window: contents?.floatingWindow ?? context.window, from: .shortcutAnchor((call.origin as? LoomView)?.interactionView(id: inputRow)))
            }
        case .shortcutLibraryRun(let inputId):
            if let contents, let s = store.shortcut(inputId), !AIShortcutScript.needsChat(s.script) || shortcuts.chat(contents) != nil {
                shortcuts.run(s, contents: contents)
            }
        case .shortcutLibrarySetPinned(let inputId, let inputPinned):
            if let s = store.shortcut(inputId) { if inputPinned { store.pin(store.save(s).id) } else { store.unpin(s.id) }; shortcuts.changed() }
        case .shortcutLibraryDuplicate(let inputId, let inputTitle):
            if let s = store.shortcut(inputId) { var c = AIShortcut(title: inputTitle, icon: s.icon, script: s.script); c.iconFileId = s.iconFileId; c.needsReview = s.needsReview; store.save(c); shortcuts.changed() }
        case .shortcutLibraryDelete(let inputId):
            if store.shortcuts.contains(where: { $0.id == inputId }) { store.delete(inputId); shortcuts.changed() }
        case .shortcutLibraryMove(let inputId, let to):
            if store.shortcuts.indices.contains(to), store.shortcuts[to].id != inputId, store.shortcuts.contains(where: { $0.id == inputId }) { store.move(inputId, to: to); shortcuts.changed() }
        default: return false
        }
        return true
    }
}

final class AIProfileBox: LoomBoundLibrary, LoomPageBackend {
    let context: any AccountContextProtocol, chats: AIAssistantChats, navigation: AIProfileNavigation
    var agent: LocalAgentCustomAgent?, group: LocalAgentGroup?
    var chatAgents: [LocalAgentCustomAgent] = []
    var groupState: AIGroupProfileState?
    var agentState: AIAgentProfileState?
    let playback = AIAgentAvatarPlayback()
    var onAnimFinished: (() -> Void)?
    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let navigation: AIProfileNavigation = arguments.native("navigation") else { return nil }
        self.context = context; self.chats = .shared(context: context); self.navigation = navigation
        self.agent = arguments.native("agent"); self.group = arguments.native("group")
    }
    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.images = AIAgentAvatarLoomImages()
        if agent != nil { screen.layers = { [weak self] in self?.layer(for: $0) } }
    }
    func layer(for element: any LoomMediaSlot) -> LoomHostedLayer? {
        guard element.image.hasPrefix("agentAvatarAnim:"), let file = playback.file, let agent else { return nil }
        return AIAgentAvatarStickerLayer(account: context.account, file: file, avatar: agent.avatar, fadesOut: true, playback: playback, finished: { [weak self] in self?.onAnimFinished?() })
    }
}

extension AIProfileNavigation {
    func close() {
        if let host {
            let depth = max(0, host.stack.count - hostDepth)
            for i in 0 ..< depth { host.back(animated: i == depth - 1) }
        } else { modal?.close() }
    }
}

extension LoomCall { var assistantScreen: LoomScreenController? { ownerScreen } }
func aiProfileWindow(_ context: any AccountContextProtocol, _ call: LoomCall) -> PlatformWindow { bestWindow(context, call.assistantScreen) }
func showAssistantNameModal(context: any AccountContextProtocol, title: @autoclosure () -> String, text: String, window: @autoclosure () -> PlatformWindow, onResult: @escaping (String) -> Void) {
    if let modal = LoomScreens.controller("ai.name", context: context, state: ["text": .string(text)], onResult: { if let name = $0.asString { onResult(name) } }) as? LoomScreenModal {
        modal.screen.titleText = title(); LoomScreens.present(modal, for: window())
    }
}

final class AIAgentSaveBox: LoomScreenLibrary {
    let save: AIAssistantAgentSave
    init(_ save: @escaping AIAssistantAgentSave) { self.save = save }
}

public enum AIAssistantLoomScreens {
    public static func saveAgentEditor(call: LoomCall, name: String, instructions: String, callNotes: Bool, completion: @escaping (LocalAgentError?) -> Void) {
        (call.host() as AIAgentSaveBox?)?.save(name, instructions, callNotes, completion)
    }

    public static func sidebarSymbol(_ name: String, _ size: Double, _ maxWidth: Double, _ color: String) -> Value {
        AIAssistantSidebarSymbols.shared.record(name: name, size: CGFloat(size), maxWidth: CGFloat(maxWidth), color: color)
    }

    public static func openAgentCreator(context: any AccountContextProtocol, call: LoomCall, event: String) {
        guard let screen = call.ownerScreen, let window = screen.loomView?.handlerWindow else { return }
        let disposable = MetaDisposable()
        var saving = false
        let save: AIAssistantAgentSave = { name, instructions, callNotes, completion in
            guard !saving else { return }
            saving = true
            disposable.set(AIAssistantStoreAgent(id: nil, name: name, instructions: instructions, callNotes: callNotes).start(next: { saved in
                completion(nil); call.send(event, [.int(saved.id)])
            }, error: { saving = false; completion($0) }))
        }
        guard let modal = LoomScreens.modal("ai.agent.new", context: context, state: agentEditorState(for: nil), native: ["save": AIAgentSaveBox(save)]) else { return }
        modal.onDeinit = { disposable.dispose() }
        LoomScreens.present(modal, for: window)
    }

    public static func createGroup(context: any AccountContextProtocol, call: LoomCall, event: String, name: String, members: [Int]) {
        AIAssistantChats.shared(context: context).createGroup(name: name, members: members) { call.send(event, [$0 ?? .null]) }
    }

    public static func openSettings(_ context: any AccountContextProtocol, provider: String? = nil) {
        let state: [String: Value] = provider.map { ["provider": .string($0), "providerEdited": .bool(true)] } ?? [:]
        LoomScreens.open("ai.settings", context: context, state: state, presentation: .push)
    }

    public static func pickChat(context: any AccountContextProtocol, call: LoomCall, completion: @escaping (PeerId) -> Void) {
        let selection = LoomPeerPicker.present(window: bestWindow(context, call.ownerScreen), context: context, title: L.selectPeers.titleSelectChat, source: .chats(settings: [.contacts, .remote, .groups, .channels, .bots]), limit: 1)
        _ = (selection |> deliverOnMainQueue).start(next: { if let peer = $0.first { completion(peer) } })
    }

    public static func pickEmoji(context: any AccountContextProtocol, call: LoomCall, anchorId: String, completion: @escaping (String, Int64?) -> Void) {
        guard let view = call.origin as? LoomView, let anchor = view.popoverAnchor(id: anchorId), let pick = AIAssistantChats.pickEmoji else { return }
        pick(context, anchor, completion)
    }

    public static func clearHistory(context: any AccountContextProtocol) {
        AIAssistantChatContents.shared(context: context).clearHistory()
    }

    static func agentEditorState(for agent: LocalAgentCustomAgent?, callNotesSupported: Bool = AIAssistantCallRecorder.isSupported) -> [String: Value] {
        var state: [String: Value] = ["callNotesSupported": .bool(callNotesSupported), "callAgentId": AIAssistantCallListener.agentId.map(Value.int) ?? .null]
        if let agent { state["agentId"] = .int(agent.id); state["name"] = .string(agent.name); state["instructions"] = .string(agent.instructions) }
        return state
    }
}
