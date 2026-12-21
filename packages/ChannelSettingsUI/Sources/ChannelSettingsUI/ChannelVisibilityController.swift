import AppAnalytics
import InputDataUI
import LoomCore
import LoomAppKit
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public func ChannelVisibilityController(context: any AccountContextProtocol, peerId: PeerId, isChannel: Bool, isNew: Bool = false, linksManager: AnyObject? = nil) -> (controller: LoomScreenHost, onComplete: Signal<PeerId?, NoError>)? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let session = ChannelVisibilitySession(engine: context.engine, isNew: isNew)
    let libraries = LoomTelegramLibraries.requests { command, args, call in
        session.handle(command, args: args)
        call.reply(.null)
    }
    let analyticsScreen = isNew ? AnalyticsScreen.createChannelVisibility.rawValue : AnalyticsScreen.peerInfoVisibility.rawValue
    let state: [String: Value] = [
        "peerId": .string(String(peerId.toInt64())),
        "isChannel": .bool(isChannel),
        "isNew": .bool(isNew),
        "canOpenLink": .bool(linksManager != nil),
    ]
    guard let controller = LoomScreens.make(.bundled(id: "channel.visibility", bundle: .module), environment: environment, account: context, state: state, libraries: libraries, meta: ["analytics": .string(analyticsScreen)]) as? LoomScreenHost else { return nil }
    controller.analyticsPeer = isNew ? nil : (isChannel ? .channel : .group)
    return (controller, session.completion.get())
}

private final class ChannelVisibilitySession {
    let flow: AnalyticsFlow<AnalyticsFlows.PeerInfoVisibility>
    let completion = Promise<PeerId?>()

    init(engine: TelegramEngine, isNew: Bool) {
        flow = AnalyticsFlow(engine: engine)
        flow.set(entry: isNew ? .create : .edit)
    }

    deinit {
        flow.finish(.abandoned)
    }

    func handle(_ command: String, args: [Value]) {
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
            let upgraded = Int64(args[0].text).map(PeerId.init)
            flow.set(result: args[1].text == "public" ? .public : .private)
            flow.finish(.success)
            completion.set(.single(upgraded))
        default:
            break
        }
    }
}
