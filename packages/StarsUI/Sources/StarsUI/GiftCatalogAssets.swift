import AppKit
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomAppKit

public final class GiftCatalogAssets {
    private let context: any AccountContextProtocol, peerId: PeerId, profile: ProfileGiftsContext?
    private let avatars: any LoomPeerAvatarSource
    let cards: GiftCardsLoom
    weak var stickers: LoomStickerFiles?
    private var peer: EnginePeer?, disallowed: TelegramDisallowedGifts = []
    private var lockedGiftInfo: (id: String, text: String, entities: [MessageTextEntity])?
    private var prepared: LoomScreenModal?
    private var appearance: Appearance?
    private typealias Asset = (option: GiftCardAsset, revision: Int)
    private var previous: [String: Asset] = [:], items: [String: Asset] = [:], revision = 0
    lazy var preview: GiftUpgradePreview = GiftUpgradePreview { [weak self] attributes in
        guard let self, let auction = self.preview.auction, self.peerId == self.context.peerId else { return false }
        self.prepared = StarGift_SelfAuction_Controller(context: self.context, gift: auction.gift, attributes: attributes, giftAuctionContext: auction)
        return self.prepared != nil
    }

    init(context: any AccountContextProtocol, peerId: PeerId, profile: ProfileGiftsContext?) {
        (self.context, self.peerId, self.profile) = (context, peerId, profile)
        avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { NSFont.avatar($0.width > 80 ? 18 : 13) })
        cards = GiftCardsLoom(context: context, fallback: avatars)
    }

    public var binding: (recipient: PeerId, appearance: Signal<Void, NoError>,
        prepare: (EnginePeer, TelegramDisallowedGifts) -> (String, [Value]), card: (String, StarGift.Gift) -> Value,
        collectible: (String, ProfileGiftsContext.State.StarGift) -> Value,
        locked: (String, String, [MessageTextEntity]) -> Void, transfer: (Signal<Never, TransferStarGiftError>) -> Void) {
        (peerId, appearanceSignal |> map { _ in () }, prepare, { self.card($0, .initialize($1)) }, collectible,
         { self.lockedGiftInfo = ($0, $1, $2) }, { [window = context.window] signal in startStarGiftTransfer(signal, window: { window }) })
    }

    private func prepare(_ peer: EnginePeer, _ denied: TelegramDisallowedGifts) -> (String, [Value]) {
        (self.peer, disallowed) = (peer, denied)
        avatars.update([peer._asPeer()])
        previous = appearance == appAppearance ? items : [:]
        appearance = appAppearance
        items = [:]
        cards.reset()
        let (offers, (monthly, _)) = context.premiumProductsAndPrice
        var seen = Set<Int32>()
        let products = offers.compactMap { product -> Value? in
            let months = product.months
            guard seen.insert(months).inserted else { return nil }
            let stars = offers.first { $0.months == months && $0.giftOption.currency == XTR }
            let sticker = starsBundleStickerFile("premium_gift_\(months == 12 || months == 6 ? months : 3)")
            return card("premium.\(months)", .init(file: sticker, payment: product, starProduct: stars), [
                "months": .int(Int(months)), "amount": .int(Int(product.priceCurrencyAndAmount.amount)), "monthly": .int(Int(monthly)),
                "totalPrice": .string(product.multipliedPrice(count: 1)), "alternate": stars.map { .int(Int($0.giftOption.amount)) } ?? .null])
        }
        return (peer._asPeer().displayTitle, products)
    }

    private func collectible(_ key: String, _ gift: ProfileGiftsContext.State.StarGift) -> Value {
        guard let unique = gift.gift.unique else { return .null }
        if let file = unique.file { stickers?.register(file) }
        return card(key, .initialize(gift, context: context, transferable: true), ["unique": unique.loomRecord, "cost": gift.transferStars.map { .int(Int($0)) } ?? .null])
    }

    private func card(_ key: String, _ option: GiftCardAsset, _ fields: [String: Value] = [:]) -> Value {
        let version: Int
        if let old = previous.removeValue(forKey: key), old.option == option {
            version = old.revision
        } else {
            revision += 1
            version = revision
        }
        items[key] = (option, version)
        guard case var .record(record) = cards.record(option, key: "\(key).\(version)") else { return .null }
        record["id"] = .string("gift." + key)
        record["key"] = .string(key)
        return .record(record.merging(fields))
    }

    public func open(_ destination: String, id: String, call: LoomCall) {
        let window = call.window(in: context)
        if destination == "locked", let info = lockedGiftInfo, info.id == id {
            lockedGiftInfo = nil
            let context = self.context
            var data = ModalAlertData(title: L.giftingController.giftLocked, info: "")
            let openPeer: (PeerId) -> Void = { peerId in
                _ = AppActions.perform(.starsOpenChatIfNotCurrent, context, peerId)
            }
            data.richInfo = ModalAlertData.RichText(text: info.text, marks: LoomInputRichText.displayRecords(info.entities), size: Double(theme.fontSize), link: { offset in
                Int(offset).flatMap { AppActions.perform(.starsMessageEntityLink, context, (info.entities, info.text, $0, openPeer)) ?? nil }
            })
            showModalAlert(for: window, data: data, completion: { _ in })
            return
        }
        guard let peer else { return }
        if destination == "premiumGift" || destination == "preview" {
            guard let item = items[id]?.option, destination == "premiumGift" ? item.payment != nil : item.nativeStarGift != nil else { return }
            var native: [String: Any] = ["option": item, "peer": peer, "restrictions": disallowed]
            if let profile { native["profile"] = profile }
            LoomScreens.present("stars.gift.preview", context: context, native: native, window: window)
            return
        }
        guard let gift = items[id]?.option.nativeStarGift else { return }
        switch destination {
        case "limitedPremium":
            StarsHooks.shared.openPremiumLimitedGift(context, gift, window)
        case "marketplace":
            LoomScreens.present("stars.marketplace", context: context, native: ["gift": gift, "peerId": peerId], window: window)
        case "unavailable":
            let transaction = StarsContext.State.Transaction(flags: [.isGift], id: "", count: .init(amount: .init(value: 0, nanos: 0), currency: .stars), date: 0, peer: .unsupported, title: "", description: "", photo: nil, transactionDate: nil, transactionUrl: nil, paidMessageId: nil, giveawayMessageId: nil, media: [], subscriptionPeriod: nil, starGift: .generic(gift), floodskipNumber: nil, starrefCommissionPermille: nil, starrefPeerId: nil, starrefAmount: nil, paidMessageCount: nil, premiumGiftMonths: nil, adsProceedsFromDate: nil, adsProceedsToDate: nil)
            if let modal = LoomScreens.modal("stars.transaction", context: context, state: ["fromPeerId": .string(String(context.peerId.toInt64()))], native: ["transaction": transaction, "purpose": Star_TransactionPurpose.unavailableGift]) { LoomScreens.present(modal, for: window) }
        case "preparedAuction":
            if preview.id == gift.id, let prepared {
                self.prepared = nil
                LoomScreens.present(prepared, for: window)
            }
        case "auctionPreview":
            if let auction = preview.auction, auction.gift.giftId == gift.id {
                if let preview = Star_AuctionPreviewController(context: context, auctionContext: auction, peerId: peerId, prepareSelfGift: peerId == context.peerId && auction.gift.generic?.upgradeVariantsCount != nil, callback: {
                    call.send("auctionContinue", [.string(id)])
                }) {
                    LoomScreens.present(preview, for: window)
                }
            }
        default:
            break
        }
    }
}
