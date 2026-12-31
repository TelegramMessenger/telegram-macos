import PlatformServices
import InputDataUI
import LoomApp
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

public func openGiftAuctionPreview(_ gift: StarGift, context: any AccountContextProtocol, preparesSelfGift: Bool = false, window: PlatformWindow, onResult: @escaping (Value) -> Void) {
    var prepared: LoomScreenModal?
    let preview = GiftUpgradePreview(id: gift.giftId) { attributes in
        prepared = giftSelfAuction(gift, attributes, context: context)
        return prepared != nil
    }
    LoomScreens.present("stars.auctionpreview", context: context, state: ["giftId": .int(Int(gift.giftId)), "prepareSelfGift": .bool(preparesSelfGift)], native: ["preview": preview], window: window, onResult: { result in
        if result == "prepared", let prepared { LoomScreens.present(prepared, for: context.hostWindow) }
        onResult(result)
    })
}

public final class GiftUpgradePreview: LoomScreenLibrary, LoomPageBackend {
    private let fixedId: Int64?
    private var frames: [EmojiFrameRegistration] = []
    private(set) var auction: GiftAuctionContext?
    var id: Int64? { fixedId ?? auction?.gift.giftId }
    private let prepare: ([StarGift.UniqueGift.Attribute]) -> Bool

    init(id: Int64? = nil, prepare: @escaping ([StarGift.UniqueGift.Attribute]) -> Bool) {
        fixedId = id
        self.prepare = prepare
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        switch read.fields {
        case let .giftVariants(giftId):
            emit(LoomAppDataUpdate(["ready": true, "isLoading": true, "attributes": []]))
            return (backend.engine.payments.getStarGiftUpgradeAttributes(giftId: Int64(giftId)) |> deliverOnMainQueue).start(next: { [self] traits in
                guard let traits, id == Int64(giftId), prepare(traits) else { return }
                emit(LoomAppDataUpdate(["ready": true, "isLoading": false, "attributes": .list(variants(traits, backend.hooks.context))]))
            }).dispose
        case let .auction(giftId):
            return observeGiftAuction(Int64(giftId), backend, emit)
        default: return nil
        }
    }

    private func variants(_ traits: [StarGift.UniqueGift.Attribute], _ context: (any AccountContextProtocol)?) -> [Value] {
        frames = []
        return traits.map { trait in
            guard case .model = trait, let context, let frame = EmojiFrames.register(file: trait.file, context: context),
                  case let .record(fields) = LoomAppDataAccountBackend.variant(trait) else { return LoomAppDataAccountBackend.variant(trait) }
            frames.append(frame)
            return .record(fields.merging(["model": .string(frame.source(.loop))]))
        }
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch write.fields {
        case let .prepareGift(giftId):
            call.complete(backend.engine.payments.getStarGiftUpgradeAttributes(giftId: Int64(giftId)), value: { [self] attributes in
                .bool(attributes.map { id == Int64(giftId) && prepare($0) } ?? false)
            })
        case let .bidStatus(inputGiftId):
            guard let giftId = inputGiftId.asInt else { call.fail("invalid"); return true }
            let lookup = backend.hooks.context?.giftAuctionsManager.auctionContext(for: .giftId(Int64(giftId))) ?? .single(nil)
            call.complete(lookup |> take(1), value: { [self] auction in
                guard let auction, case let .generic(gift) = auction.gift, gift.id == Int64(giftId) else { return .null }
                if fixedId == nil { self.auction = auction }
                return ["giftId": .int(giftId), "active": .bool(auction.isActive), "hasVariants": .bool(gift.upgradeVariantsCount != nil),
                        "bidPeerId": auction.currentBidPeerId.map { .peerKey($0) } ?? .null]
            })
        case let .acquiredGifts(giftId):
            loadAcquiredGifts(giftId, call, backend)
        default: return false
        }
        return true
    }
}

func loadAcquiredGifts(_ id: Int, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) {
    call.complete(backend.engine.payments.getGiftAuctionAcquiredGifts(giftId: Int64(id)), value: { gifts in
        .list(gifts.map { ["round": .integer($0.round), "position": .integer($0.position), "number": .optionalInt($0.number), "peerId": .peerKey($0.peer.id), "date": .integer($0.date), "bidAmount": .integer($0.bidAmount)] })
    })
}

func observeGiftAuction(_ id: Int64, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
    let signal = (backend.hooks.context?.giftAuctionsManager.auctionContext(for: .giftId(id)) ?? .single(nil)) |> mapToSignal { [hooks = backend.hooks] auction -> AppDataSignal in
        guard let auction, case let .generic(gift) = auction.gift else { return .single(LoomAppDataUpdate(["ready": true, "hasGift": false])) }
        return auction.state |> map { state in
            let linked: StarGift.Gift? = if case let .generic(value)? = state?.gift { value } else { nil }
            var record: [String: Value] = [
                "ready": true, "hasGift": true, "title": .optionalString(gift.title), "artwork": .string(gift.file.stickerName), "slug": .string(gift.auctionSlug ?? ""),
                "prefix": .string(hooks.context?.meUrlPrefix ?? "https://t.me/"), "timeDifference": .double(hooks.context?.timeDifference ?? 0), "auctionStart": .integer(gift.auctionStartDate ?? 0),
                "availability": gift.availability.map { ["remains": .integer($0.remains), "total": .integer($0.total)] } ?? .null,
                "colors": gift.background.map { [.integer($0.centerColor), .integer($0.edgeColor)] } ?? .null,
                "footerGift": linked.map { .string($0.file.stickerName) } ?? .null, "variantCount": .optionalInt(linked?.upgradeVariantsCount),
                "dropSize": .optionalInt(gift.auctionGiftsPerRound), "acquiredCount": .integer(state?.myState.acquiredCount ?? 0),
                "finished": false, "rounds": [], "totalRounds": 0, "currentRound": 0, "averagePrice": 0]
            switch state?.auctionState {
            case let .ongoing(_, start, end, _, _, _, _, remaining, current, total, rounds, _):
                record.merge(["startDate": .integer(start), "endDate": .integer(end), "giftsLeft": .integer(remaining),
                              "currentRound": .integer(current), "totalRounds": .integer(total)]) { $1 }
                record["rounds"] = .list(rounds.map { round in
                    var item: [String: Value] = ["num": .integer(round.num), "duration": .integer(round.duration)]
                    if case let .extendable(_, _, top, window) = round { (item["extendTop"], item["extendWindow"]) = (.integer(top), .integer(window)) }
                    return .record(item)
                })
            case let .finished(start, end, average, _, _, _):
                record.merge(["finished": true, "startDate": .integer(start), "endDate": .integer(end), "averagePrice": .integer(average)]) { $1 }
            case nil: break
            }
            return LoomAppDataUpdate(.record(record), native: [gift.file, linked?.file].compactMap { $0 })
        }
    }
    return (signal |> deliverOnMainQueue).start(next: emit).dispose
}
