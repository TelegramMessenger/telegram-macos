import Cocoa
import AlertsUI
import DiceCache
import InputDataUI
import LocalAgent
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

struct AIAgentProfileLegacyState: Equatable {
    var agent: LocalAgentCustomAgent
    var routines: [LocalAgentRoutine] = []
    var groups: [LocalAgentGroup] = []
    var loaded = false
    var titles: [Int64: String] = [:]
    var chatList = false
    var access = ""
    var animation: Int64?
}

func AIAgentRemovalText(name: String, routines: [LocalAgentRoutine], groups: [LocalAgentGroup]) -> String {
    var parts = [L.aiAgent.profileControllerRemovalConfirmation(name)]
    let automations = routines.filter { !$0.isHook }.count
    let hooks = routines.filter { $0.isHook }.count
    var removed: [String] = []
    if automations > 0 {
        removed.append(L.aiAgent.profileControllerRemovedRoutines(automations))
    }
    if hooks > 0 {
        removed.append(L.aiAgent.profileControllerRemovedHooks(hooks))
    }
    if !removed.isEmpty {
        parts.append(L.aiAgent.profileControllerRemovedItems(removed.joined(separator: L.aiAgent.profileControllerAnd)))
    }
    if !groups.isEmpty {
        let emptied = groups.filter { $0.members.count <= 1 }.count
        let leave = groups.count == 1 ? L.aiAgent.profileControllerLeaveGroup(groups[0].name) : L.aiAgent.profileControllerLeaveGroups(groups.count)
        parts.append(emptied > 0 ? leave + L.aiAgent.profileControllerEmptyGroupsDeleted(emptied) : leave)
    }
    return parts.joined(separator: " ")
}

enum AIAgentProfileLoomLibrary {
    static let animationPrefix = "agentAvatarAnim:"

    private final class Session {
        let context: any AccountContextProtocol
        let chats: AIAssistantChats
        let navigation: AIProfileNavigation
        let openGroup: (LocalAgentGroup) -> Void
        let agentId: Int
        let accessKey: String
        let playback = AIAgentAvatarPlayback()
        let service = AIAssistantService.shared
        let actionsDisposable = DisposableSet()
        let loadDisposable = MetaDisposable()
        var reloadItem: DispatchWorkItem?
        var reportedError = false
        var loadError = ""
        var state: AIAgentProfileLegacyState
        var publish: ((Value) -> Void)?

        init(context: any AccountContextProtocol, chats: AIAssistantChats, agent: LocalAgentCustomAgent, navigation: AIProfileNavigation, openGroup: @escaping (LocalAgentGroup) -> Void) {
            self.context = context
            self.chats = chats
            self.navigation = navigation
            self.openGroup = openGroup
            self.agentId = agent.id
            self.accessKey = AIAgentAccess.key(agent: agent.id)
            var initial = AIAgentProfileLegacyState(agent: agent)
            initial.chatList = chats.store.conversation(agent: agent.id)?.chatList == true
            initial.access = accessSummary(AIAgentAccessStore.shared.access(for: accessKey))
            self.state = initial
            actionsDisposable.add(loadDisposable)
        }

        func send() {
            publish?(AIAgentProfileLoomLibrary.record(state, loadError: loadError))
        }

        func resolveTitles(_ routines: [LocalAgentRoutine]) {
            var ids = Set<Int64>()
            for routine in routines {
                if case let .hook(hook) = routine {
                    ids.formUnion(hook.chats ?? [])
                }
            }
            let missing = ids.subtracting(Set(state.titles.keys))
            guard !missing.isEmpty else {
                return
            }
            actionsDisposable.add((AIRoutineChatTitles(context: context, ids: missing) |> deliverOnMainQueue).start(next: { [weak self] titles in
                guard let self else { return }
                self.state.titles.merge(titles, uniquingKeysWith: { _, new in new })
                self.send()
            }))
        }

        func load() {
            let id = agentId
            loadDisposable.set((service.perform { $0.agentProfile(id: id) } |> deliverOnMainQueue).start(next: { [weak self] profile in
                guard let self else { return }
                if self.state.agent.avatar != profile.agent.avatar {
                    self.state.animation = nil
                }
                self.state.agent = profile.agent
                self.state.routines = profile.routines
                self.state.groups = profile.groups
                self.state.loaded = true
                self.send()
                self.resolveTitles(profile.routines)
            }, error: { [weak self] error in
                guard let self, !self.reportedError, !self.state.loaded else {
                    return
                }
                self.reportedError = true
                self.loadError = AIAssistantChatContents.describe(error)
                self.send()
            }))
        }

        func scheduleReload() {
            guard reloadItem == nil else {
                return
            }
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.reloadItem = nil
                self.load()
            }
            reloadItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
        }

        func applyAgent(_ saved: LocalAgentCustomAgent) {
            chats.agentChanged(saved)
            if state.agent.avatar != saved.avatar {
                state.animation = nil
            }
            state.agent = saved
            send()
        }

        func removeRoutine(_ routine: LocalAgentRoutine, onError: @escaping (String) -> Void) {
            state.routines.removeAll { $0.key == routine.key }
            send()
            actionsDisposable.add((service.perform { routine.remove(client: $0) } |> deliverOnMainQueue).start(error: { [weak self] error in
                onError(AIAssistantChatContents.describe(error))
                self?.load()
            }, completed: { [weak self] in
                self?.load()
            }))
        }

        func start(update: @escaping (Value) -> Void) {
            publish = update
            send()
            let emoji = state.agent.avatar.emoji
            actionsDisposable.add((AIAgentAvatarPlayback.resolve([emoji], diceCache: context.diceCache) |> deliverOnMainQueue).start(next: { [weak self] stickers in
                guard let self else { return }
                let currentEmoji = self.state.agent.avatar.emoji
                guard !self.playback.played, let item = AIAgentAvatarPlayback.find(currentEmoji, in: stickers) else {
                    return
                }
                let file = item.file._parse()
                self.playback.file = file
                self.state.animation = file.fileId.id
                self.send()
            }))
            load()
            actionsDisposable.add((chats.taskChanges |> deliverOnMainQueue).start(next: { [weak self] in
                self?.scheduleReload()
            }))
            actionsDisposable.add((chats.changes |> deliverOnMainQueue).start(next: { [weak self] in
                guard let self else { return }
                self.state.chatList = self.chats.store.conversation(agent: self.agentId)?.chatList == true
                self.send()
                self.scheduleReload()
            }))
            actionsDisposable.add((Signal<Void, NoError>.complete() |> suspendAwareDelay(10, queue: .mainQueue()) |> then(.single(())) |> restart).start(next: { [weak self] in
                self?.load()
            }))
        }

        func openEdit() {
            let current = state.agent
            let saved: (LocalAgentCustomAgent) -> Void = { [weak self] saved in
                self?.applyAgent(saved)
            }
            if let screen = LoomScreens.controller(
                "ai.agent.edit",
                context: context,
                native: ["agent": current, "saved": saved]
            ) as? LoomScreenController {
                navigation.push(screen)
            }
        }

        func openRoutine(key: String) {
            guard let current = state.routines.first(where: { $0.key == key }) else {
                return
            }
            guard let editor = AIRoutineEditorController(context: context, routine: current, titles: state.titles, saved: { [weak self] saved in
                guard let self else { return }
                self.state.routines = self.state.routines.map { $0.key == saved.key ? saved : $0 }
                self.send()
                self.chats.routinesChanged()
                self.load()
            }, delete: { [weak self] routine in
                guard let self else { return }
                self.removeRoutine(routine, onError: { [weak self] error in
                    guard let self else { return }
                    alert(for: bestWindow(self.context, nil), info: error)
                })
            }) else {
                return
            }
            navigation.push(editor)
        }

        func toggleRoutine(key: String, onError: @escaping (String) -> Void) {
            guard let current = state.routines.first(where: { $0.key == key }) else {
                return
            }
            let paused = !current.paused
            state.routines = state.routines.map { $0.key == key ? $0.withPaused(paused) : $0 }
            send()
            actionsDisposable.add((service.perform { current.pause(paused, client: $0) } |> deliverOnMainQueue).start(error: { [weak self] error in
                onError(AIAssistantChatContents.describe(error))
                self?.load()
            }, completed: { [weak self] in
                self?.chats.routinesChanged()
                self?.load()
            }))
        }

        func openInstructions() {
            let current = state.agent
            let state: [String: Value] = [
                "agentId": .int(current.id),
                "name": .string(current.name),
                "instructions": .string(current.instructions),
            ]
            if let screen = LoomScreens.controller("ai.agent.instructions", context: context, state: state, onResult: { [weak self] value in
                if let saved = LocalAgentCustomAgent(loom: value) {
                    self?.applyAgent(saved)
                }
            }) as? LoomScreenController {
                navigation.push(screen)
            }
        }

        func setSpeed(_ speed: String, onError: @escaping (String) -> Void) {
            let current = state.agent
            guard current.speed != speed else {
                return
            }
            let id = agentId
            actionsDisposable.add((service.perform { $0.saveAgent(id: id, name: current.name, instructions: current.instructions, avatar: nil, speed: speed) } |> deliverOnMainQueue).start(next: { [weak self] saved in
                self?.applyAgent(saved)
            }, error: { error in
                onError(AIAssistantChatContents.describe(error))
            }))
        }

        func openAccess() {
            let current = state.agent
            if let controller = LoomScreens.controller("ai.access.agent", context: context, state: ["key": .string(accessKey)]) as? LoomScreenController {
                controller.titleText = current.name
                controller.doneTitleKey = "Navigation.Done"
                let changed = { [weak self] in
                    guard let self else { return }
                    self.state.access = accessSummary(AIAgentAccessStore.shared.access(for: self.accessKey))
                    self.send()
                }
                controller.observe("access") { _ in changed() }
                controller.observe("folders") { _ in changed() }
                AIAssistantProtectedScreens.protect(controller)
                navigation.push(controller)
            }
        }

        func removeAgent(onError: @escaping (String) -> Void) {
            let id = agentId
            actionsDisposable.add((service.perform { $0.removeAgent(id: id) } |> deliverOnMainQueue).start(next: { [weak self] removed in
                guard let self else { return }
                self.chats.agentRemoved(id, removedGroups: removed.groups)
                self.chats.routinesChanged()
                self.navigation.close()
            }, error: { error in
                onError(AIAssistantChatContents.describe(error))
            }))
        }

        func dispose() {
            reloadItem?.cancel()
            reloadItem = nil
            actionsDisposable.dispose()
            publish = nil
        }
    }

    static func record(_ state: AIAgentProfileLegacyState, loadError: String = "") -> Value {
        let trimmed = state.agent.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        let preview = trimmed.isEmpty ? "" : String(trimmed.prefix(140)).replacingOccurrences(of: "\n", with: " ")
        let animationKey = state.animation.map {
            "\(animationPrefix)\($0):\(state.agent.avatar.emoji):\(state.agent.avatar.palette):\(state.agent.avatar.shape)"
        } ?? ""
        let routineRecords: [Value] = state.routines.map { routine in
            let iconWidth = Double(AIRoutineText.icon(routine)?.systemSize.width ?? 16)
            return .record([
                "key": .string(routine.key),
                "title": .string(AIRoutineText.title(routine)),
                "desc": .string(AIRoutineText.schedule(routine, titles: state.titles)),
                "symbol": .string(AIRoutineText.symbol(routine)),
                "iconWidth": .double(iconWidth),
                "paused": .bool(routine.paused),
                "isHook": .bool(routine.isHook),
            ])
        }
        let groupRecords: [Value] = state.groups.map { group in
            return .record([
                "id": .int(group.id),
                "name": .string(group.name),
                "avatar": .string(aiProfileAvatarName(group.avatar, row: true)),
                "memberCount": .int(group.members.count),
                "isLead": .bool(group.lead == state.agent.id),
                "onlyMember": .bool(group.members.count <= 1),
            ])
        }
        return .record([
            "ready": .bool(true),
            "id": .int(state.agent.id),
            "name": .string(state.agent.name),
            "role": .string(state.agent.role),
            "avatar": .string(aiProfileAvatarName(state.agent.avatar)),
            "animation": .string(animationKey),
            "instructionsPreview": .string(preview),
            "speed": .string(state.agent.speed),
            "access": .string(state.access),
            "chatList": .bool(state.chatList),
            "loaded": .bool(state.loaded),
            "routines": .list(routineRecords),
            "groups": .list(groupRecords),
            "loadError": .string(loadError),
        ])
    }

    static func make(context: any AccountContextProtocol, chats: AIAssistantChats, agent: LocalAgentCustomAgent, navigation: AIProfileNavigation, openGroup: @escaping (LocalAgentGroup) -> Void) -> (libraries: LoomLibraries, images: LoomImageSource, layers: LoomHostedLayerFactory) {
        let libraries = LoomLibraries([LoomTelegramLibraries.aiAgentProfile])
        let session = Session(context: context, chats: chats, agent: agent, navigation: navigation, openGroup: openGroup)

        libraries.implementSource("aiAgentProfile.state") { _, _, update in
            session.start(update: update)
            return {
                session.dispose()
            }
        }

        libraries.implementAction("aiAgentProfile.message") { _, _ in
            let current = session.state.agent
            session.navigation.close()
            session.chats.openAgent(current)
        }

        libraries.implementAction("aiAgentProfile.edit") { _, _ in
            session.openEdit()
        }

        libraries.implementAction("aiAgentProfile.openRoutine") { args, _ in
            guard let key = args.first?.asString else { return }
            session.openRoutine(key: key)
        }

        libraries.implementAction("aiAgentProfile.toggleRoutine") { args, call in
            guard args.count == 2, let key = args[1].asString else { return }
            let event = args[0].text
            session.toggleRoutine(key: key, onError: { error in
                call.send(event, [.string(error)])
            })
        }

        libraries.implementAction("aiAgentProfile.removeRoutine") { args, call in
            guard args.count == 2, let key = args[1].asString, let routine = session.state.routines.first(where: { $0.key == key }) else {
                return
            }
            let event = args[0].text
            session.removeRoutine(routine, onError: { error in
                call.send(event, [.string(error)])
            })
        }

        libraries.implementAction("aiAgentProfile.addRoutine") { _, _ in
            let current = session.state.agent
            session.navigation.close()
            session.chats.openAgent(current, draft: L.aiAgent.profileControllerDailyScheduleDraft)
        }

        libraries.implementAction("aiAgentProfile.editInstructions") { _, _ in
            session.openInstructions()
        }

        libraries.implementAction("aiAgentProfile.setSpeed") { args, call in
            guard args.count == 2, let speed = args[1].asString, !speed.isEmpty else {
                return
            }
            let event = args[0].text
            session.setSpeed(speed, onError: { error in
                call.send(event, [.string(error)])
            })
        }

        libraries.implementAction("aiAgentProfile.openAccess") { _, _ in
            session.openAccess()
        }

        libraries.implementAction("aiAgentProfile.toggleChatList") { _, _ in
            let current = session.state.agent
            guard let conversation = session.chats.store.conversation(agent: session.agentId)?.id ?? session.chats.chatListConversation(agent: current) else {
                return
            }
            let shown = !(session.chats.store.conversation(conversation)?.chatList == true)
            session.chats.setChatList(conversation, shown)
            session.state.chatList = shown
            session.send()
        }

        libraries.implementAction("aiAgentProfile.openGroup") { args, _ in
            guard let id = args.first?.asInt, let group = session.state.groups.first(where: { $0.id == id }) else {
                return
            }
            session.openGroup(group)
        }

        libraries.implementAction("aiAgentProfile.delete") { args, call in
            guard let event = args.first?.asString else {
                return
            }
            session.removeAgent(onError: { error in
                call.send(event, [.string(error)])
            })
        }

        let layers: LoomHostedLayerFactory = { [weak session] element in
            guard let session, element.style.image.hasPrefix(animationPrefix), let file = session.playback.file else {
                return nil
            }
            return AIAgentAvatarStickerLayer(account: session.context.account, file: file, avatar: session.state.agent.avatar, fadesOut: true, playback: session.playback, finished: { [weak session] in
                guard let session else { return }
                session.state.animation = nil
                session.send()
            })
        }

        return (libraries, AIAgentAvatarLoomImages(), layers)
    }
}
