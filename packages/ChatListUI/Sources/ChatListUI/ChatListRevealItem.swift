import Foundation
import LoomAppKit
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import TelegramContext
import TelegramTheme
import HiddenChats

final class ChatListRevealItem {
    let action: ((ChatListFilter) -> Void)?
    let context: (any AccountContextProtocol)?
    let tabs: [ChatListFilter]
    let selected: ChatListFilter
    let counters: ChatListFilterBadges
    let presentation = theme
    private let _menuItems: ((ChatListFilter, Int?, Bool?) -> [ContextMenuItem])?
    let getCurrentStoriesState: () -> StoryListChatListRowItem.InterfaceState?

    init(context: any AccountContextProtocol, tabs: [ChatListFilter], selected: ChatListFilter, counters: ChatListFilterBadges, action: ((ChatListFilter) -> Void)? = nil, menuItems: ((ChatListFilter, Int?, Bool?) -> [ContextMenuItem])? = nil, getCurrentStoriesState: @escaping () -> StoryListChatListRowItem.InterfaceState? = { return nil }) {
        self.action = action
        self.context = context
        self.tabs = tabs
        self.selected = selected
        self.counters = counters
        self._menuItems = menuItems
        self.getCurrentStoriesState = getCurrentStoriesState
    }

    func menuItems(for item: ChatListFilter, unreadCount: Int?) -> Signal<[ContextMenuItem], NoError> {
        let id = item.folderSharingId
        guard let context = self.context else {
            return .complete()
        }
        
        let filterPeersAreMuted: Signal<Bool, NoError> = context.engine.peers.currentChatListFilters()
        |> take(1)
        |> mapToSignal { filters -> Signal<Bool, NoError> in
            guard let filter = filters.first(where: { $0.folderSharingId == id }) else {
                return .single(false)
            }
            guard case let .filter(_, _, _, data) = filter else {
                return .single(false)
            }
            let visibility = HiddenChatsContext.context(for: context.account).current
            return context.engine.data.get(
                EngineDataList(data.includePeers.peers.filter { visibility.allowsActivity(from: $0) }.map(TelegramEngine.EngineData.Item.Peer.NotificationSettings.init(id:)))
            )
            |> map { list -> Bool in
                for item in list {
                    switch item.muteState {
                    case .default, .unmuted:
                        return false
                    default:
                        break
                    }
                }
                return true
            }
        } |> deliverOnMainQueue
        
        return filterPeersAreMuted |> map { [weak self] allMuted in
            return self?._menuItems?(item, unreadCount, allMuted) ?? []
        }
    }
}
