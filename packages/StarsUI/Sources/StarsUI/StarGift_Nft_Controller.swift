import Foundation
import InputDataUI
import InputView
import InlineStickerLayer
import TelegramTheme
import TelegramUtils
import UniqueGiftBackground
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramContext
import LoomAppKit

public func openGiftCraft(context: any AccountContextProtocol, gift: StarGift.UniqueGift, profile: ProfileGiftsContext, pickFirst: Bool, demo: Bool,
                   screen: LoomScreenController?, window: Window, source: LoomModalSource, outcome: @escaping (StarGift.UniqueGift?) -> Void) {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return }
    let media = GiftCraftMedia(context, gift, profile, pickFirst, demo, outcome)
    let document = LoomScreenSource.bundled(id: "stars.gift.craft", bundle: .module)
    if !demo, let host = screen?.pageHost,
       let page = LoomScreens.makePage(document, environment: environment, account: context, images: media.images, sounds: media, onClose: media.close) {
        media.attach(page)
        host.push(page, animated: true)
    } else if let modal = LoomScreens.make(document, environment: environment, account: context, images: media.images, sounds: media, onClose: media.close) as? LoomScreenModal {
        media.attach(modal.screen)
        LoomScreens.present(modal, for: window, source: source)
    }
}

func profileGiftPurpose(_ gift: ProfileGiftsContext.State.StarGift, sender: EnginePeer?, refunded: Bool) -> Star_TransactionPurpose {
    let unique = gift.gift.unique
    return .starGift(
        gift: gift.gift,
        convertStars: unique == nil ? gift.convertStars ?? 0 : gift.convertStars,
        text: gift.text,
        entities: gift.entities,
        nameHidden: unique == nil ? gift.fromPeer != nil : gift.nameHidden,
        savedToProfile: gift.savedToProfile,
        converted: unique == nil && gift.convertStars == nil,
        fromProfile: true,
        upgraded: false,
        prepaidUpgradeHash: gift.prepaidUpgradeHash,
        transferStars: unique == nil ? gift.convertStars : gift.transferStars,
        canExportDate: gift.canExportDate,
        reference: gift.reference,
        sender: sender,
        saverId: nil,
        canTransferDate: unique == nil ? nil : gift.canTransferDate,
        canResaleDate: unique == nil ? nil : gift.canResaleDate,
        dropOriginalDetailsStars: gift.dropOriginalDetailsStars,
        canUpgrade: gift.canUpgrade,
        number: gift.number,
        isRefunded: refunded,
        canCraftAt: gift.canCraftAt,
        craftChancePermille: unique?.craftChancePermille,
        upgradeStars: gift.upgradeStars
    )
}

public final class GiftSaleRequest {
    public let listing: (gift: StarGift.UniqueGift, reference: StarGiftReference, profile: ProfileGiftsContext?, refresh: () -> Void)
    public let confirmation: ((CurrencyAmount) -> ModalAlertData)?

    init(gift: StarGift.UniqueGift, reference: StarGiftReference, profile: ProfileGiftsContext?, refresh: @escaping () -> Void, confirmation: ((CurrencyAmount) -> ModalAlertData)?) {
        listing = (gift, reference, profile, refresh)
        self.confirmation = confirmation
    }
}

extension StarsLoomScreens {
    static func sale(_ environment: LoomUIEnvironment, _ args: LoomScreenArguments) -> LoomScreenConfiguration? {
        guard let gift: StarGift.UniqueGift = args.native("gift"), let reference: StarGiftReference = args.native("reference") else { return nil }
        let confirmation: ((CurrencyAmount) -> ModalAlertData)? = args.native("confirmation")
        let request = GiftSaleRequest(gift: gift, reference: reference, profile: args.native("profile"), refresh: args.native("refresh") ?? {}, confirmation: confirmation)
        var sale: LoomRecord = ["title": .string(gift.title), "tonOnly": .bool(gift.resellForTonOnly), "feeBps": gift.feeBps.map { .int(Int($0)) } ?? .null]
        if case .address = gift.owner { sale["addressOwner"] = true }
        sale["prices"] = gift.resellAmounts.map { prices in
            .list(prices.map { ["currency": $0.currency == .ton ? "ton" : "stars", "amount": .int(Int($0.amount.value))] })
        } ?? .null
        let state: [String: Value] = ["sale": .record(sale), "restrictsTrading": .bool(StarsHooks.shared.restrictGiftResaleToStars),
                                      "confirmsListing": .bool(confirmation != nil)]
        return LoomScreenConfiguration(state: state, configure: { _ = ($0 as? LoomScreenModal)?.screen.hostObject("giftSale") { request } })
    }

    static func message(_ environment: LoomUIEnvironment, _ args: LoomScreenArguments) -> LoomScreenConfiguration? {
        guard let context = args.context, let gift: StarGift.UniqueGift = args.native("gift"), let send: (Updated_ChatTextInputState, Bool) -> Void = args.native("send") else { return nil }
        let initialText: Updated_ChatTextInputState = args.native("initialText") ?? .init()
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        avatars.inlineEmoji = { [weak context] id, size, tint in
            context.flatMap { LoomAnimatedEmoji.make(id, size: size, tint: tint, context: $0) }
        }
        let images = UniqueGiftLoomImages(context: context, fallback: avatars)
        let backdrop = UniqueGiftBackgroundContent(gift: gift).map { images.backdrop($0, style: .message(patternCenterY: 98, cornerRadius: 20)) }
        let model = gift.file ?? gift.attributes.compactMap { attribute -> TelegramMediaFile? in
            if case let .model(_, file, _, _) = attribute { return file }
            return nil
        }.first
        var draft: LoomRecord = ["giftTitle": .string(gift.title), "giftNumber": .int(Int(gift.number)),
                                 "messageText": .string(initialText.string), "messageEntities": LoomInputRichText.records(initialText.attributes),
                                 "sticker": .string(model.map(LoomStickerFiles.name) ?? ""), "backdrop": .string(backdrop ?? ""),
                                 "ribbonGlass": .bool(System.liquidGlass), "scale": .double(Double(System.backingScale))]
        for case let .backdrop(_, _, _, outer, _, text, _) in gift.attributes {
            draft["ribbonOuter"] = .int(Int(UInt32(bitPattern: outer) & 0xffffff))
            draft["titleInk"] = .int(Int(UInt32(bitPattern: text) & 0xffffff))
        }
        return LoomScreenConfiguration(state: ["gift": .record(draft)], stickers: [model].compactMap { $0 }, images: images, onResult: { value in
            guard case let .record(result) = value, let text = result["text"]?.asString, case let .bool(isPublic)? = result["isPublic"] else { return }
            let state = Updated_ChatTextInputState(string: text, attributes: LoomInputRichText.attributes(result["entities"]))
            DispatchQueue.main.async { send(state, isPublic) }
        })
    }
}
