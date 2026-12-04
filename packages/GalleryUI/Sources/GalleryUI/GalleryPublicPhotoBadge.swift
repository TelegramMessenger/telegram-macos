import AppKit
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import ShortPeerRow
import TelegramContext
import TelegramCore
import TGUIKit

final class GalleryPublicPhotoBadge {
    private let screen: LoomEmbeddedScreen
    private let avatars: LoomPeerAvatars
    var view: NSView { screen.view }
    var onOpen: (() -> Void)?

    init?(context: any AccountContextProtocol) {
        let avatars = LoomPeerAvatars(account: context.account, fallback: nil, placeholderFont: { _ in .avatar(10) })
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "gallery.public-photo", bundle: .module), environment: environment, account: context, frame: CGRect(x: 0, y: 0, width: 200, height: 30), images: avatars, prefetchImages: false) else {
            return nil
        }
        self.screen = screen
        self.avatars = avatars
        screen.onEvent = { [weak self] event, _ in
            if event == "open" {
                self?.onOpen?()
            }
        }
    }

    func update(image: TelegramMediaImage, peer: TelegramUser) {
        let user: Peer = peer.withUpdatedPhoto(image.representations)
        avatars.update([user])
        screen.view.runtime.set("avatar", .string(LoomPeerAvatars.name(user.id)))
        let size = LoomMenuLayout.naturalSize(screen.view)
        if screen.view.frame.size != size {
            screen.view.setFrameSize(size)
        }
        screen.view.updateNow()
    }
}
