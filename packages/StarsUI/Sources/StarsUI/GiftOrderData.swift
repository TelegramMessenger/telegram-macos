import ChatInputText
import ChatModeTypes
import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

extension GiftOrder {
    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        if read.operation != .giftOrder { return premiumOrder?.observe(read, call, backend, emit) }
        let author: Signal<EnginePeer?, NoError> = gift?.releasedBy.map { context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: $0)) } ?? .single(nil)
        let auction: Signal<GiftAuctionContext.State?, NoError>
        if let gift, gift.availability != nil && gift.flags.contains(.isAuction) {
            auction = context.giftAuctionsManager.auctionContext(for: .giftId(gift.id)) |> deliverOnMainQueue |> mapToSignal { [self] context in
                self.auction = context
                return context?.state ?? .single(nil)
            }
        } else { auction = .single(nil) }
        let values = combineLatest(queue: .mainQueue(), appearance, .single(nil) |> then(author), .single(nil) |> then(auction))
        return values.start(next: { [gift] fields, author, state in
            var record = fields
            if let gift {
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
                record["auctionSticker"] = .string(gift.file.stickerName)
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

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case let .giftAuctionBid(hide, message, entities):
            let text = message ?? ""
            call.send("auctionBidOpened", [.bool(bid(hide, text, ChatTextRecords.messageEntities(text, entities.map(Value.list)), call))])
        case let .giftAuthor(anchor):
            giftAuthor(gift?.releasedBy, context) { [weak self] peer, about in self?.author(peer, about, anchor, call) }
        default: return false
        }
        return true
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch write.fields {
        case .previewUpgrade:
            guard let gift else { call.reply(); break }
            previewGiftUpgrade(gift, context, call) { [self] in preview($0, call) }
        case let .premiumWithStars(message, spans): buyPremium(message ?? "", spans, call)
        case let .sendGift(hide, upgrade, count, message, spans): send(hide, upgrade, count, message ?? "", spans, call)
        default: return premiumOrder?.write(write, call, backend) ?? false
        }
        return true
    }

    private func buyPremium(_ text: String, _ spans: [Value]?, _ call: LoomCall) {
        call.waiveTimeout()
        guard let starsOption else { return call.fail("cancelled") }
        let payments = context.engine.payments
        let source = BotPaymentInvoiceSource.premiumGift(peerId: peer.id, option: starsOption, text: text, entities: ChatTextRecords.messageEntities(text, spans.map(Value.list)))
        let payment = payments.fetchBotPaymentForm(source: source, themeParams: [:]) |> take(1)
        |> mapError { _ in Value.list(["invoiceNotExists", ""]) }
        |> mapToSignal { form in payments.sendStarsPaymentForm(formId: form.id, source: source) |> mapError { .list(StarsPaymentFormFailure($0).previewArguments) } }
        _ = (payment |> deliverOnMainQueue).startStandalone(next: { [context] result in
            guard case .done = result else { return call.fail("cancelled") }
            context.starsContext.load(force: true)
            context.starsSubscriptionsContext.load(force: true)
            call.reply()
        }, error: { call.fail($0) })
    }

    private func send(_ hide: Bool, _ upgrade: Bool, _ count: Int, _ text: String, _ spans: [Value]?, _ call: LoomCall) {
        call.waiveTimeout()
        guard let gift else { return call.fail("error") }
        let payments = context.engine.payments
        let source = BotPaymentInvoiceSource.starGift(hideName: hide, includeUpgrade: upgrade, peerId: peer.id, giftId: gift.id, text: text, entities: ChatTextRecords.messageEntities(text, spans.map(Value.list)))
        let purchase = starGiftPurchaseSignal(count: count, session: session) {
            payments.fetchBotPaymentForm(source: source, themeParams: nil) |> mapToSignal { form in
                payments.sendStarsPaymentForm(formId: form.id, source: source) |> mapError { _ in .generic }
            }
        }
        guard let purchase else { return call.fail("busy") }
        call.onCancel((purchase |> deliverOnMainQueue).start(error: { [self] _ in
            profile.reload()
            call.fail("error")
        }, completed: { [self] in
            call.reply()
            profile.reload()
            showRecipient()
        }).dispose)
    }
}
