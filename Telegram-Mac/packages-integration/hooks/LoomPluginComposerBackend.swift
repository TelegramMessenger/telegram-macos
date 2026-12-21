import LoomPlugins
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramCoreBackend

final class LoomTelegramComposerBackend: LoomPluginComposerBackend {
    let engine: TelegramEngine

    init(engine: TelegramEngine) {
        self.engine = engine
    }

    func observeComposerPeer(_ peer: LoomPluginPeer, _ update: @escaping (LoomPluginComposerPeer?) -> Void) -> () -> Void {
        guard let id = TelegramReadPeerID(peer.id), id.namespace != Namespaces.Peer.SecretChat._internalGetInt32Value() else {
            update(nil)
            return {}
        }
        let peerId = peerID(id)
        let disposable = (engine.data.subscribe(
            TelegramEngine.EngineData.Item.Peer.Peer(id: peerId),
            TelegramEngine.EngineData.Item.Messages.PeerUnreadCount(id: peerId),
            TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId),
            TelegramEngine.EngineData.Item.Peer.IsPremiumRequiredForMessaging(id: peerId)
        ) |> deliverOnMainQueue).startStandalone(next: { peer, unread, cachedData, isPremiumRequired in
            guard let peer else {
                update(nil)
                return
            }
            let rights = peer._asPeer().textSendingRights(cachedData: cachedData, isPremiumRequired: isPremiumRequired)
            update(LoomPluginComposerPeer(title: peer._asPeer().displayTitle, canSend: rights.canSend, unreadCount: unread,
                                          restriction: rights.reason))
        })
        return { disposable.dispose() }
    }

    func sendComposedText(_ text: String, to peer: LoomPluginPeer, completion: @escaping (Bool) -> Void) {
        guard let id = TelegramReadPeerID(peer.id), id.namespace != Namespaces.Peer.SecretChat._internalGetInt32Value() else {
            completion(false)
            return
        }
        _ = (engine.messages.enqueueOutgoingMessage(
            to: peerID(id), replyTo: nil, threadId: nil, storyId: nil,
            content: .text(text, []), silentPosting: false, scheduleTime: nil
        ) |> deliverOnMainQueue).startStandalone(next: { ids in
            completion(ids.contains { $0 != nil })
        })
    }

    func markComposerPeerRead(_ peer: LoomPluginPeer) {
        guard let id = TelegramReadPeerID(peer.id) else { return }
        _ = engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerID(id)], setToValue: false).startStandalone()
    }
}
