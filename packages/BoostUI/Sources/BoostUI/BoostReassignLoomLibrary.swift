import Foundation
import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import SceneEffects
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramUtils

enum BoostReassignLoomLibrary {
    static func make(context: any AccountContextProtocol, peer: Peer, boosts: [MyBoostStatus.Boost]) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let libraries = LoomLibraries([LoomTelegramLibraries.boostReassign])
        let avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages) { size in
            size.width == 60 ? .avatar(15) : .avatar(.text)
        }
        let hiddenChats = HiddenChatsContext.context(for: context.account).current
        let activeBoosts: [(MyBoostStatus.Boost, Peer)] = boosts.compactMap { boost in
            guard let peer = boost.peer, hiddenChats.allowsActivity(from: peer.id) else { return nil }
            return (boost, peer._asPeer())
        }
        avatars.update([peer] + activeBoosts.map { $0.1 })

        let data: Value = .record([
            "ready": .bool(true),
            "title": .string(peer.displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "boostsPerGift": .int(Int(context.appConfiguration.getGeneralValue("boosts_per_sent_gift", orElse: 3))),
            "slots": .list(activeBoosts.map { boost, source in
                .record([
                    "id": .string("boost.\(boost.slot)"),
                    "slot": .int(Int(boost.slot)),
                    "peerId": .string(String(source.id.toInt64())),
                    "avatar": .string(LoomPeerAvatars.name(source.id)),
                    "title": .string(source.displayTitle),
                    "cooldownUntil": .int(Int(boost.cooldownUntil ?? 0)),
                    "expirationDate": .string(stringForFullDate(timestamp: boost.expires)),
                ])
            }),
        ])
        libraries.implementSource("boostReassign.state") { _, _, update in
            update(data)
            return {}
        }

        let target = peer.id
        libraries.implementAction("boostReassign.apply") { args, call in
            let event = args[0].text
            let requested = args[1].asList ?? []
            let slots = requested.compactMap { $0.asInt.flatMap(Int32.init(exactly:)) }
            let now = Date().timeIntervalSince1970
            guard !slots.isEmpty, slots.count == requested.count, slots.allSatisfy({ slot in
                activeBoosts.contains { boost, _ in
                    boost.slot == slot && Double(boost.cooldownUntil ?? 0) <= now
                }
            }) else {
                call.send(event, [.bool(false)])
                return
            }

            let result = context.engine.peers.applyChannelBoost(peerId: target, slots: slots)
            |> map { $0 != nil }
            |> then(.single(false))
            |> take(1)
            |> deliverOnMainQueue

            _ = result.startStandalone(next: { ok in
                call.send(event, [.bool(ok)])
            })
        }
        libraries.implementAction("boostReassign.celebrate") { _, _ in
            PlayConfetti(for: context.window)
        }
        return (libraries, avatars)
    }
}
