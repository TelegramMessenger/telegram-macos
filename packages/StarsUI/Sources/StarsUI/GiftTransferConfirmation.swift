import AppAnalytics
import InputDataUI
import TelegramContext
import TelegramCore

func giftTransferConfirmController(context: any AccountContextProtocol, analyticsContext: AnalyticsContext?, gift: StarGift.UniqueGift, peer: EnginePeer, transferStars: Int64?, transfer: @escaping (_ needsTopUp: Bool) -> Void) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = LoomScreens.make(.bundled(id: "stars.gift.transfer.confirm", bundle: .module), environment: environment, account: context,
                                  state: ["giftRecord": gift.loomRecord, "peerId": .string(String(peer.id.toInt64())), "stars": transferStars.map { .int(Int($0)) } ?? .null],
                                  stickers: gift.file.map { [$0] } ?? []) as? LoomScreenController
    screen?.analyticsContext = analyticsContext
    screen?.onPublish = { value in
        if value == .bool(true) { transfer(false) }
        else if value == "topup" { transfer(true) }
    }
    return screen
}
