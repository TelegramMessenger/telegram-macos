import AppAnalytics
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramLinks

public func privateChannel(_ username: String, context: any AccountContextProtocol) -> Signal<EngineRawPeer?, NoError>? {
    guard username.hasPrefix(privateTelegramPeerPrefix), let channel = Int64(username.dropFirst(privateTelegramPeerPrefix.count)), channel > 0,
          let id = EnginePeer.Id._optionalInternalFromInt64Value(channel) else { return nil }
    let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: id)
    return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> mapToSignal { peer in
        if let peer {
            return .single(peer._asPeer())
        }
        return context.engine.peers.findChannelById(channelId: peerId.id._internalGetInt64Value()) |> map { $0?._asPeer() }
    }
}

public func namedPeer(_ username: String, context: any AccountContextProtocol, referrer: String? = nil) -> Signal<EnginePeer?, NoError> {
    context.engine.peers.resolvePeerByName(name: username, referrer: referrer) |> filter { $0 != .progress } |> map { $0.result }
}

public func resolveUsername(username: String, context: any AccountContextProtocol) -> Signal<EngineRawPeer?, NoError> {
    if username.hasPrefix(privateTelegramPeerPrefix) {
        guard let peerSignal = privateChannel(username, context: context) else { return .single(nil) }
        return peerSignal |> deliverOnMainQueue |> map { peer in
            if let channel = peer as? TelegramChannel, channel.participationStatus != .member { return nil }
            return peer
        }
    }
    return namedPeer(username, context: context) |> map { $0?._asPeer() } |> deliverOnMainQueue
}

func confirmedBotInstall(_ request: Signal<Bool, AddBotToAttachMenuError>) -> Signal<Bool, AddBotToAttachMenuError> {
    request |> take(1) |> filter { $0 } |> then(.fail(.generic)) |> take(1)
}

public func installAttachMenuBot(context: any AccountContextProtocol, peer: EngineRawPeer, analyticsContext: AnalyticsContext) -> Signal<Bool, AddBotToAttachMenuError> {
    Analytics.shared.captureContext(engine: context.engine, peerId: peer.id, inherited: analyticsContext)
        .preservingPresentation(context.engine.messages.addBotToAttachMenu(botId: peer.id, allowWrite: true) |> confirmedBotInstall |> deliverOnMainQueue)
}
