import Foundation
import LoomUI
import LoomAppKit
import TelegramMediaImages
import TelegramTheme
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

public enum PeerInfoLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("peerinfo.photoconfirm", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let thumb: Signal<URL, NoError> = args.native("thumb") else { return nil }
            let picked = LoomPickedImages(limit: 1), subscription = MetaDisposable()
            let avatars = LoomPeerAvatars.make(account: context.account, fallback: picked, placeholderFont: { _ in .avatar(20) })
            return LoomScreenConfiguration(images: avatars, onClose: subscription.dispose, configure: { modal in
                guard let screen = (modal as? LoomScreenModal)?.screen else { return }
                subscription.set((thumb |> distinctUntilChanged |> mapToSignal { isolatedImageSignal($0) } |> deliverOnMainQueue).start(next: { [weak screen] image in
                    screen?.set("proposed", .string(image?._cgImage.map { picked.add($0) } ?? ""))
                }))
            })
        }
        LoomScreenRegistry.registerScreen("peerinfo.contact", bundle: .module, requiresAccount: true) { _, arguments in
            arguments.native("libraries", as: LoomLibraries.self).map { LoomScreenConfiguration(libraries: $0) }
        }
        LoomScreenRegistry.register("peer.editbotusername", bundle: .module)
        LoomScreenRegistry.registerScreen("peerinfo.prehistory", bundle: .module, requiresAccount: true) { _, arguments in
            guard let peerId = peerId(from: arguments),
                  let complete = arguments.native("complete", as: ((PeerId?) -> Void).self) else { return nil }
            var pending: ((PeerId?) -> Void)? = complete
            return LoomScreenConfiguration(
                state: ["peerId": .string(String(peerId.toInt64())), "group": .bool(peerId.namespace == Namespaces.Peer.CloudGroup)],
                onResult: { result in
                    let callback = pending
                    pending = nil
                    callback?(result.asString.flatMap(Int64.init).map { PeerId($0) })
                },
                configure: { controller in controller.onDeinit = { pending?(nil) } }
            )
        }
        for id in ["peerinfo.agentprovider", "peerinfo.agentpicker"] {
            LoomScreenRegistry.registerScreen(id, bundle: .module, requiresAccount: true) { _, arguments in
                guard let account = arguments.context as? LoomUIContextProviding else { return nil }
                let delivery = AgentIconDelivery()
                let effort = arguments.state["mode"] == .string("effort")
                let meta: [String: Value] = effort ? ["contentFlowsBehind": false] : ["fixedHeight": 376, "contentFlowsBehind": true]
                return LoomScreenConfiguration(title: effort ? L.agent.pickerControllerReasoningEffort : nil, images: delivery.providerImages(emoji: account.loomImages),
                    meta: id == "peerinfo.agentpicker" ? meta : [:], configure: { controller in
                        delivery.screen = (controller as? LoomScreenModal)?.screen
                    })
            }
        }
        LoomScreenRegistry.register("peerinfo.rating", bundle: .module)
        LoomScreenRegistry.register("peerinfo.secretkey", bundle: .module)
        for id in ["peerinfo.similarbots", "channel.similar"] {
            LoomScreenRegistry.registerScreen(id, bundle: .module, requiresAccount: true) { environment, arguments in
                guard let context = arguments.context, let peerId = Self.peerId(from: arguments) else { return nil }
                return PeerRecommendation.configuration(context: context, environment: environment, peerId: peerId, arguments: arguments, bots: id == "peerinfo.similarbots")
            }
        }
    }

    private static func peerId(from arguments: LoomScreenArguments) -> PeerId? {
        arguments.native("peerId", as: PeerId.self)
            ?? arguments.state["peerId"]?.asInt.map { PeerId(Int64($0)) }
            ?? arguments.state["peerId"]?.asString.flatMap(Int64.init).map { PeerId($0) }
    }
}
