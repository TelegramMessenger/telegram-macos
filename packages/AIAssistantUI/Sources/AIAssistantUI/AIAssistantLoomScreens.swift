import PlatformServices
import Foundation
import InputDataUI
import LocalAgent
import LoomCore
import FoundationUtils
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public struct AIAssistantWidgetHooks {
    public var renderHTMLWidgetSnapshot: (String, String?, Int32, Int32, TelegramPresentationTheme, String, @escaping (LoomPixelImage?, CGSize) -> Void) -> Void = { _, _, _, _, _, _, completion in
        DispatchQueue.main.async { completion(nil, .zero) }
    }

    public init() {}

    private static var _shared: AIAssistantWidgetHooks?

    public static var shared: AIAssistantWidgetHooks {
        _shared ?? AIAssistantWidgetHooks()
    }

    public static func install(_ hooks: AIAssistantWidgetHooks) {
        assert(Thread.isMainThread, "AIAssistantWidgetHooks.install must be called on the main thread")
        _shared = hooks
    }
}

final class AIShortcutsBox: LoomScreenLibrary {
    let context: any AccountContextProtocol
    let shortcuts: AIAssistantShortcuts
    weak var contents: AIAssistantChatContents?
    init(context: any AccountContextProtocol, shortcuts: AIAssistantShortcuts, contents: AIAssistantChatContents?) {
        self.context = context; self.shortcuts = shortcuts; self.contents = contents
    }
}

final class AIProfileBox: LoomBoundLibrary {
    let context: any AccountContextProtocol, chats: AIAssistantChats, navigation: AIProfileNavigation
    var agent: LocalAgentCustomAgent?, group: LocalAgentGroup?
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
    func layer(for element: Element) -> LoomHostedLayer? {
        guard element.style.image.hasPrefix("agentAvatarAnim:"), let file = playback.file, let agent else { return nil }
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

    public static func pickChat(context: any AccountContextProtocol, call: LoomCall, completion: @escaping (PeerId) -> Void) {
        AIAssistantChatContents.pickChat?(context, bestWindow(context, call.ownerScreen), completion)
    }

    public static func pickEmoji(context: any AccountContextProtocol, call: LoomCall, anchorId: String, completion: @escaping (String, Int64?) -> Void) {
        guard let view = call.origin as? LoomView, let anchor = view.popoverAnchor(id: anchorId), let pick = AIAssistantChats.pickEmoji else { return }
        pick(context, anchor, completion)
    }

    public static func clearHistory(context: any AccountContextProtocol) {
        AIAssistantChatContents.shared(context: context).clearHistory()
    }

    public static func shortcutsBinding(call: LoomCall) -> (store: AIShortcutStore, changes: Signal<Int, NoError>, changed: () -> Void, hasContents: () -> Bool, hasChat: () -> Bool, edit: (AIShortcut?, String, LoomCall) -> Void, run: (AIShortcut) -> Void)? {
        guard let box: AIShortcutsBox = call.host() else { return nil }
        let shortcuts = box.shortcuts
        return (
            store: shortcuts.store,
            changes: shortcuts.changes,
            changed: { shortcuts.changed() },
            hasContents: { [weak box] in box?.contents != nil },
            hasChat: { [weak box] in box?.contents.flatMap { shortcuts.chat($0) } != nil },
            edit: { [weak box] shortcut, anchorId, call in
                guard let box else { return }
                shortcuts.edit(shortcut, window: box.contents?.floatingWindow ?? box.context.window, from: .shortcutAnchor((call.origin as? LoomView)?.interactionView(id: anchorId)))
            },
            run: { [weak box] shortcut in
                if let contents = box?.contents { shortcuts.run(shortcut, contents: contents) }
            }
        )
    }

    public static func profileBinding(call: LoomCall) -> (store: AIAssistantConversations, changes: Signal<Void, NoError>, taskChanges: Signal<Void, NoError>, chatAgents: (Int64) -> [Int], chatAgentHooks: (Int, Int64) -> [LocalAgentHook], agentName: (Int) -> String?, addAgent: (Int, Int64, Int32, @escaping (String?) -> Void) -> Void, removeAgent: (Int, Int64, @escaping (String?) -> Void) -> Void, chatAction: (String, Int32, Value, LoomCall) -> Void, agentAction: (String, LocalAgentCustomAgent?, LocalAgentGroup?, [Int], String?, LoomCall) -> Void, askName: (String, String, LoomCall, @escaping (String) -> Void) -> Void, deleteGroup: (Int32, @escaping (Bool) -> Void) -> Bool, openNav: (String, [String: Value], [String: Any], ((Value) -> Void)?) -> Bool, openAccess: (String, String, @escaping () -> Void) -> Void, close: () -> Void, showError: (LocalAgentError) -> Void, setAnimation: (TelegramMediaFile?, @escaping () -> Void) -> Bool, agent: LocalAgentCustomAgent?, group: LocalAgentGroup?, missingGroupError: (Int) -> String)? {
        guard let box: AIProfileBox = call.host() else { return nil }
        let chats = box.chats, context = box.context, nav = box.navigation
        return (
            store: chats.store, changes: chats.changes, taskChanges: chats.taskChanges,
            chatAgents: { chats.chatAgents($0) }, chatAgentHooks: { chats.chatAgentHooks($0, in: $1) }, agentName: { chats.agentName($0) },
            addAgent: { chats.addAgent($0, toChat: $1, conversation: $2, completion: $3) }, removeAgent: { chats.removeAgent($0, fromChat: $1, completion: $2) },
            chatAction: { op, id, val, call in
                switch op {
                case "rename": chats.rename(id, title: val.text)
                case "open": chats.open(id)
                case "delete": chats.delete(id)
                case "pin": chats.setPinned(id, val.isTruthy)
                case "chatList": chats.setChatList(id, val.isTruthy)
                case "move": chats.move(id, toProject: val.text.isEmpty ? nil : val.text)
                case "newProject": if let p = chats.addProject(val.text) { chats.move(id, toProject: p) }
                case "openAgentProfileById": chats.openProfile(agentId: Int(id), for: aiProfileWindow(context, call))
                default: break
                }
            },
            agentAction: { [weak box] op, agent, group, ids, draft, call in
                switch op {
                case "groupSaved": if let group { chats.groupSaved(group) }
                case "loadGroups": chats.loadGroups()
                case "openAgentProfile": if let agent { chats.openProfile(agent: agent, for: aiProfileWindow(context, call)) }
                case "openAgent": if let agent { if let draft { chats.openAgent(agent, draft: draft) } else { chats.openAgent(agent) } }
                case "agentChanged": if let agent { box?.agent = agent; chats.agentChanged(agent) }
                case "agentRemoved": if let agent { chats.agentRemoved(agent.id, removedGroups: ids) }
                case "routinesChanged": chats.routinesChanged()
                case "toggleChatList":
                    if let agent, let cid = chats.store.conversation(agent: agent.id)?.id ?? chats.chatListConversation(agent: agent) {
                        chats.setChatList(cid, !(chats.store.conversation(cid)?.chatList == true))
                    }
                default: break
                }
            },
            askName: { kind, text, call, done in
                let title = kind == "chat" ? L.aiConversation.profileControllerRenameChat : kind == "project" ? L.aiConversation.profileControllerNewProjectTitle : L.aiConversation.profileControllerRenameGroup
                showAssistantNameModal(context: context, title: title, text: text, window: aiProfileWindow(context, call), onResult: done)
            },
            deleteGroup: { id, done in chats.deleteGroup(id, completion: done); return true },
            openNav: { id, state, native, onResult in
                nav.open(id, context: context, state: (native["routine"] as? LocalAgentRoutine)?.loomState(titles: native["titles"] as? [Int64: String] ?? [:]) ?? state, native: native, onResult: onResult)
                return true
            },
            openAccess: { key, title, changed in
                nav.open("ai.access.agent", context: context, state: ["key": .string(key), "title": .string(title)],
                          observers: ["access": { _ in changed() }, "folders": { _ in changed() }])
            },
            close: { nav.close() },
            showError: { LoomAppUI.info(AIAssistantChatContents.describe($0), plain: true, for: bestWindow(context, nil)) },
            setAnimation: { [weak box] file, finished in
                guard let box, !box.playback.played else { return false }
                box.playback.file = file; box.onAnimFinished = finished; return true
            },
            agent: box.agent, group: box.group, missingGroupError: AIAssistantChats.missingGroupError
        )
    }

    static func agentEditorState(for agent: LocalAgentCustomAgent?, callNotesSupported: Bool = AIAssistantCallRecorder.isSupported) -> [String: Value] {
        var state: [String: Value] = ["callNotesSupported": .bool(callNotesSupported), "callAgentId": AIAssistantCallListener.agentId.map(Value.int) ?? .null]
        if let agent { state["agentId"] = .int(agent.id); state["name"] = .string(agent.name); state["instructions"] = .string(agent.instructions) }
        return state
    }
}
