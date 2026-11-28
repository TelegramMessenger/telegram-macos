import Localization
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramTheme
import InputDataUI
import GeneralRows
import AlertsUI
import LocalAgent

private final class Arguments {
    let togglePause: () -> Void
    let delete: () -> Void
    init(togglePause: @escaping () -> Void, delete: @escaping () -> Void) {
        self.togglePause = togglePause
        self.delete = delete
    }
}

private struct State: Equatable {
    var automation: LocalAgentAutomation
}

private let _id_header = InputDataIdentifier("_id_header")
private let _id_pause = InputDataIdentifier("_id_pause")
private let _id_delete = InputDataIdentifier("_id_delete")
private let _id_instructions = InputDataIdentifier("_id_instructions")
private let _id_repeats = InputDataIdentifier("_id_repeats")
private let _id_next = InputDataIdentifier("_id_next")
private let _id_last = InputDataIdentifier("_id_last")

private func title(_ automation: LocalAgentAutomation) -> String {
    return automation.kind == .watch ? strings().aiAssistantAutomationControllerWatchTitle(automation.title) : automation.title
}

private func repeats(_ automation: LocalAgentAutomation) -> String {
    let minutes = automation.everyMinutes
    if minutes <= 0 {
        return strings().aiAssistantAutomationControllerOnce
    }
    if minutes % 1440 == 0 {
        return minutes == 1440 ? strings().aiAssistantAutomationControllerEveryDay : strings().aiAssistantAutomationControllerEveryDaysOther(minutes / 1440)
    }
    if minutes % 60 == 0 {
        return minutes == 60 ? strings().aiAssistantAutomationControllerEveryHour : strings().aiAssistantAutomationControllerEveryHoursOther(minutes / 60)
    }
    return strings().aiAssistantAutomationControllerEveryMinutesOther(minutes)
}

private func nextRun(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.doesRelativeDateFormatting = true
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    return formatter.string(from: date)
}

private func subtitle(_ automation: LocalAgentAutomation) -> String {
    if automation.paused {
        return strings().aiAssistantAutomationControllerPaused
    }
    if let date = automation.nextRun {
        return strings().aiAssistantAutomationControllerNextRunDate(nextRun(date))
    }
    return repeats(automation)
}

private func entries(_ state: State, arguments: Arguments) -> [InputDataEntry] {
    var entries: [InputDataEntry] = []
    var sectionId: Int32 = 0
    var index: Int32 = 0
    let automation = state.automation

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    let symbol = automation.kind == .watch ? "bell.fill" : "clock.fill"
    let header = AIAssistantTaskHeaderItem.Content(title: title(automation), subtitle: subtitle(automation), badge: .symbol(automation.paused ? "pause.fill" : symbol, automation.paused ? theme.colors.grayIcon : theme.colors.accent))
    entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_header, equatable: InputDataEquatable(header), comparable: nil, item: { initialSize, stableId in
        return AIAssistantTaskHeaderItem(initialSize, stableId: stableId, content: header, viewType: .firstItem)
    }))
    index += 1
    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_pause, data: .init(name: automation.paused ? strings().aiAssistantAutomationControllerResume : strings().aiAssistantAutomationControllerPause, color: theme.colors.accent, type: .none, viewType: .innerItem, action: arguments.togglePause)))
    index += 1
    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_delete, data: .init(name: strings().aiAssistantAutomationControllerDelete, color: theme.colors.redUI, type: .none, viewType: .lastItem, action: arguments.delete)))
    index += 1

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantAutomationControllerSchedule), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
    index += 1
    let next = automation.paused ? nil : automation.nextRun
    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_repeats, data: .init(name: strings().aiAssistantAutomationControllerRepeats, color: theme.colors.text, type: .context(repeats(automation)), viewType: next == nil ? .singleItem : .firstItem, enabled: false)))
    index += 1
    if let next {
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_next, data: .init(name: strings().aiAssistantAutomationControllerNextRun, color: theme.colors.text, type: .context(nextRun(next)), viewType: .lastItem, enabled: false)))
        index += 1
    }

    if !automation.instructions.isEmpty {
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantAutomationControllerInstructions), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        let instructions = automation.instructions
        entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_instructions, equatable: InputDataEquatable(instructions), comparable: nil, item: { initialSize, stableId in
            return AIAssistantMarkdownRowItem(initialSize, stableId: stableId, viewType: .singleItem, markdown: instructions)
        }))
        index += 1
    }

    if let last = automation.lastResult, !last.isEmpty {
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantAutomationControllerLastRun), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_last, equatable: InputDataEquatable(last), comparable: nil, item: { initialSize, stableId in
            return AIAssistantMarkdownRowItem(initialSize, stableId: stableId, viewType: .singleItem, markdown: last, color: theme.colors.grayText)
        }))
        index += 1
    }

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1
    return entries
}

func AIAssistantAutomationModal(automation: LocalAgentAutomation, window: Window, changed: @escaping () -> Void) -> InputDataModalController {
    let actionsDisposable = DisposableSet()
    let service = AIAssistantService.shared
    var close: (() -> Void)? = nil

    let initialState = State(automation: automation)
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((State) -> State) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }

    let arguments = Arguments(togglePause: {
        let current = stateValue.with { $0.automation }
        let paused = !current.paused
        actionsDisposable.add((service.perform { $0.pauseAutomation(id: current.id, paused: paused) } |> deliverOnMainQueue).start(error: { error in
            alert(for: window, info: AIAssistantChatContents.describe(error))
        }, completed: {
            updateState { state in
                var state = state
                let a = state.automation
                state.automation = LocalAgentAutomation(id: a.id, kind: a.kind, title: a.title, instructions: a.instructions, everyMinutes: a.everyMinutes, paused: paused, nextRun: a.nextRun, lastResult: a.lastResult, chatKey: a.chatKey)
                return state
            }
            changed()
        }))
    }, delete: {
        let current = stateValue.with { $0.automation }
        verifyAlert(for: window, header: strings().aiAssistantAutomationControllerDeleteAutomation, information: strings().aiAssistantAutomationControllerStopRunning(title(current)), ok: strings().aiAssistantAutomationControllerDelete, successHandler: { _ in
            actionsDisposable.add((service.perform { $0.removeAutomation(id: current.id) } |> deliverOnMainQueue).start(error: { error in
                alert(for: window, info: AIAssistantChatContents.describe(error))
            }, completed: {
                changed()
                close?()
            }))
        })
    })

    let signal = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        return InputDataSignalValue(entries: entries(state, arguments: arguments))
    }

    let controller = InputDataController(dataSignal: signal, title: automation.kind == .watch ? strings().aiAssistantAutomationControllerWatch : strings().aiAssistantAutomationControllerAutomation)
    controller.onDeinit = {
        actionsDisposable.dispose()
    }

    let modalInteractions = ModalInteractions(acceptTitle: strings().aiAssistantAutomationControllerDone, accept: {
        close?()
    }, singleButton: true)
    let modalController = InputDataModalController(controller, modalInteractions: modalInteractions, size: NSMakeSize(420, 0))
    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: {
        close?()
    })
    close = { [weak modalController] in
        modalController?.modal?.close()
    }
    return modalController
}
