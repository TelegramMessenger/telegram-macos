import Foundation
import InputDataUI
import Localization
import PlatformServices
import SwiftSignalKit
import TelegramContext

func showLimitedAccountNotices(_ events: Signal<Void, NoError>, in window: PlatformWindow, isAllowed: @escaping () -> Bool, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) -> Disposable {
    var next: TimeInterval = 0
    return (events |> deliverOnMainQueue).start(next: { [weak window] in
        let now = now()
        guard let window, window.isKeyWindow, isAllowed(), now >= next, LoomAppUI.toast(translate(key: "SimBinding.Toast.LimitedPassive", []), for: window) != nil else { return }
        next = now + 300
    })
}

public func showLimitedAccountNotices(_ context: any AppAccountContext, isAllowed: @escaping () -> Bool = { true }) -> Disposable {
    showLimitedAccountNotices(context.engine.accountData.simBindLimitedEvents(), in: context.window) { [weak context] in context?.sharedContext.lockState.isLocked == false && isAllowed() }
}
