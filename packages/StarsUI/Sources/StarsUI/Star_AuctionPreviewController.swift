import PlatformServices
import InputDataUI
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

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
    private(set) var auction: GiftAuctionContext?
    var id: Int64? { fixedId ?? auction?.gift.giftId }
    private let prepare: ([StarGift.UniqueGift.Attribute]) -> Bool

    init(id: Int64? = nil, prepare: @escaping ([StarGift.UniqueGift.Attribute]) -> Bool) {
        fixedId = id
        self.prepare = prepare
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case let .giftVariants(giftId) = read.fields else { return nil }
        emit(LoomAppDataUpdate(["ready": true, "isLoading": true, "attributes": []]))
        return (backend.engine.payments.getStarGiftUpgradeAttributes(giftId: Int64(giftId)) |> deliverOnMainQueue).start(next: { [self] traits in
            guard let traits, id == Int64(giftId), prepare(traits) else { return }
            emit(LoomAppDataUpdate(["ready": true, "isLoading": false, "attributes": .list(traits.map(LoomAppDataAccountBackend.variant))]))
        }).dispose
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
        default: return false
        }
        return true
    }
}
