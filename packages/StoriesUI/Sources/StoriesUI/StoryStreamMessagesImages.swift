import Colors
import Cocoa
import Postbox
import TelegramContext
import InlineStickerLayer
import TelegramTheme
import TelegramUtils
import Strings
import InputDataUI
import LoomUI

final class StoryStreamImages {
    let source: LoomImageSource
    private let own: StoryStreamOwnImages
    private let peers: any LoomPeerAvatarSource

    init(context: any AccountContextProtocol) {
        let own = StoryStreamOwnImages(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let peers = LoomPeerAvatars.make(account: context.account, fallback: own, placeholderFont: { $0.width <= 14 ? .avatar(9) : .avatar(13) })
        self.own = own
        self.peers = peers
        source = peers
    }

    func replace(peers authors: [Peer]) {
        peers.replacePeers(authors)
    }

    func putSticker(_ key: String, item: InlineStickerItem, color: PlatformColor) -> String {
        own.putSticker(key, item: item, color: color)
    }

    func removeStickers(_ names: [String]) {
        own.removeStickers(names)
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

final class StoryStreamOwnImages: LoomImageSource {
    static let prefix = "storyStream:"
    static let starPrefix = prefix + "star:"
    static let stickerPrefix = prefix + "sticker:"
    static let crown = prefix + "crown"
    static let live = prefix + "live"

    private weak var context: (any AccountContextProtocol)?
    private let fallback: LoomImageSource?
    private var stickers: [String: (item: InlineStickerItem, color: PlatformColor)] = [:]
    private var crownImage: CGImage?
    private var liveImage: CGImage?

    init(context: any AccountContextProtocol, fallback: LoomImageSource?) {
        self.context = context
        self.fallback = fallback
    }

    private func owns(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix)
    }

    func putSticker(_ key: String, item: InlineStickerItem, color: PlatformColor) -> String {
        let name = Self.stickerPrefix + key + ":\(context?.isLite(.emoji) == true)"
        stickers[name] = (item, color)
        return name
    }

    func removeStickers(_ names: [String]) {
        for name in names {
            stickers.removeValue(forKey: name)
        }
    }

    func handles(_ name: String) -> Bool {
        owns(name) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !owns(name) && fallback?.appliesTransforms(name) == true
    }

    func drawsRowThumbInWindowSpace(_ name: String) -> Bool {
        !owns(name) && fallback?.drawsRowThumbInWindowSpace(name) == true
    }

    func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        owns(name) ? nil : fallback?.imageSize(name, scale: scale)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard !owns(name), let fallback else {
            return loadImage(name, size: size, scale: scale, update: update)
        }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard owns(name) else {
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }
        if name.hasPrefix(Self.starPrefix) {
            let hex = String(name.dropFirst(Self.starPrefix.count))
            let color = UInt32(hex, radix: 16).map { PlatformColor(argb: $0) } ?? .white
            update(TelegramVectorIcons.named("star_small")?.precomposed(color, scale: scale), false)
        } else if name == Self.crown {
            if crownImage == nil {
                crownImage = TelegramThemeHooks.shared.image(.iconLiveStreamTopCrown).precomposed(PlatformColor.white.withAlphaComponent(0.7))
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

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        guard id.hasPrefix(Self.stickerPrefix) else {
            return fallback?.inlineMedia(id, size: size, tint: tint)
        }
        guard let context, let sticker = stickers[id], case let .attribute(emoji) = sticker.item.source else {
            return nil
        }
        let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: emoji, size: size, playPolicy: sticker.item.playPolicy ?? .loop, textColor: sticker.color)
        return StoryStreamStickerMedia(layer, context: context)
    }
}

private final class StoryStreamStickerMedia: LoomInlineMedia {
    private let sticker: InlineStickerItemLayer
    private weak var context: (any AccountContextProtocol)?

    var layer: CALayer { sticker }

    init(_ sticker: InlineStickerItemLayer, context: any AccountContextProtocol) {
        self.sticker = sticker
        self.context = context
    }

    func hosted(in view: NSView?) {
        sticker.superview = view
        if view == nil {
            sticker.isPlayable = false
        }
    }

    func setPlayable(_ playable: Bool) {
        sticker.isPlayable = playable && context?.isLite(.emoji) == false && sticker.superview?.hostWindow?.isKeyWindow == true
    }
}
