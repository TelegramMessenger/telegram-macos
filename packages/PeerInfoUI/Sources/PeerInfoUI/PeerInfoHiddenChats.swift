import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import HiddenChatHooks
import InputDataUI
func peerInfoMainPeer(_ view: PeerView, context: any AccountContextProtocol) -> Peer? {
    guard let peer = peerViewMainPeer(view) else {
        return nil
    }
    if FeatureHiddenChatsHooks.context(for: context.account).current.opensWithoutHistory(peer.id) {
        return FeatureHiddenChatsHooks.strangerPeer(peer)
    }
    return peer
}

func visibleCommonGroupsCount(context: any AccountContextProtocol, peerId: PeerId) -> Signal<Int32?, NoError> {
    let hiddenChats = FeatureHiddenChatsHooks.context(for: context.account)
    let account = context.account
    return hiddenChats.visibility
    |> map { !$0.isPrivate && $0.hiddenPeerIds.isEmpty }
    |> distinctUntilChanged
    |> mapToSignal { unaffected -> Signal<Int32?, NoError> in
        if unaffected {
            return .single(nil)
        }
        return Signal { subscriber in
            let groups = GroupsInCommonContext(account: account, peerId: peerId)
            let disposable = combineLatest(groups.state, hiddenChats.visibility).start(next: { state, visibility in
                guard case let .ready(canLoadMore) = state.dataState else {
                    return
                }
                if canLoadMore {
                    groups.loadMore()
                } else {
                    subscriber.putNext(Int32(state.peers.filter { visibility.isVisible($0.peerId) }.count))
                }
            })
            return ActionDisposable {
                disposable.dispose()
                withExtendedLifetime(groups) {}
            }
        }
        |> distinctUntilChanged
    }
}
