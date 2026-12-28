import Foundation
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import TelegramContext
import TelegramCore

public extension PlatformStatusMenu {
    init(_ shared: any SharedAccountContextProtocol, primary: AccountRecordId?, accounts: [AccountWithInfo], photos: [PeerId: LoomPixelImage] = [:], isLocked: Bool = false, more: [PlatformStatusMenuRow] = [],
         notifications: (enabled: Bool, toggle: () -> Void)? = nil, isWindowShown: @escaping () -> Bool, showWindow: @escaping () -> Void) {
        let call = shared.callStatusBarMenuItems?().map { item in
            PlatformStatusMenuRow(item.title, image: item.image?.identity, isChecked: item.state == .on) { item.handler?() }
        }
        if let call, !PlatformTray.isUsed {
            self.init(call: call)
        } else {
            self.init(call: call ?? [], accounts: accounts.map { info in
                let id = info.account.id
                let photo = photos[info.account.peerId].map { LoomImage($0, size: CGSize(width: 16, height: 16)) }
                return (id.int64, PlatformStatusMenuRow(info.peer.displayTitle, image: photo?.identity, isChecked: id == primary) { [weak shared] in
                    showWindow()
                    shared?.switchToAccount(id: id, action: nil)
                })
            }, isLocked: isLocked, more: more, window: .window(show: L.statusBar.activate, hide: L.statusBar.hide, isShown: isWindowShown, activate: showWindow),
                      notifications: notifications.map { PlatformStatusMenuRow($0.enabled ? L.statusBar.disableNotifications : L.statusBar.enableNotifications, action: $0.toggle) },
                      quit: PlatformStatusMenuRow(L.statusBar.quit) { Platform.current.application.terminate() })
        }
    }
}
