import HiddenChats
import TelegramContext
import TelegramCore
import TelegramMediaResources

extension StarGift {
    public var id: Int64 {
        return self.generic?.id ?? self.unique?.id ?? 0
    }
}

extension StarsContext.State.Transaction {
    static func giftPlaceholder(_ gift: StarGift, flags: Flags = [], amount: Int64 = 0, date: Int32 = 0, peer: Peer = .unsupported, description: String? = nil) -> Self {
        .init(
            flags: flags,
            id: "",
            count: .init(amount: .init(value: amount, nanos: 0), currency: .stars),
            date: date,
            peer: peer,
            title: "",
            description: description,
            photo: nil,
            transactionDate: nil,
            transactionUrl: nil,
            paidMessageId: nil,
            giveawayMessageId: nil,
            media: [],
            subscriptionPeriod: nil,
            starGift: gift,
            floodskipNumber: nil,
            starrefCommissionPermille: nil,
            starrefPeerId: nil,
            starrefAmount: nil,
            paidMessageCount: nil,
            premiumGiftMonths: nil,
            adsProceedsFromDate: nil,
            adsProceedsToDate: nil
        )
    }
}

extension InAppPurchaseError {
    var loomCode: String {
        switch self {
        case .network: return "network"
        case .notAllowed: return "notAllowed"
        case .cantMakePayments: return "cantMakePayments"
        case .cancelled: return "storeCancelled"
        case .generic, .assignFailed: return "unknown"
        }
    }
}

func starsBundleStickerFile(_ name: String) -> TelegramMediaFile {
    let resource = LocalBundleResource(name: name, ext: "tgs")
    return TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: Int64(resource.name.hashValue)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil), .Animated, .FileName(fileName: "telegram-animoji.tgs")], alternativeRepresentations: [])
}

func starsBestGiftStickerFile(starsAmount: Int64) -> TelegramMediaFile {
    starsBundleStickerFile(starsAmount < 1000 ? "premium_gift_3" : starsAmount < 2500 ? "premium_gift_6" : "premium_gift_12")
}

func starsBestGiftStickerFile(tonAmount: Int64) -> TelegramMediaFile {
    starsBundleStickerFile(tonAmount <= 10_000_000_000 ? "ton_gift_green" : tonAmount <= 50_000_000_000 ? "ton_gift_blue" : "ton_gift_red")
}

extension TelegramMediaFile {
    var accessibilityEmoji: String? {
        for attribute in attributes {
            switch attribute {
            case let .Sticker(displayText, _, _) where !displayText.isEmpty:
                return displayText
            case let .CustomEmoji(_, _, alt, _) where !alt.isEmpty:
                return alt
            default:
                continue
            }
        }
        return nil
    }
}

public struct GiftCardAsset: Equatable {
    let file: TelegramMediaFile?
    var peer: EnginePeer?
    var preview = false
    var showNumber = false
    var transferable = false
    var selected: Bool?
    var profileGrid = false
    var payment: PremiumGiftProduct?
    var starProduct: PremiumGiftProduct?
    var nativeStarGift: StarGift.Gift?
    var nativeProfileGift: ProfileGiftsContext.State.StarGift?
    var nativeStarUniqueGift: StarGift.UniqueGift?

    var gift: StarGift? {
        nativeStarUniqueGift.map(StarGift.unique) ?? nativeStarGift.map(StarGift.generic) ?? nativeProfileGift?.gift
    }

    static func initialize(_ option: StarGift.Gift, preview: Bool = false) -> Self {
        .init(file: option.file, preview: preview, nativeStarGift: option)
    }

    public static func initialize(_ option: StarGift.UniqueGift, showNumber: Bool = false) -> Self {
        .init(file: option.file, showNumber: showNumber, nativeStarUniqueGift: option)
    }

    static func initialize(_ option: ProfileGiftsContext.State.StarGift, context: any AccountContextProtocol, transferable: Bool = false, selected: Bool? = nil, profileGrid: Bool = false) -> Self {
        let hiddenChats = HiddenChatsContext.context(for: context.account).current
        let sender = option.fromPeer.flatMap { hiddenChats.allowsActivity(from: $0.id) ? $0 : nil }
        return .init(file: option.gift.generic?.file ?? option.gift.unique?.file, peer: sender, transferable: transferable, selected: selected, profileGrid: profileGrid, nativeProfileGift: option)
    }
}
