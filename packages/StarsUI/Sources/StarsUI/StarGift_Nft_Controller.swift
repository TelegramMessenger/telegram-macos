import ChatModeTypes
import PlatformServices
import Foundation
import InputDataUI
import InputView
import UniqueGiftBackground
import LoomApp
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramEngineBackend

public func openWalletGiftCraft(context: any AccountContextProtocol, input: (StarGift.UniqueGift, PlatformWindow)) {
    let (gift, window) = input
    let owned = ProfileGiftsContext(account: context.account, peerId: context.peerId)
    openGiftCraft(context: context, gift: gift, profile: owned, pickFirst: false, demo: false, screen: nil, window: window, source: .automatic) { result in
        guard let result else { return }
        LoomScreens.present("stars.gift.nft", context: context, native: ["gift": StarGift.unique(result), "source": StarGiftNftSource.craftSuccess(result)], window: window)
    }
}

func openGiftCraft(context: any AccountContextProtocol, gift: StarGift.UniqueGift, profile: ProfileGiftsContext, pickFirst: Bool, demo: Bool,
                   screen: LoomScreenController?, window: PlatformWindow, source: LoomModalSource, outcome: @escaping (StarGift.UniqueGift?) -> Void) {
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

func profileGiftPurpose(_ gift: ProfileGiftsContext.State.StarGift, sender: EnginePeer?, refunded: Bool, upgraded: Bool = false) -> Star_TransactionPurpose {
    let unique = gift.gift.unique
    return .starGift(.init(
        gift: gift.gift,
        convertStars: unique == nil && !upgraded ? gift.convertStars ?? 0 : gift.convertStars,
        text: gift.text,
        entities: gift.entities,
        nameHidden: unique == nil && !upgraded ? gift.fromPeer != nil : gift.nameHidden,
        savedToProfile: gift.savedToProfile,
        converted: upgraded || (unique == nil && gift.convertStars == nil),
        fromProfile: !upgraded,
        upgraded: upgraded,
        prepaidUpgradeHash: upgraded ? nil : gift.prepaidUpgradeHash,
        transferStars: unique == nil && !upgraded ? gift.convertStars : gift.transferStars,
        canExportDate: gift.canExportDate,
        reference: gift.reference,
        sender: sender,
        saverId: nil,
        canTransferDate: unique == nil && !upgraded ? nil : gift.canTransferDate,
        canResaleDate: unique == nil && !upgraded ? nil : gift.canResaleDate,
        dropOriginalDetailsStars: gift.dropOriginalDetailsStars,
        canUpgrade: gift.canUpgrade,
        number: gift.number,
        isRefunded: refunded,
        canCraftAt: gift.canCraftAt,
        craftChancePermille: unique?.craftChancePermille,
        upgradeStars: upgraded ? nil : gift.upgradeStars
    ))
}

public final class GiftSaleRequest: LoomScreenLibrary, LoomPageBackend {
    public typealias Confirmation = (CurrencyAmount) -> (spec: Value, question: LoomQuestion)
    private let gift: StarGift.UniqueGift
    private let reference: StarGiftReference
    private let profile: ProfileGiftsContext?
    private let refresh: () -> Void
    public let confirmation: Confirmation?

    init(gift: StarGift.UniqueGift, reference: StarGiftReference, profile: ProfileGiftsContext?, refresh: @escaping () -> Void, confirmation: Confirmation?) {
        (self.gift, self.reference, self.profile, self.refresh, self.confirmation) = (gift, reference, profile, refresh, confirmation)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        var sale: LoomRecord = ["title": .string(gift.title), "tonOnly": .bool(gift.resellForTonOnly), "feeBps": gift.feeBps.map { .int(Int($0)) } ?? .null]
        if case .address = gift.owner { sale["addressOwner"] = true }
        sale["prices"] = gift.resellAmounts.map { prices in
            .list(prices.map { ["currency": $0.currency == .ton ? "ton" : "stars", "amount": .int(Int($0.amount.value))] })
        } ?? .null
        screen.state.merge(["sale": .record(sale), "restrictsTrading": .bool(StarGift.UniqueGift.resaleOnlyForStars), "confirmsListing": .bool(confirmation != nil)]) { $1 }
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case let .resaleFloor(title) = read.fields else { return nil }
        let signal = backend.engine.payments.cachedStarGifts() |> map { gifts -> LoomAppDataUpdate in
            for case let .generic(gift) in gifts ?? [] where gift.title == title {
                return LoomAppDataUpdate(gift.availability?.minResaleStars.map { .int(Int($0)) } ?? .null)
            }
            return .emptyUpdate
        }
        return (signal |> deliverOnMainQueue).start(next: emit).dispose
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .listForSale(amount, currency) = write.fields else { return false }
        let ton = currency == "ton", restricted = StarGift.UniqueGift.resaleOnlyForStars
        if ton && restricted { call.fail("failed"); return true }
        if case .address = gift.owner, !restricted && !ton { call.fail("failed"); return true }
        let price = CurrencyAmount(amount: .init(value: Int64(amount), nanos: 0), currency: ton ? .ton : .stars)
        let request = profile?.updateStarGiftResellPrice(reference: reference, price: price, id: gift.id)
            ?? backend.engine.payments.updateStarGiftResalePrice(reference: reference, price: price)
        call.waiveTimeout()
        _ = (request |> deliverOnMainQueue).startStandalone(error: { [profile] error in
            if profile != nil, case let .starGiftResellTooEarly(timestamp) = error { return call.fail(["tooEarly": .int(Int(timestamp))]) }
            call.fail("failed")
        }, completed: { [refresh] in
            refresh()
            call.reply(.null)
        })
        return true
    }
}

func giftMessageComposer(_ gift: StarGift.UniqueGift, context: any AccountContextProtocol, text initialText: Updated_ChatTextInputState = .init(), isPublic: Bool = false, send: @escaping (Updated_ChatTextInputState, Bool) -> Void) -> LoomScreenModal? {
    let images = UniqueGiftLoomImages(context: context, fallback: giftPeerAvatars(context: context))
    let backdrop = UniqueGiftBackgroundContent(gift: gift).map { images.backdrop($0, style: .message(patternCenterY: 98, cornerRadius: 20)) }
    let model = gift.file
    var draft: LoomRecord = ["giftTitle": .string(gift.title), "giftNumber": .int(Int(gift.number)),
                             "messageText": .string(initialText.string), "messageEntities": ChatTextRecords.records(initialText.attributes),
                             "sticker": .string(model.map(LoomStickerFiles.name) ?? ""), "backdrop": .string(backdrop ?? ""),
                             "ribbonGlass": .bool(Platform.current.glass.enabled)]
    for case let .backdrop(_, _, _, outer, _, text, _) in gift.attributes {
        draft["ribbonOuter"] = .int(Int(UInt32(bitPattern: outer) & 0xffffff))
        draft["titleInk"] = .int(Int(UInt32(bitPattern: text) & 0xffffff))
    }
    return LoomScreens.modal("stars.gift.add_message", context: context, state: ["gift": .record(draft), "isPublic": .bool(isPublic)], native: ["stickers": [model].compactMap { $0 }, "images": images], onResult: { value in
        guard case let .record(result) = value, let text = result["text"]?.asString, case let .bool(isPublic)? = result["isPublic"] else { return }
        let state = Updated_ChatTextInputState(string: text, attributes: ChatTextRecords.attributes(result["entities"]))
        DispatchQueue.main.async { send(state, isPublic) }
    })
}
