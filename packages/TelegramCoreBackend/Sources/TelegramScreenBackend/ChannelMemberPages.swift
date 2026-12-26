import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

public extension PeerChannelMemberCategoriesContextsManager {
    func members(_ id: PeerId, _ list: LoomAppDataAccountHooks.MemberList, _ limit: Int) -> Signal<LoomAppDataAccountHooks.MemberPage, NoError> {
        Signal { subscriber in
            var control: PeerChannelMemberCategoryControl?
            var requested: Int?
            let updated: (ChannelMemberListState) -> Void = { state in
                guard case let .ready(more) = state.loadingState else { return subscriber.putNext((state.list, true, false)) }
                let fetch = more && state.list.count < limit && requested != state.list.count
                subscriber.putNext((state.list, fetch, more))
                guard fetch else { return }
                requested = state.list.count
                Queue.mainQueue().async { self.loadMore(peerId: id, control: control) }
            }
            let (subscription, handle) = switch list {
            case .admins: self.admins(peerId: id, updated: updated)
            case let .banned(query): query.isEmpty ? self.banned(peerId: id, updated: updated) : self.restrictedAndBanned(peerId: id, searchQuery: query, updated: updated)
            case .restricted: self.restricted(peerId: id, updated: updated)
            }
            control = handle
            return ActionDisposable { control = nil; subscription.dispose() }
        }
    }
}
