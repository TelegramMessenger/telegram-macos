import LoomCore
import TelegramCore

package func nextChatListPageRequest(direction: ScrollDirection, view: EngineChatList) -> (index: EngineChatList.Item.Index?, isTop: Bool) {
    switch direction {
    case .bottom:
        return view.hasEarlier ? (view.items.first?.index, false) : (nil, true)
    case .top:
        return view.hasLater ? (view.items.last?.index, false) : (nil, true)
    case .none:
        return (nil, true)
    }
}
