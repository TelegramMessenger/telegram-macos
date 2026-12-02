import AppKit
import TGUIKit
import Postbox
import TelegramCore
import LoomUI
import PrivateCallScreen
import ShortPeerRow

final class CallParticipantAvatars: PeerCallParticipantAvatars {
    private let avatars: LoomPeerAvatars

    init(account: Account) {
        avatars = LoomPeerAvatars(account: account, fallback: nil, placeholderFont: { _ in .avatar(24 / 3 + 3) })
    }

    func update(_ peers: [Peer]) {
        avatars.update(peers)
    }

    func imageName(_ peerId: PeerId, clipped: Bool) -> String {
        LoomPeerAvatars.contentName(peerId, size: 24, inset: 15, clipped: clipped)
    }

    func handles(_ name: String) -> Bool {
        avatars.handles(name)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        avatars.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        avatars.loadImage(name, size: size, scale: scale, options: options, update: update)
    }
}
