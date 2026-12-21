import InputDataUI
import Postbox
import TelegramContext
import TelegramCore

final class GalleryPublicPhotoBadge: GalleryBadge {
    private let avatars: any LoomPeerAvatarSource

    init?(context: any AccountContextProtocol) {
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: nil, placeholderFont: { _ in .avatar(10) })
        self.avatars = avatars
        super.init(context: context, id: "gallery.public-photo", event: "open", images: avatars)
    }

    func update(image: TelegramMediaImage, peer: TelegramUser) {
        let user: Peer = peer.withUpdatedPhoto(image.representations)
        avatars.update([user])
        screen.view.runtime.set("avatar", .string(LoomPeerAvatars.name(user.id)))
        fitContent()
    }
}
