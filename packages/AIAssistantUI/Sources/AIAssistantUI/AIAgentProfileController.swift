import Cocoa
import Localization
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import GeneralRows
import AlertsUI
import LocalAnimations
import LocalAgent
import DiceCache

private let _id_header = InputDataIdentifier("_id_header")
private let _id_add_routine = InputDataIdentifier("_id_add_routine")
private let _id_instructions = InputDataIdentifier("_id_instructions")
private let _id_speed = InputDataIdentifier("_id_speed")
private let _id_access = InputDataIdentifier("_id_access")
private let _id_chat_list = InputDataIdentifier("_id_chat_list")
private let _id_delete = InputDataIdentifier("_id_delete")
private let _id_name = InputDataIdentifier("_id_name")
private let _id_save = InputDataIdentifier("_id_save")
private let _id_avatar = InputDataIdentifier("_id_avatar")

private func _id_routine(_ routine: LocalAgentRoutine) -> InputDataIdentifier {
    return InputDataIdentifier("_id_routine_\(routine.key)")
}

private func _id_group(_ id: Int) -> InputDataIdentifier {
    return InputDataIdentifier("_id_group_\(id)")
}

enum AIAgentSpeed: String, CaseIterable {
    case auto
    case fast
    case deep

    var title: String {
        switch self {
        case .auto:
            return strings().aiAgentProfileControllerSpeedAuto
        case .fast:
            return strings().aiAgentProfileControllerSpeedFast
        case .deep:
            return strings().aiAgentProfileControllerSpeedDeep
        }
    }
}

final class AIProfileNavigation {
    weak var modal: InputDataModalController?
    weak var host: NavigationViewController?
    private var hostDepth = 0

    init(host: NavigationViewController? = nil) {
        self.host = host
        self.hostDepth = host?.stackCount ?? 0
    }

    func push(_ controller: InputDataController) {
        if let host {
            host.push(controller)
            return
        }
        guard let modal else {
            return
        }
        controller._frameRect = modal.frame.size.bounds
        controller.bar = .init(height: 0)
        controller.leftModalHeader = ModalHeaderData(image: theme.icons.chatNavigationBack, handler: { [weak modal] in
            modal?.pop(animated: true)
        }, isCloseButton: false)
        modal.push(controller, animated: true)
    }

    func pop() {
        if let host {
            host.back()
            return
        }
        modal?.pop(animated: true)
    }

    func close() {
        if let host {
            let extra = host.stackCount - hostDepth
            for index in 0 ..< max(0, extra) {
                host.back(animated: index == extra - 1)
            }
            return
        }
        modal?.modal?.close()
    }

    static func modal(_ root: InputDataController, navigation: AIProfileNavigation) -> InputDataModalController {
        let modalController = InputDataModalController(root, size: NSMakeSize(400, 0))
        modalController.didPopController = { controller in
            controller.afterDisappear()
        }
        root.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: { [weak navigation] in
            navigation?.close()
        })
        navigation.modal = modalController
        return modalController
    }
}

private final class Arguments {
    let context: any AccountContextProtocol
    let playback: AIAgentAvatarPlayback
    var message: () -> Void = {}
    var edit: () -> Void = {}
    var more: (NSView) -> Void = { _ in }
    var openRoutine: (LocalAgentRoutine) -> Void = { _ in }
    var toggleRoutine: (LocalAgentRoutine) -> Void = { _ in }
    var routineMenu: (LocalAgentRoutine) -> [ContextMenuItem] = { _ in [] }
    var addRoutine: () -> Void = {}
    var editInstructions: () -> Void = {}
    var setSpeed: (AIAgentSpeed) -> Void = { _ in }
    var openAccess: () -> Void = {}
    var openGroup: (LocalAgentGroup) -> Void = { _ in }
    var toggleChatList: () -> Void = {}
    var delete: () -> Void = {}

    init(context: any AccountContextProtocol, playback: AIAgentAvatarPlayback) {
        self.context = context
        self.playback = playback
    }
}

private struct State: Equatable {
    var agent: LocalAgentCustomAgent
    var routines: [LocalAgentRoutine] = []
    var groups: [LocalAgentGroup] = []
    var loaded = false
    var titles: [Int64: String] = [:]
    var chatList = false
    var access = ""
    var animation: Int64?
}

private func entries(_ state: State, arguments: Arguments) -> [InputDataEntry] {
    var entries: [InputDataEntry] = []
    var sectionId: Int32 = 0
    var index: Int32 = 0

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    let header = AIAgentProfileHeaderItem.Content(name: state.agent.name, role: state.agent.role, avatar: state.agent.avatar, animation: state.animation)
    entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_header, equatable: InputDataEquatable(header), comparable: nil, item: { initialSize, stableId in
        return AIAgentProfileHeaderItem(initialSize, stableId: stableId, context: arguments.context, content: header, playback: arguments.playback, actions: [
            AIProfileHeaderAction(title: strings().aiAgentProfileControllerMessage, symbol: "bubble.left.fill", handler: { _ in
                arguments.message()
            }),
            AIProfileHeaderAction(title: strings().aiAgentProfileControllerEdit, symbol: "pencil", handler: { _ in
                arguments.edit()
            }),
            AIProfileHeaderAction(title: strings().aiAgentProfileControllerMore, symbol: "ellipsis", handler: { view in
                arguments.more(view)
            }),
        ])
    }))
    index += 1

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAgentProfileControllerRoutines), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
    index += 1
    for (i, routine) in state.routines.enumerated() {
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_routine(routine), data: .init(name: AIRoutineText.title(routine), color: theme.colors.text, icon: AIRoutineText.icon(routine), type: .switchable(!routine.paused), viewType: i == 0 ? .firstItem : .innerItem, description: AIRoutineText.schedule(routine, titles: state.titles), action: {
            arguments.openRoutine(routine)
        }, switchAction: {
            arguments.toggleRoutine(routine)
        }, menuItems: {
            arguments.routineMenu(routine)
        })))
        index += 1
    }
    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_add_routine, data: .init(name: strings().aiAgentProfileControllerAddRoutine, color: theme.colors.accent, icon: AIAssistantChats.symbol("plus", color: theme.colors.accent, size: 15), type: .none, viewType: state.routines.isEmpty ? .singleItem : .lastItem, action: arguments.addRoutine)))
    index += 1
    let routinesInfo = state.loaded && state.routines.isEmpty ? strings().aiAgentProfileControllerNoRoutines(state.agent.name) : strings().aiAgentProfileControllerRoutinesInfo
    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(routinesInfo), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
    index += 1

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAgentProfileControllerSettings), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
    index += 1
    let instructions = state.agent.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
    let preview = instructions.isEmpty ? strings().aiAgentProfileControllerNotSet : String(instructions.prefix(140)).replacingOccurrences(of: "\n", with: " ")
    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_instructions, data: .init(name: strings().aiAgentProfileControllerInstructions, color: theme.colors.text, type: .next, viewType: .firstItem, description: preview, action: arguments.editInstructions)))
    index += 1
    let speed = AIAgentSpeed(rawValue: state.agent.speed) ?? .auto
    let speedItems = AIAgentSpeed.allCases.map { value in
        ContextMenuItem(value.title, handler: {
            arguments.setSpeed(value)
        })
    }
    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_speed, data: .init(name: strings().aiAgentProfileControllerSpeed, color: theme.colors.text, type: .contextSelector(speed.title, speedItems), viewType: .innerItem)))
    index += 1
    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_access, data: .init(name: strings().aiAgentProfileControllerAccess, color: theme.colors.text, type: .nextContext(state.access), viewType: .innerItem, action: arguments.openAccess)))
    index += 1
    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_chat_list, data: .init(name: strings().aiAgentProfileControllerShowInChatList, color: theme.colors.text, type: .switchable(state.chatList), viewType: .lastItem, action: arguments.toggleChatList)))
    index += 1

    if !state.groups.isEmpty {
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAgentProfileControllerGroups), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        for (i, group) in state.groups.enumerated() {
            let members = strings().aiAgentProfileControllerMembersOther(group.members.count)
            let detail = group.lead == state.agent.id ? strings().aiAgentProfileControllerLeadMembers(members) : members
            let icon = AIAgentAvatarArtwork.image(emoji: group.avatar.emoji, palette: group.avatar.palette, shape: group.avatar.shape, size: 30 * System.backingScale, flipped: true)
            entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_group(group.id), data: .init(name: group.name, color: theme.colors.text, icon: icon, type: .next, viewType: bestGeneralViewType(state.groups, for: i), description: detail, action: {
                arguments.openGroup(group)
            })))
            index += 1
        }
    }

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_delete, data: .init(name: strings().aiAgentProfileControllerDeleteAgent, color: theme.colors.redUI, type: .none, viewType: .singleItem, action: arguments.delete)))
    index += 1

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    return entries
}

func AIAgentRemovalText(name: String, routines: [LocalAgentRoutine], groups: [LocalAgentGroup]) -> String {
    var parts = [strings().aiAgentProfileControllerRemovalConfirmation(name)]
    let automations = routines.filter { !$0.isHook }.count
    let hooks = routines.filter { $0.isHook }.count
    var removed: [String] = []
    if automations > 0 {
        removed.append(strings().aiAgentProfileControllerRemovedRoutinesOther(automations))
    }
    if hooks > 0 {
        removed.append(strings().aiAgentProfileControllerRemovedHooksOther(hooks))
    }
    if !removed.isEmpty {
        parts.append(strings().aiAgentProfileControllerRemovedItems(removed.joined(separator: strings().aiAgentProfileControllerAnd)))
    }
    if !groups.isEmpty {
        let emptied = groups.filter { $0.members.count <= 1 }.count
        let leave = groups.count == 1 ? strings().aiAgentProfileControllerLeaveGroup(groups[0].name) : strings().aiAgentProfileControllerLeaveGroupsOther(groups.count)
        parts.append(emptied > 0 ? leave + (strings().aiAgentProfileControllerEmptyGroupsDeletedOther(emptied)) : leave)
    }
    return parts.joined(separator: " ")
}

private func AIAgentFieldEditor(title: String, name: String?, instructions: String, save: @escaping (String?, String, @escaping (String?) -> Void) -> Void, done: @escaping () -> Void) -> InputDataController {
    struct FieldState: Equatable {
        var name: String?
        var instructions: String
        var saving = false
    }
    let initial = FieldState(name: name, instructions: instructions)
    let statePromise = ValuePromise(initial, ignoreRepeated: true)
    let stateValue = Atomic(value: initial)
    let updateState: ((FieldState) -> FieldState) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }
    var submit: (() -> Void)? = nil
    let signal: Signal<InputDataSignalValue, NoError> = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        var entries: [InputDataEntry] = []
        var sectionId: Int32 = 0
        var index: Int32 = 0
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
        if let name = state.name {
            entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAgentProfileControllerName), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
            index += 1
            entries.append(.input(sectionId: sectionId, index: index, value: .string(name), error: nil, identifier: _id_name, mode: .plain, data: .init(viewType: .singleItem), placeholder: nil, inputPlaceholder: strings().aiAgentProfileControllerNamePlaceholder, filter: { $0 }, limit: 60))
            index += 1
            entries.append(.sectionId(sectionId, type: .normal))
            sectionId += 1
        }
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAgentProfileControllerInstructionsHeader), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        entries.append(.input(sectionId: sectionId, index: index, value: .string(state.instructions), error: nil, identifier: _id_instructions, mode: .plain, data: .init(viewType: .singleItem), placeholder: nil, inputPlaceholder: strings().aiAgentProfileControllerInstructionsPlaceholder, filter: { $0 }, limit: 8000))
        index += 1
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_save, data: .init(name: state.saving ? strings().aiAgentProfileControllerSaving : strings().aiAgentProfileControllerSave, color: theme.colors.accent, type: state.saving ? .loading : .none, viewType: .singleItem, enabled: !state.saving, action: {
            submit?()
        })))
        index += 1
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
        return InputDataSignalValue(entries: entries)
    }
    let controller = InputDataController(dataSignal: signal, title: title, hasDone: false)
    AIAssistantProtectedScreens.protect(controller)
    controller.updateDatas = { data in
        updateState { current in
            var current = current
            if current.name != nil {
                current.name = data[_id_name]?.stringValue ?? current.name
            }
            current.instructions = data[_id_instructions]?.stringValue ?? current.instructions
            return current
        }
        return .none
    }
    controller.validateData = { [weak controller] data in
        let state = stateValue.with { $0 }
        let name = (data[_id_name]?.stringValue ?? state.name)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let instructions = (data[_id_instructions]?.stringValue ?? state.instructions).trimmingCharacters(in: .whitespacesAndNewlines)
        if let name, name.isEmpty {
            return .fail(.fields([_id_name: .shake]))
        }
        guard !instructions.isEmpty else {
            return .fail(.fields([_id_instructions: .shake]))
        }
        guard !state.saving else {
            return .none
        }
        updateState { current in
            var current = current
            current.saving = true
            return current
        }
        save(name, instructions, { error in
            updateState { current in
                var current = current
                current.saving = false
                return current
            }
            if let error {
                if let window = controller?.window {
                    alert(for: window, info: error)
                }
            } else {
                done()
            }
        })
        return .none
    }
    submit = { [weak controller] in
        _ = controller?.returnKeyAction()
    }
    return controller
}

func AIAgentProfileController(context: any AccountContextProtocol, chats: AIAssistantChats, agent: LocalAgentCustomAgent, navigation: AIProfileNavigation, openGroup: @escaping (LocalAgentGroup) -> Void) -> InputDataController {
    let actionsDisposable = DisposableSet()
    let loadDisposable = MetaDisposable()
    actionsDisposable.add(loadDisposable)
    let service = AIAssistantService.shared
    let agentId = agent.id
    let accessKey = AIAgentAccess.key(agent: agentId)
    let playback = AIAgentAvatarPlayback()

    var initialState = State(agent: agent)
    initialState.chatList = chats.store.conversation(agent: agentId)?.chatList == true
    initialState.access = accessSummary(AIAgentAccessStore.shared.access(for: accessKey))
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((State) -> State) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }

    var getController: (() -> ViewController?)? = nil
    var window: Window {
        return bestWindow(context, getController?())
    }

    let resolveTitles: ([LocalAgentRoutine]) -> Void = { routines in
        var ids = Set<Int64>()
        for routine in routines {
            if case let .hook(hook) = routine {
                ids.formUnion(hook.chats ?? [])
            }
        }
        let missing = ids.subtracting(stateValue.with { Set($0.titles.keys) })
        guard !missing.isEmpty else {
            return
        }
        actionsDisposable.add((AIRoutineChatTitles(context: context, ids: missing) |> deliverOnMainQueue).start(next: { titles in
            updateState { current in
                var current = current
                current.titles.merge(titles, uniquingKeysWith: { _, new in new })
                return current
            }
        }))
    }

    var reportedError = false
    let load: () -> Void = {
        loadDisposable.set((service.perform { $0.agentProfile(id: agentId) } |> deliverOnMainQueue).start(next: { profile in
            updateState { current in
                var current = current
                current.agent = profile.agent
                current.routines = profile.routines
                current.groups = profile.groups
                current.loaded = true
                return current
            }
            resolveTitles(profile.routines)
        }, error: { error in
            guard !reportedError, !stateValue.with({ $0.loaded }) else {
                return
            }
            reportedError = true
            alert(for: window, info: AIAssistantChatContents.describe(error))
        }))
    }

    var reloadScheduled = false
    let scheduleReload: () -> Void = {
        guard !reloadScheduled else {
            return
        }
        reloadScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            reloadScheduled = false
            load()
        }
    }

    let applyAgent: (LocalAgentCustomAgent) -> Void = { saved in
        chats.agentChanged(saved)
        updateState { current in
            var current = current
            current.agent = saved
            return current
        }
    }

    let saveAgent: (String?, String?, LocalAgentAvatar?, String?, @escaping (String?) -> Void) -> Void = { name, instructions, avatar, speed, completion in
        let current = stateValue.with { $0.agent }
        actionsDisposable.add((service.perform { $0.saveAgent(id: agentId, name: name ?? current.name, instructions: instructions ?? current.instructions, avatar: avatar, speed: speed) } |> deliverOnMainQueue).start(next: { saved in
            applyAgent(saved)
            completion(nil)
        }, error: { error in
            completion(AIAssistantChatContents.describe(error))
        }))
    }

    let deleteRoutine: (LocalAgentRoutine, (() -> Void)?) -> Void = { routine, done in
        verifyAlert(for: window, header: routine.isHook ? strings().aiAgentProfileControllerDeleteHook : strings().aiAgentProfileControllerDeleteRoutine, information: strings().aiAgentProfileControllerRoutineStops(AIRoutineText.title(routine)), ok: strings().aiAgentProfileControllerDelete, successHandler: { _ in
            updateState { current in
                var current = current
                current.routines.removeAll { $0.key == routine.key }
                return current
            }
            done?()
            actionsDisposable.add((service.perform { routine.remove(client: $0) } |> deliverOnMainQueue).start(error: { error in
                alert(for: window, info: AIAssistantChatContents.describe(error))
                load()
            }, completed: load))
        })
    }

    let toggleRoutine: (LocalAgentRoutine) -> Void = { routine in
        let current = stateValue.with { $0.routines.first(where: { $0.key == routine.key }) } ?? routine
        let paused = !current.paused
        updateState { state in
            var state = state
            state.routines = state.routines.map { $0.key == routine.key ? $0.withPaused(paused) : $0 }
            return state
        }
        actionsDisposable.add((service.perform { current.pause(paused, client: $0) } |> deliverOnMainQueue).start(error: { error in
            alert(for: window, info: AIAssistantChatContents.describe(error))
            load()
        }, completed: {
            chats.routinesChanged()
            load()
        }))
    }

    let openRoutine: (LocalAgentRoutine) -> Void = { routine in
        let current = stateValue.with { $0.routines.first(where: { $0.key == routine.key }) } ?? routine
        let editor = AIRoutineEditorController(context: context, routine: current, titles: stateValue.with { $0.titles }, saved: { saved in
            updateState { state in
                var state = state
                state.routines = state.routines.map { $0.key == saved.key ? saved : $0 }
                return state
            }
            chats.routinesChanged()
            navigation.pop()
            load()
        }, delete: { routine in
            deleteRoutine(routine, {
                navigation.pop()
            })
        })
        navigation.push(editor)
    }

    let arguments = Arguments(context: context, playback: playback)

    arguments.message = {
        let current = stateValue.with { $0.agent }
        navigation.close()
        chats.openAgent(current)
    }
    arguments.edit = {
        let current = stateValue.with { $0.agent }
        navigation.push(AIAgentEditController(context: context, agent: current, save: { name, instructions, avatar, completion in
            saveAgent(name, instructions, avatar, nil, completion)
        }, done: {
            navigation.pop()
        }))
    }
    arguments.openRoutine = openRoutine
    arguments.toggleRoutine = toggleRoutine
    arguments.routineMenu = { routine in
        return [
            ContextMenuItem(strings().aiAgentProfileControllerEdit, handler: {
                openRoutine(routine)
            }, itemImage: MenuAnimation.menu_edit.value),
            ContextMenuItem(routine.paused ? strings().aiAgentProfileControllerTurnOn : strings().aiAgentProfileControllerTurnOff, handler: {
                toggleRoutine(routine)
            }, itemImage: routine.paused ? MenuAnimation.menu_play.value : MenuAnimation.menu_pause.value),
            ContextSeparatorItem(),
            ContextMenuItem(strings().aiAgentProfileControllerDelete, handler: {
                deleteRoutine(routine, nil)
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value),
        ]
    }
    arguments.addRoutine = {
        let current = stateValue.with { $0.agent }
        navigation.close()
        chats.openAgent(current, draft: strings().aiAgentProfileControllerDailyScheduleDraft)
    }
    arguments.editInstructions = {
        let current = stateValue.with { $0.agent }
        navigation.push(AIAgentFieldEditor(title: strings().aiAgentProfileControllerInstructions, name: nil, instructions: current.instructions, save: { _, instructions, completion in
            saveAgent(nil, instructions, nil, nil, completion)
        }, done: {
            navigation.pop()
        }))
    }
    arguments.setSpeed = { speed in
        let previous = stateValue.with { $0.agent }
        guard previous.speed != speed.rawValue else {
            return
        }
        saveAgent(nil, nil, nil, speed.rawValue, { error in
            if let error {
                alert(for: window, info: error)
            }
        })
    }
    arguments.openAccess = {
        let current = stateValue.with { $0.agent }
        navigation.push(AIAgentAccessController(context: context, key: accessKey, name: current.name, changed: {
            updateState { state in
                var state = state
                state.access = accessSummary(AIAgentAccessStore.shared.access(for: accessKey))
                return state
            }
        }))
    }
    arguments.openGroup = openGroup
    arguments.toggleChatList = {
        let current = stateValue.with { $0.agent }
        guard let conversation = chats.store.conversation(agent: agentId)?.id ?? chats.chatListConversation(agent: current) else {
            return
        }
        let shown = !(chats.store.conversation(conversation)?.chatList == true)
        chats.setChatList(conversation, shown)
        updateState { state in
            var state = state
            state.chatList = shown
            return state
        }
    }
    arguments.delete = {
        let state = stateValue.with { $0 }
        verifyAlert(for: window, header: strings().aiAgentProfileControllerDeleteAgent, information: AIAgentRemovalText(name: state.agent.name, routines: state.routines, groups: state.groups), ok: strings().aiAgentProfileControllerDelete, successHandler: { _ in
            actionsDisposable.add((service.perform { $0.removeAgent(id: agentId) } |> deliverOnMainQueue).start(next: { removed in
                chats.agentRemoved(agentId, removedGroups: removed.groups)
                chats.routinesChanged()
                navigation.close()
            }, error: { error in
                alert(for: window, info: AIAssistantChatContents.describe(error))
            }))
        })
    }
    arguments.more = { view in
        guard let event = NSApp.currentEvent else {
            return
        }
        let menu = ContextMenu()
        menu.addItem(ContextMenuItem(strings().aiAgentProfileControllerAgentAccess, handler: {
            arguments.openAccess()
        }, itemImage: MenuAnimation.menu_lock.value))
        menu.addItem(ContextMenuItem(stateValue.with { $0.chatList } ? strings().aiAgentProfileControllerHideFromChatList : strings().aiAgentProfileControllerShowInChatList, handler: {
            arguments.toggleChatList()
        }, itemImage: MenuAnimation.menu_folder.value))
        menu.addItem(ContextSeparatorItem())
        menu.addItem(ContextMenuItem(strings().aiAgentProfileControllerDeleteAgent, handler: {
            arguments.delete()
        }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
        AppMenu.show(menu: menu, event: event, for: view)
    }

    let avatarEmoji = stateValue.with { $0.agent.avatar.emoji }
    actionsDisposable.add((AIAgentAvatarPlayback.resolve([avatarEmoji], diceCache: context.diceCache) |> deliverOnMainQueue).start(next: { stickers in
        let emoji = stateValue.with { $0.agent.avatar.emoji }
        guard !playback.played, let item = AIAgentAvatarPlayback.find(emoji, in: stickers) else {
            return
        }
        let file = item.file._parse()
        playback.file = file
        updateState { current in
            var current = current
            current.animation = file.fileId.id
            return current
        }
    }))

    load()
    actionsDisposable.add((chats.taskChanges |> deliverOnMainQueue).start(next: scheduleReload))
    actionsDisposable.add((chats.changes |> deliverOnMainQueue).start(next: {
        let shown = chats.store.conversation(agent: agentId)?.chatList == true
        updateState { current in
            var current = current
            current.chatList = shown
            return current
        }
        scheduleReload()
    }))
    actionsDisposable.add((Signal<Void, NoError>.complete() |> suspendAwareDelay(10, queue: .mainQueue()) |> then(.single(())) |> restart).start(next: load))

    let signal = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        return InputDataSignalValue(entries: entries(state, arguments: arguments))
    }

    let controller = InputDataController(dataSignal: signal, title: strings().aiAgentProfileControllerTitle, hasDone: false)
    AIAssistantProtectedScreens.protect(controller)

    getController = { [weak controller] in
        return controller
    }

    controller.onDeinit = {
        actionsDisposable.dispose()
    }

    return controller
}

public func AIAgentProfileModal(context: any AccountContextProtocol, agent: LocalAgentCustomAgent) -> InputDataModalController {
    let chats = AIAssistantChats.shared(context: context)
    let navigation = AIProfileNavigation()
    let controller = AIAgentProfileController(context: context, chats: chats, agent: agent, navigation: navigation, openGroup: { [weak navigation] group in
        navigation?.push(AIGroupProfileController(context: context, chats: chats, group: group, navigation: navigation))
    })
    return AIProfileNavigation.modal(controller, navigation: navigation)
}
