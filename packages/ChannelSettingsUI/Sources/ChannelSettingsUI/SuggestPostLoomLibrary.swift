import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

enum SuggestPostLoomLibrary {
    static func record(_ channel: TelegramChannel?, maximumStars: Int32, commissionPermille: Int32) -> Value {
        .record([
            "ready": .bool(true),
            "linkedMonoforumId": channel?.linkedMonoforumId.map { .string(String($0.toInt64())) } ?? .null,
            "stars": channel?.sendPaidMessageStars.map { .int(Int($0.value)) } ?? .null,
            "maximumStars": .int(Int(maximumStars)),
            "commissionPermille": .int(Int(commissionPermille)),
        ])
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.suggestPost])
        let maximumStars = context.appConfiguration.getGeneralValue("stars_paid_message_amount_max", orElse: 10000)
        let commissionPermille = context.appConfiguration.getGeneralValue("stars_paid_message_commission_permille", orElse: 850)
        libraries.implementSource("suggestPost.state") { _, _, update in
            let disposable = (context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).startStandalone(next: { peer in
                update(record(peer?._asPeer() as? TelegramChannel, maximumStars: maximumStars, commissionPermille: commissionPermille))
            })
            return { disposable.dispose() }
        }
        libraries.implement("suggestPost.usd") { args in
            .string("\(args.first?.asDouble ?? 0)".prettyCurrencyNumberUsd)
        }
        libraries.implementAction("suggestPost.save") { args, _ in
            guard args.count == 2 else { return }
            let stars = Int64(args[1].asInt ?? 0)
            _ = context.engine.peers.updateChannelPaidMessagesStars(peerId: peerId, stars: stars == 0 ? nil : StarsAmount(value: stars, nanos: 0), broadcastMessagesAllowed: args[0].isTruthy).start()
        }
        return libraries
    }
}
