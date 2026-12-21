import Foundation
import LoomAppKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import LocalAnimations

final class AIChatListRowItem: ChatListRowItem {
    let aiChat: ChatListAIChatItem
    private let aiContext: any AccountContextProtocol

    init(_ initialSize: NSSize, context: any AccountContextProtocol, stableId: UIChatListEntryId, item: ChatListAIChatItem, appearMode: PeerListState.AppearMode, hideContent: Bool) {
        self.aiChat = item
        self.aiContext = context
        super.init(initialSize, context: context, stableId: stableId, mode: .chat, messages: AIChatListRowItem.previewMessages(item), index: nil, readState: AIChatListRowItem.readState(item), pinnedType: .none, renderedPeer: EngineRenderedPeer(peer: item.peer), appearMode: appearMode, hideContent: hideContent)
    }

    override var hasRevealState: Bool {
        return false
    }

    override var hasCustomMenu: Bool {
        return true
    }

    override var isPinned: Bool {
        return aiChat.pinned != nil
    }

    override func menuItems() -> Signal<[ContextMenuItem], NoError> {
        return .single(actions.map { action in
            ContextMenuItem(action.title, handler: action.handler, itemImage: action.image)
        })
    }

    private var actions: [(title: String, image: String?, handler: () -> Void)] {
        let context = aiContext
        let id = aiChat.id
        var actions: [(title: String, image: String?, handler: () -> Void)] = []
        actions.append((L.aiChatList.rowItemProfile, MenuAnimation.menu_open_profile.rawValue, {
            AppActions.perform(.chatListOpenAIChatProfile, context, id)
        }))
        let pinned = aiChat.pinned != nil
        actions.append((pinned ? L.chatList.contextUnpin : L.chatList.contextPin, pinned ? MenuAnimation.menu_unpin.rawValue : MenuAnimation.menu_pin.rawValue, {
            AppActions.perform(.chatListPinAIChat, context, (id, !pinned))
        }))
        if aiChat.unread > 0 {
            actions.append((L.chatList.contextMaskAsRead, MenuAnimation.menu_read.rawValue, {
                AppActions.perform(.chatListMarkAIChatRead, context, id)
            }))
        }
        actions.append((L.aiChatList.rowItemHideFromChatList, MenuAnimation.menu_hide.rawValue, {
            AppActions.perform(.chatListHideAIChat, context, id)
        }))
        return actions
    }

    static func readState(_ item: ChatListAIChatItem) -> EnginePeerReadCounters? {
        ChatListSyntheticPreview.readState(unread: item.unread)
    }

    static func previewMessages(_ item: ChatListAIChatItem) -> [Message] {
        ChatListSyntheticPreview.messages(peer: item.peer._asPeer(), text: item.preview, id: item.id + 1, timestamp: item.timestamp, allowEmpty: true)
    }
}
