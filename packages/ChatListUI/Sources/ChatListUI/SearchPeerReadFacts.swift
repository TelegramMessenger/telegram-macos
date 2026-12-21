import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import LoomCore

func searchPeerReadFacts(context: any AccountContextProtocol, peerId: PeerId, target: SearchControllerTarget = .common(.root)) -> Signal<[String: Value], NoError> {
    let unreadable: [String: Value] = ["readable": .bool(false)]
    if case .savedMessages = target { return .single(unreadable) }
    guard peerId.namespace != Namespaces.Peer.SecretChat else {
        return .single(unreadable)
    }
    return context.engine.data.get(
        TelegramEngine.EngineData.Item.Messages.PeerReadCounters(id: peerId),
        TelegramEngine.EngineData.Item.Messages.ChatListGroup(id: peerId),
        TelegramEngine.EngineData.Item.Peer.Peer(id: peerId),
        TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId)
    ) |> mapToSignal { state, group, peer, cachedData -> Signal<[String: Value], NoError> in
        guard group != nil, let peer else { return .single(unreadable) }
        let forum = peer._asPeer().isForumOrMonoForum
        let displaysAsMessages = (peer._asPeer() as? TelegramChannel)?.flags.contains(.displayForumAsTabs) == true || (cachedData as? CachedChannelData)?.viewForumAsMessages.knownValue == true
        let readState: Signal<Bool, NoError>
        if forum && displaysAsMessages {
            readState = context.engine.searchCombinedReadStateIsUnread(peerId)
        } else {
            readState = .single(state.isUnread)
        }
        return readState |> map { isUnread -> [String: Value] in
            ["readable": .bool(true), "unread": .bool(isUnread), "forum": .bool(forum), "forumAsMessages": .bool(displaysAsMessages)]
        }
    }
}
