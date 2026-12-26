import AppWiring
import InAppSettings
import InputDataUI
import Localization
import NotificationsCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

final class StartNotifications {
    private let listener: NotificationListener, notifications: AppNotifications
    private let subscriptions = DisposableSet()

    init(_ shared: StartShared, window: PlatformWindow) {
        let accounts = shared.openAccounts!, requestsAttention = Atomic(value: false)
        let isKeyWindow = { [weak window] in window.map { $0.isKeyWindow && Platform.current.application.isActive } }
        let showWindow = { [weak window] in
            window?.orderFrontRegardless()
            Platform.current.application.activate(ignoringOtherApps: true)
        }
        var host = NotificationHost(account: { id in accounts.state?.accounts.first { $0.0 == id }?.1 }, isKeyWindow: { _ in isKeyWindow() },
                                    requestsAttention: { requestsAttention.with { $0 } }, open: { [weak window, unowned shared] userInfo in
            showWindow()
            guard let (id, action) = NotificationOpening.launch(userInfo), accounts.state?.accounts.contains(where: { $0.0 == id }) == true else { return }
            LoomModals.closeAll(in: window)
            if let context = StartContext.current, context.account.id == id { NotificationNavigation.perform(action, in: context) } else { shared.switchToAccount(id: id, action: action) }
        })
        host.isLocked = { [lock = shared.lock] in lock.refusesChanges }
        host.whenUnlocked = { [lock = shared.lock] in lock.deferUntilUnlock($0) ? showWindow() : $0() }
        let notifications = AppNotifications(host)
        NotificationListenerHooks.install(NotificationListenerHooks(isKeyWindow: { _ in isKeyWindow() }, deliver: { [weak notifications] in notifications?.deliver($0) }))
        self.notifications = notifications
        subscriptions.add(languageSignal.start(next: { [weak notifications] _ in notifications?.registerCategories() }))
        listener = NotificationListener(accountManager: shared.accountManager, screenLocked: shared.lock.states |> map(\.isLocked))
        subscriptions.add((appNotificationSettings(accountManager: shared.accountManager) |> deliverOnMainQueue).start(next: { [weak self] settings in
            self?.listener.showNotificationsOutOfFocus = settings.showNotificationsOutOfFocus
            _ = requestsAttention.swap(settings.requestUserAttention)
        }))
        subscriptions.add((accounts.states |> deliverOnMainQueue).start(next: { [weak self] in self?.follow($0) }))
    }

    deinit { subscriptions.dispose() }

    private func follow(_ state: OpenAccounts.State) {
        listener.updateAccounts((state.primary, state.accounts.map { ($0.0, $0.1) }))
    }
}
