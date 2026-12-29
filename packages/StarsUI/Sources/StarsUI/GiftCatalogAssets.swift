import ChatModeTypes
import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

public final class GiftCatalogAssets: LoomBoundLibrary, LoomPageBackend {
    private let context: any AccountContextProtocol, peerId: EnginePeer.Id, profile: ProfileGiftsContext?
    private let avatars: any LoomPeerAvatarSource
    private let cards: GiftCardsLoom
    private weak var stickers: LoomStickerFiles?
    private var peer: EnginePeer?, disallowed: TelegramDisallowedGifts = []
    private var lockedGiftInfo: (id: String, text: String, entities: [MessageTextEntity])?
    private var prepared: LoomScreenModal?, appearance: Appearance?
    private typealias Asset = (option: GiftCardAsset, revision: Int)
    private var previous: [String: Asset] = [:], items: [String: Asset] = [:], revision = 0
    private var owned: ProfileGiftsContext?, available: [String: StarGift.Gift] = [:]
    private var transferable: [String: ProfileGiftsContext.State.StarGift] = [:]
    lazy var preview: GiftUpgradePreview = GiftUpgradePreview { [weak self] attributes in
        guard let self, let auction = self.preview.auction, self.peerId == self.context.peerId else { return false }
        self.prepared = giftSelfAuction(auction.gift, attributes, context: self.context)
        return self.prepared != nil
    }

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.peer("peerId") ?? arguments.peer("recipient") else { return nil }
        (self.context, self.peerId, profile) = (context, peerId, arguments.native("profile"))
        avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { LoomFont.avatar($0.width > 80 ? 18 : 13) })
        cards = GiftCardsLoom(context: context, fallback: avatars)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["selfGift"] = .bool(peerId == context.peerId)
        (screen.layers, screen.images) = (cards.layers(stillPolicy: .framesCount(1)), cards.images)
    }

    public func attach(_ screen: LoomScreenController) {
        stickers = screen.stickerFiles
        screen.hostModal?.onAppear = { modal in
            guard let view = modal.screen.loomView else { return }
            view.claimsHitBeforeSubviews = { _ in true }
            view.pacesHostedStartsWhileScrolling = true
            view.prioritizesScrollFrames = true
        }
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .giftCatalog else { return preview.observe(read, call, backend, emit) }
        typealias Recipient = TelegramEngine.EngineData.Item.Peer
        let engine = context.engine, id = peerId, account = engine.account.peerId
        let owned = ProfileGiftsContext(account: engine.account, peerId: account, filter: [.unique, .displayed, .hidden])
        self.owned = owned
        let jobs = DisposableSet()
        let recipient = engine.data.subscribe(Recipient.Peer(id: id), Recipient.Birthday(id: id), Recipient.DisallowedGifts(id: id))
        let state = combineLatest(recipient, engine.payments.cachedStarGifts(), owned.state, appearanceSignal |> map { _ in () })
        var cached: [StarGift.Gift]?
        jobs.add(engine.peers.fetchAndUpdateCachedPeerData(peerId: id).startStrict())
        jobs.add(engine.payments.keepStarGiftsUpdated().startStrict())
        jobs.add((state |> deliverOnMainQueue).start(next: { [self] recipient, gifts, ownedState, _ in
            guard let peer = recipient.0 else { return }
            let denied: TelegramDisallowedGifts = id == account ? [] : recipient.2 ?? [], (name, products) = prepare(peer, denied)
            if let gifts { cached = gifts.compactMap { if case let .generic(gift) = $0 { return gift } else { return nil } } }
            available.removeAll(keepingCapacity: true)
            transferable.removeAll(keepingCapacity: true)
            let rows = (cached ?? []).compactMap { gift -> Value? in
                let item = "stars.\(gift.id)"
                guard available[item] == nil, case let .record(cardRecord) = card(item, .initialize(gift)) else { return nil }
                available[item] = gift
                return .record(cardRecord.merging(["birthday": .bool(gift.flags.contains(.isBirthdayGift)), "limit": .integer(gift.perUserLimit?.total ?? 0)]))
            }
            var seen = Set<Int64>()
            let collectibles = ownedState.filteredGifts.compactMap { gift -> Value? in
                guard case let .unique(unique) = gift.gift, seen.insert(unique.id).inserted else { return nil }
                let item = "owned.\(unique.id)"
                if !denied.contains(.unique) { transferable[item] = gift }
                return collectible(item, gift)
            }
            emit(LoomAppDataUpdate(["ready": true, "peerId": .peerKey(id), "peerName": .string(name), "avatar": .string(id.avatarName),
                "user": .bool(id.namespace == Namespaces.Peer.CloudUser), "channel": .bool(id.namespace == Namespaces.Peer.CloudChannel),
                "birthMonth": .optionalInt(recipient.1?.month), "birthDay": .optionalInt(recipient.1?.day),
                "rejectsAll": .bool(denied == .All), "noPremium": .bool(denied.contains(.premium)),
                "noLimited": .bool(denied.contains(.limited)), "noUnlimited": .bool(denied.contains(.unlimited)), "noUnique": .bool(denied.contains(.unique)),
                "products": .list(products), "gifts": cached == nil ? .null : .list(rows), "collectibles": .list(collectibles)]))
        }))
        return { [weak self] in
            jobs.dispose()
            if self?.owned === owned { self?.owned = nil }
        }
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .transferGift(inputId) = action.fields else { return false }
        let signal: Signal<Never, TransferStarGiftError> = if let owned, let gift = transferable[inputId], case let .unique(unique) = gift.gift {
            owned.transferStarGift(prepaid: (gift.transferStars ?? 0) == 0, reference: gift.reference ?? .peer(peerId: context.account.peerId, id: unique.id), peerId: peerId)
        } else { .fail(.generic) }
        startStarGiftTransfer(signal, window: { [window = context.hostWindow] in window })
        return true
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .giftLock(key) = write.fields else { return preview.write(write, call, backend) }
        guard let gift = available[key] else { call.fail("cancelled"); return true }
        guard LoomServerClock.giftIsLocked(until: gift.lockedUntilDate, now: backend.hooks.serverNow) else { call.reply("available"); return true }
        call.complete(context.engine.payments.checkCanSendStarGift(giftId: gift.id), value: { [self] result in
            switch result {
            case .available: return "available"
            case .failed: return "failed"
            case let .unavailable(text, entities):
                lockedGiftInfo = (key, text, entities)
                return "locked"
            }
        })
        return true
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
        let reused = previous.removeValue(forKey: key).flatMap { $0.option == option ? $0.revision : nil }
        if reused == nil { revision += 1 }
        let version = reused ?? revision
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
            data.richInfo = ModalAlertData.RichText(text: info.text, marks: LoomInputRichText.displayRecords(info.entities), size: Double(theme.fontSize), link: { offset in
                Int(offset).flatMap { context.link(in: info.text, info.entities, at: $0) { peerId, _, _, _ in context.pushChat(peerId, additional: true, reuse: .focus(.CenterEmpty)) } }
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
            context.showPremium(.limitedGift(gift), in: window)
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
                openGiftAuctionPreview(auction.gift, context: context, preparesSelfGift: peerId == context.peerId && auction.gift.generic?.upgradeVariantsCount != nil, window: window) { result in
                    if result == "join" { call.send("auctionContinue", [.string(id)]) }
                }
            }
        default:
            break
        }
    }
}
