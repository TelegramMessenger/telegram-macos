import Foundation
import HiddenChatHooks
import SceneEffectHooks
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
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
        let hiddenChats = FeatureHiddenChatsHooks.context(for: context.account).current
        let visibleBoosts = boosts.filter { boost in
            boost.peer.map { hiddenChats.allowsActivity(from: $0.id) } ?? true
        }
        avatars.update([peer] + visibleBoosts.compactMap { $0.peer?._asPeer() })

        let data: Value = .record([
            "ready": .bool(true),
            "title": .string(peer.displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "boostsPerGift": .int(Int(context.appConfiguration.getGeneralValue("boosts_per_sent_gift", orElse: 3))),
            "slots": .list(visibleBoosts.map { boost in
                let source = boost.peer?._asPeer()
                return .record([
                    "slot": .int(Int(boost.slot)),
                    "peerId": source.map { .string(String($0.id.toInt64())) } ?? .null,
                    "avatar": source.map { .string(LoomPeerAvatars.name($0.id)) } ?? .null,
                    "title": source.map { .string($0.displayTitle) } ?? .null,
                    "cooldownUntil": boost.cooldownUntil.map { .int(Int($0)) } ?? .null,
                    "expirationDate": source.map { _ in .string(stringForFullDate(timestamp: boost.expires)) } ?? .null,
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
                visibleBoosts.contains { boost in
                    boost.slot == slot && boost.peer != nil && Double(boost.cooldownUntil ?? 0) <= now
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
            FeatureSceneEffectsHooks.playConfetti(for: context.window)
        }
        return (libraries, avatars)
    }
}
