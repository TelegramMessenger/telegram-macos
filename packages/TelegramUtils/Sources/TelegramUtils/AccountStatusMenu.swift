import Foundation
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import TelegramContext
import TelegramCore

public extension PlatformStatusMenu {
    init(_ shared: any SharedAccountContextProtocol, primary: AccountRecordId?, accounts: [AccountWithInfo], photos: [PeerId: LoomPixelImage] = [:], isLocked: Bool = false, desktop: (open: String, notifications: PlatformStatusMenuRow?, close: String)? = nil,
         isWindowShown: @escaping () -> Bool, showWindow: @escaping () -> Void) {
        if let items = shared.callStatusBarMenuItems?() {
            self.init(call: items.map { item in
                PlatformStatusMenuRow(item.title, image: item.image?.identity, isChecked: item.state == .on) { item.handler?() }
            })
        } else {
            let window = desktop.map { PlatformStatusMenuRow($0.open, action: showWindow) }
                ?? .window(show: L.statusBar.activate, hide: L.statusBar.hide, isShown: isWindowShown, activate: showWindow)
            self.init(accounts: accounts.map { info in
                let id = info.account.id
                let photo = photos[info.account.peerId].map { LoomImage($0, size: CGSize(width: 16, height: 16)) }
                return (id.int64, PlatformStatusMenuRow(info.peer.displayTitle, image: photo?.identity, isChecked: id == primary) { [weak shared] in shared?.switchToAccount(id: id, action: nil) })
            }, isLocked: isLocked, window: window, notifications: desktop?.notifications,
                      quit: PlatformStatusMenuRow(desktop?.close ?? L.statusBar.quit) { Platform.current.application.terminate() })
        }
    }
}
