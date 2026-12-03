import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomCore
import LoomTelegram

struct SuggestPostLegacyState: Equatable {
    var enabled: Bool = false
    var stars: StarsAmount = .init(value: 500, nanos: 0)
}

enum SuggestPostLoomLibrary {
    static func record(_ state: SuggestPostLegacyState, maximumStars: Int64, commission: Double) -> Value {
        .record([
            "ready": .bool(true),
            "enabled": .bool(state.enabled),
            "stars": .int(Int(state.stars.value)),
            "maximumStars": .int(Int(maximumStars)),
            "commission": .string(commission.string),
        ])
    }

    static func usd(_ stars: Int, commission: Double) -> String {
        "\(Double(stars) * 0.013 * (commission / 100))".prettyCurrencyNumberUsd
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.suggestPost])
        let maximumStars = context.appConfiguration.getGeneralValue("stars_paid_message_amount_max", orElse: 10000)
        let commission = context.appConfiguration.getGeneralValue("stars_paid_message_commission_permille", orElse: 850).decemial
        libraries.implementSource("suggestPost.state") { _, _, update in
            let disposable = (context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).startStandalone(next: { peer in
                var state = SuggestPostLegacyState()
                if let channel = peer?._asPeer() as? TelegramChannel {
                    state.enabled = channel.linkedMonoforumId != nil
                    state.stars = channel.sendPaidMessageStars ?? .init(value: 500, nanos: 0)
                }
                update(record(state, maximumStars: Int64(maximumStars), commission: commission))
            })
            return { disposable.dispose() }
        }
        libraries.implement("suggestPost.usd") { args in
            .string(usd(args.first?.asInt ?? 0, commission: commission))
        }
        libraries.implementAction("suggestPost.save") { args, _ in
            guard args.count == 2 else { return }
            let stars = Int64(args[1].asInt ?? 0)
            _ = context.engine.peers.updateChannelPaidMessagesStars(peerId: peerId, stars: stars == 0 ? nil : StarsAmount(value: stars, nanos: 0), broadcastMessagesAllowed: args[0].isTruthy).start()
        }
        return libraries
    }
}
