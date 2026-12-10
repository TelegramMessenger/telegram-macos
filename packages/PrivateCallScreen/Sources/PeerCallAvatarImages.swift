import AppKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TGUIKit
import LoomCore
import LoomTelegram
import LoomUI
import PeerAvatarHooks
import InputDataUI

protocol PeerCallAvatarImages: LoomImageSource {
    func update(_ peer: Peer)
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
        let avatars = FeaturePeerAvatars.make(account: account, fallback: nil, placeholderFont: { _ in .avatar(17) })
        current = (account.id, avatars)
        return avatars
    }

    func update(_ peer: Peer) {
        avatars?.update([peer])
    }

    func imageName(_ peerId: PeerId) -> String {
        FeaturePeerAvatars.name(peerId)
    }

    func handles(_ name: String) -> Bool {
        avatars?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        avatars?.loadImage(name, size: size, scale: scale, update: update)
    }
}

final class PeerCallAvatarImageSource: LoomImageSource {
    private let source: (any PeerCallAvatarImages)?
    private var name: String?

    init(source: (any PeerCallAvatarImages)?) {
        self.source = source
    }

    func update(_ peer: Peer?) -> String {
        guard let peer, let source else {
            name = nil
            return ""
        }
        source.update(peer)
        let name = source.imageName(peer.id)
        self.name = name
        return name
    }

    func handles(_ name: String) -> Bool {
        name == self.name
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name == self.name, let source else { return nil }
        return source.loadImage(name, size: size, scale: scale, update: update)
    }
}
