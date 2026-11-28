import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import LocalAnimations
import Localization

final class AIChatListRowItem: ChatListRowItem {
    let aiChat: ChatListAIChatItem
    private let aiContext: any AccountContextProtocol

    init(_ initialSize: NSSize, context: any AccountContextProtocol, stableId: UIChatListEntryId, item: ChatListAIChatItem, appearMode: PeerListState.AppearMode, hideContent: Bool) {
        self.aiChat = item
        self.aiContext = context
        super.init(initialSize, context: context, stableId: stableId, mode: .chat, messages: AIChatListRowItem.previewMessages(item), index: nil, readState: AIChatListRowItem.readState(item), pinnedType: .none, renderedPeer: EngineRenderedPeer(peer: item.peer), appearMode: appearMode, hideContent: hideContent, isContact: true, titleOverride: item.title)
    }

    override var hasRevealState: Bool {
        return false
    }

    override var isPinned: Bool {
        return aiChat.pinned != nil
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        return .single(actions.map { action in
            ContextMenuItem(action.title, handler: action.handler, itemImage: action.image)
        })
    }

    override var accessibilityCustomActions: [NSAccessibilityCustomAction]? {
        return actions.map { action in
            NSAccessibilityCustomAction(name: action.title, handler: {
                action.handler()
                return true
            })
        }
    }

    private var actions: [(title: String, image: ((NSColor, ContextMenuItem) -> AppMenuItemImageDrawable)?, handler: () -> Void)] {
        let context = aiContext
        let id = aiChat.id
        var actions: [(title: String, image: ((NSColor, ContextMenuItem) -> AppMenuItemImageDrawable)?, handler: () -> Void)] = []
        actions.append((strings().aiChatListRowItemProfile, MenuAnimation.menu_open_profile.value, {
            ChatListUIHooks.shared.openAIChatProfile(context, id)
        }))
        let pinned = aiChat.pinned != nil
        actions.append((pinned ? strings().chatListContextUnpin : strings().chatListContextPin, pinned ? MenuAnimation.menu_unpin.value : MenuAnimation.menu_pin.value, {
            ChatListUIHooks.shared.pinAIChat(context, id, !pinned)
        }))
        if aiChat.unread > 0 {
            actions.append((strings().chatListContextMaskAsRead, MenuAnimation.menu_read.value, {
                ChatListUIHooks.shared.markAIChatRead(context, id)
            }))
        }
        actions.append((strings().aiChatListRowItemHideFromChatList, MenuAnimation.menu_hide.value, {
            ChatListUIHooks.shared.hideAIChat(context, id)
        }))
        return actions
    }

    private static func readState(_ item: ChatListAIChatItem) -> EnginePeerReadCounters? {
        guard item.unread > 0 else {
            return nil
        }
        return EnginePeerReadCounters(state: CombinedPeerReadState(states: [(Namespaces.Message.Cloud, .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 0, count: Int32(item.unread), markedUnread: false))]), isMuted: false)
    }

    private static func previewMessages(_ item: ChatListAIChatItem) -> [Message] {
        let peer = item.peer._asPeer()
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        let message = Message(stableId: UInt32(item.id) + 1, stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Local, id: item.id + 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: item.timestamp, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: item.preview, attributes: [], media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return [message]
    }
}
