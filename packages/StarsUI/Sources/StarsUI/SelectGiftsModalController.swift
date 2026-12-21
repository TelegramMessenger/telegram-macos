import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore

extension GiftCardsLoom {
    public static func profileCard(images: LoomImageSource?, context: any AccountContextProtocol) -> ((String, ProfileGiftsContext.State.StarGift) -> Value)? {
        guard let cards = (images as? GiftLoomImages<GiftCardsLoom>)?.owner else { return nil }
        return { [weak cards, weak context] key, gift in
            guard let cards, let context else { return .null }
            cards.profileGifts[key] = gift
            return cards.record(.initialize(gift, context: context, selected: false), key: key)
        }
    }
}

func SelectGiftsModalController(context: any AccountContextProtocol, collectionId: Int32, peerId: PeerId, callback: @escaping ([ProfileGiftsContext.State.StarGift], [ProfileGiftsContext.State.StarGift]) -> Void) -> LoomScreenModal? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let cards = GiftCardsLoom(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
    return LoomScreens.make(.bundled(id: "stars.select_gifts", bundle: .module), environment: environment, account: context,
                            state: ["peerId": .string(String(peerId.toInt64())), "collectionId": .int(Int(collectionId))],
                            layers: cards.layers, images: cards.images, onResult: { result in
        guard let lists = result.asList, lists.count == 2, let added = lists[0].asList, let removed = lists[1].asList else { return }
        callback(added.compactMap { cards.profileGifts[$0.text] }, removed.compactMap { cards.profileGifts[$0.text] })
    }) as? LoomScreenModal
}
