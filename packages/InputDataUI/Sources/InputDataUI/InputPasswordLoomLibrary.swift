import Cocoa
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

public enum InputPasswordLoomLibrary {
    static func make(context: any AccountContextProtocol, checker: @escaping (String) -> Signal<Never, InputPasswordValueError>) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("password.check") { [weak context] args, call, _ in
            guard args.count == 2, let attempt = args[1].asInt, attempt > 0 else { return {} }
            let id = Value.int(attempt)
            let password = (call.origin as? LoomView)?.secretField("input.password").text ?? ""
            let event = args[0].text
            guard let context else {
                call.send(event, [id, .string("generic"), .null])
                return {}
            }

            var settled = false
            func reply(_ result: String, _ message: Value = .null) {
                guard !settled else { return }
                settled = true
                call.send(event, [id, .string(result), message])
            }

            let signal = checker(password) |> deliverOnMainQueue |> afterDisposed {
                DispatchQueue.main.async { reply("cancelled") }
            }
            let disposable = showModalProgress(signal: signal, for: context.window).start(error: { error in
                switch error {
                case .wrong:
                    reply("wrong")
                case .generic:
                    reply("generic")
                case let .custom(message):
                    reply("custom", .string(message))
                }
            }, completed: {
                reply("success")
            })
            return {
                settled = true
                disposable.dispose()
            }
        }
        return libraries
    }

    static func clearOnDisappear(_ screen: LoomScreenController, restoring interactions: ModalInteractions? = nil) {
        let previousTitle = interactions?.acceptTitle
        screen.afterDisappear = { [weak screen, weak interactions] in
            if let screen {
                screen.loomView?.secretField("input.password").clear()
                screen.handle("removed")
                screen.loomView?.runtime.stopSources()
            }
            if let previousTitle, let interactions {
                interactions.acceptTitle = previousTitle
                interactions.updateDone { $0.set(text: previousTitle, for: .Normal) }
            }
        }
    }

    static func push(_ screen: LoomScreenController, in modal: LoomModalController) {
        let interactions = modal.modalInteractions
        clearOnDisappear(screen, restoring: interactions)
        screen.analyticsContext = modal.analyticsContext
        screen.hostModal = modal
        screen.leftModalHeader = ModalHeaderData(image: theme.icons.chatNavigationBack, handler: { [weak modal] in
            modal?.pop(animated: true)
        }, isCloseButton: false)
        modal.push(screen, animated: true)
        if let interactions, let button = screen.meta["button"]?.asString {
            let title = screen.localize(button)
            interactions.acceptTitle = title
            interactions.updateDone { $0.set(text: title, for: .Normal) }
        }
    }
}
