import AppAnalytics
import InputDataUI
import LoomCore
import LoomTelegram
import TelegramContext
import TelegramCore

final class ChannelVisibilitySession: LoomBoundLibrary {
    let flow: AnalyticsFlow<AnalyticsFlows.PeerInfoVisibility>
    private let peer: AnalyticsValues.PeerType?
    private weak var page: LoomScreenController?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        let isNew = arguments.state["isNew"] == true
        peer = isNew ? nil : arguments.state["isChannel"] == true ? .channel : .group
        flow = AnalyticsFlow(engine: context.engine)
        flow.set(entry: isNew ? .create : .edit)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.libraries = LoomTelegramLibraries.requests { [weak self] command, args, call in
            self?.handle(command, args: args)
            call.reply(.null)
        }
    }

    func attach(_ screen: LoomScreenController) {
        page = screen
        screen.analyticsPeer = peer
    }

    deinit {
        flow.finish(.abandoned)
    }

    private func handle(_ command: String, args: [Value]) {
        switch command {
        case "seed":
            guard args.count == 2 else { return }
            flow.setIfAbsent(peerType: args[0].text == "broadcast" ? .channel : .group)
            flow.setIfAbsent(initial: args[1].text.isEmpty ? .private : .public)
        case "step":
            if let raw = args.first?.asString, let step = AnalyticsFlows.PeerInfoVisibility.Step(rawValue: raw) {
                flow.step(step)
            }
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
