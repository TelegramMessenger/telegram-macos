import AppWiring
import Foundation
import InAppSettings
import Localization
import TelegramHelpers
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

final class StartTray {
    private weak var shared: StartShared?
    private var info: (primary: AccountRecordId?, accounts: [AccountWithInfo], notificationsEnabled: Bool) = (nil, [], true)
    private let subscription = MetaDisposable()
    private(set) lazy var platform = PlatformTray(title: "Telegram", icon: PlatformStatusIcon(name: Bundle.main.path(forResource: "Logo_64", ofType: "png") ?? "telegram", isTemplate: false)) { [weak self] in self?.menu() }

    init(_ shared: StartShared) {
        self.shared = shared
        let notifications = appNotificationSettings(accountManager: shared.accountManager) |> map(\.enabled) |> distinctUntilChanged
        subscription.set((combineLatest(shared.activeAccountsWithInfo, notifications, languageSignal) |> deliverOnMainQueue).start(next: { [weak self] accounts, enabled, _ in
            self?.info = (accounts.primary, accounts.accounts, enabled)
            self?.platform.refresh()
        }))
    }

    deinit { subscription.dispose() }

    private var sharing = false
    func update(_ image: AnyObject?, isTemplate: Bool) {
        if !isTemplate { sharing = image != nil }
        guard sharing != isTemplate else { return platform.refreshTooltip() }
        platform.update(in: URL(fileURLWithPath: temporaryMediaFolder), sharing: sharing) {
            image.flatMap(Platform.current.pngData)
        }
    }

    func menu() -> PlatformStatusMenu? {
        guard let shared else { return nil }
        let locked = shared.lock.state.isLocked
        let toggleNotifications = { [manager = shared.accountManager] in
            _ = updateInAppNotificationSettingsInteractively(accountManager: manager) { $0.withUpdatedEnables(!$0.enabled) }.start()
        }
        let application = Platform.current.application
        let notifications = locked || info.accounts.isEmpty ? nil : (info.notificationsEnabled, toggleNotifications)
        return PlatformStatusMenu(shared, primary: info.primary, accounts: info.accounts, isLocked: locked,
                                  more: TelegramLoomApps.menu.map { [$0] } ?? [], notifications: notifications, isWindowShown: { application.isVisible }) {
            application.activate(ignoringOtherApps: true)
        }
    }
}
