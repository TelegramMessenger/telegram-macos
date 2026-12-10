import Cocoa
import ColorPalette
import HiddenChats
import InlineStickerLayer
import InputDataUI
import LocalAnimations
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomTelegramEngineReads
import LoomUI
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils

func installLoomTelegramReadHooks() {
    LoomTelegramReadHooks.install(.init(peerDisplayTitle: { $0.displayTitle }, peerDisplayLetters: { $0.displayLetters }))
}

extension AccountContext {
    func telegramReadLibraries(grants: Set<TelegramReadPermission> = []) -> LoomLibraries {
        let visibility = HiddenChatsContext.context(for: account).visibility
        let backend = loomTelegramReadBackend(visibility: visibility)
        return TelegramReadLibrary.make(backend: backend, grants: grants)
    }

    func loomTelegramReadBackend(visibility: Signal<HiddenChatsVisibility, NoError>) -> LoomTelegramEngineReadBackend {
        LoomTelegramEngineReadBackend(engine: engine, accountManager: sharedContext.accountManager, visibility: visibility |> map {
            LoomTelegramReadVisibility(hiddenPeerIds: $0.hiddenPeerIds, isPrivate: $0.isPrivate, isVisible: $0.isVisible)
        })
    }
}

extension AccountContext: LoomUIContextProviding {
    var loomUI: LoomUIEnvironment { telegramLoomUI }
    var loomMedia: LoomNativeControlFactory? {
        return { [weak self] element, _ in
            guard let self else { return nil }
            return makeLoomMediaControl(element.style.image, context: self)
        }
    }

    var loomImages: LoomImageSource? {
        let pipeline = LoomMessageImages.pipeline(account: account, emoji: { [weak self] fileId in
            self?.inlinePacksContext.load(fileId: fileId) ?? .single(nil)
        })
        pipeline.inlineMediaFactory = { [weak self] id, size, tint in
            guard let self else { return nil }
            return LoomInlineImage.make(id, tint: tint) ?? LoomInlineLottie.make(id, size: size, tint: tint, context: self)
        }
        return pipeline
    }
}

private final class LoomInlineImage: LoomInlineMedia {
    let layer = CALayer()

    static func make(_ id: String, tint: CGColor) -> LoomInlineImage? {
        guard id.hasPrefix("image:"), let image = NSImage(named: String(id.dropFirst("image:".count))), image.size.width > 0 else { return nil }
        let content = image.precomposed(NSColor(cgColor: tint) ?? theme.colors.text)
        let media = LoomInlineImage()
        media.layer.contents = content
        media.layer.contentsGravity = .center
        media.layer.contentsScale = CGFloat(content.width) / image.size.width
        return media
    }

    func setPlayable(_ playable: Bool) {}
}

private final class LoomInlineLottie: LoomInlineMedia {
    private let sticker: InlineStickerItemLayer
    private weak var context: AccountContext?

    var layer: CALayer { sticker }

    private init(_ sticker: InlineStickerItemLayer, context: AccountContext) {
        self.sticker = sticker
        self.context = context
    }

    static func make(_ id: String, size: CGSize, tint: CGColor, context: AccountContext) -> LoomInlineLottie? {
        guard id.hasPrefix("lottie:"), size.width > 10 else { return nil }
        let parts = id.dropFirst("lottie:".count).split(separator: ":")
        guard let name = parts.first, let animation = LocalAnimatedSticker(rawValue: String(name)) else { return nil }
        let color = NSColor(cgColor: tint) ?? theme.colors.text
        let file = animation.file
        let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: file.fileId.id, file: file, emoji: clown, color: parts.dropFirst().contains("plain") ? nil : color), size: size, playPolicy: parts.dropFirst().contains("still") ? .framesCount(1) : parts.dropFirst().contains("once") ? .onceEnd : .loop, textColor: color)
        sticker.isPlayable = false
        return LoomInlineLottie(sticker, context: context)
    }

    func setPlayable(_ playable: Bool) {
        sticker.isPlayable = playable && context?.isLite(.emoji) == false
    }

    func hosted(in view: NSView?) {
        sticker.superview = view
    }
}

extension LoomUIContext {
    static func telegram(_ colors: ColorPalette, nextIcon: CGImage?, localize: @escaping (String) -> String, images: @escaping (String) -> CGImage? = { _ in nil }) -> LoomUIContext {
        LoomUIContext(theme: .telegram(colors, nextIcon: nextIcon, images: images), localize: localize)
    }
}

extension LoomTheme {
    static func telegram(_ colors: ColorPalette, nextIcon: CGImage?, images extra: @escaping (String) -> CGImage? = { _ in nil }) -> LoomTheme {
        let next = nextIcon
        let map: [String: NSColor] = [
            "text": colors.text, "secondary": colors.grayText, "listGray": colors.listGrayText, "muted": colors.listGrayText, "accent": colors.accent,
            "accentText": colors.underSelectedColor, "premiumAccent": premiumGradient[1], "background": colors.listBackground, "groupedBackground": colors.listBackground, "card": colors.background,
            "chatBadge": colors.badge, "chatBadgeMuted": colors.badgeMuted, "badgeOnAccent": colors.accent.lightness > 0.8 ? .black : .white,
            "chatListBannerPress": colors.grayForeground.withAlphaComponent(0.1), "pickerSearch": colors.vibrant.mixedWith(NSColor(0x000000), alpha: 0.1),
            "surface": colors.grayBackground, "separator": colors.border, "track": colors.grayForeground, "progressTrack": colors.grayUI,
            "disabledTrack": colors.grayTransparent, "highlight": colors.grayHighlight, "red": colors.redUI, "green": colors.greenUI, "link": colors.link, "selection": colors.selectText, "focus": colors.focusAnimationColor,
            "grayIcon": colors.grayIcon, "accentIcon": colors.accentIcon, "indicator": colors.indicatorColor, "accentSelect": colors.accentSelect,
            "listSelection": colors.listSelectionBackground, "listSelectionText": colors.listSelectionText, "listSelectionGray": colors.listSelectionGrayText,
            "chatBadgeSelected": colors.hasSubtleListSelection ? colors.badge : colors.underSelectedColor, "chatBadgeSelectedText": colors.hasSubtleListSelection ? colors.background : colors.accentSelect,
            "chatHolderSelected": colors.hasSubtleListSelection ? colors.grayText.withAlphaComponent(0.15) : colors.underSelectedColor, "chatHolderSelectedText": colors.hasSubtleListSelection ? colors.grayText : colors.accentSelect,
            "chatPillSelected": colors.hasSubtleListSelection ? colors.accent : colors.underSelectedColor, "chatPillSelectedText": colors.hasSubtleListSelection ? colors.underSelectedColor : colors.accentSelect,
            "premiumViolet": premiumGradient[1], "darkenedGreen": colors.greenUI.darker(), "surfaceDarker": colors.grayBackground.darker(), "cardLighter": colors.background.lighter(),
            "accentHighlight": colors.accent.highlighted, "avatarOrange": colors.peerAvatarOrangeBottom,
            "premiumGradientStart": premiumGradient[0], "premiumGradientEnd": premiumGradient[2],
            "white": .white, "black": .black, "clear": .clear, "gray": colors.grayText, "blue": colors.accent,
            "orange": NSColor(0xff9500), "purple": NSColor(0xaf52de), "pink": NSColor(0xff2d55),
            "indigo": NSColor(0x5856d6), "teal": NSColor(0x30b0c7), "yellow": NSColor(0xffcc00),
            "chartLightBlue": NSColor(0x5ac8fa), "chartBlue": NSColor(0x3478f6), "chartGreen": NSColor(0x34c759),
        ]
        var cg: [String: CGColor] = [:]
        for (k, v) in map { cg[k] = v.cgColor }
        let fonts: [String: (CGFloat, String)] = [
            "largeTitle": (18, "semibold"), "title": (15, "medium"), "title2": (14, "medium"), "headline": (13, "medium"),
            "body": (13, "regular"), "row": (14, "regular"), "callout": (12, "regular"), "subheadline": (12, "regular"),
            "caption": (11.5, "regular"), "footnote": (11, "regular"),
        ]
        return LoomTheme(colors: cg, fontSizes: fonts, isDark: colors.isDark, images: { name in
            name == "next" ? next : extra(name)
        })
    }
}
