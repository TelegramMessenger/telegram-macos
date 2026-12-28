import Foundation; import LoomCore
import InputDataUI
import TelegramCore
import LoomUI

protocol PeerCallAvatarImages: LoomImageSource {
    func update(_ peers: [EnginePeer])
    func imageName(_ peerId: EnginePeer.Id) -> String
}

final class PeerCallLoomAvatar: PeerCallAvatarImages {
    private let account: () -> Account?
    private var current: (id: ObjectIdentifier, avatars: any LoomPeerAvatarSource)?

    init(account: @escaping () -> Account?) {
        self.account = account
    }

    private var avatars: (any LoomPeerAvatarSource)? {
        guard let account = account() else { return nil }
        let id = ObjectIdentifier(account)
        if let current, current.id == id {
            return current.avatars
        }
        let avatars = LoomPeerAvatars.make(account: account, fallback: nil)
        current = (id, avatars)
        return avatars
    }

    func update(_ peers: [EnginePeer]) {
        avatars?.update(peers)
    }

    func imageName(_ peerId: EnginePeer.Id) -> String {
        LoomPeerAvatars.name(peerId)
    }

    func handles(_ name: String) -> Bool {
        avatars?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        avatars?.loadImage(name, size: size, scale: scale, update: update)
    }
}
