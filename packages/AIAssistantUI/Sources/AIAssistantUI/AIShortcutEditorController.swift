import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import InputDataUI
import GeneralRows
import Localization
import LocalAgent

private final class Arguments {
    let generate: () -> Void
    let toggleChat: () -> Void
    let delete: () -> Void
    let insert: (String) -> Void
    let pickEmoji: (Control) -> Void

    init(generate: @escaping () -> Void, toggleChat: @escaping () -> Void, delete: @escaping () -> Void, insert: @escaping (String) -> Void, pickEmoji: @escaping (Control) -> Void) {
        self.generate = generate
        self.toggleChat = toggleChat
        self.delete = delete
        self.insert = insert
        self.pickEmoji = pickEmoji
    }
}

private struct State: Equatable {
    var title: String
    var icon: String
    var iconFileId: Int64?
    var script: String
    var describe: String = ""
    var generating = false
    var error: String?
    var showInChat: Bool?
    var canDelete: Bool
}

private let _id_title = InputDataIdentifier("_id_title")
private let _id_icon = InputDataIdentifier("_id_icon")
private let _id_script = InputDataIdentifier("_id_script")
private let _id_describe = InputDataIdentifier("_id_describe")
private let _id_generate = InputDataIdentifier("_id_generate")
private let _id_chat = InputDataIdentifier("_id_chat")
private let _id_delete = InputDataIdentifier("_id_delete")
private let _id_steps = InputDataIdentifier("_id_steps")

private let stepExamples: [(String, String)] = [
    (strings().aiShortcutEditorControllerAskTheAgent, "ask: "),
    (strings().aiShortcutEditorControllerRunATelegramAction, "run: read_messages {\"chat\": \"{{chat_id}}\", \"limit\": 30} -> messages"),
    (strings().aiShortcutEditorControllerAskMeForAValue, strings().aiShortcutEditorControllerInputStepExample),
    (strings().aiShortcutEditorControllerConfirmFirst, strings().aiShortcutEditorControllerConfirmStepExample),
    (strings().aiShortcutEditorControllerSendToTheChat, "send: {{result}}"),
    (strings().aiShortcutEditorControllerShowANote, "say: {{result}}"),
]

private let stepsHelp = strings().aiShortcutEditorControllerStepsHelp

private func entries(_ state: State, arguments: Arguments) -> [InputDataEntry] {
    var entries: [InputDataEntry] = []
    var sectionId: Int32 = 0
    var index: Int32 = 0

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    entries.append(.input(sectionId: sectionId, index: index, value: .string(state.title), error: nil, identifier: _id_title, mode: .plain, data: .init(viewType: .firstItem), placeholder: nil, inputPlaceholder: strings().aiShortcutEditorControllerNamePlaceholder, filter: { $0 }, limit: 40))
    index += 1
    entries.append(.input(sectionId: sectionId, index: index, value: .string(state.icon), error: nil, identifier: _id_icon, mode: .plain, data: .init(viewType: .lastItem, rightItem: AIAssistantChats.pickEmoji != nil ? .action(theme.icons.emojiSmileTab, .custom({ _, control in arguments.pickEmoji(control) })) : nil), placeholder: nil, inputPlaceholder: strings().aiShortcutEditorControllerEmojiPlaceholder, filter: { String($0.prefix(4)) }, limit: 4))
    index += 1

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiShortcutEditorControllerWriteWithAI), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
    index += 1
    entries.append(.input(sectionId: sectionId, index: index, value: .string(state.describe), error: nil, identifier: _id_describe, mode: .plain, data: .init(viewType: .firstItem), placeholder: nil, inputPlaceholder: state.script.isEmpty ? strings().aiShortcutEditorControllerDescribeShortcutPlaceholder : strings().aiShortcutEditorControllerDescribeChangePlaceholder, filter: { $0 }, limit: 400))
    index += 1
    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_generate, data: .init(name: state.generating ? strings().aiShortcutEditorControllerWritingSteps : (state.script.isEmpty ? strings().aiShortcutEditorControllerWriteSteps : strings().aiShortcutEditorControllerRewriteSteps), color: state.describe.isEmpty || state.generating ? theme.colors.grayText : theme.colors.accent, type: state.generating ? .loading : .none, viewType: .lastItem, enabled: !state.describe.isEmpty && !state.generating, action: arguments.generate)))
    index += 1

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiShortcutEditorControllerSteps), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
    index += 1
    entries.append(.input(sectionId: sectionId, index: index, value: .string(state.script), error: state.error.map { InputDataValueError(description: $0, target: .data) }, identifier: _id_script, mode: .plain, data: .init(viewType: .firstItem), placeholder: nil, inputPlaceholder: strings().aiShortcutEditorControllerScriptPlaceholder, filter: { $0 }, limit: 6000))
    index += 1
    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_steps, data: .init(name: strings().aiShortcutEditorControllerAddStep, color: theme.colors.accent, type: .contextSelector("", stepExamples.map { example in
        ContextMenuItem(example.0, handler: {
            arguments.insert(example.1)
        })
    }), viewType: .lastItem)))
    index += 1
    entries.append(.desc(sectionId: sectionId, index: index, text: .markdown(stepsHelp, linkHandler: { _ in }), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem, fontSize: 12)))
    index += 1

    if let showInChat = state.showInChat {
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_chat, data: .init(name: strings().aiShortcutEditorControllerShowInAllChats, color: theme.colors.text, type: .switchable(showInChat), viewType: .singleItem, action: arguments.toggleChat)))
        index += 1
    }

    if state.canDelete {
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_delete, data: .init(name: strings().aiShortcutEditorControllerDeleteShortcut, color: theme.colors.redUI, type: .none, viewType: .singleItem, action: arguments.delete)))
        index += 1
    }

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1
    return entries
}

func AIShortcutEditorController(context: any AccountContextProtocol, shortcuts: AIAssistantShortcuts, shortcut: AIShortcut?) -> InputDataModalController {
    let actionsDisposable = DisposableSet()
    let isLibraryItem = shortcut.map { item in shortcuts.store.shortcuts.contains { $0.id == item.id } } ?? false
    let pinned = shortcut.map { shortcuts.store.isPinned($0.id) } ?? true
    let initialState = State(title: shortcut?.title ?? "", icon: shortcut?.icon ?? "", iconFileId: shortcut?.iconFileId, script: shortcut?.script ?? "", showInChat: pinned, canDelete: isLibraryItem)
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((State) -> State) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }

    var close: (() -> Void)?
    var getController: (() -> InputDataController?)?

    let arguments = Arguments(generate: {
        let state = stateValue.with { $0 }
        guard !state.describe.isEmpty, !state.generating else {
            return
        }
        updateState { current in
            var current = current
            current.generating = true
            current.error = nil
            return current
        }
        let signatures = LocalAgentActionService.actionSignatures
        let script = state.script.isEmpty ? nil : state.script
        let checked: Signal<AIShortcut, LocalAgentError> = AIAssistantService.shared.perform { client in
            AIShortcutEditing.write(state.describe, current: script, tools: LocalAgentCatalog.tools) { description, current in
                client.shortcut(description: description, current: current, actions: signatures)
            }
        }
        actionsDisposable.add((checked |> deliverOnMainQueue).start(next: { generated in
            updateState { current in
                var current = current
                current.generating = false
                current.script = generated.script
                current.describe = ""
                if current.title.isEmpty || !generated.title.isEmpty && state.script.isEmpty {
                    current.title = generated.title
                }
                if current.icon.isEmpty {
                    current.icon = generated.icon
                }
                current.error = AIShortcutScript.check(generated.script, tools: LocalAgentCatalog.tools)?.description
                return current
            }
        }, error: { error in
            updateState { current in
                var current = current
                current.generating = false
                current.error = error.text
                return current
            }
        }))
    }, toggleChat: {
        updateState { current in
            var current = current
            current.showInChat = !(current.showInChat ?? false)
            return current
        }
    }, delete: {
        guard let shortcut else {
            return
        }
        let window = context.window
        shortcuts.confirmDelete(shortcut, window: window) {
            close?()
        }
    }, insert: { line in
        updateState { current in
            var current = current
            current.script = AIShortcutEditing.append(line, to: current.script)
            current.error = nil
            return current
        }
    }, pickEmoji: { control in
        AIAssistantChats.pickEmoji?(context, control, { emoji, fileId in
            updateState { current in
                var current = current
                current.icon = emoji
                current.iconFileId = fileId
                return current
            }
        })
    })

    let signal = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        return InputDataSignalValue(entries: entries(state, arguments: arguments))
    }

    let controller = InputDataController(dataSignal: signal, title: shortcut == nil ? strings().aiShortcutEditorControllerNewShortcut : strings().aiShortcutEditorControllerEditShortcut, validateData: { _ in
        let state = stateValue.with { $0 }
        switch AIShortcutEditing.save(shortcut, title: state.title, icon: state.icon, iconFileId: state.iconFileId, script: state.script, in: shortcuts.store, showInChats: state.showInChat, tools: LocalAgentCatalog.tools) {
        case let .failure(error):
            updateState { current in
                var current = current
                current.error = error.description
                return current
            }
            return .fail(.fields([_id_script: .shake]))
        case .success:
            break
        }
        shortcuts.changed()
        close?()
        return .none
    }, updateDatas: { data in
        updateState { current in
            var current = current
            current.title = data[_id_title]?.stringValue ?? current.title
            let icon = data[_id_icon]?.stringValue ?? current.icon
            if icon != current.icon {
                current.iconFileId = nil
            }
            current.icon = icon
            let script = data[_id_script]?.stringValue ?? current.script
            if script != current.script {
                current.error = nil
            }
            current.script = script
            current.describe = data[_id_describe]?.stringValue ?? current.describe
            return current
        }
        return .none
    }, hasDone: false)

    getController = { [weak controller] in
        return controller
    }
    _ = getController

    controller.onDeinit = {
        actionsDisposable.dispose()
    }

    let modalInteractions = ModalInteractions(acceptTitle: strings().aiShortcutEditorControllerSave, accept: { [weak controller] in
        _ = controller?.returnKeyAction()
    }, singleButton: true)

    let modalController = InputDataModalController(controller, modalInteractions: modalInteractions, size: NSMakeSize(400, 520))

    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: {
        close?()
    })

    close = { [weak modalController] in
        modalController?.modal?.close()
    }

    return modalController
}

func AIShortcutInputController(title: String, prompt: String, completion: @escaping (String?) -> Void) -> InputDataModalController {
    var answered = false
    var value = ""
    let finish: (String?) -> Void = { result in
        guard !answered else {
            return
        }
        answered = true
        completion(result)
    }
    let signal: Signal<InputDataSignalValue, NoError> = .single(InputDataSignalValue(entries: [
        .sectionId(0, type: .normal),
        .desc(sectionId: 1, index: 0, text: .plain(prompt), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)),
        .input(sectionId: 1, index: 1, value: .string(""), error: nil, identifier: _id_title, mode: .plain, data: .init(viewType: .singleItem), placeholder: nil, inputPlaceholder: prompt, filter: { $0 }, limit: 1000),
        .sectionId(1, type: .normal),
    ]))
    var close: (() -> Void)?
    let controller = InputDataController(dataSignal: signal, title: title, validateData: { data in
        let text = (data[_id_title]?.stringValue ?? value).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return .fail(.fields([_id_title: .shake]))
        }
        finish(text)
        close?()
        return .none
    }, updateDatas: { data in
        value = data[_id_title]?.stringValue ?? value
        return .none
    })
    controller.onDeinit = {
        finish(nil)
    }
    let modalInteractions = ModalInteractions(acceptTitle: strings().aiShortcutEditorControllerContinue, accept: { [weak controller] in
        _ = controller?.returnKeyAction()
    }, singleButton: true)
    let modalController = InputDataModalController(controller, modalInteractions: modalInteractions)
    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: {
        close?()
    })
    close = { [weak modalController] in
        modalController?.modal?.close()
    }
    return modalController
}
