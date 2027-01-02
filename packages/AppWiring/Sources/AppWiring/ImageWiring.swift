import ColorPalette
import Dispatch
import InputDataUI
import LocalAnimations
import LoomApp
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
import FeatureNavigation

public extension AppHooks {
    static func installAvatars() {
        EmojiFrames.resolveFiles = { TelegramEngine(account: $0).stickers.resolveInlineStickers(fileIds: $1) }
        TelegramPeerAvatars.install()
    }

    static func installStatusFrames(_ shared: SharedAccountCore) {
        LoomImagePipeline.provideNamedPictures()
        FrameSource.shared?.resolve("status") { [weak shared] name in
            guard let id = Int64(name) else { return nil }
            return EmojiFrames.resolved(EmojiFrames.descriptor(fileId: id), fileId: id, engine: {
                let primary: () -> Account? = { shared?.openAccounts?.state?.primary }
                let account = Thread.isMainThread ? primary() : DispatchQueue.main.sync(execute: primary)
                return account.map { TelegramEngine(account: $0) }
            })
        }
    }
}

public extension AppAccountContext {
    func pageImages(_ more: [LoomNamedPictures] = []) -> LoomImageSource? {
        let engine = self.engine
        let messages = LoomMessageImages.namedPictures(account: account, emoji: { EmojiFrames.file(id: $0, engine: engine) })
        let pictures = loomNamedPictures(messages + [.plain("qr:", loomQrCode)] + more) { [weak self] id, size, tint in
            self.flatMap { loomInlinePicture(id, size: size, tint: PlatformColor(tint), context: $0) }
        }
        return UniqueGiftLoomImages(context: self, fallback: LoomPeerAvatars.make(account: account, fallback: pictures))
    }
}

private func loomQrCode(_ name: String, size: CGSize, scale: CGFloat, deliver: @escaping LoomNamedPictures.Deliver) -> (() -> Void)? {
    let rest = name.dropFirst("qr:".count)
    guard let colon = rest.firstIndex(of: ":"), size.width > 0, size.height > 0 else { return nil }
    let text = String(rest[rest.index(after: colon)...])
    let cap = rest[..<colon] == "logo" ? theme.icons[.login_qr_cap] : theme.icons[.login_qr_empty_cap]
    deliver(QRCode.image(text, ink: dayClassicPalette.text, paper: dayClassicPalette.background, emblem: cap, side: size.width, scale: scale), true)
    return {}
}

private func loomInlinePicture(_ id: String, size: CGSize, tint: PlatformColor, context: any AppAccountContext) -> LoomInlineMedia? {
    if id.hasPrefix("image:") {
        guard let image = TelegramVectorIcons.named(String(id.dropFirst("image:".count))), image.size.width > 0 else { return nil }
        let content = image.precomposed(tint), layer = SimpleLayer()
        layer.contents = content
        layer.contentsGravity = .center
        layer.contentsScale = CGFloat(content.width) / image.size.width
        return LoomHostedArtwork(layer)
    }
    if let fileId = LoomStickerFiles.fileId(id) { return LoomFrameEmoji(fileId, size: size, ink: theme.colors.accent, context: context, ofScreen: true) }
    guard id.hasPrefix("lottie:"), size.width > 10 else { return Int64(id).flatMap { LoomFrameEmoji($0, size: size, ink: tint, context: context) } }
    let parts = id.dropFirst("lottie:".count).split(separator: ":"), options = parts.dropFirst()
    guard let file = parts.first.flatMap({ LocalAnimatedSticker(rawValue: String($0)) })?.file else { return nil }
    return LoomFrameEmoji(file.fileId.id, file: file, size: size, ink: tint, context: context, tinted: !options.contains("plain"), once: options.contains("once"), still: options.contains("still"))
}
