import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore; import TelegramUtils

public protocol LoomReceivedGift {
    var gift: StarGift { get }
    var convertStars: Int64? { get }
    var text: String? { get }
    var entities: [MessageTextEntity]? { get }
    var nameHidden: Bool { get }
    var savedToProfile: Bool { get }
    var converted: Bool { get }
    var fromProfile: Bool { get }
    var upgraded: Bool { get }
    var prepaidUpgradeHash: String? { get }
    var sender: EnginePeer? { get }
    var dropOriginalDetailsStars: Int64? { get }
    var canUpgrade: Bool { get }
    var number: Int32? { get }
    var isRefunded: Bool { get }
    var upgradeStars: Int64? { get }
    var giftTitle: String { get }
}

public protocol LoomStarReceipt: AnyObject {
    associatedtype Gift: LoomReceivedGift
    var transaction: StarsContext.State.Transaction { get }
    var transactionUpdates: Signal<StarsContext.State.Transaction, NoError>? { get }
    var appearance: Signal<Void, NoError> { get }
    var fromPeerId: PeerId { get }
    var reference: StarGiftReference? { get }
    var profileContext: ProfileGiftsContext? { get }
    var saved: Bool? { get }
    var initialPeer: EnginePeer? { get }
    var receiptContext: (String, String, PeerId, Bool) { get }
    var giftInput: Gift? { get }
    func peerFacts(_ peer: EnginePeer) -> (String, Bool, Bool, Bool, Bool)
    func bind(_ tx: StarsContext.State.Transaction, _ peer: EnginePeer?, _ peers: [Peer]) -> String
    func openLink(_ url: String, call: LoomCall, lookup: @escaping (MessageId) -> Signal<Bool, GetMessagesError>)
    func previewMedia(call: LoomCall)
    func celebrate(_ call: LoomCall)
    func openAffiliate()
    func upgrade(prepaidHash: String?, call: LoomCall) -> ((StarGiftUpgradePreview) -> Void)?
    func transferUnique(event: String, call: LoomCall, transfer: @escaping (Bool, PeerId) -> Signal<Never, TransferStarGiftError>?)
    func changeFee()
    func author(_ peer: EnginePeer, _ about: EnginePeerCachedInfoItem<String?>, _ event: String, _ call: LoomCall)
}

extension LoomAppDataAccountBackend {
    func receiptHost(_ call: LoomCall) -> (any LoomStarReceipt)? { hooks.hostObject("starReceipt", call) as? any LoomStarReceipt }

    func observeReceipt(_ host: any LoomStarReceipt, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        func peer(_ id: PeerId?) -> Signal<EnginePeer?, NoError> {
            guard let id else { return .single(nil) }
            return .single(nil) |> then(engine.data.get(EngineItem.Peer.Peer(id: id)))
        }
        let initial = host.transaction
        var peerValue = host.initialPeer, ownerValue = Self.monetizationSource(initial.peer).1, revision = 0
        if case let .unique(item) = initial.starGift, case .peerId = item.owner { ownerValue = nil }
        let transactions = Signal<StarsContext.State.Transaction, NoError>.single(initial) |> then(host.transactionUpdates ?? .complete())
        let records = transactions |> distinctUntilChanged |> mapToSignal { tx -> Signal<Value, NoError> in
            let ownerId: PeerId?
            if case let .unique(unique) = tx.starGift, case let .peerId(id) = unique.owner { ownerId = id } else { ownerId = nil }
            let parties = combineLatest(peer(tx.paidMessageId?.peerId), peer(ownerId), peer(ownerId == nil ? nil : host.fromPeerId),
                                        peer(tx.starrefPeerId), peer(tx.starGift?.releasedBy), host.appearance)
            return parties |> deliverOnMainQueue |> map { [self] paid, recipient, sender, affiliate, author, _ in
                peerValue = recipient ?? peerValue
                ownerValue = sender ?? ownerValue
                let (kind, other) = Self.monetizationSource(tx.peer)
                let (purpose, prefix, service, ton) = host.receiptContext
                let peers = [paid, peerValue, ownerValue, affiliate, author, other].compactMap { $0?._asPeer() }
                let backdrop = host.bind(tx, peerValue, peers)
                func person(_ peer: EnginePeer?) -> Value {
                    guard let peer else { return .null }
                    let (compact, user, channel, creator, manage) = host.peerFacts(peer)
                    let channelCreator = if case let .channel(item) = peer { item.flags.contains(.isCreator) } else { false }
                    return ["id": .peerKey(peer.id), "internalId": .string(String(peer.id.id._internalGetInt64Value())),
                            "name": .string(peer._asPeer().displayTitle), "compact": .string(compact),
                            "address": .optionalString(peer.addressName), "user": .bool(user), "channel": .bool(channel),
                            "creator": .bool(creator), "channelCreator": .bool(channelCreator), "manageGifts": .bool(manage)]
                }
                revision += 1
                let clock = (hooks.context?.timeDifference ?? 0)
                var fields = receiptFields(tx, host.reference)
                fields = fields.merging(["revision": .int(revision), "purpose": .string(purpose), "serviceId": .peerKey(service),
                    "urlPrefix": .string(prefix), "linkPrefix": .string(hooks.context?.meUrlPrefix ?? "https://t.me/"), "currencyTon": .bool(ton),
                    "peerKind": .string(kind == "unknown" ? "unsupported" : kind), "transactionPeer": person(other),
                    "peer": person(peerValue), "ownerPeer": person(ownerValue), "starrefPeer": person(affiliate),
                    "paidPeer": person(paid), "author": person(author), "backdrop": .string(backdrop), "showAnimatedScene": true,
                    "now": .int(Int(Date().timeIntervalSince1970 + clock)), "timeDifference": .int(Int(clock)),
                    "stock": Self.giftStock(tx.starGift), "gift": receivedGift(host)])
                return .record(fields)
            }
        }
        return records.start(next: { emit(LoomAppDataUpdate($0)) }).dispose
    }

    private static func giftStock(_ gift: StarGift?) -> Value {
        guard case let .generic(item) = gift else { return .null }
        return ["price": .integer(item.price), "upgradeStars": .optionalInt(item.upgradeStars),
                "remains": .optionalInt(item.availability?.remains), "total": .optionalInt(item.availability?.total),
                "firstSale": .optionalInt(item.soldOut?.firstSale), "lastSale": .optionalInt(item.soldOut?.lastSale)]
    }

    static func giftTraits(_ gift: StarGift.UniqueGift) -> Value {
        .list(gift.attributes.enumerated().compactMap { index, attribute in
            guard case let .record(trait) = variant(attribute), let name = trait["name"] else { return nil }
            return ["index": .int(index), "kind": trait["kind"] ?? .null, "name": name, "rarity": trait["rarity"] ?? .null]
        })
    }

    private func receivedGift(_ host: any LoomStarReceipt) -> Value {
        guard let input = host.giftInput else { return .null }
        var unique: Value = .null
        if case let .unique(item) = input.gift {
            unique = ["issued": .integer(item.availability.issued), "total": .integer(item.availability.total), "attributes": Self.giftTraits(item)]
        }
        return ["title": .string(input.giftTitle), "number": .optionalInt(input.number), "convertStars": .optionalInt(input.convertStars),
                "text": .optionalString(input.text), "entities": hooks.displayEntities(input.entities ?? []), "hidden": .bool(input.nameHidden),
                "saved": .bool(input.savedToProfile), "converted": .bool(input.converted), "fromProfile": .bool(input.fromProfile),
                "upgraded": .bool(input.upgraded), "refunded": .bool(input.isRefunded), "hash": .optionalString(input.prepaidUpgradeHash),
                "hasSender": .bool(input.sender != nil), "canUpgrade": .bool(input.canUpgrade), "upgradeStars": .optionalInt(input.upgradeStars),
                "generic": Self.giftStock(input.gift), "unique": unique]
    }

    func receiptFields(_ tx: StarsContext.State.Transaction, _ reference: StarGiftReference?) -> LoomRecord {
        let unique: StarGift.UniqueGift?
        if case let .unique(item) = tx.starGift { unique = item } else { unique = nil }
        let owner: Value
        if case let .peerId(id) = unique?.owner { owner = .peerKey(id) } else { owner = .null }
        let channel: Value
        if case let .peer(id, _) = reference, id.namespace == Namespaces.Peer.CloudChannel { channel = .peerKey(id) } else { channel = .null }
        var model: LoomRecord = [
            "accountId": .peerKey(engine.account.peerId), "referenceChannel": channel, "hasReference": .bool(reference != nil),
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

    func receiptAction(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard let host = receiptHost(call) else { return }
        switch requestAction.fields {
        case .receiptLink(let inputUrl):
            host.openLink(inputUrl, call: call) { [engine] id in
                engine.messages.getMessagesLoadIfNecessary([id], strategy: .cloud(skipLocal: false))
                |> mapToSignal { result -> Signal<Bool, GetMessagesError> in
                    if case let .result(messages) = result { return .single(!messages.isEmpty) }
                    return .complete()
                } |> take(1)
            }
        case .paidMedia: host.previewMedia(call: call)
        case .affiliateProgram: host.openAffiliate()
        case .messageFee: host.changeFee()
        case .convert(let inputEvent):
            guard let ref = host.reference else { return call.send(inputEvent, [false]) }
            if let profile = host.profileContext { profile.convertStarGift(reference: ref) }
            else { _ = engine.payments.convertStarGift(reference: ref).startStandalone() }
            host.celebrate(call)
            call.send(inputEvent, [true])
        case .toggleSaved:
            guard let ref = host.reference, let saved = host.saved else { return }
            if let profile = host.profileContext { profile.updateStarGiftAddedToProfile(reference: ref, added: !saved) }
            else { _ = engine.payments.updateStarGiftAddedToProfile(reference: ref, added: !saved).startStandalone() }
        case .deleteReceived:
            guard let ref = host.reference else { return }
            if let profile = host.profileContext { profile.deleteStarGift(reference: ref) }
            else { _ = engine.payments.deleteStarGift(reference: ref).startStandalone() }
        case .presentTransfer(let inputEventOrGiftKey):
            guard let ref = host.reference else { return }
            host.transferUnique(event: inputEventOrGiftKey, call: call) { [engine] prepaid, peer in
                engine.payments.transferStarGift(prepaid: prepaid, reference: ref, peerId: peer)
            }
        default: break
        }
    }
}
