import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme

public final class GiftBidRequest: LoomScreenLibrary, LoomPageBackend {
    private let auction: GiftAuctionContext
    private let gift: StarGift.Gift
    private let invoice: (Bool, Int64) -> BotPaymentInvoiceSource
    private let context: any AccountContextProtocol, session = StarPurchaseSession(), images: any LoomPeerAvatarSource

    public init?(context: any AccountContextProtocol, auction: GiftAuctionContext, peerId: EnginePeer.Id, hideName: Bool = true, text: String = "", entities: [MessageTextEntity] = []) {
        guard let gift = auction.gift.generic else { return nil }
        (self.context, self.auction, self.gift) = (context, auction, gift)
        invoice = { update, amount in
            .starGiftAuctionBid(update: update, hideName: hideName, peerId: peerId, giftId: gift.id, bidAmount: amount, text: text, entities: entities)
        }
        let artwork = LoomImagePipeline(), account = context.account
        let star = starsBundleStickerFile("star_currency_new")
        for (name, file, once) in [("emoji:auctionBidStars", star, false), ("emoji:auctionBidBalance", star, true), ("emoji:auctionBidGift", gift.file, false)] {
            artwork.register(name) { _, size, _, update in
                let sticker = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: once ? .onceEnd : .loop, contentDidUpdate: { update($0, false) })
                sticker.isPlayable = true
                return { sticker.isPlayable = false }
            }
        }
        artwork.register("auctionBidInputStar") { _, _, _, update in
            update(themeImage(.iconStarCurrency).precomposed(), true); return nil
        }
        images = LoomPeerAvatars.make(account: account, fallback: artwork, placeholderFont: { _ in .avatar(13) })
    }

    public func bind(_ screen: inout LoomScreenConfiguration) { screen.images = images }

    public func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [weak self, weak screen] value in
            guard case let .record(fields) = value, let self, let screen else { return }
            LoomScreens.present("stars.auctionbid", context: context, state: fields.dictionary, native: ["request": self], window: screen.loomView?.hostWindow, onResult: { [weak screen] result in
                if result == .bool(true) { _ = screen?.handle("customPlaced") }
            })
        }
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case let .bidding(custom) = read.fields else { return nil }
        let gift = self.gift, account = context.account.peerId
        func bidder(_ peer: EnginePeer, _ amount: Int64, _ place: Int32, outbid: Bool = false) -> Value {
            ["id": .peerKey(peer.id), "name": .string(peer._asPeer().displayTitle), "avatar": .string(peer.id.avatarName),
             "amount": .int(Int(amount)), "place": .int(Int(place)), "outbid": .bool(outbid)]
        }
        var previous: Int32?
        if !custom { context.starsContext.load(force: true) }
        let accountPeer = appearanceSignal |> map { [weak context] _ in context?.myPeer.map(EnginePeer.init) }
        let state = combineLatest(LoomAppDataAccountHooks.balance(context.starsContext), auction.state, accountPeer) |> deliverOnMainQueue
        return state.start(next: { [weak context] stars, latest, peer in
            var record: LoomRecord = ["ready": true, "finished": false, "balance": .int(Int(stars?.balance.value ?? 0)),
                                      "giftId": .integer(gift.id), "giftTitle": .string(gift.title ?? ""), "sticker": .string(gift.file.stickerName)]
            var peers = [peer].compactMap { $0 }
            defer { emit(LoomAppDataUpdate(.record(record), native: LoomAppDataNatives(items: [peers.map { $0._asPeer() }, [gift.file]]))) }
            guard let latest else { return }
            guard case let .ongoing(_, start, _, minimum, levels, bidders, nextDrop, _, round, rounds, _, last) = latest.auctionState else {
                record["finished"] = true
                return
            }
            if !custom && previous != round { previous = round; context?.starsContext.load(force: true) }
            let my = latest.myState, size = gift.auctionGiftsPerRound ?? 0
            if let peer {
                record["me"] = bidder(peer, 0, 0)
                if let amount = my.bidAmount, my.bidDate != nil, let rank = latest.place { record["mine"] = bidder(peer, amount, rank, outbid: rank > size) }
            }
            record["levels"] = .list(levels.map { ["amount": .integer($0.amount), "position": .integer($0.position), "date": .integer($0.date)] })
            record["top"] = .list(bidders.prefix(3).enumerated().map { index, peer in
                let position = Int32(index + 1)
                peers.append(peer)
                return bidder(peer, levels.first { $0.position == position }?.amount ?? 0, position)
            })
            record = record.merging(["round": .integer(round), "rounds": .integer(rounds), "dropSize": .integer(size), "start": .integer(start),
                "giftStart": .integer(gift.auctionStartDate ?? 0), "nextDrop": .integer(nextDrop), "timeDifference": .double(context?.timeDifference ?? 0),
                "lastGift": .integer(last), "minimum": .integer(minimum), "myMinimum": .integer(my.minBidAmount ?? minimum),
                "myBid": .integer(my.bidAmount ?? 0), "bidDate": .optionalInt(my.bidDate), "accountPeer": .peerKey(account),
                "acquired": .integer(my.acquiredCount), "winningMinimum": .optionalInt(levels.first { $0.position == size }?.amount)])
        }).dispose
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        if case let .acquiredGifts(giftId) = write.fields {
            loadAcquiredGifts(giftId, call, backend)
            return true
        }
        guard case let .submitBid(amount) = write.fields else { return false }
        guard amount > 0 else { call.fail("invalid"); return true }
        let engine = context.engine
        let payment = auction.state |> take(1) |> castError(SendBotPaymentFormError.self) |> mapToSignal { [invoice, engine] current -> Signal<SendBotPaymentResult, SendBotPaymentFormError> in
            guard let current, case .ongoing = current.auctionState else { return .fail(.generic) }
            let source = invoice(current.myState.bidAmount != nil, Int64(amount))
            return engine.payments.fetchBotPaymentForm(source: source, themeParams: nil) |> take(1) |> `catch` { error -> Signal<BotPaymentForm, SendBotPaymentFormError> in
                switch error {
                case .disallowedStarGift: return .fail(.disallowedStarGift)
                case .starGiftUserLimit: return .fail(.starGiftUserLimit)
                default: return .fail(.generic)
                }
            } |> mapToSignal { engine.payments.sendStarsPaymentForm(formId: $0.id, source: source) }
        } |> deliverOnMainQueue |> afterNext { [context] _ in context.starsContext.load(force: true) }
        let key = PendingPurchases.Key(context.account, invoice(false, Int64(amount)))
        let purchase: Signal<SendBotPaymentResult, Value> = PendingPurchases.shared.payment(key, blocked: .fail("pending")) { [session] in
            guard let bid = starGiftPurchaseSignal(count: 1, session: session, closesSessionOnCompletion: false, make: { payment }) else { return .fail("busy") }
            return bid |> mapError { error in
                let failure = StarsPaymentFormFailure(error).auctionArguments
                return ["key": failure[0], "message": failure[1]]
            }
        }
        call.waiveTimeout()
        var replied = false
        call.onCancel(purchase.start(next: { result in
            replied = true
            if case .done = result { call.reply() } else { call.fail(["key": "UnknownError"]) }
        }, error: { call.fail($0) }, completed: { if !replied { call.fail(["key": "UnknownError"]) } }).dispose)
        return true
    }
}
