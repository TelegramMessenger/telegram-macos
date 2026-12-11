import BasicAlerts
import Foundation
import InputDataUI
import LoomCore
import TGUIKit

public enum LockdownDialogsLoomScreens {
    private static var registeredBundle: Bundle?

    public static func register(bundle: Bundle) {
        registeredBundle = bundle
        LoomScreenRegistry.registerScreen("alerts.lockdown_confirm", bundle: bundle) { _, arguments in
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
        LockdownConfirmationEntry.handler = { window, title, information, action, useLoomCaption, completion in
            presentLockdownActionConfirmation(for: window, title: title, information: information, action: action, useLoomCaption: useLoomCaption, completion: completion)
        }
    }

    static func ensureRegistered() {
        if LoomScreenRegistry.entry("alerts.lockdown_confirm") == nil, let bundle = registeredBundle {
            register(bundle: bundle)
        }
    }
}
