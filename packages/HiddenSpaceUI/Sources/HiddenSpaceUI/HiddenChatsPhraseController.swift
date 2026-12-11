import Cocoa
import TGUIKit
import TelegramContext
import TelegramUtils
import InputDataUI
import BasicAlerts
import LoomCore
import LoomUI
import HiddenChats
import HiddenSpace

private enum Mode {
    case create
    case change
}

private final class HiddenChatsPhraseScreenController: LoomScreenController {
    private var focused = false
    override var removeAfterDisapper: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !focused {
            focused = true
            _ = loomView?.focusField(id: "phrase")
        }
    }
}

public func HiddenChatsPhraseController(context: any AccountContextProtocol) -> ViewController? {
    return makeHiddenChatsPhraseController(context: context, mode: .create)
}

private func makeHiddenChatsPhraseController(context: any AccountContextProtocol, mode: Mode) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI,
          let controller = try? HiddenChatsPhraseScreenController(.bundled(id: "hiddenchats.phrase", bundle: .module), environment: environment, titleKey: mode == .create ? "HiddenChats.Phrase.Title" : "HiddenChats.Phrase.ChangeTitle") else {
        return nil
    }
    controller.doneTitleKey = "Navigation.Done"

    let hiddenChats = HiddenChatsContext.context(for: context.account)
    let showsSpaceActions = mode == .create && hiddenChats.isPrivate

    controller.set("change", .bool(mode == .change))
    controller.set("spaceActions", .bool(showsSpaceActions))
    controller.set("minLength", .int(HiddenSpacePhrase.minimumLength))

    let window: () -> Window = { [weak controller] in
        bestWindow(context, controller)
    }
    let localize: (String) -> String = { [weak controller] key in
        controller?.localize(key) ?? key
    }
    let closed = {
        alert(for: window(), info: localize("HiddenChats.Phrase.Closed"))
    }

    let changePhrase = {
        guard hiddenChats.isPrivate else {
            closed()
            return
        }
        if let next = makeHiddenChatsPhraseController(context: context, mode: .change) {
            context.bindings.rootNavigation().push(next)
        }
    }

    let deleteSpace = { [weak controller] in
        guard hiddenChats.isPrivate else {
            closed()
            return
        }
        verifyAlert(for: window(), header: localize("HiddenChats.Phrase.DeleteHeader"), information: localize("HiddenChats.Phrase.DeleteText"), ok: localize("HiddenChats.Phrase.DeleteOK"), isDestructive: true, successHandler: { _ in
            guard hiddenChats.isPrivate else {
                closed()
                return
            }
            HiddenChatsEntry.shared.deleteCurrentSpace?(context.account)
            controller?.navigationController?.back()
        })
    }

    let save: (String) -> Void = { [weak controller] normalized in
        guard let store = HiddenChatsEntry.shared.spaceStore as? HiddenSpaceStore else { return }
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
                        showModalText(for: window(), text: localize("HiddenChats.Phrase.SetDone"))
                    case .change:
                        showModalText(for: window(), text: localize("HiddenChats.Phrase.Changed"))
                    }
                    controller?.navigationController?.back()
                } else if phraseInUse {
                    alert(for: window(), info: localize("HiddenChats.Phrase.InUse"))
                } else {
                    alert(for: window(), info: localize("HiddenChats.Phrase.SaveFailed"))
                }
            }
        }
    }

    let done: () -> Void = { [weak controller] in
        let phrase = controller?.loomView?.secretField("hiddenchats.phrase").text ?? ""
        let repeated = controller?.loomView?.secretField("hiddenchats.repeat").text ?? ""
        guard let normalized = HiddenSpacePhrase.normalize(phrase) else {
            controller?.loomView?.shake(id: "phrase")
            return
        }
        guard HiddenSpacePhrase.normalize(repeated) == normalized else {
            controller?.loomView?.shake(id: "repeat")
            return
        }
        guard HiddenChatsEntry.shared.spaceStore != nil else {
            alert(for: window(), info: localize("HiddenChats.Phrase.Unavailable"))
            return
        }
        verifyAlert(for: window(), header: localize("HiddenChats.Phrase.RememberHeader"), information: localize("HiddenChats.Phrase.RememberText"), ok: localize("HiddenChats.Phrase.RememberOK"), successHandler: { _ in
            save(normalized)
        })
    }

    controller.onEvent = { event, args in
        let id = args.first?.asString
        switch (event, id) {
        case ("submit", _), ("done", _):
            done()
        case ("link", _):
            HiddenSpaceAbout.show(context: context)
        case ("open", "change"?):
            changePhrase()
        case ("open", "delete"?):
            deleteSpace()
        default:
            break
        }
    }

    return controller
}
