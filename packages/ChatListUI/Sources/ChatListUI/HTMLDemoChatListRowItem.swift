import Foundation
import LoomAppKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import ChatHistoryModel

final class HTMLDemoChatListRowItem: ChatListRowItem {
    init(_ initialSize: NSSize, context: any AccountContextProtocol, stableId: UIChatListEntryId, chat: ChatHTMLDemoPreview) {
        super.init(initialSize, context: context, stableId: stableId, mode: .chat, messages: HTMLDemoChatListRowItem.previewMessages(chat), index: nil, readState: nil, pinnedType: .none, renderedPeer: EngineRenderedPeer(peer: EnginePeer(chat.peer)))
    }

    override var hasRevealState: Bool {
        return false
    }

    override var hasCustomMenu: Bool {
        return true
    }

    override func menuItems() -> Signal<[ContextMenuItem], NoError> {
        return .single([])
    }

    static func previewMessages(_ chat: ChatHTMLDemoPreview) -> [Message] {
        ChatListSyntheticPreview.messages(peer: chat.peer, text: chat.previewText, timestamp: Int32(Date().timeIntervalSince1970))
    }
}
