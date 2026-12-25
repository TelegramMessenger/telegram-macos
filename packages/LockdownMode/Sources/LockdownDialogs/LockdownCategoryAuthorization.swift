import InputDataUI
import LockdownMode
import PlatformServices
import SwiftSignalKit

public func confirmLockdownCategory(for window: PlatformWindow, category: LockdownMode.Category, scope: LockdownMode.Scope = .baseline, title: String, information: String, action: String, blockedInformation: String, useLoomCaption _: Bool = true, completion: @escaping (Bool) -> Void) {
    LockdownMode.authorize(category, scope: scope, confirm: { answer in
        presentLockdownActionConfirmation(for: window, title: title, information: information, action: action, completion: answer)
    }, blocked: {
        LoomAppUI.info(blockedInformation, for: window)
    }, completion: completion)
}

public func confirmLockdownDestructiveAction(for window: PlatformWindow, scope: LockdownMode.Scope = .extended, title: String, information: String, action: String, useLoomCaption: Bool = true, completion: @escaping (Bool) -> Void) {
    confirmLockdownCategory(for: window, category: .destructiveActions, scope: scope, title: title, information: information, action: action, blockedInformation: L.lockdown.blockedDestructiveActions, useLoomCaption: useLoomCaption, completion: completion)
}

public func confirmLockdownDestructiveActionSignal(for window: PlatformWindow, scope: LockdownMode.Scope = .extended, title: String, information: String, action: String) -> Signal<Bool, NoError> {
    lockdownAnswer { confirmLockdownDestructiveAction(for: window, scope: scope, title: title, information: information, action: action, completion: $0) }
}

func lockdownAnswer(_ ask: @escaping (@escaping (Bool) -> Void) -> Void) -> Signal<Bool, NoError> {
    Signal { subscriber in
        let cancelled = Atomic(value: false)
        ask { confirmed in
            guard !cancelled.with({ $0 }) else { return }
            subscriber.putNext(confirmed)
            subscriber.putCompletion()
        }
        return ActionDisposable { _ = cancelled.swap(true) }
    } |> runOn(.mainQueue())
}
