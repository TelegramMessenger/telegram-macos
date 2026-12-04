import Foundation
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

public enum MainSearchLoomLibrary {
    public static func globalSearch<Context: AccountContextProtocol>(_ query: String, peerId: PeerId?, cached: CachedSearchMessages?, context: Context, navigation: NavigationViewController) {
        var query = query
        let result = extractHashtagAndUsername(from: query)
        let peerSignal: Signal<EnginePeer?, NoError>
        if let username = result?.username {
            peerSignal = context.engine.peers.resolvePeerByName(name: username, referrer: nil) |> mapToSignal { value in
                switch value {
                case let .result(peer):
                    return .single(peer)
                case .progress:
                    return .never()
                }
            } |> deliverOnMainQueue
            query = result?.hashtag ?? query
        } else if let peerId {
            peerSignal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue
        } else {
            peerSignal = .single(nil)
        }

        if let community = navigation.controller as? LoomScreenController, community.screenId == "chatlist.community" {
            _ = peerSignal.startStandalone(next: { [weak community, context] peer in
                guard let community else { return }
                CommunityListLoomLibrary.openGlobalSearch(in: community, context: context, query: query, peer: peer, cached: cached, isSuperTag: result != nil)
            })
            return
        }

        let rootController = navigation.empty
        let searchHost: PeersListController<Context>?
        if let controller = navigation.controller as? ChatListController<Context>, controller.mode == .folder(.archive) {
            searchHost = controller
        } else {
            searchHost = (rootController as? ChatListController<Context>)
                ?? ((rootController as? MainTabContainer)?.current as? ChatListController<Context>)
        }
        guard let searchHost else {
            return
        }
        _ = peerSignal.startStandalone(next: { [weak searchHost] peer in
            searchHost?.globalSearch(query, peer: peer, cached: cached, isSuperTag: result != nil)
        })
    }
}
