import AppAnalytics
import AppKit
import CurrencyFormat
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import TGUIKit
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import ShortPeerRow
import UniqueGiftBackground

enum GiftTransferConfirmLoomLibrary {
    static let stickerKey = "giftTransferConfirm:sticker"
    static let fragmentAvatarKey = "giftTransferConfirm:fragment"

    static func make(context: any AccountContextProtocol, gift: StarGift.UniqueGift, peer: EnginePeer, transfer: @escaping () -> Void) -> (libraries: LoomLibraries, images: UniqueGiftLoomImages, layers: LoomHostedLayerFactory) {
        let libraries = LoomLibraries([LoomTelegramLibraries.giftTransferConfirm])
        libraries.implementAction("giftTransferConfirm.transfer") { _, _ in
            transfer()
        }
        let images = artworkImages(context: context, peer: peer)
        let account = context.account
        let file = gift.file
        let layers: LoomHostedLayerFactory = { element in
            guard element.style.image == stickerKey, let file else { return nil }
            return GiftStickerHost(account: account, file: file, playPolicy: .onceEnd)
        }
        return (libraries, images, layers)
    }

    static func artworkImages(context: any AccountContextProtocol, peer: EnginePeer) -> UniqueGiftLoomImages {
        let fragment = GiftTransferFragmentAvatar(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let avatars = LoomPeerAvatars(account: context.account, fallback: fragment, placeholderFont: { _ in .avatar(18) })
        avatars.update([peer._asPeer()])
        return UniqueGiftLoomImages(context: context, fallback: avatars)
    }

    static func header(context: any AccountContextProtocol, gift: StarGift.UniqueGift, peer: EnginePeer, images: UniqueGiftLoomImages) -> Value {
        let withdraw = peer.id == context.peerId
        let title = withdraw ? L.gift.withdrawTitle : L.gift.transferConfirmationTitle
        let backdrop = UniqueGiftBackgroundContent(gift: gift).map { images.backdrop($0, giftCenterY: 30, cornerRadius: 10) } ?? ""
        return .record([
            "title": .string(title),
            "label": .string("\(gift.title) #\(gift.number), \(peer._asPeer().displayTitle)"),
            "backdrop": .string(backdrop),
            "sticker": .string(gift.file != nil ? stickerKey : ""),
            "avatar": .string(withdraw ? fragmentAvatarKey : LoomPeerAvatars.name(peer.id)),
        ])
    }

    static func record(gift: StarGift.UniqueGift, peer: EnginePeer, transferStars: Int64?, header: Value = .null, modalWidth: CGFloat = 340) -> Value {
        var attributes: [(id: String, left: String, value: String, rarity: StarGift.UniqueGift.Attribute.Rarity?, leftHeight: CGFloat)] = []
        var leftWidth: CGFloat = 0
        func row(_ id: String, _ left: String, _ value: String, rarity: StarGift.UniqueGift.Attribute.Rarity?) {
            let label = NSAttributedString.initialize(string: left, color: theme.colors.text, font: .normal(.text))
            let size = measure(label, width: modalWidth / 1.5 - 40)
            leftWidth = max(leftWidth, 10 + ceil(size.width) + 10)
            attributes.append((id, left, value, rarity, size.height))
        }
        for attribute in gift.attributes {
            switch attribute {
            case let .model(name, _, rarity, _):
                row("model", L.gift.uniqueModel, name, rarity: rarity)
            case let .pattern(name, _, rarity):
                row("pattern", L.gift.uniqueSymbol, name, rarity: rarity)
            case let .backdrop(name, _, _, _, _, _, rarity):
                row("backdrop", L.gift.uniqueBackdrop, name, rarity: rarity)
            default:
                break
            }
        }
        if let amount = gift.valueAmount, let currency = gift.valueCurrency {
            row("value", L.starGift.valueRowLabel, formatCurrencyAmount(amount, currency: currency), rarity: nil)
        }
        let rows: [Value] = attributes.map { attribute in
            let badge = attribute.rarity?.badgeText ?? ""
            let badgeColor = attribute.rarity?.badgeColor
            var valueWidth = modalWidth - 40 - leftWidth - 20
            if !badge.isEmpty {
                let badgeText = NSAttributedString.initialize(string: badge, font: .normal(.small))
                valueWidth -= measure(badgeText, width: .greatestFiniteMagnitude).width + 16
            }
            let name = NSAttributedString.initialize(string: attribute.value, font: .normal(.text))
            let size = measure(name, width: valueWidth)
            return .record([
                "id": .string(attribute.id),
                "left": .string(attribute.left),
                "value": .string(attribute.value),
                "badge": .string(badge),
                "badgeColor": .string(badgeColor.map(StarGiftLoomFormat.hex) ?? (attribute.rarity == nil ? "" : "accent")),
                "badgeBg": .string(badgeColor.map { StarGiftLoomFormat.hex($0.withAlphaComponent(0.2)) } ?? (attribute.rarity == nil ? "" : "accent@0.2")),
                "height": .double(Double(attribute.leftHeight + 8 + size.height)),
                "valueWidth": .double(Double(size.width)),
            ])
        }
        return .record([
            "title": .string("\(gift.title) #\(gift.number)"),
            "peer": .string(peer._asPeer().displayTitle),
            "stars": .int(Int(max(0, transferStars ?? 0))),
            "leftWidth": .double(Double(leftWidth)),
            "rows": .list(rows),
            "header": header,
        ])
    }

    private static func measure(_ text: NSAttributedString, width: CGFloat) -> CGSize {
        TextSystem.shapeAttributedText(text, maxWidth: max(width, .leastNonzeroMagnitude), alignment: .leading)?.size ?? .zero
    }
}

private final class GiftTransferFragmentAvatar: LoomImageSource {
    private let fallback: LoomImageSource?

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func handles(_ name: String) -> Bool {
        name == GiftTransferConfirmLoomLibrary.fragmentAvatarKey || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        name != GiftTransferConfirmLoomLibrary.fragmentAvatarKey && fallback?.appliesTransforms(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name != GiftTransferConfirmLoomLibrary.fragmentAvatarKey, let fallback else {
            return loadImage(name, size: size, scale: scale, update: update)
        }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name == GiftTransferConfirmLoomLibrary.fragmentAvatarKey else {
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }
        let background = theme.colors.listBackground
        let type: EmptyAvatartType = .icon(colors: (top: background, bottom: background), icon: TelegramThemeHooks.shared.image(.iconStarTransactionRowFragment).precomposed(), iconSize: size, cornerRadius: nil)
        let disposable = (generateEmptyPhoto(size, type: type, bubble: false) |> deliverOnMainQueue).start(next: { image in
            update(image, false)
        })
        return LoomImageRequest { disposable.dispose() }
    }
}
