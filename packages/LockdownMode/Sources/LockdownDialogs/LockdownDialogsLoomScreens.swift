import Foundation
import InputDataUI
import LoomCore

public enum LockdownDialogsLoomScreens {
    public static let sliderHooks: (dissolve: (LoomCall, String) -> Void, slide: (LoomCall, Double, Double, String) -> Void, interacting: (LoomCall, Bool) -> Void) = (
        { call, event in (call.host() as LockdownConfirmationSession?)?.dissolve { call.send(event, []) } },
        { call, target, duration, event in (call.host() as LockdownConfirmationSession?)?.slider.slide(to: CGFloat(target), duration: duration) { if !event.isEmpty { call.send(event, []) } } },
        { call, active in (call.host() as LockdownConfirmationSession?)?.slider.setInteracting(active) }
    )

    public static func register() {
        LockdownConfirmationEntry.handler = { window, title, information, action, _, completion in
            presentLockdownActionConfirmation(for: window, title: title, information: information, action: action, completion: completion)
        }
    }
}
