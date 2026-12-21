import InputDataUI
import TelegramContext
import TelegramCore
import LoomCore

public final class GiftUpgradePreview {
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

public func Star_AuctionPreviewController(context: any AccountContextProtocol, auctionContext: GiftAuctionContext, peerId _: EnginePeer.Id, prepareSelfGift: Bool = false, callback: @escaping () -> Void) -> LoomScreenModal? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let gift = auctionContext.gift
    var prepared: LoomScreenModal?
    let state: [String: Value] = ["giftId": .int(Int(gift.giftId)), "prepareSelfGift": .bool(prepareSelfGift)]
    guard let modal = LoomScreens.make(.bundled(id: "stars.auctionpreview", bundle: .module), environment: environment, account: context, state: state, onResult: { result in
        if result.asString == "join" { callback() }
        if result.asString == "prepared", let prepared { LoomScreens.present(prepared, for: context.window) }
    }) as? LoomScreenModal else { return nil }
    _ = modal.screen.hostObject("giftUpgrade") {
        GiftUpgradePreview(id: gift.giftId) { attributes in
            prepared = StarGift_SelfAuction_Controller(context: context, gift: gift, attributes: attributes, giftAuctionContext: auctionContext)
            return prepared != nil
        }
    }
    return modal
}
