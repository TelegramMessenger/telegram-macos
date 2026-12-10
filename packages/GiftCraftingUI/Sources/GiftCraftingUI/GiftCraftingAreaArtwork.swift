import Cocoa
import Foundation
import TGUIKit
import LoomCore
import LoomUI
import InputDataUI
import UniqueGiftBackground
import TelegramCore
import Postbox
import TelegramTheme
import TelegramContext
import InlineStickers
import TelegramUtils
import InlineStickerLayer

final class GiftCraftingAreaArtwork {
    private static let closeName = "giftCrafting:close"
    private static let infoName = "giftCrafting:info"
    private static let chevronName = "giftCrafting:chevron"
    private static let ribbonArtName = "giftCrafting:ribbonArt"
    private static let ribbonTextPrefix = "giftCrafting:ribbonText:"
    static let patternPrefix = "giftCrafting:pattern:"
    static let giftPrefix = "giftCrafting:gift:"
    static let effectName = "giftCrafting:effect"
    static let cubeName = "giftCrafting:cube"

    private let backdrops: UniqueGiftLoomImages
    private let makeButtonEffect: GiftCraftingButtonEffectFactory
    private weak var context: (any AccountContextProtocol)?
    private var giftFiles: [Int64: TelegramMediaFile] = [:]
    private var cachedImages: [String: CGImage] = [:]
    private var cachedTheme: ObjectIdentifier?
    private var cachedGlass = false
    var inlineFile: TelegramMediaFile?

    init(context: any AccountContextProtocol, backdrops: UniqueGiftLoomImages, makeButtonEffect: @escaping GiftCraftingButtonEffectFactory) {
        self.context = context
        self.backdrops = backdrops
        self.makeButtonEffect = makeButtonEffect
    }

    static var ribbonColors: [NSColor] {
        GiftRibbonPalette.collectible(outer: theme.contentFilter.apply(NSColor(rgb: 0xff645b)))
    }

    static var ribbonArtImageName: String { ribbonArtName }

    static func ribbonTextImageName(_ number: String) -> String {
        ribbonTextPrefix + "#" + number
    }

    func handlesImage(_ name: String) -> Bool {
        name == Self.closeName || name == Self.infoName || name == Self.chevronName || name == Self.ribbonArtName || name.hasPrefix(Self.ribbonTextPrefix)
    }

    func loadImage(_ name: String) -> CGImage? {
        let identity = ObjectIdentifier(theme)
        let glass = System.liquidGlass
        if identity != cachedTheme || glass != cachedGlass {
            cachedTheme = identity
            cachedGlass = glass
            cachedImages.removeAll()
        }
        if let image = cachedImages[name] {
            return image
        }
        let image = renderImage(name)
        if let image {
            cachedImages[name] = image
        }
        return image
    }

    private func renderImage(_ name: String) -> CGImage? {
        switch name {
        case Self.closeName:
            return TelegramThemeHooks.shared.image(.iconPipClose).precomposed(.white)
        case Self.infoName:
            return TelegramThemeHooks.shared.image(.iconChatActionInfo).precomposed(.white)
        case Self.chevronName:
            return generateImage(NSMakeSize(6, 10), contextGenerator: { size, context in
                context.clear(NSMakeRect(0, 0, size.width, size.height))
                context.setStrokeColor(NSColor.white.cgColor)
                context.setLineWidth(1.5)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.move(to: CGPoint(x: 1, y: 1))
                context.addLine(to: CGPoint(x: size.width - 1, y: size.height / 2))
                context.addLine(to: CGPoint(x: 1, y: size.height - 1))
                context.strokePath()
            })
        case Self.ribbonArtName:
            return GiftRibbonView.artwork(colors: Self.ribbonColors, direction: .mirroredDiagonal, glass: System.liquidGlass)
        default:
            guard name.hasPrefix(Self.ribbonTextPrefix) else { return nil }
            return GiftRibbonView.letteringImage(text: String(name.dropFirst(Self.ribbonTextPrefix.count)))
        }
    }

    func inlineMedia(_ id: String, size: CGSize) -> LoomInlineMedia? {
        guard let context, let file = inlineFile, id == LoomStickerFiles.name(file) else { return nil }
        return GiftCraftingInlineSticker(file: file, context: context, size: size)
    }

    func giftStickerName(_ file: TelegramMediaFile) -> String {
        giftFiles[file.fileId.id] = file
        return Self.giftPrefix + String(file.fileId.id)
    }

    func backdropName(_ gift: StarGift.UniqueGift) -> String {
        guard let content = UniqueGiftBackgroundContent(gift: gift) else { return "" }
        return backdrops.backdrop(content, giftCenterY: 29, cornerRadius: 10)
    }

    func glassTint(_ gift: StarGift.UniqueGift) -> String {
        guard System.liquidGlass, let content = UniqueGiftBackgroundContent(gift: gift) else { return "" }
        return GiftCraftingAreaText.hex(content.colors.cardGlassTint)
    }

    func layer(_ name: String) -> LoomHostedLayer? {
        guard let context else { return nil }
        if name == Self.effectName {
            let effect = makeButtonEffect()
            return GiftCraftingButtonEffectHost(effect: effect.layer, updateEffect: effect.update)
        }
        if name.hasPrefix(Self.patternPrefix), let fileId = Int64(name.dropFirst(Self.patternPrefix.count)) {
            return GiftCraftingStickerHost { [weak context] size in
                guard let context else { return nil }
                let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: clown), size: size, playPolicy: .loop, textColor: NSColor(0xffffff))
                layer.noDelayBeforeplay = true
                return layer
            }
        }
        if name.hasPrefix(Self.giftPrefix), let fileId = Int64(name.dropFirst(Self.giftPrefix.count)), let file = giftFiles[fileId] {
            return GiftCraftingStickerHost { [weak context] size in
                guard let context else { return nil }
                return InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: .loop)
            }
        }
        return nil
    }
}

private final class GiftCraftingInlineSticker: LoomInlineMedia {
    private let sticker: InlineStickerItemLayer
    private weak var context: (any AccountContextProtocol)?

    var layer: CALayer { sticker }

    init(file: TelegramMediaFile, context: any AccountContextProtocol, size: CGSize) {
        self.context = context
        sticker = InlineStickerItemLayer(account: context.account, file: file, size: size)
        sticker.isPlayable = false
    }

    func setPlayable(_ playable: Bool) {
        sticker.isPlayable = playable && context?.isLite(.emoji) != true
    }

    func hosted(in view: NSView?) {
        sticker.superview = view
    }
}

private final class GiftCraftingStickerHost: LoomHostedLayer {
    let layer = CALayer()
    private let make: (CGSize) -> InlineStickerItemLayer?
    private var sticker: InlineStickerItemLayer?
    private weak var view: NSView?

    init(make: @escaping (CGSize) -> InlineStickerItemLayer?) {
        self.make = make
    }

    func hosted(in view: NSView?) {
        self.view = view
        sticker?.superview = view
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size.width > 0, size.height > 0 else { return }
        if let sticker, sticker.frame.size == size { return }
        sticker?.isPlayable = false
        sticker?.removeFromSuperlayer()
        guard let created = make(size) else {
            sticker = nil
            return
        }
        created.superview = view
        created.frame = CGRect(origin: .zero, size: size)
        created.isPlayable = true
        layer.addSublayer(created)
        sticker = created
    }
}

private final class GiftCraftingButtonEffectHost: LoomHostedLayer {
    let layer = CALayer()
    private let effect: CALayer
    private let updateEffect: (CGSize) -> Void
    private var appliedSize: CGSize = .zero

    init(effect: CALayer, updateEffect: @escaping (CGSize) -> Void) {
        self.effect = effect
        self.updateEffect = updateEffect
        layer.addSublayer(effect)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, size != appliedSize else { return }
        appliedSize = size
        effect.frame = CGRect(origin: .zero, size: size)
        updateEffect(size)
    }
}
