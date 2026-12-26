import AppAnalytics
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramLinks

public func privateChannel(_ username: String, context: any AccountContextProtocol) -> Signal<Peer?, NoError>? {
    guard username.hasPrefix(privateTelegramPeerPrefix), let channel = Int64(username.dropFirst(privateTelegramPeerPrefix.count)), channel > 0,
          let id = PeerId._optionalInternalFromInt64Value(channel) else { return nil }
    let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: id)
    return context.account.postbox.transaction { $0.getPeer(peerId) } |> mapToSignal { peer in
        if let peer {
            return .single(peer)
        }
        return context.engine.peers.findChannelById(channelId: peerId.id._internalGetInt64Value()) |> map { $0?._asPeer() }
    }
}

public func namedPeer(_ username: String, context: any AccountContextProtocol, referrer: String? = nil) -> Signal<EnginePeer?, NoError> {
    context.engine.peers.resolvePeerByName(name: username, referrer: referrer) |> filter { $0 != .progress } |> map { $0.result }
}

public func resolveUsername(username: String, context: any AccountContextProtocol) -> Signal<Peer?, NoError> {
    if username.hasPrefix(privateTelegramPeerPrefix) {
        guard let peerSignal = privateChannel(username, context: context) else {
            return .single(nil)
        }
        return peerSignal |> deliverOnMainQueue |> map { peer in
            if let channel = peer as? TelegramChannel, channel.participationStatus != .member {
                return nil
            }
            return peer
        }
    }
    return namedPeer(username, context: context) |> map { $0?._asPeer() } |> deliverOnMainQueue
}

public func installAttachMenuBot(context: any AccountContextProtocol, peer: Peer, analyticsContext: AnalyticsContext, completion: @escaping () -> Void) {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peer.id, inherited: analyticsContext)
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    _ = origin.preservingPresentation(context.engine.messages.addBotToAttachMenu(botId: peer.id, allowWrite: true) |> take(1) |> deliverOnMainQueue).start(next: { if $0 { completion() } })
}
