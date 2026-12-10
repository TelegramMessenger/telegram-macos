import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomPeerImages
import LoomCore
import LoomTelegram

public extension AppAction where Input == (SendAsPeer, Bool, () -> Void), Output == ContextMenuItem? {
    static var affiliateMakeSendAsMenuItem: Self { .init("affiliate.makeSendAsMenuItem") }
}

enum AffiliateLinkLoomLibrary {
    static func state(program: AffiliateProgram) -> [String: Value] {
        [
            "bot": .string(program.peer._asPeer().displayTitle),
            "commission": .int(Int(program.commission)),
            "months": .int(Int(program.duration)),
            "link": program.connected.map { link(url: $0.url, participants: $0.participants) } ?? .null,
        ]
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, botId: PeerId) -> LoomLibraries {
        let recipient = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        let targets = context.engine.peers.getPossibleStarRefBotTargets()
        return make(context: context, botId: botId, source: combineLatest(recipient, targets)).libraries
    }

    #if DEBUG
    static func parity(context: any AccountContextProtocol, botId: PeerId, recipient: EnginePeer, choices: [EnginePeer]) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let screen = make(context: context, botId: botId, source: .single((recipient, choices)))
        screen.libraries.implementAction("affiliateLink.connect") { args, call in
            call.send(args[0].text, [.null, .null])
        }
        return screen
    }
    #endif

    private static func make(context: any AccountContextProtocol, botId: PeerId, source: Signal<(EnginePeer?, [EnginePeer]), NoError>) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let libraries = LoomLibraries([LoomTelegramLibraries.affiliateLink])
        let avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let connection = MetaDisposable()
        var choices: [EnginePeer] = []

        libraries.implementSource("affiliateLink.recipients") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.images = avatars
            }
            let disposable = (source |> deliverOnMainQueue).start(next: { peer, targets in
                choices = targets
                avatars.update(targets.map { $0._asPeer() } + [peer?._asPeer()].compactMap { $0 })
                update(recipients(initial: peer, choices: targets))
            })
            return {
                disposable.dispose()
                connection.set(nil)
            }
        }

        libraries.implementAction("affiliateLink.recipientMenu") { args, call in
            guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) else { return }
            let event = args[0].text
            let selected = args[1].text
            screen.showMenu(choices.compactMap { peer in
                let id = identifier(peer)
                let candidate = SendAsPeer(peer: peer, subscribers: nil, isPremiumRequired: false)
                return AppActions.perform(.affiliateMakeSendAsMenuItem, context, (candidate, id == selected, {
                    call.send(event, [.string(id)])
                })) ?? nil
            })
        }

        libraries.implementAction("affiliateLink.connect") { args, call in
            let event = args[0].text
            guard let peer = choices.first(where: { identifier($0) == args[1].text }) else {
                call.send(event, [.null, .null])
                return
            }
            let request = context.engine.peers.connectStarRefBot(id: peer.id, botId: botId)
            var received = false
            connection.set((request |> take(1) |> deliverOnMainQueue).start(next: { result in
                received = true
                call.send(event, [recipient(peer), link(url: result.url, participants: result.participants)])
            }, error: { _ in
                call.send(event, [.null, .null])
            }, completed: {
                if !received { call.send(event, [.null, .null]) }
            }))
        }

        libraries.implementAction("affiliateLink.copyLink") { args, _ in
            copyToClipboard(args[0].text)
        }

        libraries.implement("affiliateLink.displayLink") { args in
            .string(String(decoding: args[0].text.utf16.prefix(16_384), as: UTF16.self))
        }
        libraries.implement("affiliateLink.replacePlaceholder") { args in
            .string(args[0].text.replacingOccurrences(of: args[1].text, with: args[2].text))
        }
        return (libraries, avatars)
    }

    private static func identifier(_ peer: EnginePeer) -> String {
        String(peer.id.toInt64())
    }

    private static func recipient(_ peer: EnginePeer) -> Value {
        .record([
            "id": .string(identifier(peer)),
            "title": .string(peer._asPeer().displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
        ])
    }

    private static func recipients(initial: EnginePeer?, choices: [EnginePeer]) -> Value {
        .record([
            "initial": initial.map(recipient) ?? .null,
            "choices": .list(choices.map { .string(identifier($0)) }),
        ])
    }

    private static func link(url: String, participants: Int64) -> Value {
        .record(["url": .string(url), "participants": .int(Int(participants))])
    }
}
