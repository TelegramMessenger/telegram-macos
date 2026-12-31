import InputDataUI
import Foundation
import TelegramCore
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
    let storyReveal: StoryRevealModel?

    init(context: any AccountContextProtocol, tabs: [ChatListFilter], selected: ChatListFilter, counters: ChatListFilterBadges, action: ((ChatListFilter) -> Void)? = nil, menuItems: ((ChatListFilter, Int?, Bool?) -> [ContextMenuItem])? = nil, storyReveal: StoryRevealModel?) {
        self.action = action
        self.context = context
        self.tabs = tabs
        self.selected = selected
        self.counters = counters
        self._menuItems = menuItems
        self.storyReveal = storyReveal
    }

    func menuItems(for item: ChatListFilter, unreadCount: Int?) -> Signal<[ContextMenuItem], NoError> {
        let id = item.folderId
        guard let context = self.context else {
            return .complete()
        }
        
        let filterPeersAreMuted: Signal<Bool, NoError> = context.engine.peers.currentChatListFilters()
        |> take(1)
        |> mapToSignal { filters -> Signal<Bool, NoError> in
            guard let filter = filters.first(where: { $0.folderId == id }) else {
                return .single(false)
            }
            guard case let .filter(_, _, _, data) = filter else {
                return .single(false)
            }
            let visibility = HiddenChatsContext.context(for: context.account).current
            return PeerMuteRules.allMuted(context.engine, peerIds: data.includePeers.peers.filter { visibility.allowsActivity(from: $0) }, serverNow: context.timestamp)
        } |> deliverOnMainQueue
        
        return filterPeersAreMuted |> map { [weak self] allMuted in
            return self?._menuItems?(item, unreadCount, allMuted) ?? []
        }
    }
}
