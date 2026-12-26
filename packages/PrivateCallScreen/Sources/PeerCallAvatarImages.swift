import Foundation; import LoomCore
import InputDataUI
import Postbox
import TelegramCore
import LoomUI

protocol PeerCallAvatarImages: LoomImageSource {
    func update(_ peers: [Peer])
    func imageName(_ peerId: PeerId) -> String
}

final class PeerCallLoomAvatar: PeerCallAvatarImages {
    private let account: () -> Account?
    private var current: (id: AccountRecordId, avatars: any LoomPeerAvatarSource)?

    init(account: @escaping () -> Account?) {
        self.account = account
    }

    private var avatars: (any LoomPeerAvatarSource)? {
        guard let account = account() else { return nil }
        if let current, current.id == account.id {
            return current.avatars
        }
        let avatars = LoomPeerAvatars.make(account: account, fallback: nil)
        current = (account.id, avatars)
        return avatars
    }

    func update(_ peers: [Peer]) {
        avatars?.update(peers)
    }

    func imageName(_ peerId: PeerId) -> String {
        LoomPeerAvatars.name(peerId)
    }

    func handles(_ name: String) -> Bool {
        avatars?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        avatars?.loadImage(name, size: size, scale: scale, update: update)
    }
}
