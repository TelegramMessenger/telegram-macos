import ChatModeTypes
import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import Postbox
import SceneEffects
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

extension StarReceipt {
    private typealias Backend = LoomAppDataAccountBackend

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .starReceipt else { return nil }
        let engine = context.engine
        func peer(_ id: PeerId?) -> Signal<EnginePeer?, NoError> {
            guard let id else { return .single(nil) }
            return .single(nil) |> then(engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)))
        }
        let initial = transaction
        var peerValue = initialPeer, ownerValue = Backend.monetizationSource(initial.peer).1, revision = 0
        if case let .unique(item) = initial.starGift, case .peerId = item.owner { ownerValue = nil }
        let transactions = Signal<StarsContext.State.Transaction, NoError>.single(initial) |> then(transactionUpdates ?? .complete())
        let records = transactions |> distinctUntilChanged |> mapToSignal { [fromPeerId] tx -> Signal<Value, NoError> in
            let ownerId: PeerId?
            if case let .unique(unique) = tx.starGift, case let .peerId(id) = unique.owner { ownerId = id } else { ownerId = nil }
            let parties = combineLatest(peer(tx.paidMessageId?.peerId), peer(ownerId), peer(ownerId == nil ? nil : fromPeerId),
                                        peer(tx.starrefPeerId), peer(tx.starGift?.releasedBy), appearanceSignal)
            return parties |> deliverOnMainQueue |> map { [self] paid, recipient, sender, affiliate, author, _ in
                peerValue = recipient ?? peerValue
                ownerValue = sender ?? ownerValue
                let (kind, other) = Backend.monetizationSource(tx.peer)
                let peers = [paid, peerValue, ownerValue, affiliate, author, other].compactMap { $0?._asPeer() }
                let backdrop = bind(tx, peerValue, peers)
                func person(_ peer: EnginePeer?) -> Value {
                    guard let peer else { return .null }
                    let model = peer._asPeer(), access = model.groupAccess
                    let channelCreator = if case let .channel(item) = peer { item.flags.contains(.isCreator) } else { false }
                    return ["id": .peerKey(peer.id), "internalId": .string(String(peer.id.id._internalGetInt64Value())),
                            "name": .string(model.displayTitle), "compact": .string(model.compactDisplayTitle),
                            "address": .optionalString(peer.addressName), "user": .bool(model.isUser), "channel": .bool(model.isChannel),
                            "creator": .bool(access.isCreator), "channelCreator": .bool(channelCreator), "manageGifts": .bool(access.canManageGifts)]
                }
                revision += 1
                let clock = context.timeDifference
                var fields = Self.fields(tx, reference, account: context.peerId)
                fields = fields.merging(["revision": .int(revision), "purpose": .string(purposeName), "serviceId": .peerKey(servicePeerId),
                    "urlPrefix": .string(context.meUrlDisplayPrefix), "linkPrefix": .string(context.meUrlPrefix), "currencyTon": .bool(currency == .ton),
                    "peerKind": .string(kind == "unknown" ? "unsupported" : kind), "transactionPeer": person(other),
                    "peer": person(peerValue), "ownerPeer": person(ownerValue), "starrefPeer": person(affiliate),
                    "paidPeer": person(paid), "author": person(author), "backdrop": .string(backdrop), "showAnimatedScene": true,
                    "now": .int(Int(Date().timeIntervalSince1970 + clock)), "timeDifference": .int(Int(clock)),
                    "stock": Self.giftStock(tx.starGift), "gift": receivedGift])
                return .record(fields)
            }
        }
        return records.start(next: { emit(LoomAppDataUpdate($0)) }).dispose
    }

    private var purposeName: String {
        switch purpose {
        case .payment: "payment"
        case .gift: "gift"
        case .tonGift: "tonGift"
        case .unavailableGift: "unavailableGift"
        case .starGift: "starGift"
        }
    }

    private static func giftStock(_ gift: StarGift?) -> Value {
        guard case let .generic(item) = gift else { return .null }
        return ["price": .integer(item.price), "upgradeStars": .optionalInt(item.upgradeStars),
                "remains": .optionalInt(item.availability?.remains), "total": .optionalInt(item.availability?.total),
                "firstSale": .optionalInt(item.soldOut?.firstSale), "lastSale": .optionalInt(item.soldOut?.lastSale)]
    }

    static func giftTraits(_ gift: StarGift.UniqueGift) -> Value {
        .list(gift.attributes.enumerated().compactMap { index, attribute in
            guard case let .record(trait) = Backend.variant(attribute), let name = trait["name"] else { return nil }
            return ["index": .int(index), "kind": trait["kind"] ?? .null, "name": name, "rarity": trait["rarity"] ?? .null]
        })
    }

    private var receivedGift: Value {
        guard let input = purpose.giftDetails else { return .null }
        var unique: Value = .null
        if case let .unique(item) = input.gift {
            unique = ["issued": .integer(item.availability.issued), "total": .integer(item.availability.total), "attributes": Self.giftTraits(item)]
        }
        return ["title": .string(input.giftTitle), "number": .optionalInt(input.number), "convertStars": .optionalInt(input.convertStars),
                "text": .optionalString(input.text), "entities": LoomInputRichText.displayRecords(input.entities ?? []), "hidden": .bool(input.nameHidden),
                "saved": .bool(input.savedToProfile), "converted": .bool(input.converted), "fromProfile": .bool(input.fromProfile),
                "upgraded": .bool(input.upgraded), "refunded": .bool(input.isRefunded), "hash": .optionalString(input.prepaidUpgradeHash),
                "hasSender": .bool(input.sender != nil), "canUpgrade": .bool(input.canUpgrade), "upgradeStars": .optionalInt(input.upgradeStars),
                "generic": Self.giftStock(input.gift), "unique": unique]
    }

    static func fields(_ tx: StarsContext.State.Transaction, _ reference: StarGiftReference?, account: PeerId) -> LoomRecord {
        let unique = tx.starGift?.unique
        let owner: Value
        if case let .peerId(id) = unique?.owner { owner = .peerKey(id) } else { owner = .null }
        let channel: Value
        if case let .peer(id, _) = reference, id.namespace == Namespaces.Peer.CloudChannel { channel = .peerKey(id) } else { channel = .null }
        var model: LoomRecord = [
            "accountId": .peerKey(account), "referenceChannel": channel, "hasReference": .bool(reference != nil),
            "flagGift": .bool(tx.flags.contains(.isGift)), "refund": .bool(tx.flags.contains(.isRefund)),
            "reaction": .bool(tx.flags.contains(.isReaction)), "resale": .bool(tx.flags.contains(.isStarGiftResale)),
            "auction": .bool(tx.flags.contains(.isStarGiftAuctionBid)), "pending": .bool(tx.flags.contains(.isPending)),
            "failed": .bool(tx.flags.contains(.isFailed)), "hasStarGift": .bool(tx.starGift != nil),
            "uniqueOwner": owner, "uniqueTitle": .optionalString(unique?.title), "uniqueNumber": .optionalInt(unique?.number),
            "isTon": .bool(tx.count.currency == .ton)
        ]
        model["value"] = .int(Int(tx.count.amount.value))
        model["total"] = .double(tx.count.amount.totalValue)
        model["nanos"] = .int(Int(tx.count.amount.nanos))
        model["txId"] = .string(tx.id)
        model["idTarget"] = .string(String(decoding: tx.id.utf16.prefix(16_384), as: UTF16.self))
        model["url"] = tx.transactionUrl.map(Value.string) ?? .null
        model["urlTarget"] = tx.transactionUrl.map { .string(String(decoding: $0.utf16.prefix(16_384), as: UTF16.self)) } ?? .null
        model["date"] = .int(Int(tx.date))
        model["title"] = tx.title.map(Value.string) ?? .null
        model["description"] = tx.description.map(Value.string) ?? .null
        model["subscription"] = tx.subscriptionPeriod.map { .int(Int($0)) } ?? .null
        model["commission"] = tx.starrefCommissionPermille.map { .int(Int($0)) } ?? .null
        model["hasStarrefId"] = .bool(tx.starrefPeerId != nil)
        model["giveawayId"] = tx.giveawayMessageId.map { .int(Int($0.id)) } ?? .null
        model["messageId"] = tx.paidMessageId.map { .int(Int($0.id)) } ?? .null
        model["messageCount"] = tx.paidMessageCount.map { .int(Int($0)) } ?? .null
        model["broadcastCount"] = tx.floodskipNumber.map { .int(Int($0)) } ?? .null
        model["premiumMonths"] = tx.premiumGiftMonths.map { .int(Int($0)) } ?? .null
        model["hasPhoto"] = .bool(tx.photo != nil)
        model["media"] = .list(tx.media.map { .string($0 is TelegramMediaFile ? "video" : "photo") })
        return model
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        let payments = context.engine.payments
        switch action.fields {
        case .receiptLink(let url): openLink(url, call: call)
        case .paidMedia: previewMedia(call: call)
        case .affiliateProgram:
            LoomScreens.open("affiliate.programs", context: context, state: ["peerId": .string(String(fromPeerId.toInt64()))], presentation: .push)
        case .messageFee: changeFee()
        case .convert(let event):
            guard let reference else { call.send(event, [false]); break }
            if let profileContext { profileContext.convertStarGift(reference: reference) }
            else { _ = payments.convertStarGift(reference: reference).startStandalone() }
            PlayConfetti(for: call.window(in: context), stars: true)
            call.send(event, [true])
        case .toggleSaved:
            guard let reference, let saved = purpose.giftDetails?.savedToProfile else { break }
            if let profileContext { profileContext.updateStarGiftAddedToProfile(reference: reference, added: !saved) }
            else { _ = payments.updateStarGiftAddedToProfile(reference: reference, added: !saved).startStandalone() }
        case .deleteReceived:
            guard let reference else { break }
            if let profileContext { profileContext.deleteStarGift(reference: reference) }
            else { _ = payments.deleteStarGift(reference: reference).startStandalone() }
        case .presentTransfer(let event): transferUnique(event: event, call: call)
        case .giftAuthor(let anchor):
            giftAuthor(transaction.starGift?.releasedBy, context) { [weak self] peer, about in self?.author(peer, about, anchor, call) }
        default: return false
        }
        return true
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .previewUpgrade(prepaid) = write.fields, let gift = transaction.starGift?.generic,
              let show = upgrade(prepaidHash: prepaid.flatMap { $0.isEmpty ? nil : $0 }, call: call) else { return false }
        previewGiftUpgrade(gift, context, call, show)
        return true
    }
}

func giftAuthor(_ id: PeerId?, _ context: any AccountContextProtocol, _ show: @escaping (EnginePeer, EnginePeerCachedInfoItem<String?>) -> Void) {
    typealias Item = TelegramEngine.EngineData.Item.Peer
    guard let id else { return }
    let details = context.engine.data.subscribe(Item.Peer(id: id), Item.AboutText(id: id))
    _ = (details |> take(1) |> deliverOnMainQueue).startStandalone(next: { peer, about in if let peer { show(peer, about) } })
}

func previewGiftUpgrade(_ gift: StarGift.Gift, _ context: any AccountContextProtocol, _ call: LoomCall, _ show: @escaping (StarGiftUpgradePreview) -> Void) {
    call.complete(context.engine.payments.starGiftUpgradePreview(giftId: gift.id), value: { traits in
        if let traits { show(traits) }
        return .bool(traits != nil)
    })
}
