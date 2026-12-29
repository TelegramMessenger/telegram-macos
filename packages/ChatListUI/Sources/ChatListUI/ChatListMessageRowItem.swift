import Foundation
import TelegramCore

import TelegramContext
import TelegramUtils

class ChatListMessageRowItem: ChatListRowItem {

    init(_ initialSize:NSSize, context: any AccountContextProtocol, message: EngineRawMessage, id: EngineChatList.Item.Id, renderedPeer:EngineRenderedPeer, readState: EnginePeerReadCounters?, mode: ChatListRowItem.Mode, titleMode: ChatListRowItem.TitleMode) {
        super.init(initialSize, context: context, stableId: .chatId(id, message.id.peerId, message.id.id), mode: mode, messages: [EngineMessage(message)], readState: readState ?? EnginePeerReadCounters(state: nil, isMuted: false), renderedPeer: renderedPeer, projectsSearchCaptions: true, showBadge: false, titleMode: titleMode)
    }
    
    override var stableId: AnyHashable {
        return message!.id
    }
}
