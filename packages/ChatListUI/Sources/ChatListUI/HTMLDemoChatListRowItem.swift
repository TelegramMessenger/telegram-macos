import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import ChatHistoryModel

final class HTMLDemoChatListRowItem: ChatListRowItem {
    init(_ initialSize: NSSize, context: any AccountContextProtocol, stableId: UIChatListEntryId, chat: ChatHTMLDemoPreview) {
        super.init(initialSize, context: context, stableId: stableId, mode: .chat, messages: HTMLDemoChatListRowItem.previewMessages(chat), index: nil, readState: nil, pinnedType: .none, renderedPeer: EngineRenderedPeer(peer: EnginePeer(chat.peer)), isContact: true)
    }

    override var hasRevealState: Bool {
        return false
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        return .single([])
    }

    static func previewMessages(_ chat: ChatHTMLDemoPreview) -> [Message] {
        ChatListSyntheticPreview.messages(peer: chat.peer, text: chat.previewText, timestamp: Int32(Date().timeIntervalSince1970))
    }
}
