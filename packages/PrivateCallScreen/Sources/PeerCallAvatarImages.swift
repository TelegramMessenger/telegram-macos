import Foundation; import LoomCore
import Postbox
import TelegramCore
import LoomUI
import FeatureNavigation

protocol PeerCallAvatarImages: LoomImageSource {
    func update(_ peers: [Peer])
    func imageName(_ peerId: PeerId) -> String
}

final class PeerCallLoomAvatar: PeerCallAvatarImages {
    private let account: () -> Account?
    private var current: (id: AccountRecordId, avatars: any FeaturePeerAvatarSource)?

    init(account: @escaping () -> Account?) {
        self.account = account
    }

    private var avatars: (any FeaturePeerAvatarSource)? {
        guard let account = account() else { return nil }
        if let current, current.id == account.id {
            return current.avatars
        }
        let avatars = FeaturePeerAvatars.make(account: account, fallback: nil)
        current = (account.id, avatars)
        return avatars
    }

    func update(_ peers: [Peer]) {
        avatars?.update(peers)
    }

    func imageName(_ peerId: PeerId) -> String {
        FeaturePeerAvatars.name(peerId)
    }

    func handles(_ name: String) -> Bool {
        avatars?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        avatars?.loadImage(name, size: size, scale: scale, update: update)
    }
}
