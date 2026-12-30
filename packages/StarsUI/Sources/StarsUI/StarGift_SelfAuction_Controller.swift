import InputDataUI
import LoomCore
import UniqueGiftBackground
import TelegramContext
import TelegramCore

public func giftSelfAuction(_ gift: StarGift, _ attributes: [StarGift.UniqueGift.Attribute], context: any AccountContextProtocol) -> LoomScreenModal? {
    let cards = GiftCardsLoom(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
    let avatars = LoomPeerAvatars.make(account: context.account, fallback: cards.images, placeholderFont: { _ in .avatar(36) })
    let images = UniqueGiftLoomImages(context: context, fallback: avatars)
    let limited: Value = gift.generic.map { generic in
        cards.record(.initialize(generic, preview: true), key: "self-auction-limited")
    } ?? .null
    let traits: [Value] = attributes.compactMap { attribute in
        if case let .backdrop(_, _, center, edge, pattern, _, _) = attribute {
            return ["kind": "backdrop", "center": .int(Int(center)), "edge": .int(Int(edge)), "pattern": .int(Int(pattern))]
        }
        guard let file = attribute.file else { return nil }
        switch attribute.attributeType {
        case .pattern:
            images.registerPattern(.file(file))
            return ["kind": "pattern", "id": .string(String(file.fileId.id))]
        case .model:
            return ["kind": "model", "sticker": .string(LoomStickerFiles.name(file))]
        default: return nil
        }
    }
    let state: [String: Value] = [
        "giftId": .int(Int(gift.giftId)), "limited": limited, "traits": .list(traits),
        "startDate": gift.generic?.auctionStartDate.map { .int(Int($0)) } ?? .null,
        "timeDifference": .double(context.timeDifference), "title": .string(gift.title),
        "artwork": gift.generic.map { .string(LoomStickerFiles.name($0.file)) } ?? .null,
        "seed": .int(Int.random(in: 0...Int(Int32.max)))
    ]
    return LoomScreens.modal("stars.selfauction", context: context, state: state, native: ["page": GiftUpgradePreview(id: gift.giftId) { _ in false }, "stickers": attributes.compactMap(\.file) + [gift.generic?.file].compactMap { $0 }, "layers": cards.layers, "images": images])
}
