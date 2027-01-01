import Foundation
import TelegramCore

import TelegramContext
import TelegramUtils

class ChatListMessageRowItem: ChatListRowItem {

    init(context: any AccountContextProtocol, message: EngineRawMessage, id: EngineChatList.Item.Id, renderedPeer:EngineRenderedPeer, readState: EnginePeerReadCounters?, mode: ChatListRowItem.Mode) {
        super.init(.zero, context: context, stableId: .chatId(id, message.id.peerId, message.id.id), mode: mode, messages: [EngineMessage(message)], readState: readState ?? EnginePeerReadCounters(state: nil, isMuted: false), renderedPeer: renderedPeer, showBadge: false)
    }
    
    override var stableId: AnyHashable {
        return message!.id
    }
}
