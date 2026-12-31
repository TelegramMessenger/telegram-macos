import Colors
import Foundation
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import Strings
import InputDataUI
import LoomApp; import LoomCore
import LoomUI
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

    static func starName(_ color: PlatformColor) -> String {
        StoryStreamOwnImages.starPrefix + StoryStreamHex.argb(color)
    }

    static let crownName = StoryStreamOwnImages.crown
    static let liveName = StoryStreamOwnImages.live
}

enum StoryStreamHex {
    static func components(_ color: PlatformColor) -> (red: Int, green: Int, blue: Int, alpha: Int) {
        let converted = color.sRGB
        func byte(_ value: CGFloat) -> Int {
            Int((max(0, min(1, value)) * 255).rounded())
        }
        return (byte(converted.redComponent), byte(converted.greenComponent), byte(converted.blueComponent), byte(converted.alphaComponent))
    }

    static func argb(_ color: PlatformColor) -> String {
        let value = components(color)
        return String(format: "%02X%02X%02X%02X", value.alpha, value.red, value.green, value.blue)
    }

    static func rgba(_ color: PlatformColor, alpha: CGFloat? = nil) -> String {
        let value = components(color)
        let resolved = alpha.map { Int((max(0, min(1, $0)) * 255).rounded()) } ?? value.alpha
        return String(format: "#%02X%02X%02X%02X", value.red, value.green, value.blue, resolved)
    }
}

final class StoryStreamOwnImages: LoomLayeredImageSource {
    static let prefix = "storyStream:"
    static let starPrefix = prefix + "star:"
    static let crown = prefix + "crown"
    static let live = prefix + "live"

    let fallback: LoomImageSource?
    private var crownImage: LoomPixelImage?
    private var liveImage: LoomPixelImage?

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func owns(_ name: String) -> Bool { name.hasPrefix(Self.prefix) }
    func ownSize(_ name: String, scale: CGFloat) -> CGSize? { nil }

    func loadOwn(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(Self.starPrefix) {
            let hex = String(name.dropFirst(Self.starPrefix.count))
            let color = UInt32(hex, radix: 16).map { PlatformColor(argb: $0) } ?? .white
            update(TelegramVectorIcons.named("star_small")?.precomposed(color, scale: scale), false)
        } else if name == Self.crown {
            if crownImage == nil {
                crownImage = themeImage(.iconLiveStreamTopCrown).precomposed(PlatformColor.white.withAlphaComponent(0.7))
            }
            update(crownImage, false)
        } else if name == Self.live {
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
