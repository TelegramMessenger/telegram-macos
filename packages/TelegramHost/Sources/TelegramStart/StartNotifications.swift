import AppWiring
import InAppSettings
import InputDataUI
import Localization
import NotificationsCore
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore

final class StartNotifications {
    private let listener: NotificationListener, notifications: AppNotifications
    private let subscriptions = DisposableSet()

    init(_ shared: StartShared, window: PlatformWindow) {
        let accounts = shared.openAccounts!, requestsAttention = Atomic(value: false)
        let isKeyWindow: (AccountRecordId?) -> Bool? = { [weak window, lock = shared.lock] _ in window.map { Self.isWatched($0, lock.state) } }
        let showWindow = { [weak window] in
            window?.orderFrontRegardless()
            Platform.current.application.activate(ignoringOtherApps: true)
        }
        var host = NotificationHost(account: { id in accounts.state?.accounts.first { $0.0 == id }?.1 }, isKeyWindow: isKeyWindow,
                                    requestsAttention: { requestsAttention.with { $0 } }, open: { [weak window, unowned shared] userInfo in
            showWindow()
            guard let (id, action) = NotificationOpening.launch(userInfo), accounts.state?.accounts.contains(where: { $0.0 == id }) == true else { return }
            NotificationNavigation.uncoverChats()
            if let window, let context = StartContext.current(for: id) {
                LoomModals.dismissAll(in: window) { [weak context, weak window] in
                    guard let context, let window, context === StartContext.current, context.hostWindow === window,
                          Platform.current.application.windowState(window).isOrderedIn else { return }
                    NotificationNavigation.perform(action, in: context)
                }
            } else {
                LoomModals.closeAll(in: window) { shared.switchToAccount(id: id, action: action) }
            }
        })
        host.isLocked = { [lock = shared.lock] in lock.refusesChanges }
        host.whenUnlocked = { [lock = shared.lock] in lock.deferUntilUnlock($0) ? showWindow() : $0() }
        notifications = AppNotifications(host)
        subscriptions.add(languageSignal.start(next: { [weak notifications = notifications] _ in notifications?.registerCategories() }))
        listener = NotificationListener(accountManager: shared.accountManager, screenLocked: shared.lock.states |> map(\.isLocked),
            isKeyWindow: isKeyWindow, deliver: { [weak notifications = notifications] in notifications?.deliver($0) })
        subscriptions.add((appNotificationSettings(accountManager: shared.accountManager) |> deliverOnMainQueue).start(next: { [weak self] settings in
            self?.listener.showNotificationsOutOfFocus = settings.showNotificationsOutOfFocus
            _ = requestsAttention.swap(settings.requestUserAttention)
        }))
        subscriptions.add((accounts.states |> deliverOnMainQueue).start(next: { [weak self] state in self?.listener.updateAccounts((state.primary, state.accounts.map { ($0.0, $0.1) })) }))
    }

    static func isWatched(_ window: PlatformWindow, _ lock: AppLockState) -> Bool { window.isKeyWindow && Platform.current.application.isActive && !lock.isScreenLocked }
    deinit { subscriptions.dispose() }
}
