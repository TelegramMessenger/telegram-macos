import Foundation
import TelegramCore

import Postbox
import TelegramContext
import TelegramUtils

class ChatListMessageRowItem: ChatListRowItem {

    init(_ initialSize:NSSize, context: any AccountContextProtocol, message: Message, id: EngineChatList.Item.Id, renderedPeer:RenderedPeer, readState: CombinedPeerReadState?, mode: ChatListRowItem.Mode, titleMode: ChatListRowItem.TitleMode) {
        super.init(initialSize, context: context, stableId: .chatId(id, message.id.peerId, message.id.id), mode: mode, messages: [EngineMessage(message)], readState: .init(state: readState, isMuted: false), renderedPeer: .init(renderedPeer), projectsSearchCaptions: true, showBadge: false, titleMode: titleMode)
    }
    
    override var stableId: AnyHashable {
        return message!.id
    }
}
