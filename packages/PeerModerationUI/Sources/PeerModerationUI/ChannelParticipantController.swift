import AppAnalytics
import CoreGraphics
import InputDataUI
import LoomCore; import LoomAppKit
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

extension PeerModerationLoomScreens {
    static func participant(_ environment: LoomUIEnvironment, _ args: LoomScreenArguments) -> LoomScreenConfiguration? {
        guard let context = args.context, let id = args.state["peerId"]?.asString.flatMap(Int64.init),
              let participant: RenderedChannelParticipant = args.native("participant") else { return nil }
        let peerId = PeerId(id), analyticsContext: AnalyticsContext? = args.native("analyticsContext")
        let peer = participant.peer._asPeer()
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
            .restricting(peerId: peer.id)
            .restricting(peerId: participant.participant.peerId)
        let rankType: PeerModerationTagRankType
        if case .creator = participant.participant {
            rankType = .owner
        } else {
            rankType = participant.participant.adminInfo != nil ? .admin : .none
        }
        let preview = TagPreviewMedia(context: context, peer: peer, rankType: rankType)
        let libraries = LoomTelegramLibraries.requests { command, args, call in
            if command == "previewCanvas", args.count == 4,
               let x = args[0].asDouble, let y = args[1].asDouble, let w = args[2].asDouble, let h = args[3].asDouble {
                preview.viewport = CGRect(x: x, y: y, width: w, height: h)
            } else if command == "preview", args.count == 3,
                      let tag = args[0].asString, let w = args[1].asDouble, let h = args[2].asDouble {
                preview.update(tag: tag, size: CGSize(width: w, height: h))
            }
            call.reply(.null)
        }
        let state: [String: Value] = [
            "memberId": .string(String(peer.id.toInt64())),
            "initialTag": .string(participant.participant.rank ?? ""),
            "memberName": .string(peer.compactDisplayTitle),
            "isSelf": .bool(peer.id == context.peerId),
        ]
        return LoomScreenConfiguration(state: state, libraries: libraries,
            media: { element, _ in
                guard let message = preview.message(source: element.style.image, width: element.frame.width),
                      let view = preview.mount(message) else { return nil }
                return LoomViewSlot(view, owner: preview)
            },
            mediaMeasure: { element, width in
                guard let message = preview.message(source: element.style.image, width: width) else { return nil }
                return CGSize(width: width, height: message.item.height)
            }, configure: { content in
                guard let screen = (content as? LoomScreenModal)?.screen else { return }
                screen.analyticsContext = origin
                _ = screen.hostObject("peers.memberRankParticipant") { Atomic(value: participant) }
            })
    }
}
