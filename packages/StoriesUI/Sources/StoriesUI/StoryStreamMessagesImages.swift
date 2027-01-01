import Colors
import Foundation
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import Strings
import InputDataUI
import LoomApp
import PlatformServices

final class StoryStreamImages {
    let source: LoomImageSource
    private let peers: any LoomPeerAvatarSource

    init(context: any AccountContextProtocol) {
        let own = StoryStreamOwnImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let peers = LoomPeerAvatars.make(account: context.account, fallback: own, placeholderFont: { $0.width <= 14 ? .avatar(9) : .avatar(13) })
        self.peers = peers
        source = peers
    }

    func replace(peers authors: [EnginePeer]) {
        peers.replacePeers(authors.map { $0._asPeer() })
    }

    static let liveName = StoryStreamOwnImages.live
}

final class StoryStreamOwnImages: LoomLayeredImageSource {
    static let prefix = "storyStream:"
    static let live = prefix + "live"

    let fallback: LoomImageSource?
    private var liveImage: LoomPixelImage?

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func owns(_ name: String) -> Bool { name.hasPrefix(Self.prefix) }
    func ownSize(_ name: String, scale: CGFloat) -> CGSize? { nil }

    func loadOwn(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == Self.live {
            if liveImage == nil {
                liveImage = generateLiveStreamBadge(fontSize: 7)
            }
            update(liveImage, false)
        } else {
            update(nil, false)
        }
        return nil
    }
}
