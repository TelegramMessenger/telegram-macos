import CoreGraphics
import Foundation
import InputDataUI
import LocalAgent
import LoomCore
import LoomAppKit; import FoundationUtils
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public struct AIAssistantWidgetHooks {
    public var renderHTMLWidgetSnapshot: (String, String?, Int32, Int32, TelegramPresentationTheme, String, @escaping (CGImage?, CGSize) -> Void) -> Void = { _, _, _, _, _, _, completion in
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

private final class AIShortcutsBox {
    let context: any AccountContextProtocol
    let shortcuts: AIAssistantShortcuts
    weak var contents: AIAssistantChatContents?
    init(context: any AccountContextProtocol, shortcuts: AIAssistantShortcuts, contents: AIAssistantChatContents?) {
        self.context = context; self.shortcuts = shortcuts; self.contents = contents
    }
}

private final class AIProfileBox {
    let context: any AccountContextProtocol, chats: AIAssistantChats, navigation: AIProfileNavigation?
    var agent: LocalAgentCustomAgent?, group: LocalAgentGroup?
    let playback = AIAgentAvatarPlayback()
    var onAnimFinished: (() -> Void)?
    init(context: any AccountContextProtocol, chats: AIAssistantChats, navigation: AIProfileNavigation?, agent: LocalAgentCustomAgent? = nil, group: LocalAgentGroup? = nil) {
        self.context = context; self.chats = chats; self.navigation = navigation; self.agent = agent; self.group = group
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
func aiProfileWindow(_ context: any AccountContextProtocol, _ call: LoomCall) -> Window { bestWindow(context, call.assistantScreen) }
func showAssistantNameModal(context: any AccountContextProtocol, title: @autoclosure () -> String, text: String, window: @autoclosure () -> Window, onResult: @escaping (String) -> Void) {
    if let modal = LoomScreens.controller("ai.name", context: context, state: ["text": .string(text)], onResult: { if let name = $0.asString { onResult(name) } }) as? LoomScreenModal {
        modal.screen.titleText = title(); LoomScreens.present(modal, for: window())
    }
}

private final class AIAgentSaveBox {
    let save: AIAssistantAgentSave
    init(save: @escaping AIAssistantAgentSave) { self.save = save }
}

public enum AIAssistantLoomScreens {
    public static func saveAgentEditor(call: LoomCall, name: String, instructions: String, callNotes: Bool, completion: @escaping (LocalAgentError?) -> Void) {
        (call.ownerScreen?.hostObject("ai.agentSave") as AIAgentSaveBox?)?.save(name, instructions, callNotes, completion)
    }

    public static func sidebarSymbol(_ name: String, _ size: Double, _ maxWidth: Double, _ color: String) -> Value {
        AIAssistantSidebarSymbols.shared.record(name: name, size: CGFloat(size), maxWidth: CGFloat(maxWidth), color: color)
    }

    public static func openAgentCreator(context: any AccountContextProtocol, call: LoomCall, event: String) {
        guard let screen = call.ownerScreen, let window = screen.loomView?.window as? Window else { return }
        let disposable = MetaDisposable()
        var saving = false
        let save: AIAssistantAgentSave = { name, instructions, callNotes, completion in
            guard !saving else { return }
            saving = true
            disposable.set(AIAssistantStoreAgent(id: nil, name: name, instructions: instructions, callNotes: callNotes).start(next: { saved in
                completion(nil); call.send(event, [.int(saved.id)])
            }, error: { saving = false; completion($0) }))
        }
        guard let modal = LoomScreens.modal("ai.agent.new", context: context, state: agentEditorState(for: nil), native: ["save": save]) else { return }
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
        guard let box: AIShortcutsBox = call.ownerScreen?.hostObject("ai.shortcuts") else { return nil }
        let shortcuts = box.shortcuts
        return (
            store: shortcuts.store,
            changes: shortcuts.changes,
            changed: { shortcuts.changed() },
            hasContents: { [weak box] in box?.contents != nil },
            hasChat: { [weak box] in box?.contents.flatMap { shortcuts.chat($0) } != nil },
            edit: { [weak box] shortcut, anchorId, call in
                guard let box else { return }
                shortcuts.edit(shortcut, window: box.contents?.floatingWindow ?? box.context.window, from: (call.origin as? LoomView)?.interactionView(id: anchorId))
            },
            run: { [weak box] shortcut in
                if let contents = box?.contents { shortcuts.run(shortcut, contents: contents) }
            }
        )
    }

    public static func profileBinding(call: LoomCall) -> (store: AIAssistantConversations, changes: Signal<Void, NoError>, taskChanges: Signal<Void, NoError>, chatAgents: (Int64) -> [Int], chatAgentHooks: (Int, Int64) -> [LocalAgentHook], agentName: (Int) -> String?, addAgent: (Int, Int64, Int32, @escaping (String?) -> Void) -> Void, removeAgent: (Int, Int64, @escaping (String?) -> Void) -> Void, chatAction: (String, Int32, Value, LoomCall) -> Void, agentAction: (String, LocalAgentCustomAgent?, LocalAgentGroup?, [Int], String?, LoomCall) -> Void, askName: (String, String, LoomCall, @escaping (String) -> Void) -> Void, deleteGroup: (Int32, @escaping (Bool) -> Void) -> Bool, openNav: (String, [String: Value], [String: Any], ((Value) -> Void)?) -> Bool, openAccess: (String, String, @escaping () -> Void) -> Void, close: () -> Void, showError: (LocalAgentError) -> Void, setAnimation: (TelegramMediaFile?, @escaping () -> Void) -> Bool, agent: LocalAgentCustomAgent?, group: LocalAgentGroup?, missingGroupError: (Int) -> String)? {
        guard let box: AIProfileBox = call.ownerScreen?.hostObject("ai.profile") else { return nil }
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
                guard let nav else { return false }
                nav.open(id, context: context, state: state, native: native, onResult: onResult)
                return true
            },
            openAccess: { key, title, changed in
                if let c = nav?.open("ai.access.agent", context: context, state: ["key": .string(key), "title": .string(title)]) {
                    c.observe("access") { _ in changed() }; c.observe("folders") { _ in changed() }
                }
            },
            close: { nav?.close() },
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

    public static func register() {
        LoomScreenRegistry.registerScreen("ai.dictator", bundle: .module, requiresAccount: true) { _, args in
            guard DictatorInstaller.runsOnThisMac, let provider = args.context as? LoomUIContextProviding else { return nil }
            return LoomScreenConfiguration(images: DictatorArtwork.images(fallback: provider.loomImages), configure: { content in
                guard let modal = content as? LoomScreenModal else { return }
                AIAssistantProtectedScreens.protect(modal)
                AIAssistantProtectedScreens.protect(modal.screen)
            })
        }
        for id in ["ai.connect", "ai.task", "ai.automation", "ai.floating.bubble", AIAssistantDesignCard.screenId, AIAssistantDesignCard.historyScreenId, "ai.floating.panel", "ai.group.create", "ai.agent.instructions", "ai.access", "ai.name", "ai.access.agent", "ai.shortcut.input"] {
            LoomScreenRegistry.register(id, bundle: .module)
        }
        let shortcutsConfig: (LoomUIEnvironment, LoomScreenArguments) -> LoomScreenConfiguration? = { _, arguments in
            guard let context = arguments.context, let shortcuts = arguments.native("shortcuts", as: AIAssistantShortcuts.self) else { return nil }
            let box = AIShortcutsBox(context: context, shortcuts: shortcuts, contents: arguments.native("contents", as: AIAssistantChatContents.self))
            return LoomScreenConfiguration(configure: { _ = (($0 as? LoomScreenModal)?.screen ?? $0 as? LoomScreenController)?.hostObject("ai.shortcuts") { box } })
        }
        LoomScreenRegistry.registerScreen("ai.shortcut.library", bundle: .module, requiresAccount: true, make: shortcutsConfig)
        LoomScreenRegistry.registerScreen("ai.shortcut.edit", bundle: .module, requiresAccount: true, make: shortcutsConfig)
        let agentEditorConfig: (LoomUIEnvironment, LoomScreenArguments) -> LoomScreenConfiguration? = { _, arguments in
            let box = AIAgentSaveBox(save: arguments.native("save", as: AIAssistantAgentSave.self) ?? { _, _, _, completion in completion(nil) })
            return LoomScreenConfiguration(configure: { _ = (($0 as? LoomScreenModal)?.screen ?? $0 as? LoomScreenController)?.hostObject("ai.agentSave") { box } })
        }
        LoomScreenRegistry.registerScreen("ai.agent.basic", bundle: .module, requiresAccount: true, make: agentEditorConfig)
        LoomScreenRegistry.registerScreen("ai.agent.new", bundle: .module, requiresAccount: true, make: agentEditorConfig)
        LoomScreenRegistry.registerScreen("ai.agent.edit", bundle: .module, requiresAccount: true) { _, arguments in
            guard let agent = arguments.native("agent", as: LocalAgentCustomAgent.self) else { return nil }
            let state: [String: Value] = [
                "agentId": .int(agent.id), "name": .string(agent.name), "instructions": .string(agent.instructions),
                "initial": agent.avatar.loomValue, "choices": .list(LocalAgentAvatar.animals.map(Value.string)),
                "palettes": .int(LocalAgentAvatar.palettes), "shapes": .int(LocalAgentAvatar.shapes),
            ]
            let saved = arguments.native("saved", as: ((LocalAgentCustomAgent) -> Void).self)
            return LoomScreenConfiguration(
                state: state,
                images: AIAgentAvatarLoomImages(),
                onResult: saved.map { saved in { if let agent = LocalAgentCustomAgent(loom: $0) { saved(agent) } } },
                configure: AIAssistantProtectedScreens.protect
            )
        }
        LoomScreenRegistry.registerScreen("ai.agent.profile", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context, let agent = arguments.native("agent", as: LocalAgentCustomAgent.self),
                  let navigation = arguments.native("navigation", as: AIProfileNavigation.self) else { return nil }
            let box = AIProfileBox(context: context, chats: AIAssistantChats.shared(context: context), navigation: navigation, agent: agent)
            return LoomScreenConfiguration(layers: { [weak box] in box?.layer(for: $0) }, images: AIAgentAvatarLoomImages(), configure: {
                _ = (($0 as? LoomScreenModal)?.screen ?? $0 as? LoomScreenController)?.hostObject("ai.profile") { box }
                AIAssistantProtectedScreens.protect($0)
            })
        }
        LoomScreenRegistry.registerScreen("ai.routine", bundle: .module, requiresAccount: true) { _, arguments in
            guard let routine = arguments.native("routine", as: LocalAgentRoutine.self), let titles = arguments.native("titles", as: [Int64: String].self) else { return nil }
            let meta: [String: Value] = arguments.native("navigation", as: AIProfileNavigation.self) == nil ? ["presentation": .string("modal"), "width": .int(400), "closeButton": .bool(true)] : [:]
            return LoomScreenConfiguration(title: AIRoutineText.title(routine), state: routine.loomState(titles: titles), meta: meta)
        }
        LoomScreenRegistry.registerScreen("ai.chat.profile", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context,
                  let conversation = arguments.native("conversation", as: AIAssistantConversation.self),
                  let navigation = arguments.native("navigation", as: AIProfileNavigation.self) else { return nil }
            let chats = arguments.native("chats", as: AIAssistantChats.self) ?? AIAssistantChats.shared(context: context)
            return profileConfiguration(id: Int(conversation.id), box: AIProfileBox(context: context, chats: chats, navigation: navigation))
        }
        LoomScreenRegistry.registerScreen("ai.group.profile", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context, let group = arguments.native("group", as: LocalAgentGroup.self) else { return nil }
            let chats = arguments.native("chats", as: AIAssistantChats.self) ?? AIAssistantChats.shared(context: context)
            return profileConfiguration(id: group.id, box: AIProfileBox(context: context, chats: chats, navigation: arguments.native("navigation", as: AIProfileNavigation.self), group: group))
        }
        LoomScreenRegistry.registerScreen("ai.settings", bundle: .module, requiresAccount: true) { _, arguments in
            var state: [String: Value] = [:]
            if let initialProvider = arguments.native("initialProvider", as: String.self) {
                state["provider"] = .string(initialProvider)
                state["providerEdited"] = .bool(true)
            } else if arguments.state["provider"] != nil, arguments.state["providerEdited"] == nil {
                state["providerEdited"] = .bool(true)
            }
            return LoomScreenConfiguration(state: state, images: AIAssistantLoomImages(), configure: AIAssistantProtectedScreens.protect)
        }
    }

    private static func profileConfiguration(id: Int, box: AIProfileBox) -> LoomScreenConfiguration {
        LoomScreenConfiguration(state: ["id": .int(id)], images: AIAgentAvatarLoomImages(), configure: {
            _ = (($0 as? LoomScreenModal)?.screen ?? $0 as? LoomScreenController)?.hostObject("ai.profile") { box }
        })
    }
}
