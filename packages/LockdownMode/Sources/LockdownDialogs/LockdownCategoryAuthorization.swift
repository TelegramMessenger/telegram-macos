import InputDataUI
import LockdownMode
import PlatformServices
import SwiftSignalKit

public func confirmLockdownCategory(for window: PlatformWindow, category: LockdownMode.Category, scope: LockdownMode.Scope = .baseline, title: String, information: String, action: String, blockedInformation: String, completion: @escaping (Bool) -> Void) {
    LockdownMode.authorize(category, scope: scope, confirm: { answer in
        presentLockdownActionConfirmation(for: window, title: title, information: information, action: action, completion: answer)
    }, blocked: {
        LoomAppUI.info(blockedInformation, for: window)
    }, completion: completion)
}

public func confirmPageNavigation(of page: LockdownMode.Category, to navigation: PlatformWebNavigation, completion: @escaping (Bool) -> Void) {
    guard LockdownMode.effectiveRule(for: page, scope: .extended) != .never else { return completion(false) }
    guard LockdownMode.effectiveRule(for: .links, scope: .extended) != .allow, navigation.isLink, let url = navigation.url else { return completion(true) }
    guard let window = navigation.window else { return completion(false) }
    confirmLockdownCategory(for: window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks) { confirmed in
        completion(confirmed && LockdownMode.effectiveRule(for: page, scope: .extended) != .never)
    }
}

public func confirmLockdownDestructiveAction(for window: PlatformWindow, scope: LockdownMode.Scope = .extended, title: String, information: String, action: String, useLoomCaption: Bool = true, completion: @escaping (Bool) -> Void) {
    confirmLockdownCategory(for: window, category: .destructiveActions, scope: scope, title: title, information: information, action: action, blockedInformation: L.lockdown.blockedDestructiveActions, completion: completion)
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
