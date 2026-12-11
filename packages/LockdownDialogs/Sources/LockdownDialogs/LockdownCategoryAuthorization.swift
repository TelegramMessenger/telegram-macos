import Cocoa
import BasicAlerts
import LockdownMode
import SwiftSignalKit
import TGUIKit

public func confirmLockdownCategory(for window: Window, category: LockdownMode.Category, scope: LockdownMode.Scope = .baseline, title: String, information: String, action: String, blockedInformation: String, useLoomCaption: Bool = true, completion: @escaping (Bool) -> Void) {
    LockdownMode.authorize(category, scope: scope, confirm: { answer in
        presentLockdownActionConfirmation(for: window, title: title, information: information, action: action, useLoomCaption: useLoomCaption, completion: answer)
    }, blocked: {
        alert(for: window, info: blockedInformation)
    }, completion: completion)
}

public func confirmLockdownDestructiveAction(for window: Window, scope: LockdownMode.Scope = .extended, title: String, information: String, action: String, useLoomCaption: Bool = true, completion: @escaping (Bool) -> Void) {
    confirmLockdownCategory(for: window, category: .destructiveActions, scope: scope, title: title, information: information, action: action, blockedInformation: L.lockdown.blockedDestructiveActions, useLoomCaption: useLoomCaption, completion: completion)
}

public func confirmLockdownDestructiveActionSignal(for window: Window, scope: LockdownMode.Scope = .extended, title: String, information: String, action: String) -> Signal<Bool, NoError> {
    return Signal { subscriber in
        let cancelled = Atomic(value: false)
        confirmLockdownDestructiveAction(for: window, scope: scope, title: title, information: information, action: action) { confirmed in
            if !cancelled.with({ $0 }) {
                subscriber.putNext(confirmed)
                subscriber.putCompletion()
            }
        }
        return ActionDisposable { _ = cancelled.swap(true) }
    } |> runOn(.mainQueue())
}
