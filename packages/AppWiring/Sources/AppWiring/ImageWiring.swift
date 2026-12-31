import ColorPalette
import Dispatch
import InlineStickerLayer
import InputDataUI
import LocalAnimations
import LoomUI
import PlatformServices
import SwiftSignalKit; import TelegramContext
import TelegramCore
import TelegramIconsTheme
import TelegramMedia
import TelegramMediaImages
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils
import UniqueGiftBackground

public extension AppHooks {
    static func installAvatars() {
        TelegramPeerAvatars.install()
    }

    static func installPeerBadges() {
        LoomScreenController.defaultLayers = .init(claims: { $0.image.hasPrefix(LoomEmojiStatusLayer.prefix) }, make: { element, screen in
            (screen.account as? any AccountContextProtocol).flatMap { LoomEmojiStatusLayer.make(element, avatars: screen.images as? LoomPeerLookup, context: $0) }
        })
    }

    static func installStatusFrames(_ shared: SharedAccountCore) {
        FrameSource.shared?.resolve("status") { [weak shared] name in
            guard let id = Int64(name) else { return nil }
            return EmojiFrames.resolved(EmojiFrames.descriptor(fileId: id), fileId: id, engine: {
                DispatchQueue.main.sync { shared?.openAccounts?.state?.primary.map { TelegramEngine(account: $0) } }
            })
        }
    }
}

public extension AppAccountContext {
    func pageImages(_ configure: (LoomImagePipeline) -> Void = { _ in }) -> LoomImageSource? {
        let pipeline = LoomMessageImages.pipeline(account: account, emoji: { [weak self] in self?.inlinePacksContext.load(fileId: $0) ?? .single(nil) })
        pipeline.inlineMediaFactory = { [weak self] id, size, tint in
            guard let self else { return nil }
            let color = PlatformColor(tint)
            return LoomInlineImage.make(id, tint: color) ?? LoomInlineLottie.make(id, size: size, tint: color, context: self) ?? LoomInlineLottie.screenSticker(id, size: size, context: self)
                ?? LoomAnimatedEmoji.make(id, size: size, tint: tint, context: self)
        }
        pipeline.register("qr:", loader: loomQrCode)
        configure(pipeline)
        return UniqueGiftLoomImages(context: self, fallback: LoomPeerAvatars.make(account: account, fallback: pipeline))
    }
}

private func loomQrCode(_ name: String, size: CGSize, scale: CGFloat, deliver: @escaping LoomImagePipeline.Deliver) -> (() -> Void)? {
    let rest = name.dropFirst("qr:".count)
    guard let colon = rest.firstIndex(of: ":"), size.width > 0, size.height > 0 else { return nil }
    let text = String(rest[rest.index(after: colon)...])
    let cap = rest[..<colon] == "logo" ? theme.icons[.login_qr_cap] : theme.icons[.login_qr_empty_cap]
    deliver(QRCode.image(text, ink: dayClassicPalette.text, paper: dayClassicPalette.background, emblem: cap, side: size.width, scale: scale), true)
    return {}
}

private final class LoomInlineImage: LoomInlineMedia, LoomNativeContentProvider {
    let layer = SimpleLayer()
    var nativeContent: LoomHostLayer { layer }

    static func make(_ id: String, tint: PlatformColor) -> LoomInlineImage? {
        guard id.hasPrefix("image:"), let image = TelegramVectorIcons.named(String(id.dropFirst("image:".count))), image.size.width > 0 else { return nil }
        let content = image.precomposed(tint)
        let media = LoomInlineImage()
        media.layer.contents = content
        media.layer.contentsGravity = .center
        media.layer.contentsScale = CGFloat(content.width) / image.size.width
        return media
    }

    func setPlayable(_ playable: Bool) {}
}

private final class LoomInlineLottie: LoomInlineMedia, LoomNativeContentProvider {
    let layer: SimpleLayer
    var nativeContent: LoomHostLayer { layer }
    private var sticker: InlineStickerItemLayer?
    private let pending: (fileId: Int64, size: CGSize)?
    private weak var context: (any AppAccountContext)?
    private var playable = false

    private init(_ sticker: InlineStickerItemLayer? = nil, pending: (fileId: Int64, size: CGSize)? = nil, context: any AppAccountContext) {
        (layer, self.sticker, self.pending, self.context) = (sticker ?? SimpleLayer(), sticker, pending, context)
    }

    static func make(_ id: String, size: CGSize, tint: PlatformColor, context: any AppAccountContext) -> LoomInlineLottie? {
        guard id.hasPrefix("lottie:"), size.width > 10 else { return nil }
        let parts = id.dropFirst("lottie:".count).split(separator: ":"), options = parts.dropFirst()
        guard let name = parts.first, let file = LocalAnimatedSticker(rawValue: String(name))?.file else { return nil }
        let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: file.fileId.id, file: file, emoji: clown, color: options.contains("plain") ? nil : tint), size: size, playPolicy: options.contains("still") ? .framesCount(1) : options.contains("once") ? .onceEnd : .loop, textColor: tint)
        sticker.isPlayable = false
        return LoomInlineLottie(sticker, context: context)
    }

    static func screenSticker(_ id: String, size: CGSize, context: any AppAccountContext) -> LoomInlineLottie? {
        guard let fileId = LoomStickerFiles.fileId(id), size.width > 0, size.height > 0 else { return nil }
        return LoomInlineLottie(pending: (fileId, size), context: context)
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        sticker?.isPlayable = playable && context?.isLite(.emoji) == false
    }

    func attached(to host: LoomHost?) {
        let view = host as? PlatformHost
        if sticker == nil, let pending, let view, let context, let file = LoomStickerFiles.owner(of: view)?.file(id: pending.fileId) {
            let created = InlineStickerItemLayer(account: context.account, file: file, size: pending.size)
            created.frame = CGRect(origin: .zero, size: pending.size)
            layer.addSublayer(created)
            sticker = created
            setPlayable(playable)
        }
        sticker?.superview = view
    }
}
