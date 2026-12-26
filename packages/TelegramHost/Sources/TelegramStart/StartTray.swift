import AppWiring
import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

final class StartTray {
    private weak var shared: StartShared?
    private var info: (primary: AccountRecordId?, accounts: [AccountWithInfo]) = (nil, [])
    private let subscription = MetaDisposable()
    private lazy var tray = PlatformTray(title: "Telegram", icon: PlatformStatusIcon(name: Bundle.main.path(forResource: "Logo_64", ofType: "png") ?? "telegram", isTemplate: false)) { [weak self] in self?.menu() }

    init(_ shared: StartShared) {
        self.shared = shared
        subscription.set((shared.activeAccountsWithInfo |> deliverOnMainQueue).start(next: { [weak self] info in
            self?.info = info
            self?.refresh()
        }))
    }

    deinit { subscription.dispose() }

    func show(_ shown: Bool) { tray.show(shown) }
    func refresh() { tray.refresh() }
    func refreshTooltip() { tray.refreshTooltip() }

    func menu() -> PlatformStatusMenu? {
        let application = Platform.current.application
        return shared.map { PlatformStatusMenu($0, primary: info.primary, accounts: info.accounts, isLocked: $0.lock.state.isLocked, more: TelegramLoomApps.menu.map { [$0] } ?? [], isWindowShown: { application.isVisible }) { application.activate(ignoringOtherApps: true) } }
    }
}
