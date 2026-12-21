import Foundation
import InputDataUI
import LoomCore

public enum LockdownDialogsLoomScreens {
    private static var registeredBundle: Bundle?

    public static let sliderHooks: (dissolve: (LoomCall, String) -> Void, slide: (LoomCall, Double, Double, String) -> Void, interacting: (LoomCall, Bool) -> Void) = (
        { call, event in (call.ownerScreen?.hostObject("confirmSlider") as LockdownConfirmationSession?)?.dissolve { call.send(event, []) } },
        { call, target, duration, event in (call.ownerScreen?.hostObject("confirmSlider") as LockdownConfirmationSession?)?.slider.slide(to: CGFloat(target), duration: duration) { if !event.isEmpty { call.send(event, []) } } },
        { call, active in (call.ownerScreen?.hostObject("confirmSlider") as LockdownConfirmationSession?)?.slider.setInteracting(active) }
    )

    public static func register(bundle: Bundle) {
        registeredBundle = bundle
        LoomScreenRegistry.registerScreen("alerts.lockdown_confirm", bundle: bundle) { _, arguments in
            if let screen = arguments.native("screen", as: LoomScreenConfiguration.self) {
                return screen
            }
            let title = arguments.native("title", as: String.self) ?? arguments.state["title"]?.asString ?? ""
            let information = arguments.native("information", as: String.self) ?? arguments.state["information"]?.asString ?? ""
            let action = arguments.native("action", as: String.self) ?? ""
            let completion = arguments.native("completion", as: ((Bool) -> Void).self) ?? { _ in }
            return LockdownConfirmationSession.makeConfiguration(title: title, information: information, action: action, completion: completion)
        }
        LockdownConfirmationEntry.handler = { window, title, information, action, _, completion in
            presentLockdownActionConfirmation(for: window, title: title, information: information, action: action, completion: completion)
        }
    }

    static func ensureRegistered() {
        if LoomScreenRegistry.entry("alerts.lockdown_confirm") == nil, let bundle = registeredBundle {
            register(bundle: bundle)
        }
    }
}
