import AppAnalytics
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import TelegramContext
import TelegramCore

final class ChannelVisibilitySession: LoomBoundLibrary {
    let flow: AnalyticsFlow<AnalyticsFlows.PeerInfoVisibility>
    private let context: any AccountContextProtocol, peer: AnalyticsValues.PeerType?
    private weak var page: LoomScreenController?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
        let isNew = arguments.state["isNew"] == true
        peer = isNew ? nil : arguments.state["isChannel"] == true ? .channel : .group
        flow = AnalyticsFlow(engine: context.engine)
        flow.set(entry: isNew ? .create : .edit)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.libraries = LoomTelegramLibraries.requests { [weak self] command, args, call in
            if command == "revokeLink", let self, let id = args.first.flatMap({ Int64($0.text) }) { return call.complete(self.context.engine.peers.revokePersistentPeerExportedInvitation(peerId: PeerId(id))) }
            self?.handle(command, args: args)
            call.reply(.null)
        }
    }

    func attach(_ screen: LoomScreenController) {
        page = screen
        screen.analyticsPeer = peer
    }

    deinit { flow.finish(.abandoned) }

    private func handle(_ command: String, args: [Value]) {
        switch command {
        case "seed":
            guard args.count == 2 else { return }
            flow.setValueIfAbsent(.peerType, (args[0].text == "broadcast" ? AnalyticsValues.PeerType.channel : .group).json)
            flow.setValueIfAbsent(.initial, (args[1].text.isEmpty ? AnalyticsFlows.PeerInfoVisibility.Initial.private : .public).json)
        case "step":
            if let raw = args.first?.asString, let step = AnalyticsFlows.PeerInfoVisibility.Step(rawValue: raw) { flow.step(step) }
        case "saved":
            guard args.count == 2 else { return }
            flow.set(result: args[1].text == "public" ? .public : .private)
            flow.finish(.success)
            page?.onResult?(args[0])
        default:
            break
        }
    }
}
