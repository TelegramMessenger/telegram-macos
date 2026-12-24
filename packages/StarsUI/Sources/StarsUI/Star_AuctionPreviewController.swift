import PlatformServices
import InputDataUI
import LoomCore
import TelegramContext
import TelegramCore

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

public final class GiftUpgradePreview: LoomScreenLibrary {
    private let fixedId: Int64?
    private(set) var auction: GiftAuctionContext?
    public var id: Int64? { fixedId ?? auction?.gift.giftId }
    public func select(_ auction: GiftAuctionContext) {
        if fixedId == nil { self.auction = auction }
    }
    public let prepare: ([StarGift.UniqueGift.Attribute]) -> Bool

    init(id: Int64? = nil, prepare: @escaping ([StarGift.UniqueGift.Attribute]) -> Bool) {
        fixedId = id
        self.prepare = prepare
    }
}
