import Foundation
import LoomUI
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext

final class AIAssistantChatListRowItem: ChatListRowItem {
    static func readState(_ item: ChatListAIAssistantItem) -> EnginePeerReadCounters? {
        ChatListSyntheticPreview.readState(unread: item.unread)
    }

    init(_ initialSize: NSSize, context: any AccountContextProtocol, stableId: UIChatListEntryId, item: ChatListAIAssistantItem) {
        super.init(initialSize, context: context, stableId: stableId, mode: .chat, messages: AIAssistantChatListRowItem.previewMessages(item), index: nil, readState: AIAssistantChatListRowItem.readState(item), pinnedType: .some, renderedPeer: EngineRenderedPeer(peer: item.peer))
    }

    override var hasCustomMenu: Bool {
        return true
    }

    override func menuItems() -> Signal<[ContextMenuItem], NoError> {
        return .single(AppActions.perform(.chatListAIAssistantMenuItems, context, ()) ?? [])
    }

    static func previewMessages(_ item: ChatListAIAssistantItem) -> [Message] {
        ChatListSyntheticPreview.messages(peer: item.peer._asPeer(), text: item.preview, timestamp: item.timestamp)
    }
}

