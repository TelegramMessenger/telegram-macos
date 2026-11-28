import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import AlertsUI
import HiddenChats
import HiddenSpace

private let _id_phrase = InputDataIdentifier("_id_hidden_chats_phrase")
private let _id_repeat = InputDataIdentifier("_id_hidden_chats_phrase_repeat")
private let _id_change = InputDataIdentifier("_id_hidden_chats_change")
private let _id_delete = InputDataIdentifier("_id_hidden_chats_delete")

private enum Mode {
    case create
    case change
}

private struct State: Equatable {
    var phrase: String = ""
    var repeated: String = ""
}

private final class Arguments {
    let explain: () -> Void
    let changePhrase: () -> Void
    let deleteSpace: () -> Void

    init(explain: @escaping () -> Void, changePhrase: @escaping () -> Void, deleteSpace: @escaping () -> Void) {
        self.explain = explain
        self.changePhrase = changePhrase
        self.deleteSpace = deleteSpace
    }
}

private func entries(_ state: State, mode: Mode, showsSpaceActions: Bool, arguments: Arguments) -> [InputDataEntry] {
    var entries: [InputDataEntry] = []
    var sectionId: Int32 = 0
    var index: Int32 = 0

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    let phrasePlaceholder: String
    switch mode {
    case .create:
        phrasePlaceholder = "Phrase" //TODOLANG
    case .change:
        phrasePlaceholder = "New Phrase" //TODOLANG
    }

    entries.append(.input(sectionId: sectionId, index: index, value: .string(state.phrase), error: nil, identifier: _id_phrase, mode: .secure, data: InputDataRowData(viewType: .firstItem), placeholder: nil, inputPlaceholder: phrasePlaceholder, filter: { $0 }, limit: 255))
    index += 1

    entries.append(.input(sectionId: sectionId, index: index, value: .string(state.repeated), error: nil, identifier: _id_repeat, mode: .secure, data: InputDataRowData(viewType: .lastItem), placeholder: nil, inputPlaceholder: "Repeat Phrase", filter: { $0 }, limit: 255)) //TODOLANG
    index += 1

    switch mode {
    case .create:
        entries.append(.desc(sectionId: sectionId, index: index, text: .markdown("To open hidden chats, type the phrase in chat search. Each phrase opens its own set of chats: a new phrase starts empty, and phrases you set earlier keep working. Hidden chats work only in this app on this Mac and don't sync to your other devices. [How it works]()", linkHandler: { _ in //TODOLANG
            arguments.explain()
        }), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1
    case .change:
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain("The chats in this space stay where they are. The old phrase stops working."), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem))) //TODOLANG
        index += 1
    }

    entries.append(.desc(sectionId: sectionId, index: index, text: .plain("Use at least \(HiddenSpacePhrase.minimumLength) characters, ideally several words. Don't forget it: the phrase isn't stored anywhere and can't be recovered. Without it, these chats stay hidden on this Mac for good, even if you log out and log back in."), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem))) //TODOLANG
    index += 1

    if showsSpaceActions {
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.desc(sectionId: sectionId, index: index, text: .plain("THIS SPACE"), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem))) //TODOLANG
        index += 1

        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_change, data: .init(name: "Change Phrase", color: theme.colors.text, type: .next, viewType: .firstItem, action: arguments.changePhrase))) //TODOLANG
        index += 1

        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_delete, data: .init(name: "Delete Space", color: theme.colors.redUI, type: .none, viewType: .lastItem, action: arguments.deleteSpace))) //TODOLANG
        index += 1

        entries.append(.desc(sectionId: sectionId, index: index, text: .plain("These apply to the space you opened with your phrase. Deleting it returns its chats to your main list."), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem))) //TODOLANG
        index += 1
    }

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    return entries
}

public func HiddenChatsPhraseController(context: any AccountContextProtocol) -> InputDataController {
    return makeHiddenChatsPhraseController(context: context, mode: .create)
}

private func makeHiddenChatsPhraseController(context: any AccountContextProtocol, mode: Mode) -> InputDataController {
    let initialState = State()
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((State) -> State) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }

    var getController: (() -> ViewController?)? = nil
    var window: Window {
        return bestWindow(context, getController?())
    }

    let hiddenChats = HiddenChatsContext.context(for: context.account)
    let showsSpaceActions = mode == .create && hiddenChats.isPrivate

    let closedText = "Hidden chats are closed. Type your phrase in chat search to open them, then manage the space here." //TODOLANG
    let arguments = Arguments(explain: {
        HiddenSpaceAbout.show(context: context)
    }, changePhrase: {
        guard hiddenChats.isPrivate else {
            alert(for: window, info: closedText)
            return
        }
        context.bindings.rootNavigation().push(makeHiddenChatsPhraseController(context: context, mode: .change))
    }, deleteSpace: {
        guard hiddenChats.isPrivate else {
            alert(for: window, info: closedText)
            return
        }
        verifyAlert(for: window, header: "Delete Space", information: "Its chats return to your main list and this phrase stops working. This can't be undone.", ok: "Delete", isDestructive: true, successHandler: { _ in //TODOLANG
            guard hiddenChats.isPrivate else {
                alert(for: window, info: closedText)
                return
            }
            HiddenChatsEntry.shared.deleteCurrentSpace?(context.account)
            getController?()?.navigationController?.back()
        })
    })

    let signal = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        return InputDataSignalValue(entries: entries(state, mode: mode, showsSpaceActions: showsSpaceActions, arguments: arguments))
    }

    let title: String
    switch mode {
    case .create:
        title = "Hidden Chats" //TODOLANG
    case .change:
        title = "Change Phrase" //TODOLANG
    }

    let controller = InputDataController(dataSignal: signal, title: title, validateData: { data in
        let phrase = data[_id_phrase]?.stringValue ?? ""
        let repeated = data[_id_repeat]?.stringValue ?? ""
        guard let normalized = HiddenSpacePhrase.normalize(phrase) else {
            return .fail(.fields([_id_phrase: .shake]))
        }
        guard HiddenSpacePhrase.normalize(repeated) == normalized else {
            return .fail(.fields([_id_repeat: .shake]))
        }
        guard let store = HiddenChatsEntry.shared.spaceStore else {
            return .fail(.alert("Hidden chats are not available right now.")) //TODOLANG
        }
        let save: (@escaping (InputDataValidation) -> Void) -> Void = { next in
            DispatchQueue.global(qos: .userInitiated).async {
                let succeeded: Bool
                var phraseInUse = false
                switch mode {
                case .create:
                    if let creation = try? store.create(phrase: normalized, avoiding: HiddenChatsEntry.shared.occupiedSlots) {
                        HiddenChatsEntry.shared.setSlot(creation.slot.index, occupied: true)
                        succeeded = true
                    } else {
                        succeeded = false
                    }
                case .change:
                    do {
                        try hiddenChats.changePhrase(to: normalized, store: store)
                        succeeded = true
                    } catch let error as HiddenSpaceError {
                        phraseInUse = error == .phraseInUse
                        succeeded = false
                    } catch {
                        succeeded = false
                    }
                }
                DispatchQueue.main.async {
                    if succeeded {
                        switch mode {
                        case .create:
                            showModalText(for: window, text: "Phrase set. Type it in chat search to open hidden chats.") //TODOLANG
                        case .change:
                            showModalText(for: window, text: "Phrase changed.") //TODOLANG
                        }
                        next(.success(.navigationBack))
                    } else if phraseInUse {
                        next(.fail(.alert("This phrase already opens another space. Choose a different one."))) //TODOLANG
                    } else {
                        next(.fail(.alert("Couldn't save the phrase. Try again."))) //TODOLANG
                    }
                }
            }
        }
        return .fail(.doSomething(next: { next in
            verifyAlert(for: window, header: "Remember This Phrase", information: "There is no way to recover it. If you forget it, the chats you hide under it stay hidden on this Mac for good, even if you log out and log back in.", ok: "I'll Remember It", successHandler: { _ in //TODOLANG
                save(next)
            }, cancelHandler: {
                next(.none)
            })
        }))
    }, updateDatas: { data in
        updateState { current in
            var current = current
            current.phrase = data[_id_phrase]?.stringValue ?? current.phrase
            current.repeated = data[_id_repeat]?.stringValue ?? current.repeated
            return current
        }
        return .none
    }, hasDone: true)

    getController = { [weak controller] in
        return controller
    }

    return controller
}
