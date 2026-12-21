import Dispatch
import InputDataUI
import LoomCore
import LoomAppKit; import ColorEquality
import LoomUI
import SwiftSignalKit
import TelegramTheme

extension ColdStartLockModel {
    var snapshot: Value {
        ["coldStart": .bool(coldStart), "touchId": .bool(isTouchIdVisible), "verifying": .bool(isVerifying),
         "recovery": recovery.map { .string($0.rawValue) } ?? .null, "canRetry": .bool(hasRetryHandler)]
    }
    func bind(to view: LoomView) {
        let field = view.secretField("coldStartLock.passcode")
        field.onSubmit = { [weak self] in self?.submit($0) }
        onChange = { [weak self, weak view] in if let self { view?.publish("lock", self.snapshot) } }
        onEvent = { [weak view, weak field] event in
            if event == .cleared { field?.clear() }
            DispatchQueue.main.async { [weak view] in _ = view?.handle(event.rawValue) }
        }
        onChange?()
    }

    func perform(_ command: String, in view: LoomView) {
        switch command {
        case "submit": view.secretField("coldStartLock.passcode").submit()
        case "retry": runRetry()
        case "reset": logoutImpl()
        case "quit": quitImpl()
        case "touchId": touchIdImpl()
        default: break
        }
    }
}

extension PasscodeLockSession {
    func configuration() -> LoomScreenConfiguration {
        let appearance = MetaDisposable()
        return LoomScreenConfiguration(state: ["lock": lockModel.snapshot], onClose: { [weak self] in
            appearance.dispose()
            self?.disappear()
        }, configure: { controller in
            guard let screen = (controller as? LoomScreenModal)?.screen else { return }
            self.windowProvider = { [weak screen] in screen?.loomView?.window as? Window }
            self.closeImpl = { [weak screen] in screen?.finish(.null) }
            screen.onEvent = { [weak screen, self] name, args in
                guard let view = screen?.loomView else { return }
                if name == "start" {
                    lockModel.bind(to: view)
                    appearance.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak view] change in
                        let theme = change.presentation
                        let mode: Value = switch theme.controllerBackgroundMode {
                        case .gradient: "gradient"
                        case .background: "background"
                        default: .null
                        }
                        view?.publish("look", ["bubbled": .bool(theme.bubbled), "backgroundMode": mode,
                                              "sameColors": .bool(theme.chatBackground == theme.chatServiceItemColor)])
                    }))
                    start()
                } else if name == "command", let command = args.first?.asString { lockModel.perform(command, in: view) }
            }
        })
    }
}
