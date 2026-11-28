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

enum AIRoutineText {
    static func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    static func dateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    static func every(_ minutes: Int) -> String {
        if minutes <= 0 {
            return strings().aiRoutineEditorControllerOnce
        }
        if minutes % 10080 == 0 {
            return minutes == 10080 ? strings().aiRoutineEditorControllerEveryWeek : strings().aiRoutineEditorControllerEveryWeeksOther(minutes / 10080)
        }
        if minutes % 1440 == 0 {
            return minutes == 1440 ? strings().aiRoutineEditorControllerEveryDay : strings().aiRoutineEditorControllerEveryDaysOther(minutes / 1440)
        }
        if minutes % 60 == 0 {
            return minutes == 60 ? strings().aiRoutineEditorControllerEveryHour : strings().aiRoutineEditorControllerEveryHoursOther(minutes / 60)
        }
        return minutes == 1 ? strings().aiRoutineEditorControllerEveryMinute : strings().aiRoutineEditorControllerEveryMinutesOther(minutes)
    }

    static func chats(_ ids: [Int64]?, titles: [Int64: String]) -> String? {
        guard let ids, !ids.isEmpty else {
            return nil
        }
        if ids.count == 1 {
            return titles[ids[0]] ?? strings().aiRoutineEditorControllerSingleChatOther(1)
        }
        if ids.count == 2, let first = titles[ids[0]], let second = titles[ids[1]] {
            return strings().aiRoutineEditorControllerTwoChats(first, second)
        }
        return strings().aiRoutineEditorControllerChatCountOther(ids.count)
    }

    static func event(_ hook: LocalAgentHook, titles: [Int64: String]) -> String {
        let chats = AIRoutineText.chats(hook.chats, titles: titles)
        let place = chats.map { strings().aiRoutineEditorControllerInChat($0) } ?? ""
        let privatePlace = chats.map { strings().aiRoutineEditorControllerInChat($0) } ?? strings().aiRoutineEditorControllerInPrivateChat
        guard let event = hook.appEvent else {
            return hook.event
        }
        switch event {
        case .beforeSend:
            return strings().aiRoutineEditorControllerBeforeYouSendAMessage + place
        case .beforeEdit:
            return strings().aiRoutineEditorControllerBeforeYouEditAMessage + place
        case .beforeCaption:
            return strings().aiRoutineEditorControllerBeforeYouSendACaption + place
        case .beforeStoryPost:
            return strings().aiRoutineEditorControllerBeforeYouPostAStory
        case .beforePollSend:
            return strings().aiRoutineEditorControllerBeforeYouSendAPoll + place
        case .messageReceived:
            return strings().aiRoutineEditorControllerWhenAMessageArrives + privatePlace
        case .mentionReceived:
            return strings().aiRoutineEditorControllerWhenSomeoneMentionsYou + place
        case .messageSent:
            return strings().aiRoutineEditorControllerAfterYouSendAMessage + place
        case .chatOpened:
            return chats.map { strings().aiRoutineEditorControllerWhenYouOpen($0) } ?? strings().aiRoutineEditorControllerWhenYouOpenAChat
        case .linkOpened:
            return strings().aiRoutineEditorControllerWhenYouOpenALink + place
        case .callEnded:
            return strings().aiRoutineEditorControllerWhenACallEnds
        case .voiceReceived:
            return strings().aiRoutineEditorControllerWhenAVoiceMessageArrives + privatePlace
        case .giftReceived:
            return strings().aiRoutineEditorControllerWhenYouReceiveAGift
        case .memberJoined:
            return chats.map { strings().aiRoutineEditorControllerWhenSomeoneJoins($0) } ?? strings().aiRoutineEditorControllerWhenSomeoneJoinsAGroup
        case .downloadFinished:
            return strings().aiRoutineEditorControllerWhenADownloadFinishes
        case .reactionReceived:
            return strings().aiRoutineEditorControllerWhenSomeoneReactsToYourMessage + place
        case .storyPosted:
            return strings().aiRoutineEditorControllerWhenYouPostAStory
        }
    }

    static func schedule(_ automation: LocalAgentAutomation) -> String {
        switch automation.kind {
        case .watch:
            return strings().aiRoutineEditorControllerWhenAMessageArrivesIn(automation.title)
        case .schedule:
            let minutes = automation.everyMinutes
            if minutes <= 0 {
                return automation.nextRun.map { strings().aiRoutineEditorControllerOnceAt(dateTime($0)) } ?? strings().aiRoutineEditorControllerOnce
            }
            if minutes % 1440 == 0, let next = automation.nextRun {
                return strings().aiRoutineEditorControllerRepeatAround(every(minutes), time(next))
            }
            return every(minutes)
        }
    }

    static func schedule(_ routine: LocalAgentRoutine, titles: [Int64: String]) -> String {
        switch routine {
        case let .automation(automation):
            return schedule(automation)
        case let .hook(hook):
            return event(hook, titles: titles)
        }
    }

    static func title(_ routine: LocalAgentRoutine) -> String {
        switch routine {
        case let .automation(automation):
            if automation.title.isEmpty {
                return strings().aiRoutineEditorControllerRoutine
            }
            return automation.kind == .watch ? strings().aiRoutineEditorControllerWatch(automation.title) : automation.title
        case let .hook(hook):
            return hook.title.isEmpty ? event(hook, titles: [:]) : hook.title
        }
    }

    static func symbol(_ routine: LocalAgentRoutine) -> String {
        switch routine {
        case let .automation(automation):
            return automation.kind == .watch ? "bell" : "clock"
        case .hook:
            return "bolt"
        }
    }

    static func icon(_ routine: LocalAgentRoutine) -> CGImage? {
        return AIAssistantChats.symbol(symbol(routine), color: theme.colors.accent, size: 15)
    }
}

extension LocalAgentRoutine {
    var key: String {
        switch self {
        case let .automation(automation):
            return "a\(automation.id)"
        case let .hook(hook):
            return "h\(hook.id)"
        }
    }

    var isHook: Bool {
        if case .hook = self {
            return true
        }
        return false
    }

    func withPaused(_ paused: Bool) -> LocalAgentRoutine {
        switch self {
        case let .automation(a):
            return .automation(LocalAgentAutomation(id: a.id, kind: a.kind, title: a.title, instructions: a.instructions, everyMinutes: a.everyMinutes, paused: paused, nextRun: a.nextRun, lastResult: a.lastResult, chatKey: a.chatKey, agent: a.agent))
        case let .hook(h):
            return .hook(LocalAgentHook(id: h.id, event: h.event, title: h.title, instructions: h.instructions, chats: h.chats, paused: paused, runs: h.runs, agent: h.agent, lastRun: h.lastRun))
        }
    }

    func pause(_ paused: Bool, client: LocalAgentClient) -> Result<Void, LocalAgentError> {
        switch self {
        case let .automation(automation):
            return client.pauseAutomation(id: automation.id, paused: paused)
        case let .hook(hook):
            return client.pauseHook(id: hook.id, paused: paused)
        }
    }

    func remove(client: LocalAgentClient) -> Result<Void, LocalAgentError> {
        switch self {
        case let .automation(automation):
            return client.removeAutomation(id: automation.id)
        case let .hook(hook):
            return client.removeHook(id: hook.id)
        }
    }
}

func AIRoutineChatTitles(context: any AccountContextProtocol, ids: Set<Int64>) -> Signal<[Int64: String], NoError> {
    return context.account.postbox.transaction { transaction -> [Int64: String] in
        var titles: [Int64: String] = [:]
        for id in ids {
            if let peer = transaction.getPeer(PeerId(id)) {
                titles[id] = peer.displayTitle
            }
        }
        return titles
    }
}

private let _id_title = InputDataIdentifier("_id_title")
private let _id_instructions = InputDataIdentifier("_id_instructions")
private let _id_repeat = InputDataIdentifier("_id_repeat")
private let _id_next_run = InputDataIdentifier("_id_next_run")
private let _id_all_chats = InputDataIdentifier("_id_all_chats")
private let _id_add_chat = InputDataIdentifier("_id_add_chat")
private let _id_save = InputDataIdentifier("_id_save")
private let _id_delete = InputDataIdentifier("_id_delete")
private func _id_chat(_ id: Int64) -> InputDataIdentifier {
    return InputDataIdentifier("_id_chat_\(id)")
}

private struct EditorState: Equatable {
    var routine: LocalAgentRoutine
    var title: String
    var instructions: String
    var everyMinutes: Int
    var nextRun: Date?
    var chats: [Int64]?
    var titles: [Int64: String]
    var saving = false
}

private let repeatChoices: [Int] = [0, 60, 120, 360, 720, 1440, 10080]
private let watchChoices: [Int] = [1, 5, 15, 30, 60, 180, 1440]

func AIRoutineEditorController(context: any AccountContextProtocol, routine: LocalAgentRoutine, titles: [Int64: String], saved: @escaping (LocalAgentRoutine) -> Void, delete: @escaping (LocalAgentRoutine) -> Void) -> InputDataController {
    let actionsDisposable = DisposableSet()
    let service = AIAssistantService.shared
    var initial: EditorState
    switch routine {
    case let .automation(automation):
        initial = EditorState(routine: routine, title: automation.title, instructions: automation.instructions, everyMinutes: automation.everyMinutes, nextRun: automation.nextRun, chats: nil, titles: titles)
    case let .hook(hook):
        initial = EditorState(routine: routine, title: hook.title, instructions: hook.instructions, everyMinutes: 0, nextRun: nil, chats: hook.chats, titles: titles)
    }
    let statePromise = ValuePromise(initial, ignoreRepeated: true)
    let stateValue = Atomic(value: initial)
    let updateState: ((EditorState) -> EditorState) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }

    var getController: (() -> ViewController?)? = nil
    var window: Window {
        return bestWindow(context, getController?())
    }

    let setEvery: (Int) -> Void = { minutes in
        updateState { current in
            var current = current
            current.everyMinutes = minutes
            return current
        }
    }
    let pickNextRun: () -> Void = {
        let current = stateValue.with { $0.nextRun } ?? Date().addingTimeInterval(3600)
        FeatureNavigationHooks.shared.selectDate(context, window, max(current, Date().addingTimeInterval(60)), nil, .date(title: strings().aiRoutineEditorControllerNextRun, doneTitle: strings().aiRoutineEditorControllerDone), { date, _ in
            updateState { current in
                var current = current
                current.nextRun = date
                return current
            }
        })
    }
    let addChat: () -> Void = {
        AIAssistantChatContents.pickChat?(context, window, { peerId in
            let id = peerId.toInt64()
            updateState { current in
                var current = current
                var chats = current.chats ?? []
                if !chats.contains(id) {
                    chats.append(id)
                }
                current.chats = chats
                return current
            }
            actionsDisposable.add((AIRoutineChatTitles(context: context, ids: [id]) |> deliverOnMainQueue).start(next: { titles in
                updateState { current in
                    var current = current
                    current.titles.merge(titles, uniquingKeysWith: { _, new in new })
                    return current
                }
            }))
        })
    }
    let removeChat: (Int64) -> Void = { id in
        updateState { current in
            var current = current
            current.chats = (current.chats ?? []).filter { $0 != id }
            return current
        }
    }
    let setAllChats: () -> Void = {
        updateState { current in
            var current = current
            current.chats = nil
            return current
        }
    }

    var submit: (() -> Void)? = nil

    let signal: Signal<InputDataSignalValue, NoError> = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        var entries: [InputDataEntry] = []
        var sectionId: Int32 = 0
        var index: Int32 = 0

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiRoutineEditorControllerTitle), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        entries.append(.input(sectionId: sectionId, index: index, value: .string(state.title), error: nil, identifier: _id_title, mode: .plain, data: .init(viewType: .singleItem), placeholder: nil, inputPlaceholder: strings().aiRoutineEditorControllerRoutineName, filter: { $0 }, limit: 80))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(state.routine.isHook ? strings().aiRoutineEditorControllerInstructions : strings().aiRoutineEditorControllerPrompt), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        entries.append(.input(sectionId: sectionId, index: index, value: .string(state.instructions), error: nil, identifier: _id_instructions, mode: .plain, data: .init(viewType: .singleItem), placeholder: nil, inputPlaceholder: strings().aiRoutineEditorControllerInstructionsPlaceholder, filter: { $0 }, limit: 8000))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        switch state.routine {
        case let .automation(automation):
            entries.append(.desc(sectionId: sectionId, index: index, text: .plain(automation.kind == .watch ? strings().aiRoutineEditorControllerChecks : strings().aiRoutineEditorControllerSchedule), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
            index += 1
            let choices = automation.kind == .watch ? watchChoices : repeatChoices
            let values = choices.contains(state.everyMinutes) ? choices : (choices + [state.everyMinutes]).sorted()
            let items = values.map { minutes in
                ContextMenuItem(AIRoutineText.every(minutes), handler: {
                    setEvery(minutes)
                })
            }
            let showsNext = automation.kind == .schedule
            entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_repeat, data: .init(name: automation.kind == .watch ? strings().aiRoutineEditorControllerCheck : strings().aiRoutineEditorControllerRepeat, color: theme.colors.text, type: .contextSelector(AIRoutineText.every(state.everyMinutes), items), viewType: showsNext ? .firstItem : .singleItem)))
            index += 1
            if showsNext {
                let next = state.nextRun.map(AIRoutineText.dateTime) ?? strings().aiRoutineEditorControllerNotSet
                entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_next_run, data: .init(name: state.everyMinutes > 0 ? strings().aiRoutineEditorControllerNextRun : strings().aiRoutineEditorControllerRunsAt, color: theme.colors.text, type: .nextContext(next), viewType: .lastItem, action: pickNextRun)))
                index += 1
            }
            if automation.kind == .watch {
                entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiRoutineEditorControllerWatchesForNewMessages(automation.title)), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
                index += 1
            }
        case .hook:
            entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiRoutineEditorControllerChats), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
            index += 1
            let chats = state.chats ?? []
            entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_all_chats, data: .init(name: strings().aiRoutineEditorControllerEveryChat, color: theme.colors.text, type: .selectable(state.chats == nil), viewType: .firstItem, action: setAllChats)))
            index += 1
            for id in chats {
                entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_chat(id), data: .init(name: state.titles[id] ?? strings().aiRoutineEditorControllerChatIdentifier(String(id)), color: theme.colors.text, type: .none, viewType: .innerItem, menuItems: {
                    return [ContextMenuItem(strings().aiRoutineEditorControllerRemove, handler: {
                        removeChat(id)
                    }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value)]
                })))
                index += 1
            }
            entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_add_chat, data: .init(name: strings().aiRoutineEditorControllerAddChat, color: theme.colors.accent, type: .none, viewType: .lastItem, action: addChat)))
            index += 1
            entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiRoutineEditorControllerRemoveChatHelp), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
            index += 1
        }

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_save, data: .init(name: state.saving ? strings().aiRoutineEditorControllerSaving : strings().aiRoutineEditorControllerSave, color: theme.colors.accent, type: state.saving ? .loading : .none, viewType: .firstItem, enabled: !state.saving, action: {
            submit?()
        })))
        index += 1
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_delete, data: .init(name: state.routine.isHook ? strings().aiRoutineEditorControllerDeleteHook : strings().aiRoutineEditorControllerDeleteRoutine, color: theme.colors.redUI, type: .none, viewType: .lastItem, action: {
            delete(stateValue.with { $0.routine })
        })))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        return InputDataSignalValue(entries: entries)
    }

    let controller = InputDataController(dataSignal: signal, title: AIRoutineText.title(routine), hasDone: false)

    controller.updateDatas = { data in
        updateState { current in
            var current = current
            current.title = data[_id_title]?.stringValue ?? current.title
            current.instructions = data[_id_instructions]?.stringValue ?? current.instructions
            return current
        }
        return .none
    }

    controller.validateData = { data in
        let title = (data[_id_title]?.stringValue ?? stateValue.with { $0.title }).trimmingCharacters(in: .whitespacesAndNewlines)
        let instructions = (data[_id_instructions]?.stringValue ?? stateValue.with { $0.instructions }).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            return .fail(.fields([_id_title: .shake]))
        }
        guard !instructions.isEmpty else {
            return .fail(.fields([_id_instructions: .shake]))
        }
        let state = stateValue.with { $0 }
        guard !state.saving else {
            return .none
        }
        if case .hook = state.routine, state.chats?.isEmpty == true {
            alert(for: window, info: strings().aiRoutineEditorControllerChooseChats)
            return .none
        }
        updateState { current in
            var current = current
            current.saving = true
            return current
        }
        let request: Signal<LocalAgentRoutine, LocalAgentError>
        switch state.routine {
        case let .automation(automation):
            let every = state.everyMinutes != automation.everyMinutes ? state.everyMinutes : nil
            let at = state.nextRun != automation.nextRun ? state.nextRun : nil
            request = service.perform { client in
                client.updateAutomation(id: automation.id, title: title != automation.title ? title : nil, instructions: instructions != automation.instructions ? instructions : nil, everyMinutes: every, at: at).map { LocalAgentRoutine.automation($0) }
            }
        case let .hook(hook):
            let chats: [Int64]?? = state.chats != hook.chats ? .some(state.chats) : nil
            request = service.perform { client in
                client.updateHook(id: hook.id, title: title != hook.title ? title : nil, instructions: instructions != hook.instructions ? instructions : nil, chats: chats).map { LocalAgentRoutine.hook($0) }
            }
        }
        actionsDisposable.add((request |> deliverOnMainQueue).start(next: { routine in
            updateState { current in
                var current = current
                current.saving = false
                current.routine = routine
                return current
            }
            saved(routine)
        }, error: { error in
            updateState { current in
                var current = current
                current.saving = false
                return current
            }
            alert(for: window, info: AIAssistantChatContents.describe(error))
        }))
        return .none
    }

    submit = { [weak controller] in
        _ = controller?.returnKeyAction()
    }

    getController = { [weak controller] in
        return controller
    }

    controller.onDeinit = {
        actionsDisposable.dispose()
    }

    return controller
}
