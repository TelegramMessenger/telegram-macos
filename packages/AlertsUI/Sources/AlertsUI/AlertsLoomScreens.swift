import CoreGraphics
import InputDataUI
import LoomCore
import TelegramTheme
import TGUIKit

public enum AlertsLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("alerts.lockdown_confirm", bundle: .module) { _, arguments in
            let screen: LockdownConfirmationLoomLibrary.Screen
            if let existing = arguments.native("screen", as: LockdownConfirmationLoomLibrary.Screen.self) {
                screen = existing
            } else {
                let title = arguments.native("title", as: String.self) ?? arguments.state["title"]?.asString ?? ""
                let information = arguments.native("information", as: String.self) ?? arguments.state["information"]?.asString ?? ""
                let action = arguments.native("action", as: String.self) ?? ""
                let completion = arguments.native("completion", as: ((Bool) -> Void).self) ?? { _ in }
                screen = LockdownConfirmationLoomLibrary.make(title: title, information: information, action: action, completion: completion)
            }
            return LoomScreenConfiguration(
                state: screen.state,
                libraries: screen.libraries,
                media: screen.media,
                modal: screen.modal,
                onResult: screen.onResult,
                onClose: screen.onClose
            )
        }
        LoomScreenRegistry.registerScreen("alerts.progress_modal", bundle: .module) { _, arguments in
            guard let session = arguments.native("session", as: ProgressModalLoomLibrary.Session.self) else {
                return nil
            }
            let screen = ProgressModalLoomLibrary.make(session: session)
            return LoomScreenConfiguration(
                libraries: screen.libraries,
                images: screen.images,
                hostTextRegistry: session.hostText,
                onClose: screen.onClose
            )
        }
        LoomScreenRegistry.registerScreen("alerts.modal", bundle: .module) { _, arguments in
            guard let data = arguments.native("data", as: ModalAlertData.self) else {
                return nil
            }
            let presentation = arguments.native("presentation", as: TelegramPresentationTheme.self) ?? theme
            let layout = arguments.native("layout", as: ModalAlertData.Layout.self)
            let takeNewData = arguments.native("takeNewData", as: ((@escaping (ModalAlertData) -> Void) -> Void).self)
            let onDeinit = arguments.native("onDeinit", as: (() -> Void).self)
            let completion = arguments.native("completion", as: ((ModalAlertResult) -> Void).self) ?? { _ in }
            let cancel = arguments.native("cancel", as: (() -> Void).self) ?? {}
            let screen = ModalAlertLoomLibrary.make(
                data: data,
                presentation: presentation,
                layout: layout,
                takeNewData: takeNewData,
                onDeinit: onDeinit
            )
            var meta = screen.meta
            if layout?.usesFullHeaderInset == true {
                meta["headerContentInset"] = .int(56)
            }
            return LoomScreenConfiguration(
                account: screen.account,
                title: data.title ?? "",
                libraries: screen.libraries,
                media: screen.media,
                mediaMeasure: screen.mediaMeasure,
                images: screen.images,
                presentation: screen.chromePresentation,
                meta: meta,
                onResult: { ModalAlertLoomLibrary.deliverResult($0, field: screen.field(), completion: completion, cancel: cancel) },
                onClose: screen.onClose
            )
        }
    }

    static func ensureRegistered() {
        if LoomScreenRegistry.entry("alerts.modal") == nil
            || LoomScreenRegistry.entry("alerts.lockdown_confirm") == nil
            || LoomScreenRegistry.entry("alerts.progress_modal") == nil {
            register()
        }
    }
}
