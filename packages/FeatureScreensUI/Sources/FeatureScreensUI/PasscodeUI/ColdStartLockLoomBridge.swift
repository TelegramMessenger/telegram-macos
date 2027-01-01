import Dispatch
import InputDataUI
import LoomApp
import LoomUI
import SwiftSignalKit
import TelegramTheme

extension ColdStartLockModel {
    var snapshot: Value {
        ["coldStart": .bool(coldStart), "touchId": .bool(isTouchIdVisible), "verifying": .bool(isVerifying),
         "recovery": recovery.map { .string($0.rawValue) } ?? .null, "canRetry": .bool(hasRetryHandler)]
    }
    func bind(to view: any LoomPageView & LoomSecretFieldHost) {
        let field = view.secretField("coldStartLock.passcode")
        field.onSubmit = { [weak self] in self?.submit($0) }
        onChange = { [weak self, weak view] in if let self { view?.set("lock", self.snapshot) } }
        onEvent = { [weak view, weak field] event in
            if event == .cleared { field?.clear() }
            DispatchQueue.main.async { [weak view] in _ = view?.dispatch(event.rawValue) }
        }
        onChange?()
    }

    func perform(_ command: String, in view: any LoomSecretFieldHost) {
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
    public func bind(_ configuration: inout LoomScreenConfiguration) { configuration.state["lock"] = lockModel.snapshot }

    public func close() {
        lockModel.appearance.dispose()
        disappear()
    }

    public func attach(_ screen: LoomScreenController) {
        self.screen = screen
        closeImpl = { [weak screen] in screen?.finish(.null) }
        screen.onEvent = { [weak screen, self] name, args in
            guard let view = screen?.platformView as? any LoomPageView & LoomSecretFieldHost else { return }
            if name == "start" {
                lockModel.bind(to: view)
                lockModel.appearance.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak view] change in
                    let theme = change.presentation
                    let mode: Value = switch theme.controllerBackgroundMode {
                    case .gradient: "gradient"
                    case .background: "background"
                    default: .null
                    }
                    view?.set("look", ["bubbled": .bool(theme.bubbled), "backgroundMode": mode,
                                          "sameColors": .bool(theme.chatBackground == theme.chatServiceItemColor)])
                }))
                start()
            } else if name == "command", let command = args.first?.asString { lockModel.perform(command, in: view) }
        }
    }
}
