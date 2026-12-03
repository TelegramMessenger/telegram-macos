import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext

final class AIAssistantChatListRowItem: ChatListRowItem {
    static func readState(_ item: ChatListAIAssistantItem) -> EnginePeerReadCounters? {
        ChatListSyntheticPreview.readState(unread: item.unread)
    }

    private let assistantContext: any AccountContextProtocol

    init(_ initialSize: NSSize, context: any AccountContextProtocol, stableId: UIChatListEntryId, item: ChatListAIAssistantItem) {
        self.assistantContext = context
        super.init(initialSize, context: context, stableId: stableId, mode: .chat, messages: AIAssistantChatListRowItem.previewMessages(item), index: nil, readState: AIAssistantChatListRowItem.readState(item), pinnedType: .some, renderedPeer: EngineRenderedPeer(peer: item.peer), isContact: true)
    }

    override var hasRevealState: Bool {
        return false
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        return .single(AppActions.perform(.chatListAIAssistantMenuItems, assistantContext, ()) ?? [])
    }

    static func previewMessages(_ item: ChatListAIAssistantItem) -> [Message] {
        ChatListSyntheticPreview.messages(peer: item.peer._asPeer(), text: item.preview, timestamp: item.timestamp)
    }
}

