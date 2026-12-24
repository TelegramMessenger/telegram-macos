import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LoomGiftOrder: AnyObject {
    var recipient: PeerId { get }
    var gift: StarGift.Gift? { get }
    var starsOption: CachedPremiumGiftOption? { get }
    var profile: ProfileGiftsContext { get }
    var appearance: Signal<LoomRecord, NoError> { get }
    var auction: GiftAuctionContext? { get set }
    func purchase(_ count: Int, make: @escaping () -> Signal<SendBotPaymentResult, BotPaymentFormRequestError>) -> Signal<SendBotPaymentResult, BotPaymentFormRequestError>?
    func failure(_ error: SendBotPaymentFormError) -> Value
    func refresh()
    func showRecipient()
    func preview(_ traits: StarGiftUpgradePreview, _ call: LoomCall)
    func bid(_ hidden: Bool, _ text: String, _ entities: [MessageTextEntity], _ call: LoomCall) -> Bool
    func author(_ peer: EnginePeer, _ about: EnginePeerCachedInfoItem<String?>, _ anchor: String, _ call: LoomCall)
}

extension LoomAppDataAccountBackend {
    func giftOrder(_ call: LoomCall) -> (any LoomGiftOrder)? { hooks.hostObject("giftOrder", call) as? any LoomGiftOrder }

    func observeGiftOrder(_ order: any LoomGiftOrder, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let author: Signal<EnginePeer?, NoError> = order.gift?.releasedBy.map { engine.data.subscribe(EngineItem.Peer.Peer(id: $0)) } ?? .single(nil)
        let auction: Signal<GiftAuctionContext.State?, NoError>
        if let gift = order.gift, gift.availability != nil && gift.flags.contains(.isAuction) {
            auction = (hooks.context?.giftAuctionsManager.auctionContext(for: .giftId(gift.id)) ?? .single(nil)) |> deliverOnMainQueue |> mapToSignal { context in
                order.auction = context
                return context?.state ?? .single(nil)
            }
        } else { auction = .single(nil) }
        let values = combineLatest(queue: .mainQueue(), order.appearance, .single(nil) |> then(author), .single(nil) |> then(auction))
        return values.start(next: { [hooks] fields, author, state in
            var record = fields
            if let gift = order.gift {
                record["kind"] = "starGift"
                record["giftStars"] = .integer(gift.price)
                record["convertStars"] = .integer(gift.convertStars)
                record["upgradeStars"] = .optionalInt(gift.upgradeStars)
                record["requiresPremium"] = .bool(gift.flags.contains(.requiresPremium))
                record["perUserRemains"] = .optionalInt(gift.perUserLimit?.remains)
                if let stock = gift.availability {
                    record["availability"] = ["remains": .integer(stock.remains), "total": .integer(stock.total),
                                              "minResaleStars": .optionalInt(stock.minResaleStars), "resale": .integer(stock.resale)]
                }
                record["authorUsername"] = author.map { .string($0.addressName ?? "") } ?? .null
                record["isAuction"] = .bool(gift.availability != nil && gift.flags.contains(.isAuction))
                record["auctionDropSize"] = .optionalInt(gift.auctionGiftsPerRound)
                record["auctionSticker"] = .string(hooks.stickerName(gift.file))
                switch state?.auctionState {
                case .finished: record["auction"] = ["phase": "finished"]
                case let .ongoing(_, _, _, _, _, _, date, left, round, total, _, _):
                    record["auction"] = ["phase": "ongoing", "nextDropDate": .integer(date), "giftsLeft": .integer(left),
                                         "currentRound": .integer(round), "totalRounds": .integer(total)]
                case nil: break
                }
            }
            emit(LoomAppDataUpdate(.record(record)))
        }).dispose
    }

    func presentGift(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        let order = giftOrder(call)
        if case let .giftAuctionBid(hide, message, entities) = requestAction.fields {
            let text = message ?? ""
            let opened = order?.bid(hide, text, hooks.textEntities(text, entities.map(Value.list) ?? .null), call) ?? false
            return call.send("auctionBidOpened", [.bool(opened)])
        }
        guard case let .giftAuthor(anchor) = requestAction.fields else { return }
        let receipt = receiptHost(call)
        let detail = giftDetails(call)
        guard let id = order?.gift?.releasedBy ?? receipt?.transaction.starGift?.releasedBy ?? detail?.gift.releasedBy else { return }
        let details = engine.data.subscribe(EngineItem.Peer.Peer(id: id), EngineItem.Peer.AboutText(id: id))
        _ = (details |> take(1) |> deliverOnMainQueue).startStandalone(next: { [weak order, weak receipt, weak detail] peer, about in
            if let peer {
                order?.author(peer, about, anchor, call)
                receipt?.author(peer, about, anchor, call)
                detail?.authorMenu(peer, about, call)
            }
        })
    }

    func submitGift(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        if case let .previewUpgrade(prepaid) = requestWrite.fields {
            let id: Int64, present: (StarGiftUpgradePreview) -> Void
            if let order = giftOrder(call) {
                guard let gift = order.gift else { return call.reply() }
                id = gift.id
                present = { order.preview($0, call) }
            } else {
                let hash = prepaid.flatMap { $0.isEmpty ? nil : $0 }
                guard let host = receiptHost(call), case let .generic(gift) = host.transaction.starGift,
                      let show = host.upgrade(prepaidHash: hash, call: call) else { return call.fail("cancelled") }
                id = gift.id
                present = show
            }
            return complete(call, engine.payments.starGiftUpgradePreview(giftId: id), value: { traits in
                if let traits { present(traits) }
                return .null
            })
        }
        guard let order = giftOrder(call) else { return call.fail("cancelled") }
        let text: String, entities: [MessageTextEntity]
        switch requestWrite.fields {
        case .sendGift(_, _, _, let message, let spans), .premiumWithStars(let message, let spans):
            text = message ?? ""
            entities = hooks.textEntities(text, spans.map(Value.list) ?? .null)
        default: return call.fail("invalid")
        }
        call.waiveTimeout()
        if requestWrite.operation == .premiumWithStars {
            guard let option = order.starsOption else { return call.fail("cancelled") }
            let source = BotPaymentInvoiceSource.premiumGift(peerId: order.recipient, option: option, text: text, entities: entities)
            let payment = engine.payments.fetchBotPaymentForm(source: source, themeParams: [:]) |> take(1)
            |> mapError { _ in Value.list(["invoiceNotExists", ""]) }
            |> mapToSignal { [engine] form in engine.payments.sendStarsPaymentForm(formId: form.id, source: source) |> mapError(order.failure) }
            _ = (payment |> deliverOnMainQueue).startStandalone(next: { result in
                guard case .done = result else { return call.fail("cancelled") }
                order.refresh()
                call.reply()
            }, error: { call.fail($0) })
            return
        }
        guard let gift = order.gift, case let .sendGift(hide, upgrade, count, _, _) = requestWrite.fields else { return call.fail("error") }
        let source = BotPaymentInvoiceSource.starGift(hideName: hide, includeUpgrade: upgrade, peerId: order.recipient, giftId: gift.id, text: text, entities: entities)
        let purchase = order.purchase(count) { [engine] in
            engine.payments.fetchBotPaymentForm(source: source, themeParams: nil) |> mapToSignal { form in
                engine.payments.sendStarsPaymentForm(formId: form.id, source: source) |> mapError { _ in .generic }
            }
        }
        guard let purchase else { return call.fail("busy") }
        call.onCancel((purchase |> deliverOnMainQueue).start(error: { _ in
            order.profile.reload()
            call.fail("error")
        }, completed: {
            call.reply()
            order.profile.reload()
            order.showRecipient()
        }).dispose)
    }
}
