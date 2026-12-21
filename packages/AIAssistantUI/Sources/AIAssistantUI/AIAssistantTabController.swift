import Foundation
import InputDataUI
import LocalAgent
import LoomCore
import LoomAppKit; import FoundationUtils
import LoomTelegram
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

private struct AIAssistantTabPresentation: Encodable {
    var floatingAvailable: Bool, floatingShown: Bool, bottomInset: CGFloat
    static func live(bottomInset: CGFloat = 0) -> Self { Self(floatingAvailable: AIFloatingAssistant.isAvailable, floatingShown: AIFloatingAssistant.isShown, bottomInset: bottomInset) }
    var record: Value { (try? LoomValueEncoder.encode(self)) ?? .null }
}

private struct AIAssistantSidebarDrag {
    let section: String, frame: CGRect, startY: CGFloat?
    private(set) var geometry: Value = .null
    mutating func update(in view: LoomView, dy: CGFloat, visible: [String], call: LoomCall) {
        let headers: [Value] = visible.compactMap { k in view.element(id: "section:" + k).map { let r = view.rect(of: $0); return .record(["key": .string(k), "top": .double(r.minY), "middle": .double(r.midY)]) } }
        let endY = view.element(id: "sidebar-end").map { view.rect(of: $0).minY }
        geometry = .record(["section": .string(section), "top": .double(frame.minY), "width": .double(frame.width), "height": .double(frame.height), "startY": .double(startY ?? frame.midY), "dy": .double(dy), "headers": .list(headers), "endY": endY.map { Value.double(Double($0)) } ?? .null])
        call.send("sectionDrag", [geometry])
    }
}

final class AIAssistantSidebarHost {
    let context: any AccountContextProtocol, chats: AIAssistantChats, images: any LoomPeerAvatarSource
    var animatedAvatars: [String: (LocalAgentAvatar, TelegramMediaFile)] = [:]
    var onAvatarFinished: ((String) -> Void)?
    private var drag: AIAssistantSidebarDrag?, editDisposable = MetaDisposable()

    init(context: any AccountContextProtocol, chats: AIAssistantChats) {
        chats.pruneEmptyChats()
        self.context = context; self.chats = chats
        let symbolImages = AIAssistantSidebarSymbols.shared.imageSource(fallback: (context as? LoomUIContextProviding)?.loomImages)
        self.images = LoomPeerAvatars.make(account: context.account, fallback: symbolImages, placeholderFont: { _ in .avatar(8) })
    }
    deinit { editDisposable.dispose() }

    func dragSection(_ section: String, dy: CGFloat, ended: Bool, visible: [String], call: LoomCall) {
        guard let view = call.origin as? LoomView else { return }
        if ended { if let d = drag { Platform.current.cursor.pop(); call.send("sectionDrop", [.string(d.section), d.geometry]) }; drag = nil; return }
        if drag == nil {
            guard abs(dy) > 4, let el = view.element(id: "section:" + section) else { return }
            Platform.current.cursor.push(.closedHand)
            let startY = Platform.current.input.nativeEvent.map { view.convert($0.locationInWindow, from: nil).y - dy }
            drag = AIAssistantSidebarDrag(section: section, frame: view.rect(of: el), startY: startY)
        }
        drag?.update(in: view, dy: dy, visible: visible, call: call)
    }

    func layer(for element: Element) -> LoomHostedLayer? {
        if element.style.image == "sidebar:busy" { return AIAssistantActivityLayer() }
        let prefix = "sidebar:avatar:", img = element.style.image
        guard img.hasPrefix(prefix), let (av, file) = animatedAvatars[String(img.dropFirst(prefix.count))] else { return nil }
        let key = String(img.dropFirst(prefix.count))
        return AIAgentAvatarStickerLayer(account: context.account, file: file, avatar: av, fadesOut: false, finished: { [weak self] in self?.onAvatarFinished?(key) })
    }

    func uiAction(_ op: String, item: Value, value: Value, payload: Any?, call: LoomCall, callback: @escaping (String, Int) -> Void) {
        let id = item.asInt, cid = id.flatMap(Int32.init(exactly:)), window = aiProfileWindow(context, call)
        switch op {
        case "loadHooks": chats.loadHooks()
        case "loadGroups": chats.loadGroups()
        case "refreshHooks": chats.routinesChanged(); chats.loadHooks()
        case "agentRemoved": if let id { chats.agentRemoved(id, removedGroups: (value.asList ?? []).compactMap(\.asInt)) }
        case "newChat": if !value.isTruthy { chats.tabPick = nil }; chats.newChat(project: item.asString)
        case "temporary": chats.tabPick = nil; chats.newTemporaryChat()
        case "openChat": if let cid { chats.tabPick = cid; chats.open(cid) }
        case "openAgent": if let a = payload as? LocalAgentCustomAgent { chats.openAgent(a); chats.tabPick = chats.store.current }
        case "shortcuts": chats.shortcuts.openLibrary(contents: chats.current, from: (call.origin as? LoomView)?.interactionView(id: item.asString ?? "shortcuts"))
        case "askName": showAssistantNameModal(context: context, title: item.text, text: value.text, window: window) { call.send("nameEntered", [.string($0)]) }
        case "addProject": call.send("projectAdded", [chats.addProject(item.text).map(Value.string) ?? .null, value])
        case "removeProject": chats.removeProject(item.text)
        case "rename": if let cid { chats.rename(cid, title: value.text) }
        case "renameGroup": if let cid { chats.renameGroup(cid, name: value.text) }
        case "move": if let cid { chats.move(cid, toProject: value.asString) }
        case "pin": if let cid { chats.setPinned(cid, value.isTruthy) }
        case "chatList": if let cid { chats.setChatList(cid, value.isTruthy) }
        case "agentChatList": if let a = payload as? LocalAgentCustomAgent, let c = chats.chatListConversation(agent: a) { chats.setChatList(c, value.isTruthy) }
        case "profile":
            guard let cid else { return }
            if let a = payload as? LocalAgentCustomAgent { chats.openProfile(agent: a, for: window) } else { chats.openProfile(conversation: cid, for: window) }
        case "agentProfile": if let a = payload as? LocalAgentCustomAgent { chats.openProfile(agent: a, for: window) }
        case "newGroup":
            if let m = LoomScreens.modal("ai.group.create", context: context, state: ["maximum": .int(LocalAgentGroup.maximumMembers)]) {
                m.screen.observe("agentRevision") { _ in callback("reload", 0) }; LoomScreens.present(m, for: window)
            }
        case "editAgent":
            let agent = payload as? LocalAgentCustomAgent
            guard id == nil || agent != nil else { return }
            let save: AIAssistantAgentSave = { [weak self] name, instructions, callNotes, completion in
                self?.editDisposable.set((AIAssistantStoreAgent(id: agent?.id, name: name, instructions: instructions, callNotes: callNotes) |> deliverOnMainQueue).start(next: { [weak self] saved in
                    completion(nil); callback("reload", 0)
                    if agent != nil { self?.chats.agentChanged(saved) } else { self?.chats.openAgent(saved) }
                }, error: completion))
            }
            if let m = LoomScreens.modal(agent != nil ? "ai.agent.basic" : "ai.agent.new", context: context, state: AIAssistantLoomScreens.agentEditorState(for: agent), native: ["save": save]) { LoomScreens.present(m, for: window) }
        case "deleteChat": if let cid { chats.delete(cid) }
        case "deleteGroup": if let cid { chats.deleteGroup(cid) }
        case "deleteRecents":
            for v in item.asList ?? [] { if let c = v.asInt.flatMap(Int32.init(exactly:)), let conv = chats.store.conversation(c), !conv.isMain, conv.chatList != true { chats.delete(c) } }
        case "showTask":
            guard let id, let task = payload as? LocalAgentTask, let m = LoomScreens.controller("ai.task", context: context, state: ["initialTask": task.loomValue], onResult: { if let t = LocalAgentTask(loom: $0) { callback("retryTask", t.id) } }) as? LoomScreenModal else { return }
            m.screen.observe("stopRevision") { _ in callback("reload", 0) }
            LoomScreens.present(m, for: window, source: (call.origin as? LoomView).map { .element("row:tasks:\(id)", in: $0) } ?? .automatic)
        case "showAutomation":
            guard let id, let a = payload as? LocalAgentAutomation, let m = LoomScreens.controller("ai.automation", context: context, state: a.loomState, onResult: { if $0.asString == "deleted" { callback("reload", 0) } }) as? LoomScreenModal else { return }
            m.screen.observe("revision") { _ in callback("reload", 0) }
            LoomScreens.present(m, for: window, source: (call.origin as? LoomView).map { .element("row:automations:\(id)", in: $0) } ?? .automatic)
        case "showHook":
            guard let id, let (hook, titles) = payload as? (LocalAgentHook, [Int64: String]) else { return }
            LoomScreens.present("ai.routine", context: context, native: ["routine": LocalAgentRoutine.hook(hook), "titles": titles], window: window, onResult: { v in
                if LocalAgentRoutine(loom: v) != nil { callback("refreshHooks", 0) } else if v.asString == "delete" { callback("removeHook", id) }
            })
        default: break
        }
    }
}

extension AIAssistantLoomScreens {
    public static func sidebarBinding(call: LoomCall) -> (store: AIAssistantConversations, changes: Signal<Void, NoError>, taskChanges: Signal<Void, NoError>, groupsSupported: Bool, groupsFeature: String, hooks: () -> [LocalAgentHook], isBlank: (Int32) -> Bool, isBusy: (Int32) -> Bool, group: (AIAssistantConversation) -> LocalAgentGroup?, groupPeer: (AIAssistantConversation) -> Peer?, agentPeers: ([LocalAgentCustomAgent]) -> [Int: Peer], settle: () -> Void, updatePeers: ([Peer]) -> Void, setAnimatedAvatars: ([String: (LocalAgentAvatar, TelegramMediaFile)], @escaping (String) -> Void) -> Void, dragSection: (String, CGFloat, Bool, [String], LoomCall) -> Void, observeTab: (Bool, Bool, LoomCall, @escaping (Value) -> Void) -> () -> Void, setTab: (Bool, Bool) -> Void, uiAction: (String, Value, Value, Any?, LoomCall, @escaping (String, Int) -> Void) -> Void)? {
        guard let host: AIAssistantSidebarHost = call.ownerScreen?.hostObject("ai.sidebar") else { return nil }
        let chats = host.chats, context = host.context
        return (
            store: chats.store, changes: chats.changes, taskChanges: chats.taskChanges,
            groupsSupported: AIAssistantChats.groupsSupported, groupsFeature: AIAssistantChats.groupsFeature,
            hooks: { chats.hooks }, isBlank: { chats.isBlank($0) }, isBusy: { chats.isBusy($0) },
            group: { chats.group(for: $0) }, groupPeer: { chats.groupPeer($0) },
            agentPeers: { let p = context.engine.agentPeers($0); DispatchQueue.main.async { chats.agentPeersLoaded(p) }; return p },
            settle: { chats.settleLaunchChat() }, updatePeers: { host.images.update($0) },
            setAnimatedAvatars: { [weak host] map, done in host?.animatedAvatars = map; host?.onAvatarFinished = done },
            dragSection: { [weak host] in host?.dragSection($0, dy: $1, ended: $2, visible: $3, call: $4) },
            observeTab: { isPresentation, active, call, update in
                guard active, let screen = call.assistantScreen else { return {} }
                if !isPresentation { return screen.viewOnStage.start(next: { update(.bool($0)) }).dispose }
                let refresh: () -> Void = { [weak screen] in if let screen { update(AIAssistantTabPresentation.live(bottomInset: screen.containerContentInsets.bottom).record) } }
                let obs = NotificationCenter.default.addObserver(forName: AIFloatingAssistant.visibilityChanged, object: nil, queue: .main) { _ in refresh() }
                let stage = screen.viewOnStage.start(next: { _ in refresh() })
                let layout = (context.layoutValue |> deliverOnMainQueue).start(next: { _ in DispatchQueue.main.async(execute: refresh) })
                return { stage.dispose(); layout.dispose(); NotificationCenter.default.removeObserver(obs) }
            },
            setTab: { isTab, shown in if isTab { chats.tabShown = shown } else if AIFloatingAssistant.isAvailable { AIFloatingAssistant.isShown = shown } },
            uiAction: { [weak host] in host?.uiAction($0, item: $1, value: $2, payload: $3, call: $4, callback: $5) }
        )
    }
}

extension AIAssistantChats {
    public func makeTabController() -> LoomScreenHost? {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let host = AIAssistantSidebarHost(context: context, chats: self)
        let state: [String: Value] = [
            "inTab": .bool(true), "query": .string(""), "collapsed": .list(AIAssistantSidebar.collapsedProjects.sorted().map(Value.string)),
            "expanded": .list([]), "savedOrder": .list(AIAssistantSidebar.savedSectionOrder.map(Value.string)),
            "tabChrome": .bool(true), "tabPresentation": AIAssistantTabPresentation.live().record,
        ]
        let screen = LoomScreens.make(.bundled(id: "ai.sidebar", bundle: .module), environment: environment, account: context, state: state, layers: { [weak host] in host?.layer(for: $0) }, images: host.images) as? LoomScreenController
        _ = screen?.hostObject("ai.sidebar") { host }
        screen?.isEmbeddedPage = true
        screen?.pageInsets = NSEdgeInsets()
        return screen
    }
}
