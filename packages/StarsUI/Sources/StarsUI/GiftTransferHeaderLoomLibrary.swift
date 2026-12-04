import Cocoa
import InAppSettings
import InputDataUI
import Localization
import LoomCore
import LoomUI
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import UniqueGiftBackground

enum GiftTransferHeaderLoomLibrary {
    static let documentId = "stars.gift.transfer.header"
    static let stickerKey = "giftTransferHeader:sticker"
    static let fragmentKey = "giftTransferHeader:fragment"
    static let marketKey = "giftTransferHeader:market"
    static let undoKey = "giftTransferHeader:undo"
    static let ribbonArtPrefix = "giftTransferHeader:ribbonArt:"
    static let ribbonTextPrefix = "giftTransferHeader:ribbonText:"

    static func images(context: any AccountContextProtocol, peer: EnginePeer?) -> UniqueGiftLoomImages {
        let source = GiftTransferHeaderSource(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let avatars = LoomPeerAvatars(account: context.account, fallback: source, placeholderFont: { _ in .avatar(18) })
        if let peer {
            avatars.update([peer._asPeer()])
        }
        return UniqueGiftLoomImages(context: context, fallback: avatars)
    }

    static func layers(context: any AccountContextProtocol, gift: StarGift.UniqueGift) -> LoomHostedLayerFactory {
        let account = context.account
        let file = gift.file
        let loops = context.autoplayMedia.loopAnimatedStickers
        return { element in
            guard element.style.image == stickerKey, let file else { return nil }
            return GiftStickerHost(account: account, file: file, playPolicy: loops ? .loop : .onceEnd)
        }
    }

    struct Inputs {
        let gift: StarGift.UniqueGift
        let toPeer: EnginePeer?
        let context: any AccountContextProtocol
        let transferType: TransferUniqueGiftHeaderItem.TransferType
        let title: String
        let label: String
        let height: CGFloat
        let onlyTonText: String?
        let buyForTonText: String?
        let buyForStarsText: String?
        var buyForSelected: CurrencyAmount.Currency
        let hasClose: Bool

        init(gift: StarGift.UniqueGift, toPeer: EnginePeer?, context: any AccountContextProtocol, transferType: TransferUniqueGiftHeaderItem.TransferType, buyForSelected: CurrencyAmount.Currency, hasClose: Bool) {
            self.gift = gift
            self.toPeer = toPeer
            self.context = context
            self.transferType = transferType
            self.buyForSelected = buyForSelected
            self.hasClose = hasClose
            self.label = [gift.title + " #\(gift.number)", toPeer?._asPeer().displayTitle].compactMap { $0 }.joined(separator: ", ")
            switch transferType {
            case .transfer:
                self.title = toPeer?.id == context.peerId ? L.gift.withdrawTitle : L.gift.transferConfirmationTitle
            case .buy:
                self.title = L.starGift.sellAlertTitleConfirmPayment
            case .resetTheme:
                self.title = L.chatTheme.uniqueGiftReplaceTitle
            case let .onchainConfirmation(title):
                self.title = title
            case .sell:
                self.title = L.starGift.nftConfirmSale
            }

            var onlyTonText: String?
            var buyForTonText: String?
            var buyForStarsText: String?
            if case let .buy(onlyTon) = transferType, !StarsHooks.shared.restrictGiftResaleToStars {
                if onlyTon {
                    onlyTonText = L.starGift.sellAlertOnlyTon
                } else {
                    buyForTonText = L.starGift.sellAlertPayInTon
                    buyForStarsText = L.starGift.sellAlertPayInStars
                }
            }
            self.onlyTonText = onlyTonText
            self.buyForTonText = buyForTonText
            self.buyForStarsText = buyForStarsText

            var height: CGFloat = 120
            if case .onchainConfirmation = transferType {
                height += StarGiftOnchainOfferCard.artworkSize - 60
            }
            if let onlyTonText {
                let caption = NSAttributedString.initialize(string: onlyTonText, color: theme.colors.listGrayText, font: .normal(.text))
                height += TextSystem.shapeAttributedText(caption, maxWidth: 200, alignment: .center)?.size.height ?? 0
            } else if buyForTonText != nil {
                height += 20
            }
            self.height = height
        }

        var isGiftOnly: Bool {
            if case .onchainConfirmation = transferType {
                return true
            }
            return false
        }

        var hasBuyToggle: Bool {
            buyForTonText != nil && buyForStarsText != nil
        }
    }

    static func record(_ inputs: Inputs, images: UniqueGiftLoomImages) -> Value {
        let giftOnly = inputs.isGiftOnly
        let artwork: CGFloat = giftOnly ? StarGiftOnchainOfferCard.artworkSize : 60
        let stickerSize: CGFloat = giftOnly ? StarGiftOnchainOfferCard.artworkStickerSize : 50
        let radius: CGFloat = giftOnly ? StarGiftOnchainOfferCard.artworkCornerRadius : 10
        let ribbon = giftOnly ? Ribbon(gift: inputs.gift) : nil
        let backdrop = UniqueGiftBackgroundContent(gift: inputs.gift).map { images.backdrop($0, giftCenterY: artwork / 2, cornerRadius: radius) } ?? ""

        let chevron: String
        switch inputs.transferType {
        case .buy, .transfer, .sell:
            chevron = "icon.giftTransferChevron"
        case .resetTheme:
            chevron = undoKey
        case .onchainConfirmation:
            chevron = ""
        }

        let avatar: String
        if inputs.transferType == .sell {
            avatar = marketKey
        } else if inputs.toPeer?.id == inputs.context.peerId, inputs.transferType == .transfer {
            avatar = fragmentKey
        } else if let toPeer = inputs.toPeer {
            avatar = LoomPeerAvatars.name(toPeer.id)
        } else {
            avatar = ""
        }

        let rowWidth: Double = giftOnly ? Double(artwork) : 165
        let sticker: String = inputs.gift.file != nil ? stickerKey : ""
        let ribbonArt: String = ribbon?.artKey ?? ""
        let ribbonText: String = ribbon?.textKey ?? ""
        let onlyTon: String = inputs.onlyTonText ?? ""
        let buyTon: String = inputs.buyForTonText ?? ""
        let buyStars: String = inputs.buyForStarsText ?? ""
        let fields: [String: Value] = [
            "title": .string(inputs.title),
            "bold": .bool(giftOnly),
            "label": .string(inputs.label),
            "height": .double(Double(inputs.height)),
            "artwork": .double(Double(artwork)),
            "stickerSize": .double(Double(stickerSize)),
            "radius": .double(Double(radius)),
            "rowHeight": .double(Double(artwork + 10)),
            "rowWidth": .double(rowWidth),
            "giftOnly": .bool(giftOnly),
            "backdrop": .string(backdrop),
            "sticker": .string(sticker),
            "ribbon": .bool(giftOnly),
            "ribbonArt": .string(ribbonArt),
            "ribbonText": .string(ribbonText),
            "ribbonGlass": .bool(System.liquidGlass),
            "chevron": .string(chevron),
            "avatar": .string(avatar),
            "onlyTon": .string(onlyTon),
            "buy": .bool(inputs.hasBuyToggle),
            "buyTon": .string(buyTon),
            "buyStars": .string(buyStars),
            "starsSelected": .bool(inputs.buyForSelected == .stars),
            "close": .bool(inputs.hasClose),
        ]
        return .record(fields)
    }

    struct Ribbon {
        let artKey: String
        let textKey: String

        init(gift: StarGift.UniqueGift) {
            let colors = StarGift.unique(gift).backdropColor?.last.map(GiftRibbonPalette.collectible(outer:)) ?? GiftRibbonPalette.blue(isDark: theme.colors.isDark)
            artKey = GiftTransferHeaderLoomLibrary.ribbonArtPrefix + (System.liquidGlass ? "g" : "f") + colors.map { StarGiftLoomFormat.hex($0) }.joined()
            textKey = GiftTransferHeaderLoomLibrary.ribbonTextPrefix + "#\(gift.number)"
        }

        static func colors(from key: String) -> [NSColor] {
            let digits = key.dropFirst(GiftTransferHeaderLoomLibrary.ribbonArtPrefix.count + 1)
            return digits.split(separator: "#").compactMap { part in
                UInt32(part, radix: 16).map { rgba in
                    NSColor(srgbRed: CGFloat(rgba >> 24) / 255, green: CGFloat((rgba >> 16) & 0xff) / 255, blue: CGFloat((rgba >> 8) & 0xff) / 255, alpha: CGFloat(rgba & 0xff) / 255)
                }
            }
        }
    }
}

private final class GiftTransferHeaderSource: LoomImageSource {
    private static let prefix = "giftTransferHeader:"

    private let fallback: LoomImageSource?

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    private func owns(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix)
    }

    func handles(_ name: String) -> Bool {
        owns(name) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !owns(name) && fallback?.appliesTransforms(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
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
        switch name {
        case GiftTransferHeaderLoomLibrary.fragmentKey:
            return iconAvatar(.iconStarTransactionRowFragment, size: size, update: update)
        case GiftTransferHeaderLoomLibrary.marketKey:
            return iconAvatar(.iconMarket, size: size, update: update)
        case GiftTransferHeaderLoomLibrary.undoKey:
            update(TelegramThemeHooks.shared.image(.iconGiftThemeUndo).precomposed(theme.colors.grayIcon.withAlphaComponent(0.8)), false)
            return nil
        case _ where name.hasPrefix(GiftTransferHeaderLoomLibrary.ribbonArtPrefix):
            let glass = name.dropFirst(GiftTransferHeaderLoomLibrary.ribbonArtPrefix.count).first == "g"
            update(GiftRibbonView.artwork(colors: GiftTransferHeaderLoomLibrary.Ribbon.colors(from: name), direction: .mirroredDiagonal, glass: glass), false)
            return nil
        case _ where name.hasPrefix(GiftTransferHeaderLoomLibrary.ribbonTextPrefix):
            let text = String(name.dropFirst(GiftTransferHeaderLoomLibrary.ribbonTextPrefix.count))
            let load = RibbonTextLoad()
            DispatchQueue.global(qos: .userInitiated).async {
                let image = GiftRibbonView.letteringImage(text: text, textColor: .white)
                DispatchQueue.main.async {
                    guard !load.cancelled else { return }
                    update(image, false)
                }
            }
            return LoomImageRequest { load.cancelled = true }
        default:
            update(nil, false)
            return nil
        }
    }

    private func iconAvatar(_ icon: TelegramThemeImage, size: CGSize, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let background = theme.colors.listBackground
        let type: EmptyAvatartType = .icon(colors: (top: background, bottom: background), icon: TelegramThemeHooks.shared.image(icon).precomposed(), iconSize: size, cornerRadius: nil)
        let disposable = (generateEmptyPhoto(size, type: type, bubble: false) |> deliverOnMainQueue).start(next: { image in
            update(image, false)
        })
        return LoomImageRequest { disposable.dispose() }
    }
}

private final class RibbonTextLoad {
    var cancelled = false
}
